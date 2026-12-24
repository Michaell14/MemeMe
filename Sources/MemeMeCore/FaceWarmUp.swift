import Foundation

/// The welcome window's warm-up: three faces to hold (a smile, a shocked face, then anything else), so holding a face
/// is learned before it matters. Fed the camera's samples; more forgiving than the search.
public struct FaceWarmUp: Equatable, Sendable {
    public enum Challenge: Int, CaseIterable, Sendable {
        case smile, shocked, surprise
    }

    /// The word each challenge was caught as ("happy", "shocked", "tongue out"), in order.
    public private(set) var words: [String] = []
    /// 0...1 toward the next catch.
    public private(set) var progress: Double = 0

    /// How long a face is held. A frame or two that miss it (a blink) don't start over.
    public static let hold: TimeInterval = 0.4
    static let grace: TimeInterval = 0.25
    /// After a catch, before the next face counts: time to see it was caught, and for the face to change.
    static let pause: TimeInterval = 0.9

    private var holdStart: TimeInterval?
    private var lastMatch: TimeInterval?
    private var pausedUntil: TimeInterval = 0
    private var heldWord: String?

    public init() {}

    /// The face asked for now; nil once all are caught.
    public var challenge: Challenge? { Challenge(rawValue: words.count) }
    public var isDone: Bool { challenge == nil }

    /// Takes a frame; true when it completes a hold.
    @discardableResult
    public mutating func ingest(_ sample: ExpressionSample, baseline: RestingBaseline) -> Bool {
        guard let challenge, sample.timestamp >= pausedUntil else { return false }
        // Too long without the face, or without any frame (the camera was off in between): the hold starts over.
        if let lastMatch, sample.timestamp - lastMatch > FaceWarmUp.grace { drop() }
        if let word = FaceWarmUp.word(for: challenge, in: sample, baseline: baseline) {
            let start = holdStart ?? sample.timestamp
            holdStart = start
            lastMatch = sample.timestamp
            heldWord = word
            progress = min(1, (sample.timestamp - start) / FaceWarmUp.hold)
            guard progress >= 1 - 1e-9 else { return false }
            words.append(heldWord ?? word)
            pausedUntil = sample.timestamp + FaceWarmUp.pause
            drop()
            return true
        }
        return false
    }

    /// Whether `sample` may teach the baseline the resting face. A slight smile is calm enough for `RestingBaseline` to
    /// learn as the rest within half a second, before its hold is over: so not a face that's being asked for, nor the
    /// one just caught while it lingers.
    public func isRest(_ sample: ExpressionSample, baseline: RestingBaseline) -> Bool {
        guard let challenge, sample.timestamp >= pausedUntil else { return false }
        return Set([.smile, .shocked, challenge]).allSatisfy {
            FaceWarmUp.word(for: $0, in: sample, baseline: baseline) == nil
        }
    }

    private mutating func drop() {
        holdStart = nil
        lastMatch = nil
        heldWord = nil
        progress = 0
    }

    /// The word for `sample` when it answers `challenge`, else nil.
    static func word(for challenge: Challenge, in sample: ExpressionSample, baseline: RestingBaseline) -> String? {
        // The emotion model's reading counts too, where the build has the model.
        let emotion = sample.emotion.flatMap { HSEmotionClass.top(of: $0) }
        switch challenge {
        case .smile:
            guard let face = sample.face else { return nil }
            guard baseline.signedDeviation(of: face)[4] >= 0.09 || emotion == .happiness else { return nil }
            return Mood.happy.label
        case .shocked:
            guard let face = sample.face else { return nil }
            let deviation = baseline.signedDeviation(of: face)
            // An open mouth that isn't a laugh.
            guard (deviation[2] >= 0.25 && deviation[4] < 0.12) || emotion == .surprise else { return nil }
            return Mood.shocked.label
        case .surprise:
            let mood = MoodClassifier.mood(for: sample.face, pose: sample.pose, shape: sample.shape, baseline: baseline)
            switch mood {
            // The two already made, and what a face at rest reads as.
            case .happy, .laughing, .shocked, .screaming, .unimpressed, .reaction, .smug, .nervous: return nil
            default: return mood.label
            }
        }
    }
}
