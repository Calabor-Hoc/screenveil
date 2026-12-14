import CoreGraphics
import Foundation

/// One point of an outer-lip contour, in image coordinates.
struct MouthLandmarkPoint: Equatable {
    var x: Double
    var y: Double
}

/// Outer-lip opening as contour height divided by mouth width.
///
/// The height is the full outer-lip outline, so it includes lip thickness.
/// It is not the gap between the inner lips. Points are rotated by the face
/// roll first so a tilted head does not turn the width axis into the height.
enum MouthOpenness {
    static func outerContourRatio(_ points: [MouthLandmarkPoint], roll: Double = 0) -> Double? {
        guard points.count >= 4 else { return nil }

        let cosR = cos(-roll)
        let sinR = sin(-roll)
        var minX = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude
        var maxY = -Double.greatestFiniteMagnitude

        for point in points {
            let x = point.x * cosR - point.y * sinR
            let y = point.x * sinR + point.y * cosR
            minX = min(minX, x)
            maxX = max(maxX, x)
            minY = min(minY, y)
            maxY = max(maxY, y)
        }

        let width = maxX - minX
        let height = maxY - minY
        guard width > 1e-6, height.isFinite, height >= 0 else { return nil }
        return height / width
    }
}

/// Aggregate mouth-opening statistics. Raw samples and frames are not stored.
struct MouthSampleSummary: Codable, Equatable {
    var count: Int
    var minimum: Double
    var maximum: Double
    var mean: Double
    var median: Double
    /// 0.95 for the normal set, 0.05 for the wide-open set.
    var edgePercentile: Double
    var edgeValue: Double
}

/// Thresholds learned on this Mac. Only these numbers are persisted.
struct MouthCalibrationResult: Codable, Equatable {
    static let schemaVersion = 1

    var schema: Int = MouthCalibrationResult.schemaVersion
    var normal: MouthSampleSummary
    var wideOpen: MouthSampleSummary
    /// Fires at or above this outer-lip ratio.
    var enterThreshold: Double
    /// The mouth must fall back to this ratio before the gesture can fire again.
    var exitThreshold: Double
    /// Median face width, as a fraction of the frame, while the user sat at the display.
    var nearFaceWidth: Double
    var calibratedAt: Date
}

enum MouthCalibrationFailure: Error, Equatable {
    case notEnoughNormalSamples(count: Int, required: Int)
    case notEnoughOpenSamples(count: Int, required: Int)
    case distributionsOverlap(normalHigh: Double, openLow: Double)
}

/// In-memory two-step calibration. Samples live only until `evaluate()` returns.
struct MouthCalibrationSession {
    static let minimumNormalSamples = 24
    static let minimumOpenSamples = 8
    /// Gap required between the normal 95th percentile and the wide-open 5th percentile.
    static let minimumSeparation = 0.08
    /// The medians must also sit clearly apart, so a thin percentile gap is not enough.
    static let minimumMedianGap = 0.12
    static let normalRecordingDuration: TimeInterval = 10
    static let openRecordingDuration: TimeInterval = 2.5

    private(set) var normalSamples: [Double] = []
    private(set) var openSamples: [Double] = []
    private(set) var normalFaceWidths: [Double] = []

    var normalCount: Int { normalSamples.count }
    var openCount: Int { openSamples.count }

    mutating func addNormal(openness: Double, faceWidth: Double) {
        guard openness.isFinite, openness > 0, faceWidth.isFinite, faceWidth > 0 else { return }
        normalSamples.append(openness)
        normalFaceWidths.append(faceWidth)
    }

    mutating func addOpen(openness: Double) {
        guard openness.isFinite, openness > 0 else { return }
        openSamples.append(openness)
    }

    /// Drops the wide-open pose so that step can be repeated without losing the normal set.
    mutating func clearOpenSamples() {
        openSamples.removeAll()
    }

    /// Drops every sample. Call this when calibration is cancelled or rejected.
    mutating func discardSamples() {
        normalSamples.removeAll()
        openSamples.removeAll()
        normalFaceWidths.removeAll()
    }

    func evaluate(at timestamp: Date = Date()) -> Result<MouthCalibrationResult, MouthCalibrationFailure> {
        if normalSamples.count < Self.minimumNormalSamples {
            return .failure(.notEnoughNormalSamples(
                count: normalSamples.count,
                required: Self.minimumNormalSamples
            ))
        }
        if openSamples.count < Self.minimumOpenSamples {
            return .failure(.notEnoughOpenSamples(
                count: openSamples.count,
                required: Self.minimumOpenSamples
            ))
        }

        let normalSummary = MouthSampleSummary.make(from: normalSamples, edgePercentile: 0.95)
        let openSummary = MouthSampleSummary.make(from: openSamples, edgePercentile: 0.05)
        let gap = openSummary.edgeValue - normalSummary.edgeValue
        let medianGap = openSummary.median - normalSummary.median
        guard gap >= Self.minimumSeparation, medianGap >= Self.minimumMedianGap else {
            return .failure(.distributionsOverlap(
                normalHigh: normalSummary.edgeValue,
                openLow: openSummary.edgeValue
            ))
        }

        let enter = normalSummary.edgeValue + gap * 0.55
        let exitDrop = max(0.04, min(0.10, gap * 0.35))
        let exit = min(enter - 0.02, max(normalSummary.median, enter - exitDrop))
        let nearFaceWidth = Self.median(normalFaceWidths)

        return .success(MouthCalibrationResult(
            schema: MouthCalibrationResult.schemaVersion,
            normal: normalSummary,
            wideOpen: openSummary,
            enterThreshold: enter,
            exitThreshold: exit,
            nearFaceWidth: nearFaceWidth,
            calibratedAt: timestamp
        ))
    }

    static func percentile(_ samples: [Double], _ percentile: Double) -> Double {
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted()
        if sorted.count == 1 { return sorted[0] }
        let clamped = min(1, max(0, percentile))
        let position = clamped * Double(sorted.count - 1)
        let lower = Int(floor(position))
        let upper = min(sorted.count - 1, lower + 1)
        let weight = position - Double(lower)
        return sorted[lower] * (1 - weight) + sorted[upper] * weight
    }

    static func median(_ samples: [Double]) -> Double {
        percentile(samples, 0.5)
    }
}

extension MouthSampleSummary {
    static func make(from samples: [Double], edgePercentile: Double) -> MouthSampleSummary {
        let count = samples.count
        let minimum = samples.min() ?? 0
        let maximum = samples.max() ?? 0
        let mean = count > 0 ? samples.reduce(0, +) / Double(count) : 0
        return MouthSampleSummary(
            count: count,
            minimum: minimum,
            maximum: maximum,
            mean: mean,
            median: MouthCalibrationSession.median(samples),
            edgePercentile: edgePercentile,
            edgeValue: MouthCalibrationSession.percentile(samples, edgePercentile)
        )
    }
}

/// Fires once when a wide-open mouth holds past `confirmDelay`, then waits
/// for the mouth to close below the exit threshold before it can fire again.
struct MouthGestureEvaluator: Equatable {
    var calibration: MouthCalibrationResult?
    var confirmDelay: TimeInterval = 0.10

    private var armed = true
    private var openSince: Date?

    mutating func rearm() {
        armed = true
        openSince = nil
    }

    mutating func process(openness: Double?, at timestamp: Date) -> Bool {
        guard let calibration else {
            openSince = nil
            return false
        }
        guard let openness, openness.isFinite else {
            openSince = nil
            return false
        }

        if !armed {
            if openness <= calibration.exitThreshold {
                armed = true
            }
            openSince = nil
            return false
        }

        guard openness >= calibration.enterThreshold else {
            openSince = nil
            return false
        }

        if openSince == nil {
            openSince = timestamp
        }
        guard timestamp.timeIntervalSince(openSince ?? timestamp) >= confirmDelay else {
            return false
        }

        armed = false
        openSince = nil
        return true
    }
}

enum MouthAction: String, Codable, CaseIterable {
    case switchApplication
    case decoyImage

    var displayName: String {
        switch self {
        case .switchApplication: return L("settings.mouthGesture.action.switchApp")
        case .decoyImage: return L("settings.mouthGesture.action.decoyImage")
        }
    }
}

/// How the user removes a decoy image.
///
/// Escape always dismisses, including when the setting is click-capable,
/// so an auto-hidden menu bar cannot leave the image stuck on screen.
/// The menu bar command dismisses as well. Click is optional so a user can
/// keep the image up while the pointer moves across it.
enum DecoyDismissMethod: String, Codable, CaseIterable {
    case escape
    case escapeOrClick

    var acceptsClick: Bool { self == .escapeOrClick }

    var displayName: String {
        switch self {
        case .escape: return L("settings.mouthGesture.dismiss.escape")
        case .escapeOrClick: return L("settings.mouthGesture.dismiss.escapeOrClick")
        }
    }
}
