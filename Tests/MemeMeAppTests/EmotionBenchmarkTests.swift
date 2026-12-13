import CoreGraphics
import CoreML
import Foundation
import Vision
import XCTest
@testable import MemeMeApp
import MemeMeCore

/// The emotion matcher against the team's benchmark (bench.py): parity with the Python reference and, on the full
/// set, expression match@5 of the emotion matcher, the classic ranker and the app's routing. Skipped unless these are set:
///   MEMEME_EMOTION_TEST_MODEL    the converted model's folder (scripts/build-emotion-model.sh)
///   MEMEME_BENCHMARK_DATA        the images (scripts/emotion/fetch_benchmark_data.py)
///   MEMEME_BENCHMARK_REFERENCE   the Python reference's output (scripts/emotion/bench_reference.py)
///   MEMEME_BENCHMARK_PIXELS      the reference's decoded pixels (bench_reference.py --dump-pixels): parity on the model
///   MEMEME_BENCHMARK_MODE        "sample" (parity only; every push) or "full" (default; the manual workflow)
///   MEMEME_EMOTION_COMPUTE_UNITS optional: all (default), cpu, cpuAndGPU, cpuAndNeuralEngine
///   MEMEME_BENCHMARK_OUT         optional: where the results go as JSON
final class EmotionBenchmarkTests: XCTestCase {
    struct Reference: Decodable {
        struct Gallery: Decodable { let id: String; let file: String; let labels: [String]; let has_face: Bool }
        struct Query: Decodable { let file: String; let emotion: String; let split: String }
        struct Image: Decodable {
            let kind: String; let index: Int; let file: String; let box: [Double]?; let size: [Int]?; let emo: [Double]
        }
        let results: [String: Double]
        let gallery: [Gallery]
        let queries: [Query]
        let top5: [String: [String]]
        let images: [Image]
    }

    private struct Measured {
        var emo: [Double]          // from Apple's decoding, on the reference's crop
        var visionCrop: PixelRect?
        var visionEmo: [Double]    // the app's path: Vision's crop (the whole image without one)
    }

    /// Parity bounds (agreed with the team): HSEmotion's largest difference, and match@5 against the Python reference.
    static let maximumEmotionDifference = 0.02
    static let maximumMatchDifference = 0.01

    func testEmotionMatcherAgainstTheBenchmark() throws {
        let env = ProcessInfo.processInfo.environment
        guard let modelPath = env["MEMEME_EMOTION_TEST_MODEL"], let dataPath = env["MEMEME_BENCHMARK_DATA"],
              let referencePath = env["MEMEME_BENCHMARK_REFERENCE"] else {
            throw XCTSkip("set MEMEME_EMOTION_TEST_MODEL, MEMEME_BENCHMARK_DATA and MEMEME_BENCHMARK_REFERENCE")
        }
        let full = env["MEMEME_BENCHMARK_MODE"] != "sample"
        let data = URL(fileURLWithPath: dataPath, isDirectory: true)
        let pixelsDir = env["MEMEME_BENCHMARK_PIXELS"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let units = EmotionBenchmarkTests.computeUnits(env["MEMEME_EMOTION_COMPUTE_UNITS"])
        let model = try EmotionModel(directory: URL(fileURLWithPath: modelPath, isDirectory: true), computeUnits: units)
        let reference = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: URL(fileURLWithPath: referencePath)))
        model.warmUp()
        var report: [String: Any] = ["mode": full ? "full" : "sample", "images": reference.images.count]

        // ---------- per image ----------
        var measured: [String: Measured] = [:]
        var modelDiffs: [Double] = [], endDiffs: [Double] = []
        var detectorAgrees = 0
        var liveTimes: [Double] = []
        for image in reference.images {
            let refCrop = image.box.map { b in
                PixelRect(x0: Int(b[0].rounded(.toNearestOrEven)), y0: Int(b[1].rounded(.toNearestOrEven)),
                          x1: Int(b[2].rounded(.toNearestOrEven)), y1: Int(b[3].rounded(.toNearestOrEven)))
            }
            // The model on the reference's own pixels (PIL's decoding): the parity bound.
            if let pixelsDir, let size = image.size, size.count == 2,
               let raw = try? Data(contentsOf: pixelsDir.appendingPathComponent("\(image.kind)_\(image.index).rgb")),
               raw.count == size[0] * size[1] * 3 {
                let pil = RGBImage(width: size[0], height: size[1], pixels: [UInt8](raw))
                let e = try maxDiff(model.emotion(refCrop.map { pil.cropped(to: $0) } ?? pil), image.emo)
                modelDiffs.append(e)
                if e > EmotionBenchmarkTests.maximumEmotionDifference { note("parity outlier \(image.file): \(fmt(e))") }
            }
            // End to end, from Apple's decoding (informational: decoders differ by a few levels per pixel).
            let cg = try XCTUnwrap(EmotionAnalyzer.firstFrame(of: data.appendingPathComponent(image.file)), image.file)
            let rgb = try XCTUnwrap(EmotionAnalyzer.rgbImage(from: cg), image.file)
            let start = CFAbsoluteTimeGetCurrent()
            let emo = try model.emotion(refCrop.map { rgb.cropped(to: $0) } ?? rgb)
            liveTimes.append(CFAbsoluteTimeGetCurrent() - start)
            endDiffs.append(maxDiff(emo, image.emo))
            guard full else { continue }
            let visionCrop = EmotionAnalyzer.largestFaceCrop(in: cg)
            if (visionCrop != nil) == (image.box != nil) { detectorAgrees += 1 }
            let visionEmo = try visionCrop == refCrop ? emo : model.emotion(visionCrop.map { rgb.cropped(to: $0) } ?? rgb)
            measured["\(image.kind):\(image.index)"] = Measured(emo: emo, visionCrop: visionCrop, visionEmo: visionEmo)
        }
        report["parity_model_only"] = parityReport(modelDiffs)
        report["parity_end_to_end"] = parityReport(endDiffs)
        report["hsemotion_ms_mean"] = 1000 * mean(liveTimes)
        note("model-only parity: HSEmotion max \(fmt(modelDiffs.max() ?? 1)) over \(modelDiffs.count) images")
        note("end-to-end parity (informational): HSEmotion max \(fmt(endDiffs.max() ?? 1)), mean \(fmt(mean(endDiffs)))")
        note("HSEmotion: \(fmt(1000 * mean(liveTimes))) ms per image")

        var swiftMatch: Double?
        if full {
            let match = try matchAt5(reference: reference, measured: measured, data: data)
            report.merge(match.report) { $1 }
            report["vision_and_res10_agree_on_face"] = detectorAgrees
            swiftMatch = match.benchmarkBoxesP5
        }

        let json = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
        print("EMOTION-BENCH report\n" + String(decoding: json, as: UTF8.self))
        if let out = env["MEMEME_BENCHMARK_OUT"] {
            try json.write(to: URL(fileURLWithPath: out))
        }

        // ---------- the agreed bounds ----------
        XCTAssertFalse(modelDiffs.isEmpty, "no reference pixels (MEMEME_BENCHMARK_PIXELS)")
        XCTAssertLessThanOrEqual(modelDiffs.max() ?? 1, EmotionBenchmarkTests.maximumEmotionDifference,
                                 "HSEmotion probabilities against the reference")
        if let swiftMatch, let python = reference.results["emotion_p5_test"] {
            XCTAssertLessThanOrEqual(abs(swiftMatch - python), EmotionBenchmarkTests.maximumMatchDifference,
                                     "Swift match@5 (benchmark boxes) against the Python reference")
        }
    }

    private func parityReport(_ diffs: [Double]) -> [String: Any] {
        ["images": diffs.count, "hsemotion_max_abs_diff_max": diffs.max() ?? 1,
         "hsemotion_max_abs_diff_mean": mean(diffs), "hsemotion_above_0.02": diffs.filter { $0 > 0.02 }.count]
    }

    // MARK: - match@5 (full set)

    private enum Route: String, CaseIterable {
        case emotionOnly = "emotion only"
        case poseOnly = "emotion unless a clear pose (the app)"
        case heldDetails = "emotion unless a clear pose or tongue out / wink / duck face / eye roll"
    }

    private func matchAt5(reference: Reference, measured: [String: Measured],
                          data: URL) throws -> (report: [String: Any], benchmarkBoxesP5: Double) {
        let gallery = reference.gallery
        let labels = gallery.map { Set($0.labels) }
        let test = reference.queries.indices.filter { reference.queries[$0].split == "test" }
        var report: [String: Any] = [:]

        func evaluate(_ top5: (Int) throws -> [Int]) rethrows -> (p5: Double, macro: Double, lists: [Int: [String]]) {
            var per: [Int: Double] = [:]
            var lists: [Int: [String]] = [:]
            for i in test {
                let top = try top5(i)
                lists[i] = top.map { gallery[$0].id }
                per[i] = Double(top.filter { labels[$0].contains(reference.queries[i].emotion) }.count) / 5
            }
            let byClass = HSEmotionClass.benchmarkLabels.compactMap { c -> Double? in
                let v = test.filter { reference.queries[$0].emotion == c }.compactMap { per[$0] }
                return v.isEmpty ? nil : mean(v)
            }
            return (mean(Array(per.values)), mean(byClass), lists)
        }
        func overlap(_ lists: [Int: [String]]) -> Double {
            mean(test.map { i in Double(Set(lists[i] ?? []).intersection(reference.top5[String(i)] ?? []).count) / 5 })
        }
        func rankTop5(_ q: [Double], _ entries: [EmotionIndexEntry]) -> [Int] {
            let scores = entries.map { EmotionMatcher.score(query: q, entry: $0) }
            return Array(scores.indices.sorted { scores[$0] != scores[$1] ? scores[$0] > scores[$1] : $0 < $1 }.prefix(5))
        }

        // Gallery entries and queries: with the benchmark's boxes (like for like) and with Vision's (the app).
        let resEntries = gallery.indices.map { i in
            EmotionIndexEntry(key: gallery[i].id, contentHash: "", hasFace: gallery[i].has_face, emo: measured["gallery:\(i)"]!.emo)
        }
        let visionEntries = gallery.indices.map { i -> EmotionIndexEntry in
            let m = measured["gallery:\(i)"]!
            return EmotionIndexEntry(key: gallery[i].id, contentHash: "", hasFace: m.visionCrop != nil, emo: m.visionEmo)
        }
        let res = evaluate { rankTop5(measured["query:\($0)"]!.emo, resEntries) }
        let vision = evaluate { rankTop5(measured["query:\($0)"]!.visionEmo, visionEntries) }
        report["emotion"] = [
            "benchmark boxes (res10)": ["expr_p5_test": res.p5, "expr_p5_macro_test": res.macro,
                                        "top5_overlap_with_python": overlap(res.lists)] as [String: Any],
            "Vision face detector (the app)": ["expr_p5_test": vision.p5, "expr_p5_macro_test": vision.macro,
                                               "top5_overlap_with_python": overlap(vision.lists),
                                               "gallery_faces": visionEntries.filter { $0.hasFace }.count] as [String: Any],
        ]
        report["python_reference"] = reference.results
        note("emotion [benchmark boxes] match@5 \(fmt(res.p5)) macro \(fmt(res.macro)) overlap \(fmt(overlap(res.lists)))")
        note("emotion [Vision] match@5 \(fmt(vision.p5)) macro \(fmt(vision.macro)) overlap \(fmt(overlap(vision.lists)))")

        // The classic ranker on the same data (population-neutral resting face).
        let baseline = RestingBaseline()
        let items: [LibraryItem] = try gallery.map { g in
            let url = data.appendingPathComponent(g.file)
            let a = try ImageAnalyzer.analyze(url: url, includeText: false)
            return LibraryItem(id: UUID(), fileURL: url, displayName: g.id, kind: .mine, tier: .meme, source: "Benchmark",
                               contentHash: g.id, face: a.face, pose: a.pose, poseRevision: LibraryItem.currentPoseRevision,
                               intensity: a.intensity, faceShape: a.faceShape, faceRevision: LibraryItem.currentFaceRevision)
        }
        let indexOf = Dictionary(uniqueKeysWithValues: gallery.enumerated().map { ($0.element.id, $0.offset) })
        var samples: [Int: ExpressionSample] = [:]
        for i in test {
            let a = try ImageAnalyzer.analyze(url: data.appendingPathComponent(reference.queries[i].file), includeText: false)
            // As the camera does: an emotion reading whenever the frame has a face.
            samples[i] = ExpressionSample(face: a.face, pose: a.pose, shape: a.faceShape, timestamp: 0,
                                          emotion: a.face == nil ? nil : measured["query:\(i)"]!.visionEmo)
        }
        let ranker = Ranker(baseline: baseline)
        func classicTop5(_ i: Int) -> [Int] {
            let sample = samples[i]!
            let deviation = sample.face.map { baseline.deviation(of: $0) } ?? [:]
            let weights = FeatureWeights.automatic(deviation: deviation, poseStrength: sample.pose?.gestureStrength ?? 0)
            return ranker.rank(items, query: .expression(sample, weights: weights), limit: 5, capsFriends: false)
                .compactMap { indexOf[$0.item.displayName] }
        }
        let classic = evaluate(classicTop5)
        report["classic"] = ["expr_p5_test": classic.p5, "expr_p5_macro_test": classic.macro] as [String: Any]
        note("classic ranker match@5 \(fmt(classic.p5)) macro \(fmt(classic.macro))")

        // match@5 for each routing rule. A still photo is a held face, so a clear detail counts as held.
        var routes: [String: Any] = [:]
        for route in Route.allCases {
            var toClassic = 0
            let result = evaluate { i -> [Int] in
                let sample = samples[i]!
                let classicRoute: Bool
                switch route {
                case .emotionOnly: classicRoute = false
                case .poseOnly: classicRoute = !EmotionRouting.usesEmotion(sample, baseline: baseline, cueHeld: true)
                case .heldDetails:
                    classicRoute = !EmotionRouting.usesEmotion(sample, baseline: baseline, cueHeld: true,
                                                               routing: EmotionRouting.unrepresentableCues)
                }
                if sample.emotion == nil || classicRoute {
                    toClassic += 1
                    return classicTop5(i)
                }
                return rankTop5(sample.emotion!, visionEntries)
            }
            routes[route.rawValue] = ["expr_p5_test": result.p5, "expr_p5_macro_test": result.macro,
                                      "queries_to_classic": toClassic] as [String: Any]
            note("routing [\(route.rawValue)] match@5 \(fmt(result.p5)) macro \(fmt(result.macro)) (\(toClassic) to classic)")
        }
        report["routing"] = routes
        return (report, res.p5)
    }

    // MARK: - Helpers

    static func computeUnits(_ name: String?) -> MLComputeUnits {
        switch name {
        case "cpu", "cpuOnly": return .cpuOnly
        case "cpuAndGPU": return .cpuAndGPU
        case "cpuAndNeuralEngine": return .cpuAndNeuralEngine
        default: return .all
        }
    }

    private func note(_ line: String) {
        FileHandle.standardError.write(Data(("EMOTION-BENCH " + line + "\n").utf8))
    }

    private func maxDiff(_ a: [Double], _ b: [Double]) -> Double { zip(a, b).map { abs($0 - $1) }.max() ?? 1 }
    private func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
    private func fmt(_ v: Double) -> String { String(format: "%.4f", v) }
}
