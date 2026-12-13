import CoreGraphics
import CoreML
import Foundation
import ImageIO
import MemeMeCore
import os
import Vision

private let emotionLog = Logger(subsystem: "com.mememe.app", category: "emotion")

/// HSEmotion (EfficientNet-B0, 8 emotions) as Core ML (`scripts/emotion/convert_model.py`). The app bundle carries it
/// compiled in Contents/Resources/Emotion (`scripts/build-app.sh`); the environment variable `MEMEME_EMOTION_MODEL`
/// names another folder (tests, benchmarks), holding HSEmotion.mlmodelc or .mlpackage. Without it the app runs the
/// classic matcher. Predictions are serialized; any thread may call.
final class EmotionModel: @unchecked Sendable {
    static let directoryEnvironmentKey = "MEMEME_EMOTION_MODEL"
    static let modelName = "HSEmotion"

    let directory: URL
    private let model: MLModel
    private let lock = NSLock()

    /// Loaded once, on first use; nil when the model isn't there or doesn't load.
    static let shared: EmotionModel? = {
        guard let directory = defaultDirectory() else {
            emotionLog.notice("No emotion model in the bundle: the classic matcher is used")
            return nil
        }
        do {
            return try EmotionModel(directory: directory)
        } catch {
            emotionLog.error("Loading the emotion model failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }()

    static func defaultDirectory() -> URL? {
        if let path = ProcessInfo.processInfo.environment[directoryEnvironmentKey], !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        guard let resources = Bundle.main.resourceURL else { return nil }
        let directory = resources.appendingPathComponent("Emotion", isDirectory: true)
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(modelName + ".mlmodelc").path)
            ? directory : nil
    }

    init(directory: URL, computeUnits: MLComputeUnits = .all) throws {
        self.directory = directory
        let configuration = MLModelConfiguration()
        configuration.computeUnits = computeUnits
        let compiled = directory.appendingPathComponent(EmotionModel.modelName + ".mlmodelc", isDirectory: true)
        if FileManager.default.fileExists(atPath: compiled.path) {
            model = try MLModel(contentsOf: compiled, configuration: configuration)
        } else {
            let package = directory.appendingPathComponent(EmotionModel.modelName + ".mlpackage", isDirectory: true)
            guard FileManager.default.fileExists(atPath: package.path) else {
                throw EmotionError.missing(EmotionModel.modelName)
            }
            model = try MLModel(contentsOf: try MLModel.compileModel(at: package), configuration: configuration)
        }
    }

    /// HSEmotion's 8 probabilities for a face crop.
    func emotion(_ face: RGBImage) throws -> [Double] {
        let input = EmotionPreprocess.emotionInput(face)
        let array = try MLMultiArray(shape: [1, 3, 224, 224], dataType: .float32)
        let pointer = array.dataPointer.bindMemory(to: Float.self, capacity: input.count)
        input.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: input.count) }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["image": MLFeatureValue(multiArray: array)])
        lock.lock()
        defer { lock.unlock() }
        let result = try model.prediction(from: provider)
        guard let values = result.featureValue(for: "logits")?.multiArrayValue else { throw EmotionError.badOutput("logits") }
        let logits = EmotionModel.floats(values)
        guard logits.count == HSEmotionClass.allCases.count else { throw EmotionError.badOutput("logits") }
        return EmotionMatcher.softmax(logits.map(Double.init))
    }

    /// One prediction, so the first real one doesn't pay for loading onto the Neural Engine.
    func warmUp() {
        _ = try? emotion(RGBImage(width: 8, height: 8, pixels: Array(repeating: 128, count: 192)))
    }

    static func floats(_ array: MLMultiArray) -> [Float] {
        let count = array.count
        switch array.dataType {
        case .float32:
            let p = array.dataPointer.bindMemory(to: Float.self, capacity: count)
            return Array(UnsafeBufferPointer(start: p, count: count))
        case .double:
            let p = array.dataPointer.bindMemory(to: Double.self, capacity: count)
            return UnsafeBufferPointer(start: p, count: count).map { Float($0) }
        default:
            return (0..<count).map { array[$0].floatValue }
        }
    }
}

enum EmotionError: Error, LocalizedError {
    case missing(String)
    case badOutput(String)
    case unreadable

    var errorDescription: String? {
        switch self {
        case let .missing(name): return "emotion model file missing: \(name)"
        case let .badOutput(name): return "unexpected model output: \(name)"
        case .unreadable: return "image could not be read"
        }
    }
}

/// The emotion matcher's image side: pictures to `RGBImage`, the largest face, index entries.
enum EmotionAnalyzer {
    /// The picture drawn into 8-bit sRGB (alpha dropped onto black), PIL's convert("RGB") for ordinary images.
    static func rgbImage(from image: CGImage) -> RGBImage? {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let bytesPerRow = width * 4
        var bytes = [UInt8](repeating: 0, count: bytesPerRow * height)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        return bytes.withUnsafeBytes { RGBImage(fourChannel: $0, width: width, height: height, bytesPerRow: bytesPerRow, bgra: false) }
    }

    /// The largest face's crop box (Vision's face detector; the benchmark's margin and rounding); nil without a face.
    static func largestFaceCrop(in image: CGImage) -> PixelRect? {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return nil
        }
        return largestFaceCrop(request.results ?? [], imageWidth: image.width, imageHeight: image.height)
    }

    /// Of Vision's faces, the crop of the largest whose box is at least 12 px each way.
    static func largestFaceCrop(_ faces: [VNFaceObservation], imageWidth: Int, imageHeight: Int) -> PixelRect? {
        let crops = faces.compactMap { face -> (area: Double, rect: PixelRect)? in
            let box = face.boundingBox
            guard let rect = EmotionPreprocess.faceCrop(visionBox: box.minX, y: box.minY, width: box.width, height: box.height,
                                                        imageWidth: imageWidth, imageHeight: imageHeight) else { return nil }
            return (Double(box.width * box.height), rect)
        }
        return crops.max(by: { $0.area < $1.area })?.rect
    }

    /// An index entry for a picture: HSEmotion of its largest face, else of the whole picture.
    static func entry(for image: CGImage, key: String, contentHash: String, model: EmotionModel) throws -> EmotionIndexEntry {
        guard let rgb = rgbImage(from: image) else { throw EmotionError.unreadable }
        let crop = largestFaceCrop(in: image)
        let emo = try model.emotion(crop.map { rgb.cropped(to: $0) } ?? rgb)
        return EmotionIndexEntry(key: key, contentHash: contentHash, hasFace: crop != nil, emo: emo)
    }

    /// An image file's entry, from its first frame (animated GIFs too), oriented as shown.
    static func entry(forFile url: URL, key: String, contentHash: String, model: EmotionModel) throws -> EmotionIndexEntry {
        guard let image = firstFrame(of: url) else { throw EmotionError.unreadable }
        return try entry(for: image, key: key, contentHash: contentHash, model: model)
    }

    static func entry(forData data: Data, key: String, contentHash: String, model: EmotionModel) throws -> EmotionIndexEntry {
        guard let image = firstFrame(of: data) else { throw EmotionError.unreadable }
        return try entry(for: image, key: key, contentHash: contentHash, model: model)
    }

    static func firstFrame(of url: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: url), data.count <= 25 * 1024 * 1024 else { return nil }
        return firstFrame(of: data)
    }

    /// Frame 0 at full size, turned by its EXIF orientation (PIL's exif_transpose); at most 4096 px on its longer side.
    static func firstFrame(of data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        if orientation == 1, max(width, height) <= 4096 {
            return CGImageSourceCreateImageAtIndex(source, 0, nil)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(4096, max(width, height, 1)),
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
