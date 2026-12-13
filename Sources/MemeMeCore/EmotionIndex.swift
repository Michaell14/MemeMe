import Foundation

/// One meme's HSEmotion probabilities: of its largest face, else of the whole picture (first frame of a GIF).
public struct EmotionIndexEntry: Codable, Equatable, Sendable {
    public var key: String           // a library item's id (uuidString), or "imgflip:<id>" for a classic meme
    public var contentHash: String   // the item's contentHash, or the template's image URL: a change re-indexes it
    public var hasFace: Bool
    public var emo: [Double]         // 8 HSEmotion probabilities (`HSEmotionClass` order)

    public init(key: String, contentHash: String, hasFace: Bool, emo: [Double]) {
        self.key = key
        self.contentHash = contentHash
        self.hasFace = hasFace
        self.emo = emo
    }

    public var isWellFormed: Bool { emo.count == HSEmotionClass.allCases.count }
}

/// The meme index the app loads at startup (`emotion-index.json` beside library.json): one entry per meme, sticker
/// and classic meme. An index made by another model (`modelRevision`) is dropped and rebuilt.
public struct EmotionIndex: Codable, Equatable, Sendable {
    public static let currentModelRevision = "hsemotion-enet-b0-8-vgaf/1"
    public static let fileName = "emotion-index.json"
    /// The CLIP + emotion index of earlier versions; deleted at launch.
    public static let legacyFileName = "hybrid-index.json"

    public var modelRevision: String
    public private(set) var entries: [String: EmotionIndexEntry]

    public init(modelRevision: String = EmotionIndex.currentModelRevision, entries: [EmotionIndexEntry] = []) {
        self.modelRevision = modelRevision
        self.entries = [:]
        for entry in entries { self.entries[entry.key] = entry }
    }

    public subscript(key: String) -> EmotionIndexEntry? { entries[key] }
    public var count: Int { entries.count }

    public mutating func upsert(_ entry: EmotionIndexEntry) { entries[entry.key] = entry }
    @discardableResult public mutating func remove(_ key: String) -> EmotionIndexEntry? { entries.removeValue(forKey: key) }

    /// Drops every entry whose key isn't in `keys`; returns how many went.
    @discardableResult public mutating func retain(keys: Set<String>, where belongs: (String) -> Bool) -> Int {
        let gone = entries.keys.filter { belongs($0) && !keys.contains($0) }
        for key in gone { entries.removeValue(forKey: key) }
        return gone.count
    }

    /// Whether `key` needs (re)indexing: no entry, or one made from other content.
    public func needsIndexing(key: String, contentHash: String) -> Bool {
        entries[key]?.contentHash != contentHash
    }

    public static func templateKey(_ id: String) -> String { "imgflip:" + id }
    public static func isTemplateKey(_ key: String) -> Bool { key.hasPrefix("imgflip:") }

    private enum CodingKeys: String, CodingKey { case modelRevision, entries }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        modelRevision = try c.decode(String.self, forKey: .modelRevision)
        let list = try c.decode([EmotionIndexEntry].self, forKey: .entries)
        entries = [:]
        for entry in list where entry.isWellFormed { entries[entry.key] = entry }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(modelRevision, forKey: .modelRevision)
        try c.encode(entries.values.sorted { $0.key < $1.key }, forKey: .entries)
    }

    /// The index at `url`; an empty one when the file is missing, unreadable or from another model.
    public static func load(from url: URL) -> EmotionIndex {
        guard let data = try? Data(contentsOf: url),
              let index = try? JSONDecoder().decode(EmotionIndex.self, from: data),
              index.modelRevision == currentModelRevision else { return EmotionIndex() }
        return index
    }

    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
