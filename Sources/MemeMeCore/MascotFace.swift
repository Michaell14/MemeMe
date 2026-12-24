import Foundation

/// The face on MemeMe's "M" (the app icon's), as numbers that can be blended: what the welcome window's mascot shows
/// while it copies you, and the panel's while there is nothing to show. "Left" is the left of the screen.
public struct MascotFace: Equatable, Hashable, Sendable {
    /// 0 shut, 1 the icon's round eye, up to 1.4 wide open.
    public var leftEye: Double
    public var rightEye: Double
    /// −1 frowning, 0 no brow drawn, 1 raised.
    public var leftBrow: Double
    public var rightBrow: Double
    /// −1 a frown, 1 the icon's smile.
    public var smile: Double
    /// 0 closed, 1 wide open.
    public var mouthOpen: Double
    /// 1 is the icon's mouth.
    public var mouthWidth: Double
    /// 0 in, 1 out.
    public var tongue: Double
    /// Where it looks, −1...1: right and down are positive.
    public var gazeX: Double
    public var gazeY: Double

    public init(leftEye: Double = 1, rightEye: Double = 1, leftBrow: Double = 0, rightBrow: Double = 0,
                smile: Double = 1, mouthOpen: Double = 0, mouthWidth: Double = 1, tongue: Double = 0,
                gazeX: Double = 0, gazeY: Double = 0) {
        self.leftEye = leftEye
        self.rightEye = rightEye
        self.leftBrow = leftBrow
        self.rightBrow = rightBrow
        self.smile = smile
        self.mouthOpen = mouthOpen
        self.mouthWidth = mouthWidth
        self.tongue = tongue
        self.gazeX = gazeX
        self.gazeY = gazeY
    }

    /// The app icon's.
    public static let icon = MascotFace()

    /// The mascot copying a face the camera read, measured against the person's resting face. A mirror: the person's
    /// own left eye is on the left of the screen.
    public init(copying face: FaceFeatures, shape: FaceShape?, baseline: RestingBaseline) {
        func clamp(_ value: Double, _ low: Double, _ high: Double) -> Double { min(high, max(low, value)) }
        let deviation = baseline.signedDeviation(of: face)
        let brow = deviation[0], eye = deviation[1], open = deviation[2], width = deviation[3], corners = deviation[4]
        let cues = baseline.cues(of: shape)

        let lids = clamp(1 + eye * (eye > 0 ? 1.6 : 2.4), 0, 1.4)
        let raise = abs(brow) < 0.05 ? 0 : clamp(brow * 4, -1, 1)
        self.init(leftEye: lids, rightEye: lids, leftBrow: raise, rightBrow: raise,
                  // A resting face smiles a little: the mascot is a friendly one.
                  smile: clamp(0.35 + corners * 5, -1, 1),
                  mouthOpen: clamp(open * 1.4, 0, 1),
                  mouthWidth: clamp(1 + width * 1.2, 0.55, 1.35))

        guard let cue = cues.clearCue, let shape else { return }
        switch cue {
        case .tongueOut:
            tongue = 1
            mouthOpen = max(mouthOpen, 0.35)
        case .wink:
            let leftIsShut = (shape.leftEyeOpen ?? 0) < (shape.rightEyeOpen ?? 0)
            leftEye = leftIsShut ? 0 : max(lids, 0.9)
            rightEye = leftIsShut ? max(lids, 0.9) : 0
        case .raisedBrow:
            let leftIsUp = (shape.leftBrowGap ?? 0) > (shape.rightBrowGap ?? 0)
            leftBrow = leftIsUp ? 1 : 0
            rightBrow = leftIsUp ? 0 : 1
        case .pucker:
            mouthWidth = 0.45
            smile = 0
        case .smirk:
            smile = max(smile, 0.8)
            mouthWidth = 0.8
        case .eyeRoll:
            gazeY = -1
        }
    }

    /// The mascot acting out a mood; the icon's face for the moods it can't.
    public init(_ mood: Mood) {
        switch mood {
        case .shocked:
            self.init(leftEye: 1.35, rightEye: 1.35, leftBrow: 1, rightBrow: 1, smile: 0, mouthOpen: 0.75, mouthWidth: 0.6)
        case .screaming:
            self.init(leftEye: 1.4, rightEye: 1.4, leftBrow: 1, rightBrow: 1, smile: 0, mouthOpen: 1, mouthWidth: 0.9)
        case .scared, .nervous:
            self.init(leftEye: 1.3, rightEye: 1.3, leftBrow: 1, rightBrow: 1, smile: -0.7, mouthWidth: 0.8)
        case .laughing, .excited:
            self.init(leftEye: 0, rightEye: 0, smile: 1, mouthOpen: 0.7, mouthWidth: 1.3)
        case .smug:
            self.init(leftEye: 0.5, rightEye: 0.5, rightBrow: 1, smile: 0.9, mouthWidth: 0.85, gazeX: 0.6)
        case .smirk:
            self.init(leftEye: 0.75, rightEye: 0.75, smile: 0.8, mouthWidth: 0.75, gazeX: 0.5)
        case .sideEye:
            self.init(leftEye: 0.6, rightEye: 0.6, smile: 0, mouthWidth: 0.8, gazeX: 1)
        case .sad, .crying:
            self.init(leftEye: 0.8, rightEye: 0.8, leftBrow: 0.7, rightBrow: 0.7, smile: -1, gazeY: 0.5)
        case .angry, .disgusted:
            self.init(leftEye: 0.7, rightEye: 0.7, leftBrow: -1, rightBrow: -1, smile: -0.8)
        case .confused, .raisedEyebrow:
            self.init(leftEye: 0.9, rightEye: 1.15, rightBrow: 1, smile: -0.3, mouthWidth: 0.7, gazeX: 0.3, gazeY: -0.4)
        case .unimpressed:
            self.init(leftEye: 0.45, rightEye: 0.45, smile: 0, mouthWidth: 0.9)
        case .wink:
            self.init(leftEye: 0, rightEye: 1.1, smile: 1)
        case .tongueOut:
            self.init(leftEye: 1.1, rightEye: 0, smile: 0.9, mouthOpen: 0.35, mouthWidth: 1.1, tongue: 1)
        case .duckFace:
            self.init(leftEye: 0.6, rightEye: 0.6, leftBrow: 0.6, rightBrow: 0.6, smile: 0, mouthOpen: 0.15, mouthWidth: 0.45)
        case .eyeRoll:
            self.init(smile: -0.2, mouthWidth: 0.8, gazeY: -1)
        default:
            self.init()
        }
    }

    // MARK: Blending

    /// Every number, in a fixed order.
    private static let fields: [WritableKeyPath<MascotFace, Double> & Sendable] = [
        \.leftEye, \.rightEye, \.leftBrow, \.rightBrow, \.smile, \.mouthOpen, \.mouthWidth, \.tongue, \.gazeX, \.gazeY,
    ]

    private func combined(with other: MascotFace, _ combine: (Double, Double) -> Double) -> MascotFace {
        var result = self
        for field in MascotFace.fields {
            result[keyPath: field] = combine(self[keyPath: field], other[keyPath: field])
        }
        return result
    }

    /// Moves `amount` (0...1) of the way to `target`: steadies the camera's frame-to-frame jitter.
    public func blended(toward target: MascotFace, amount: Double) -> MascotFace {
        combined(with: target) { $0 + amount * ($1 - $0) }
    }

    /// Multiplies every number (for animation).
    public mutating func scale(by factor: Double) {
        self = combined(with: self) { value, _ in value * factor }
    }

    /// The sum of the squares (for animation).
    public var magnitudeSquared: Double {
        MascotFace.fields.reduce(0) { $0 + self[keyPath: $1] * self[keyPath: $1] }
    }
}

extension MascotFace: AdditiveArithmetic {
    public static var zero: MascotFace {
        MascotFace(leftEye: 0, rightEye: 0, smile: 0, mouthWidth: 0)
    }

    public static func + (lhs: MascotFace, rhs: MascotFace) -> MascotFace { lhs.combined(with: rhs, +) }
    public static func - (lhs: MascotFace, rhs: MascotFace) -> MascotFace { lhs.combined(with: rhs, -) }
}
