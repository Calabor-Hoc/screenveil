import CoreGraphics
import Foundation

enum PrivacyRuntimeMode: Equatable {
    case airPods
    case camera
    case off
    case locked
    case presentation

    /// The explicit Off state owns hardware shutdown, regardless of the
    /// legacy posture state machine's monitoring state.
    var allowsDetectorRuntime: Bool { self != .off }
}

/// Tracks one app-switch action per uninterrupted blur episode.
struct BlurApplicationSwitchTimer {
    private var blurredSince: Date?
    private var didTrigger = false

    mutating func update(
        isBlurred: Bool,
        delay: TimeInterval,
        at timestamp: Date = Date()
    ) -> Bool {
        guard isBlurred else {
            reset()
            return false
        }

        if blurredSince == nil {
            blurredSince = timestamp
        }
        guard !didTrigger,
              timestamp.timeIntervalSince(blurredSince ?? timestamp) >= max(1, delay) else {
            return false
        }
        didTrigger = true
        return true
    }

    mutating func reset() {
        blurredSince = nil
        didTrigger = false
    }
}

struct CameraPrivacyFace: Equatable {
    let boundingBox: CGRect
    let yaw: Double
    /// Positive means looking up (Vision's raw pitch has the opposite sign).
    let pitch: Double
}

struct CameraPrivacyEvaluation: Equatable {
    let shouldBlur: Bool
    let baselineReady: Bool
}

/// Stateful, camera-framework-independent privacy evaluation.
///
/// The camera adapter only supplies normalized face rectangles and pose. This
/// keeps all timing, filtering, and hysteresis deterministic and testable.
struct CameraPrivacyEvaluator {
    private static let minimumNearbyFaceWidth: CGFloat = 0.08
    private static let yawEnterThreshold = 0.35       // ~20 degrees
    private static let yawExitThreshold = 0.28        // ~16 degrees
    private static let pitchEnterThreshold = 0.28     // ~16 degrees
    private static let pitchExitThreshold = 0.22      // ~13 degrees
    private static let centerShiftThreshold: CGFloat = 0.23
    private static let horizontalShiftThreshold: CGFloat = 0.18
    private static let minimumRelativeFaceWidth: CGFloat = 0.65
    private static let baselineSampleCount = 3
    private static let unsafeDelay: TimeInterval = 0.5
    private static let safeDelay: TimeInterval = 0.8

    private var baselineSamples: [CameraPrivacyFace] = []
    private var baseline: CameraPrivacyFace?
    private var unsafeSince: Date?
    private var safeSince: Date?
    private(set) var shouldBlur = true

    var baselineReady: Bool { baseline != nil }

    mutating func reset() {
        baselineSamples.removeAll()
        baseline = nil
        unsafeSince = nil
        safeSince = nil
        shouldBlur = true
    }

    mutating func process(
        faces: [CameraPrivacyFace],
        at timestamp: Date = Date()
    ) -> CameraPrivacyEvaluation {
        let nearbyFaces = faces.filter {
            $0.boundingBox.width >= Self.minimumNearbyFaceWidth
        }

        if baseline == nil {
            if nearbyFaces.count == 1, let face = nearbyFaces.first {
                baselineSamples.append(face)
                if baselineSamples.count >= Self.baselineSampleCount {
                    baseline = averagedBaseline(from: baselineSamples)
                    baselineSamples.removeAll()
                    safeSince = timestamp
                }
            } else {
                baselineSamples.removeAll()
            }
            shouldBlur = true
            return CameraPrivacyEvaluation(shouldBlur: true, baselineReady: baselineReady)
        }

        let candidateUnsafe = isUnsafe(nearbyFaces)
        if candidateUnsafe {
            safeSince = nil
            if unsafeSince == nil { unsafeSince = timestamp }
            if timestamp.timeIntervalSince(unsafeSince ?? timestamp) >= Self.unsafeDelay {
                shouldBlur = true
            }
        } else {
            unsafeSince = nil
            if safeSince == nil { safeSince = timestamp }
            if timestamp.timeIntervalSince(safeSince ?? timestamp) >= Self.safeDelay {
                shouldBlur = false
            }
        }

        return CameraPrivacyEvaluation(shouldBlur: shouldBlur, baselineReady: true)
    }

    private func isUnsafe(_ faces: [CameraPrivacyFace]) -> Bool {
        guard faces.count == 1, let face = faces.first, let baseline else {
            return true
        }

        let yawDelta = abs(wrappedAngle(face.yaw - baseline.yaw))
        let pitchDelta = face.pitch - baseline.pitch
        let yawThreshold = shouldBlur ? Self.yawExitThreshold : Self.yawEnterThreshold
        let pitchThreshold = shouldBlur ? Self.pitchExitThreshold : Self.pitchEnterThreshold
        // Vision uses a bottom-left origin: a larger Y is an upward move.
        // Looking down is deliberately ignored as a privacy gesture.
        let upwardShift = face.boundingBox.midY - baseline.boundingBox.midY
        let horizontalShift = abs(face.boundingBox.midX - baseline.boundingBox.midX)
        let relativeWidth = face.boundingBox.width / max(0.001, baseline.boundingBox.width)

        return yawDelta > yawThreshold
            || pitchDelta > pitchThreshold
            || upwardShift > Self.centerShiftThreshold
            || horizontalShift > Self.horizontalShiftThreshold
            || relativeWidth < Self.minimumRelativeFaceWidth
    }

    private func averagedBaseline(from samples: [CameraPrivacyFace]) -> CameraPrivacyFace {
        let count = CGFloat(samples.count)
        let x = samples.map { $0.boundingBox.origin.x }.reduce(0, +) / count
        let y = samples.map { $0.boundingBox.origin.y }.reduce(0, +) / count
        let width = samples.map { $0.boundingBox.width }.reduce(0, +) / count
        let height = samples.map { $0.boundingBox.height }.reduce(0, +) / count
        let pitch = samples.map(\.pitch).reduce(0, +) / Double(samples.count)
        let sinYaw = samples.map { sin($0.yaw) }.reduce(0, +)
        let cosYaw = samples.map { cos($0.yaw) }.reduce(0, +)

        return CameraPrivacyFace(
            boundingBox: CGRect(x: x, y: y, width: width, height: height),
            yaw: atan2(sinYaw, cosYaw),
            pitch: pitch
        )
    }

    private func wrappedAngle(_ angle: Double) -> Double {
        atan2(sin(angle), cos(angle))
    }
}
