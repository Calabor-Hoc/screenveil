import CoreGraphics
import XCTest
@testable import ScreenVeilCore

final class MouthGestureTests: XCTestCase {
    func testOuterContourRatioUsesHeightOverWidthAndSurvivesRoll() {
        let flat = [
            MouthLandmarkPoint(x: 0, y: 0),
            MouthLandmarkPoint(x: 10, y: 0),
            MouthLandmarkPoint(x: 10, y: 2),
            MouthLandmarkPoint(x: 0, y: 2)
        ]
        let closed = MouthOpenness.outerContourRatio(flat)
        XCTAssertEqual(closed ?? 0, 0.2, accuracy: 0.001)

        let open = [
            MouthLandmarkPoint(x: 0, y: 0),
            MouthLandmarkPoint(x: 10, y: 0),
            MouthLandmarkPoint(x: 10, y: 8),
            MouthLandmarkPoint(x: 0, y: 8)
        ]
        XCTAssertEqual(MouthOpenness.outerContourRatio(open) ?? 0, 0.8, accuracy: 0.001)

        let roll = 0.45
        let rotated = flat.map { point in
            MouthLandmarkPoint(
                x: point.x * cos(roll) - point.y * sin(roll),
                y: point.x * sin(roll) + point.y * cos(roll)
            )
        }
        XCTAssertEqual(MouthOpenness.outerContourRatio(rotated, roll: roll) ?? 0, 0.2, accuracy: 0.001)
        XCTAssertNil(MouthOpenness.outerContourRatio(Array(flat.prefix(3))))
        XCTAssertNil(MouthOpenness.outerContourRatio([
            MouthLandmarkPoint(x: 1, y: 1),
            MouthLandmarkPoint(x: 1, y: 2),
            MouthLandmarkPoint(x: 1, y: 3),
            MouthLandmarkPoint(x: 1, y: 4)
        ]))
    }

    func testSeparatedSamplesProduceAThresholdBetweenTheTwoSets() {
        var session = MouthCalibrationSession()
        for index in 0..<30 {
            let openness = 0.18 + (0.16 * Double(index) / 29.0)
            session.addNormal(openness: openness, faceWidth: 0.22 + Double(index % 3) * 0.01)
        }
        for index in 0..<12 {
            session.addOpen(openness: 0.72 + (0.2 * Double(index) / 11.0))
        }

        guard case .success(let result) = session.evaluate(at: Date(timeIntervalSince1970: 50)) else {
            return XCTFail("Expected separable calibration")
        }

        XCTAssertGreaterThan(result.enterThreshold, result.normal.edgeValue)
        XCTAssertLessThan(result.enterThreshold, result.wideOpen.edgeValue)
        XCTAssertLessThan(result.exitThreshold, result.enterThreshold)
        XCTAssertEqual(result.nearFaceWidth, 0.23, accuracy: 0.001)
        XCTAssertEqual(result.normal.count, 30)
        XCTAssertEqual(result.wideOpen.count, 12)

        session.discardSamples()
        XCTAssertEqual(session.normalCount, 0)
        XCTAssertEqual(session.openCount, 0)

        let data = try? JSONEncoder().encode(result)
        let json = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        XCTAssertTrue(json.contains("enterThreshold"))
        XCTAssertFalse(json.contains("normalSamples"))
        XCTAssertFalse(json.contains("frames"))
    }

    func testOverlappingSamplesDoNotProduceAThreshold() {
        var session = MouthCalibrationSession()
        for index in 0..<30 {
            session.addNormal(openness: 0.20 + (0.30 * Double(index) / 29.0), faceWidth: 0.2)
        }
        for index in 0..<10 {
            session.addOpen(openness: 0.32 + (0.20 * Double(index) / 9.0))
        }

        guard case .failure(.distributionsOverlap) = session.evaluate() else {
            return XCTFail("Expected overlap")
        }
    }

    func testTooFewSamplesFailInsteadOfInventingAThreshold() {
        var session = MouthCalibrationSession()
        for index in 0..<5 {
            session.addNormal(openness: 0.2 + Double(index) * 0.01, faceWidth: 0.2)
        }
        guard case .failure(.notEnoughNormalSamples(let count, let required)) = session.evaluate() else {
            return XCTFail("Expected a normal-sample failure")
        }
        XCTAssertEqual(count, 5)
        XCTAssertEqual(required, MouthCalibrationSession.minimumNormalSamples)

        for _ in 0..<30 {
            session.addNormal(openness: 0.2, faceWidth: 0.2)
        }
        guard case .failure(.notEnoughOpenSamples) = session.evaluate() else {
            return XCTFail("Expected an open-sample failure")
        }
    }

    func testGestureFiresOnceThenWaitsForTheMouthToClose() {
        let calibration = MouthCalibrationResult(
            schema: 1,
            normal: MouthSampleSummary(
                count: 30, minimum: 0.2, maximum: 0.35, mean: 0.28,
                median: 0.28, edgePercentile: 0.95, edgeValue: 0.34
            ),
            wideOpen: MouthSampleSummary(
                count: 10, minimum: 0.7, maximum: 0.95, mean: 0.82,
                median: 0.82, edgePercentile: 0.05, edgeValue: 0.72
            ),
            enterThreshold: 0.60,
            exitThreshold: 0.40,
            nearFaceWidth: 0.25,
            calibratedAt: Date(timeIntervalSince1970: 10)
        )
        var evaluator = MouthGestureEvaluator()
        evaluator.calibration = calibration
        evaluator.confirmDelay = 0.10
        let start = Date(timeIntervalSince1970: 100)

        XCTAssertFalse(evaluator.process(openness: 0.9, at: start))
        XCTAssertFalse(evaluator.process(openness: nil, at: start.addingTimeInterval(0.05)))
        XCTAssertFalse(evaluator.process(openness: 0.9, at: start.addingTimeInterval(0.10)))
        XCTAssertTrue(evaluator.process(openness: 0.9, at: start.addingTimeInterval(0.20)))
        XCTAssertFalse(evaluator.process(openness: 0.95, at: start.addingTimeInterval(0.40)))
        XCTAssertFalse(evaluator.process(openness: 0.30, at: start.addingTimeInterval(0.50)))
        XCTAssertFalse(evaluator.process(openness: 0.90, at: start.addingTimeInterval(0.55)))
        XCTAssertTrue(evaluator.process(openness: 0.90, at: start.addingTimeInterval(0.66)))

        var uncalibrated = MouthGestureEvaluator()
        XCTAssertFalse(uncalibrated.process(openness: 1.2, at: start))
    }

    func testDecoyCoverFrameLeavesTheMenuBarFree() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 0, width: 1440, height: 875)
        XCTAssertEqual(
            DecoyImageOverlay.coverFrame(screenFrame: screen, visibleFrame: visible),
            CGRect(x: 0, y: 0, width: 1440, height: 875)
        )
        XCTAssertEqual(
            DecoyImageOverlay.coverFrame(screenFrame: screen, visibleFrame: screen),
            screen
        )
    }
}
