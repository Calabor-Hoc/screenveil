import XCTest
@testable import ScreenVeilCore

final class PrivacyRuntimeTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_000)

    private func face(
        x: CGFloat = 0.4,
        y: CGFloat = 0.35,
        width: CGFloat = 0.2,
        yaw: Double = 0,
        pitch: Double = 0,
        mouth: Double? = nil
    ) -> CameraPrivacyFace {
        CameraPrivacyFace(
            boundingBox: CGRect(x: x, y: y, width: width, height: 0.3),
            yaw: yaw,
            pitch: pitch,
            mouthOpenness: mouth
        )
    }

    private func calibratedEvaluator() -> CameraPrivacyEvaluator {
        var evaluator = CameraPrivacyEvaluator()
        for offset in 0..<3 {
            _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(Double(offset) * 0.1))
        }
        return evaluator
    }

    func testPrivacyOffPreventsDetectorRuntime() {
        XCTAssertFalse(PrivacyRuntimeMode.off.allowsDetectorRuntime)
        XCTAssertTrue(PrivacyRuntimeMode.camera.allowsDetectorRuntime)
        XCTAssertTrue(PrivacyRuntimeMode.airPods.allowsDetectorRuntime)
    }

    func testStaysBlurredDuringBaselineAndClearsAfterStableOwner() {
        var evaluator = CameraPrivacyEvaluator()
        XCTAssertTrue(evaluator.process(faces: [face()], at: base).shouldBlur)
        XCTAssertTrue(evaluator.process(faces: [face()], at: base.addingTimeInterval(0.1)).shouldBlur)
        XCTAssertTrue(evaluator.process(faces: [face()], at: base.addingTimeInterval(0.2)).shouldBlur)
        XCTAssertFalse(evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3)).shouldBlur)
    }

    func testSecondNearFaceDoesNotTriggerByItself() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        let twoFaces = [
            face(width: 0.24, mouth: 0.22),
            face(x: 0.05, width: 0.16, yaw: 1.2, mouth: 0.95)
        ]
        let result = evaluator.process(faces: twoFaces, at: base.addingTimeInterval(2.0))
        XCTAssertFalse(result.shouldBlur)
        XCTAssertEqual(result.mouthOpenness, Optional(0.22))
    }

    func testSmallDistantSecondFaceIsIgnored() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        let result = evaluator.process(
            faces: [face(), face(x: 0.1, width: 0.04)],
            at: base.addingTimeInterval(2.0)
        )
        XCTAssertFalse(result.shouldBlur)
    }

    func testTurnAndMissingFaceTriggerAndRequireStableRecovery() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        _ = evaluator.process(faces: [face(yaw: 0.85)], at: base.addingTimeInterval(1.4))
        XCTAssertTrue(evaluator.process(faces: [face(yaw: 0.85)], at: base.addingTimeInterval(2.0)).shouldBlur)
        XCTAssertTrue(evaluator.process(faces: [face()], at: base.addingTimeInterval(2.1)).shouldBlur)
        XCTAssertFalse(evaluator.process(faces: [face()], at: base.addingTimeInterval(3.2)).shouldBlur)

        _ = evaluator.process(faces: [], at: base.addingTimeInterval(3.3))
        XCTAssertTrue(evaluator.process(faces: [], at: base.addingTimeInterval(3.9)).shouldBlur)
    }

    func testRecoveryAllowsNormalVisionPoseJitter() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        _ = evaluator.process(faces: [face(yaw: 0.85)], at: base.addingTimeInterval(1.4))
        XCTAssertTrue(evaluator.process(
            faces: [face(yaw: 0.85)],
            at: base.addingTimeInterval(2.0)
        ).shouldBlur)

        XCTAssertTrue(evaluator.process(
            faces: [face(yaw: 0.24, pitch: 0.18)],
            at: base.addingTimeInterval(2.1)
        ).shouldBlur)
        XCTAssertFalse(evaluator.process(
            faces: [face(yaw: 0.26, pitch: 0.20)],
            at: base.addingTimeInterval(3.0)
        ).shouldBlur)
    }

    func testLookingDownDoesNotTriggerButLookingUpDoes() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        XCTAssertFalse(evaluator.process(
            faces: [face(y: 0.10, pitch: -0.4)],
            at: base.addingTimeInterval(2.0)
        ).shouldBlur)

        _ = evaluator.process(
            faces: [face(y: 0.58, pitch: 0.70)],
            at: base.addingTimeInterval(2.1)
        )
        XCTAssertTrue(evaluator.process(
            faces: [face(y: 0.58, pitch: 0.70)],
            at: base.addingTimeInterval(2.7)
        ).shouldBlur)
    }

    func testSlightHeadTurnDoesNotBlur() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        _ = evaluator.process(faces: [face(yaw: 0.40)], at: base.addingTimeInterval(1.4))
        XCTAssertFalse(evaluator.process(
            faces: [face(yaw: 0.40)],
            at: base.addingTimeInterval(2.2)
        ).shouldBlur)
    }

    func testSmallUpwardAngleDoesNotTrigger() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        _ = evaluator.process(faces: [face(pitch: 0.22)], at: base.addingTimeInterval(1.4))
        XCTAssertFalse(evaluator.process(
            faces: [face(pitch: 0.22)],
            at: base.addingTimeInterval(2.0)
        ).shouldBlur)
    }

    func testHorizontalMovementWithoutYawDoesNotBlur() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        _ = evaluator.process(faces: [face(x: 0.16)], at: base.addingTimeInterval(1.4))
        XCTAssertFalse(evaluator.process(
            faces: [face(x: 0.16)],
            at: base.addingTimeInterval(2.0)
        ).shouldBlur)
    }

    func testDistantFaceIsNotTreatedAsTheUser() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        let distant = evaluator.process(
            faces: [face(width: 0.05, yaw: 0, mouth: 0.9)],
            at: base.addingTimeInterval(1.4)
        )
        XCTAssertNil(distant.mouthOpenness)
        XCTAssertFalse(distant.shouldBlur)
        XCTAssertTrue(evaluator.process(
            faces: [face(width: 0.05, mouth: 0.9)],
            at: base.addingTimeInterval(1.7)
        ).shouldBlur)
    }

    func testDistantOrTurnedOrDownwardFaceDoesNotEstablishBaseline() {
        var evaluator = CameraPrivacyEvaluator()
        for offset in 0..<5 {
            let result = evaluator.process(
                faces: [face(width: 0.05)],
                at: base.addingTimeInterval(Double(offset) * 0.1)
            )
            XCTAssertFalse(result.baselineReady)
            XCTAssertTrue(result.shouldBlur)
        }

        var turned = CameraPrivacyEvaluator()
        for offset in 0..<5 {
            let result = turned.process(
                faces: [face(yaw: 0.8)],
                at: base.addingTimeInterval(Double(offset) * 0.1)
            )
            XCTAssertFalse(result.baselineReady)
        }

        var lookingDown = CameraPrivacyEvaluator()
        for offset in 0..<5 {
            let result = lookingDown.process(
                faces: [face(pitch: -0.6)],
                at: base.addingTimeInterval(Double(offset) * 0.1)
            )
            XCTAssertFalse(result.baselineReady)
        }
    }

    func testCalibratedFaceWidthRejectsASmallerFace() {
        var evaluator = CameraPrivacyEvaluator()
        evaluator.setCalibratedOwnerFaceWidth(0.30)
        for offset in 0..<4 {
            let result = evaluator.process(
                faces: [face(width: 0.18)],
                at: base.addingTimeInterval(Double(offset) * 0.2)
            )
            XCTAssertFalse(result.baselineReady)
            XCTAssertTrue(result.shouldBlur)
        }

        for offset in 0..<3 {
            _ = evaluator.process(
                faces: [face(width: 0.30)],
                at: base.addingTimeInterval(2 + Double(offset) * 0.1)
            )
        }
        XCTAssertTrue(evaluator.baselineReady)
        XCTAssertFalse(evaluator.process(
            faces: [face(width: 0.30)],
            at: base.addingTimeInterval(3)
        ).shouldBlur)
    }

    func testLookAwayClearsQuicklyWhenFacingTheDisplayAgain() {
        var evaluator = calibratedEvaluator()
        _ = evaluator.process(faces: [face()], at: base.addingTimeInterval(1.3))
        _ = evaluator.process(faces: [face(yaw: 0.85)], at: base.addingTimeInterval(1.4))
        XCTAssertTrue(evaluator.process(
            faces: [face(yaw: 0.85)],
            at: base.addingTimeInterval(1.66)
        ).shouldBlur)
        XCTAssertTrue(evaluator.process(
            faces: [face()],
            at: base.addingTimeInterval(1.70)
        ).shouldBlur)
        XCTAssertFalse(evaluator.process(
            faces: [face()],
            at: base.addingTimeInterval(1.91)
        ).shouldBlur)
    }

    func testBlurApplicationSwitchTimerTriggersOnceAfterDelayAndResets() {
        var timer = BlurApplicationSwitchTimer()
        XCTAssertFalse(timer.update(isBlurred: true, delay: 10, at: base))
        XCTAssertFalse(timer.update(isBlurred: true, delay: 10, at: base.addingTimeInterval(9.9)))
        XCTAssertTrue(timer.update(isBlurred: true, delay: 10, at: base.addingTimeInterval(10)))
        XCTAssertFalse(timer.update(isBlurred: true, delay: 10, at: base.addingTimeInterval(20)))

        XCTAssertFalse(timer.update(isBlurred: false, delay: 10, at: base.addingTimeInterval(21)))
        XCTAssertFalse(timer.update(isBlurred: true, delay: 10, at: base.addingTimeInterval(22)))
        XCTAssertTrue(timer.update(isBlurred: true, delay: 10, at: base.addingTimeInterval(32)))
    }
}
