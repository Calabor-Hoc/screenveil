import XCTest
@testable import ScreenVeilCore

final class LookAwayCalibrationTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 2_000)

    func testWorkingRangeSitsBeyondRecordedMotionAndIgnoresLookingDown() {
        var session = LookAwayCalibrationSession()
        for index in 0..<40 {
            let fraction = Double(index) / 39.0
            let yaw = -0.30 + 0.60 * fraction
            let pitch = index.isMultiple(of: 4) ? -0.55 : (-0.05 + 0.18 * fraction)
            session.add(yaw: yaw, pitch: pitch, faceWidth: 0.24)
        }

        guard case .success(let result) = session.evaluate(at: base) else {
            return XCTFail("Expected a usable working range")
        }

        XCTAssertGreaterThan(result.yawEnter, result.normalYawEdge)
        XCTAssertLessThan(result.yawExit, result.yawEnter)
        XCTAssertLessThan(result.pitchUpExit, result.pitchUpEnter)
        XCTAssertLessThan(result.normalPitchUpEdge, 0.40)
        XCTAssertEqual(result.nearFaceWidth, 0.24, accuracy: 0.001)

        var evaluator = CameraPrivacyEvaluator()
        evaluator.applyLookAwayCalibration(result)
        let neutral = result.neutralYaw
        for offset in 0..<3 {
            _ = evaluator.process(
                faces: [face(yaw: neutral, pitch: result.neutralPitch)],
                at: base.addingTimeInterval(Double(offset) * 0.1)
            )
        }
        XCTAssertFalse(evaluator.process(
            faces: [face(yaw: neutral + result.normalYawEdge * 0.9, pitch: result.neutralPitch)],
            at: base.addingTimeInterval(1.0)
        ).shouldBlur)

        _ = evaluator.process(
            faces: [face(yaw: neutral, pitch: result.neutralPitch - 0.7)],
            at: base.addingTimeInterval(1.2)
        )
        XCTAssertFalse(evaluator.process(
            faces: [face(yaw: neutral, pitch: result.neutralPitch - 0.7)],
            at: base.addingTimeInterval(2.0)
        ).shouldBlur)

        let away = neutral + result.yawEnter + 0.08
        _ = evaluator.process(
            faces: [face(yaw: away, pitch: result.neutralPitch)],
            at: base.addingTimeInterval(2.1)
        )
        XCTAssertTrue(evaluator.process(
            faces: [face(yaw: away, pitch: result.neutralPitch)],
            at: base.addingTimeInterval(2.5)
        ).shouldBlur)

        session.discardSamples()
        XCTAssertEqual(session.count, 0)
        let json = (try? JSONEncoder().encode(result)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertFalse(json.contains("\"samples\""))
        XCTAssertTrue(json.contains("yawEnter"))
    }

    func testStillRecordingAndFullTurnAreRejected() {
        var still = LookAwayCalibrationSession()
        for _ in 0..<40 {
            still.add(yaw: 0.02, pitch: 0.01, faceWidth: 0.22)
        }
        guard case .failure(.rangeTooStill) = still.evaluate() else {
            return XCTFail("Expected a too-still failure")
        }

        var wide = LookAwayCalibrationSession()
        for index in 0..<40 {
            wide.add(yaw: -1.15 + 2.30 * Double(index) / 39.0, pitch: 0, faceWidth: 0.22)
        }
        guard case .failure(.rangeIncludesLookAway) = wide.evaluate() else {
            return XCTFail("Expected a too-wide failure")
        }

        var short = LookAwayCalibrationSession()
        short.add(yaw: 0, pitch: 0, faceWidth: 0.2)
        guard case .failure(.notEnoughSamples(let count, _)) = short.evaluate() else {
            return XCTFail("Expected a short recording to fail")
        }
        XCTAssertEqual(count, 1)
    }

    private func face(yaw: Double, pitch: Double) -> CameraPrivacyFace {
        CameraPrivacyFace(
            boundingBox: CGRect(x: 0.4, y: 0.35, width: 0.22, height: 0.3),
            yaw: yaw,
            pitch: pitch
        )
    }
}
