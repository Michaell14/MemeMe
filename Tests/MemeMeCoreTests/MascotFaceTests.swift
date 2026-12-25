import XCTest
@testable import MemeMeCore

final class MascotFaceTests: XCTestCase {
    private let rest = FaceFeatures.populationNeutral
    private let restShape = FaceShape(leftEyeOpen: 0.25, rightEyeOpen: 0.25, leftBrowGap: 0.3, rightBrowGap: 0.3,
                                      lipWidth: 0.8, lipHeight: 0.3, lipOpening: 0, cornerTilt: 0, gazeUp: 0.03, tongue: 0)
    private var baseline: RestingBaseline { RestingBaseline(restShape: restShape) }

    func testARestingFaceIsCalmAndFriendly() {
        let mascot = MascotFace(copying: rest, shape: restShape, baseline: baseline)
        XCTAssertEqual(mascot.leftEye, 1, accuracy: 1e-9)
        XCTAssertEqual(mascot.mouthOpen, 0, accuracy: 1e-9)
        XCTAssertEqual(mascot.leftBrow, 0, accuracy: 1e-9)
        XCTAssertGreaterThan(mascot.smile, 0)
    }

    func testItCopiesASmileAndAnOpenMouth() {
        var smiling = rest
        smiling.smile = 0.7
        XCTAssertEqual(MascotFace(copying: smiling, shape: nil, baseline: baseline).smile, 1, accuracy: 1e-9)
        var gaping = rest
        gaping.mouthOpenness = 0.8
        gaping.browRaise = 0.7
        let mascot = MascotFace(copying: gaping, shape: nil, baseline: baseline)
        XCTAssertGreaterThan(mascot.mouthOpen, 0.9)
        XCTAssertGreaterThan(mascot.leftBrow, 0.9)
    }

    func testAWinkShutsTheSameSideAsInAMirror() {
        var shape = restShape
        shape.leftEyeOpen = 0.03
        let mascot = MascotFace(copying: rest, shape: shape, baseline: baseline)
        XCTAssertEqual(mascot.leftEye, 0)
        XCTAssertGreaterThan(mascot.rightEye, 0.8)
    }

    func testBlendingAndArithmetic() {
        let from = MascotFace.icon, to = MascotFace(.shocked)
        XCTAssertEqual(from.blended(toward: to, amount: 0), from)
        XCTAssertEqual(from.blended(toward: to, amount: 0.5).mouthOpen, to.mouthOpen / 2, accuracy: 1e-9)
        XCTAssertEqual(from + .zero, from)
        XCTAssertEqual((to - to).magnitudeSquared, 0)
        var doubled = to
        doubled.scale(by: 2)
        XCTAssertEqual(doubled.leftEye, to.leftEye * 2, accuracy: 1e-9)
    }
}

final class FaceWarmUpTests: XCTestCase {
    private let baseline = RestingBaseline()

    private func face(_ change: (inout FaceFeatures) -> Void = { _ in }) -> FaceFeatures {
        var face = FaceFeatures.populationNeutral
        change(&face)
        return face
    }

    /// Holds `face` from `start` for `seconds` at 10 frames a second; true when it was caught.
    private func hold(_ face: FaceFeatures?, shape: FaceShape? = nil, in warmUp: inout FaceWarmUp, from start: Double,
                      for seconds: Double) -> Bool {
        var caught = false
        for frame in 0...Int((seconds * 10).rounded()) {
            let sample = ExpressionSample(face: face, shape: shape, timestamp: start + Double(frame) / 10)
            if warmUp.ingest(sample, baseline: baseline) { caught = true }
        }
        return caught
    }

    func testAllThreeFacesInOrder() {
        var warmUp = FaceWarmUp()
        let smile = face { $0.smile = 0.7 }
        let shocked = face { $0.mouthOpenness = 0.6; $0.browRaise = 0.7; $0.eyeOpenness = 0.7 }
        XCTAssertEqual(warmUp.challenge, .smile)
        XCTAssertFalse(hold(shocked, in: &warmUp, from: 0, for: 1), "asked for a smile")
        XCTAssertTrue(hold(smile, in: &warmUp, from: 2, for: 0.5))
        XCTAssertEqual(warmUp.challenge, .shocked)
        XCTAssertTrue(hold(shocked, in: &warmUp, from: 4, for: 0.5))
        XCTAssertFalse(hold(smile, in: &warmUp, from: 6, for: 1), "a smile isn't a new face")
        XCTAssertFalse(hold(face(), in: &warmUp, from: 8, for: 1), "nor is a face at rest")
        XCTAssertTrue(hold(face(), shape: FaceShape(tongue: 0.6), in: &warmUp, from: 10, for: 0.5))
        XCTAssertTrue(warmUp.isDone)
        XCTAssertEqual(warmUp.words, ["happy", "shocked", "tongue out"])
        XCTAssertFalse(hold(smile, in: &warmUp, from: 12, for: 1))
    }

    func testAGlimpseIsNotCaughtAndLosesItsProgress() {
        var warmUp = FaceWarmUp()
        XCTAssertFalse(hold(face { $0.smile = 0.7 }, in: &warmUp, from: 0, for: 0.2))
        XCTAssertGreaterThan(warmUp.progress, 0)
        XCTAssertFalse(hold(face(), in: &warmUp, from: 0.3, for: 0.5))
        XCTAssertEqual(warmUp.progress, 0)
    }

    func testOneMissedFrameDoesNotStartOver() {
        var warmUp = FaceWarmUp()
        let smile = face { $0.smile = 0.7 }
        XCTAssertFalse(hold(smile, in: &warmUp, from: 0, for: 0.2))
        warmUp.ingest(ExpressionSample(face: nil, timestamp: 0.3), baseline: baseline)
        XCTAssertTrue(hold(smile, in: &warmUp, from: 0.4, for: 0))
    }

    func testNothingCountsRightAfterACatch() {
        var warmUp = FaceWarmUp()
        XCTAssertTrue(hold(face { $0.smile = 0.7 }, in: &warmUp, from: 0, for: 0.4))
        XCTAssertFalse(hold(face { $0.mouthOpenness = 0.6 }, in: &warmUp, from: 0.5, for: 0.5))
        XCTAssertEqual(warmUp.progress, 0)
    }

    /// A new user's slight smile is within what the baseline calls calm: it must be caught, not learned as their rest.
    func testASlightSmileIsCaughtBeforeItIsLearnedAsTheRest() {
        var learned = RestingBaseline()
        var warmUp = FaceWarmUp()
        let smile = face { $0.smile = 0.68 }
        for frame in 0..<30 {
            let sample = ExpressionSample(face: smile, timestamp: Double(frame) / 30)
            if warmUp.isRest(sample, baseline: learned) { learned.observe(smile) }
            warmUp.ingest(sample, baseline: learned)
        }
        XCTAssertEqual(warmUp.words, ["happy"])
        XCTAssertEqual(learned.sampleCount, 0)
        let resting = ExpressionSample(face: face(), timestamp: 3)
        XCTAssertTrue(warmUp.isRest(resting, baseline: learned))
    }

    /// Leaving the step mid-smile and coming back must not count the time away as held.
    func testAHoldDoesNotSpanAGapWithoutFrames() {
        var warmUp = FaceWarmUp()
        let smile = face { $0.smile = 0.75 }
        for time in [0, 0.1, 5] {
            XCTAssertFalse(warmUp.ingest(ExpressionSample(face: smile, timestamp: time), baseline: baseline))
        }
        XCTAssertEqual(warmUp.progress, 0)
        XCTAssertEqual(warmUp.words, [])
    }
}
