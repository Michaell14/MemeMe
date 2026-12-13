import Foundation

/// The emotion matcher: HSEmotion on the held face against HSEmotion on each meme (its largest face, else the whole
/// picture). On the team's benchmark it scores the same expression match@5 as the CLIP B/32 + emotion hybrid (32.4 %
/// against 22.8 % for CLIP alone) with a fraction of the model and the time, so it is the only model MemeMe ships.
///
///     score = prob_sim(q_emo, m.emo)   (1 − total variation distance)
public enum EmotionMatcher {
    /// 1 − total variation distance between two probability vectors (0...1); 0 when the sizes differ.
    public static func probSim(_ a: [Double], _ b: [Double]) -> Double {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var total = 0.0
        for i in 0..<a.count { total += abs(a[i] - b[i]) }
        return 1 - 0.5 * total
    }

    public static func score(query: [Double], entry: EmotionIndexEntry) -> Double {
        probSim(query, entry.emo)
    }

    /// Every entry scored, best first (ties keep the order given).
    public static func rank(_ entries: [EmotionIndexEntry], query: [Double]) -> [(entry: EmotionIndexEntry, score: Double)] {
        entries.enumerated()
            .map { (offset: $0.offset, entry: $0.element, score: score(query: query, entry: $0.element)) }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.offset < $1.offset }
            .map { (entry: $0.entry, score: $0.score) }
    }

    public static func softmax(_ logits: [Double]) -> [Double] {
        guard let top = logits.max(), top.isFinite else { return logits.map { _ in 1 / Double(max(logits.count, 1)) } }
        let e = logits.map { Foundation.exp($0 - top) }
        let sum = e.reduce(0, +)
        return e.map { $0 / sum }
    }
}

/// HSEmotion's 8 classes, in the model's output order.
public enum HSEmotionClass: Int, CaseIterable, Codable, Sendable {
    case anger, contempt, disgust, fear, happiness, neutral, sadness, surprise

    /// The word shown for the class (the app's own words where it had them).
    public var mood: Mood {
        switch self {
        case .surprise: return .shocked
        case .happiness: return .happy
        case .anger: return .angry
        case .sadness: return .sad
        case .disgust: return .disgusted
        case .fear: return .scared
        case .neutral, .contempt: return .unimpressed
        }
    }

    public var name: String {
        switch self {
        case .anger: return "anger"
        case .contempt: return "contempt"
        case .disgust: return "disgust"
        case .fear: return "fear"
        case .happiness: return "happiness"
        case .neutral: return "neutral"
        case .sadness: return "sadness"
        case .surprise: return "surprise"
        }
    }

    /// The most probable class; nil unless there are 8 probabilities.
    public static func top(of probabilities: [Double]) -> HSEmotionClass? {
        guard probabilities.count == allCases.count,
              let best = probabilities.indices.max(by: { probabilities[$0] < probabilities[$1] }) else { return nil }
        return HSEmotionClass(rawValue: best)
    }

    /// The benchmark's seven labels (contempt has none).
    public static let benchmarkLabels = ["anger", "disgust", "fear", "happiness", "neutral", "sadness", "surprise"]
}

/// When the emotion matcher decides a held face's search, and which word it shows.
public enum EmotionRouting {
    /// Face details the emotion model can't represent.
    public static let unrepresentableCues: Set<FaceCues.Cue> = [.tongueOut, .wink, .pucker, .eyeRoll]
    /// The face details that, held for `cueHoldDuration`, keep the rule-based ranker: none. On the benchmark, routing
    /// the held `unrepresentableCues` cost match@5 (25 of 113 still photos read as an eye roll), so only a clear pose
    /// routes. Set it to `unrepresentableCues` to route them again. A clear detail's word shows in the field either
    /// way; a smirk and one raised brow always go to the emotion matcher.
    public static let routedCues: Set<FaceCues.Cue> = []
    /// The normal hold (`PeakHoldConfig.holdDuration`).
    public static let cueHoldDuration: TimeInterval = PeakHoldConfig().holdDuration

    /// The emotion matcher ranks the search unless a pose is clear (with a word of its own or described), or one of
    /// `routed` (`routedCues` by default: none) is clear and was held (`cueHeld`), or the frame has no face or no
    /// emotion reading.
    public static func usesEmotion(_ sample: ExpressionSample, baseline: RestingBaseline, cueHeld: Bool = true,
                                   routing routed: Set<FaceCues.Cue> = routedCues) -> Bool {
        guard sample.face != nil, let emotion = sample.emotion, emotion.count == HSEmotionClass.allCases.count else {
            return false
        }
        if PoseBadge.of(sample, baseline: baseline) != nil { return false }
        if let cue = baseline.cues(of: sample.shape).clearCue, routed.contains(cue), cueHeld { return false }
        return true
    }

    /// The word for a sample: a clear pose's or face detail's word (`MoodClassifier`) whatever ranks it, else
    /// HSEmotion's top class when the emotion matcher handles it, else `MoodClassifier`'s.
    public static func mood(for sample: ExpressionSample, baseline: RestingBaseline, emotion enabled: Bool,
                            cueHeld: Bool = true) -> Mood {
        let rules = MoodClassifier.mood(for: sample.face, pose: sample.pose, shape: sample.shape, baseline: baseline)
        guard enabled, usesEmotion(sample, baseline: baseline, cueHeld: cueHeld),
              PoseBadge.of(sample, baseline: baseline) == nil, baseline.cues(of: sample.shape).clearCue == nil,
              let emotion = sample.emotion, let top = HSEmotionClass.top(of: emotion) else { return rules }
        return top.mood
    }
}

/// The clear face detail of each recent camera frame, to tell a held one from a single frame's.
public struct CueHistory: Sendable {
    public static let window: TimeInterval = 3
    /// A frame's worth of slack: a hold of `duration` spans about `duration` − one frame between its first and last.
    public static let frameSlack: TimeInterval = 0.11
    private var frames: [(timestamp: TimeInterval, cue: FaceCues.Cue?)] = []

    public init() {}

    public mutating func observe(_ cue: FaceCues.Cue?, at timestamp: TimeInterval) {
        frames.append((timestamp, cue))
        frames.removeAll { timestamp - $0.timestamp > CueHistory.window }
    }

    public mutating func reset() { frames.removeAll() }

    /// Whether `cue` showed in an unbroken run of frames around `timestamp` lasting at least `duration`.
    public func isHeld(_ cue: FaceCues.Cue, at timestamp: TimeInterval,
                       for duration: TimeInterval = EmotionRouting.cueHoldDuration) -> Bool {
        guard let i = frames.firstIndex(where: { abs($0.timestamp - timestamp) < 0.001 }), frames[i].cue == cue else {
            return false
        }
        var first = i, last = i
        while first > 0, frames[first - 1].cue == cue { first -= 1 }
        while last + 1 < frames.count, frames[last + 1].cue == cue { last += 1 }
        return frames[last].timestamp - frames[first].timestamp >= duration - CueHistory.frameSlack
    }
}

/// Which ranker a held face uses (settings.json `matchingModel`).
public enum MatchingModel: String, Codable, CaseIterable, Sendable {
    case emotion   // the HSEmotion matcher (default)
    case classic   // the face-geometry ranker (`Ranker.expressionScore`)

    /// A name from settings.json or `defaults`, any case; "hybrid" (CLIP + emotion, the default before CLIP was
    /// dropped) is the emotion matcher.
    public init?(name: String) {
        let raw = name.lowercased()
        self.init(rawValue: raw == "hybrid" ? MatchingModel.emotion.rawValue : raw)
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        guard let model = MatchingModel(name: raw) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "unknown model \(raw)"))
        }
        self = model
    }
}
