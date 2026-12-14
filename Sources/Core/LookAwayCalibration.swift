import Foundation

/// Numbers learned from the user's normal head motion at the display.
/// Frames and per-sample poses are not stored.
struct LookAwayCalibrationResult: Codable, Equatable {
    static let schemaVersion = 1

    var schema: Int = LookAwayCalibrationResult.schemaVersion
    var sampleCount: Int
    var neutralYaw: Double
    var neutralPitch: Double
    /// 95th percentile of absolute yaw offset from the neutral pose, in radians.
    var normalYawEdge: Double
    /// 95th percentile of upward pitch offset. Downward pitch is not included.
    var normalPitchUpEdge: Double
    var yawEnter: Double
    var yawExit: Double
    var pitchUpEnter: Double
    var pitchUpExit: Double
    var nearFaceWidth: Double
    var calibratedAt: Date

    var yawEnterDegrees: Double { normalYawEdge.isFinite ? yawEnter * 180 / .pi : 0 }
    var normalYawEdgeDegrees: Double { normalYawEdge * 180 / .pi }
}

enum LookAwayCalibrationFailure: Error, Equatable {
    case notEnoughSamples(count: Int, required: Int)
    /// The user barely moved, so the recording is not a working range.
    case rangeTooStill(yawEdge: Double)
    /// The recording includes a turn large enough to be looking away.
    case rangeIncludesLookAway(yawEdge: Double)
}

struct LookAwayPoseSample: Equatable {
    var yaw: Double
    var pitch: Double
    var faceWidth: Double
}

/// One recording of normal head motion while working at the external display.
struct LookAwayCalibrationSession {
    static let minimumSamples = 36
    static let recordingDuration: TimeInterval = 12
    /// About 10°. Less movement than this is not "looking around the screen".
    static let minimumYawEdge = 0.18
    /// About 54°. Larger than this means a look-away was included.
    static let maximumYawEdge = 0.95
    /// Extra radians past the recorded 95th percentile before blur starts.
    static let yawMargin = 0.15
    static let pitchMargin = 0.12

    private(set) var samples: [LookAwayPoseSample] = []

    var count: Int { samples.count }

    mutating func add(yaw: Double, pitch: Double, faceWidth: Double) {
        guard yaw.isFinite, pitch.isFinite, faceWidth.isFinite, faceWidth > 0 else { return }
        samples.append(LookAwayPoseSample(yaw: yaw, pitch: pitch, faceWidth: faceWidth))
    }

    mutating func discardSamples() {
        samples.removeAll()
    }

    func evaluate(at timestamp: Date = Date()) -> Result<LookAwayCalibrationResult, LookAwayCalibrationFailure> {
        guard samples.count >= Self.minimumSamples else {
            return .failure(.notEnoughSamples(count: samples.count, required: Self.minimumSamples))
        }

        let neutralYaw = Self.circularMean(samples.map(\.yaw))
        let yawOffsets = samples.map { abs(Self.wrap(yaw: $0.yaw - neutralYaw)) }
        let yawEdge = MouthCalibrationSession.percentile(yawOffsets, 0.95)
        if yawEdge < Self.minimumYawEdge {
            return .failure(.rangeTooStill(yawEdge: yawEdge))
        }
        if yawEdge > Self.maximumYawEdge {
            return .failure(.rangeIncludesLookAway(yawEdge: yawEdge))
        }

        // Bias the forward pitch toward the more upright samples so time spent
        // looking down does not become the "facing the display" pose.
        let pitches = samples.map(\.pitch)
        let neutralPitch = MouthCalibrationSession.percentile(pitches, 0.60)
        let upwardOffsets = pitches.map { max(0, $0 - neutralPitch) }
        let pitchUpEdge = MouthCalibrationSession.percentile(upwardOffsets, 0.95)

        let yawEnter = yawEdge + Self.yawMargin
        let yawExit = min(yawEnter - 0.06, max(yawEdge * 0.80, yawEnter - 0.14))
        let pitchUpEnter = pitchUpEdge + Self.pitchMargin
        let pitchUpExit = min(pitchUpEnter - 0.05, max(pitchUpEdge * 0.75, pitchUpEnter - 0.10))

        return .success(LookAwayCalibrationResult(
            schema: LookAwayCalibrationResult.schemaVersion,
            sampleCount: samples.count,
            neutralYaw: neutralYaw,
            neutralPitch: neutralPitch,
            normalYawEdge: yawEdge,
            normalPitchUpEdge: pitchUpEdge,
            yawEnter: yawEnter,
            yawExit: max(0.05, yawExit),
            pitchUpEnter: pitchUpEnter,
            pitchUpExit: max(0.04, pitchUpExit),
            nearFaceWidth: MouthCalibrationSession.median(samples.map(\.faceWidth)),
            calibratedAt: timestamp
        ))
    }

    static func circularMean(_ angles: [Double]) -> Double {
        guard !angles.isEmpty else { return 0 }
        let sinSum = angles.map { sin($0) }.reduce(0, +)
        let cosSum = angles.map { cos($0) }.reduce(0, +)
        return atan2(sinSum, cosSum)
    }

    static func wrap(yaw: Double) -> Double {
        atan2(sin(yaw), cos(yaw))
    }
}
