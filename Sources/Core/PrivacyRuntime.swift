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
    /// Outer-lip height divided by mouth width. Nil when landmarks are missing.
    var mouthOpenness: Double? = nil
}

struct CameraPrivacyEvaluation: Equatable {
    let shouldBlur: Bool
    let baselineReady: Bool
    /// Openness of the near face only. A distant face never contributes this.
    let mouthOpenness: Double?
    /// Width of the near face, as a fraction of the frame. Nil when nobody is close enough.
    let ownerFaceWidth: CGFloat?
    let ownerYaw: Double?
    let ownerPitch: Double?
}

/// Distance and pose gates for the person sitting at an external display.
///
/// Vision cannot tell people apart. The person at the keyboard is the large
/// face. A colleague farther from the camera is smaller in the frame and is
/// ignored, both as the user and as a reason to blur.
struct CameraPrivacyConfiguration: Equatable {
    /// Before calibration, a face narrower than this is too far away to be the user.
    var minimumOwnerFaceWidth: CGFloat = 0.12
    /// Even a small calibrated face cannot pull the gate down into the background.
    var absoluteFaceWidthFloor: CGFloat = 0.09
    /// After calibration, the user may lean back to this fraction of their at-desk width.
    var ownerFaceWidthRatio: CGFloat = 0.70
    /// Median face width recorded while the user calibrated at the display.
    var calibratedOwnerFaceWidth: CGFloat?
    /// About 35°. A fixed 20° gate blurred ordinary glances across a large display.
    static let defaultYawEnter = 0.62
    static let defaultYawExit = 0.48
    /// About 29°. Looking down is never compared with this value.
    static let defaultPitchUpEnter = 0.50
    static let defaultPitchUpExit = 0.38

    var yawEnterThreshold = CameraPrivacyConfiguration.defaultYawEnter
    var yawExitThreshold = CameraPrivacyConfiguration.defaultYawExit
    var pitchUpEnterThreshold = CameraPrivacyConfiguration.defaultPitchUpEnter
    var pitchUpExitThreshold = CameraPrivacyConfiguration.defaultPitchUpExit
    /// A turn has to hold briefly so one noisy angle does not hide the screen.
    var unsafeDelay: TimeInterval = 0.25
    /// Facing the display again clears the blur quickly.
    var safeDelay: TimeInterval = 0.20
    var baselineSampleCount = 3
    /// A turned-away face must not become the forward reference.
    var baselineMaxAbsoluteYaw = 0.50
    /// Looking down is not a forward pose, so it cannot seed the baseline.
    var baselineMinPitch = -0.25
    /// An extreme upward pose is not "facing the display" either.
    var baselineMaxPitch = 0.55

    var ownerFaceWidthThreshold: CGFloat {
        if let calibrated = calibratedOwnerFaceWidth, calibrated > 0 {
            return max(absoluteFaceWidthFloor, calibrated * ownerFaceWidthRatio)
        }
        return minimumOwnerFaceWidth
    }
}

/// Stateful, camera-framework-independent privacy evaluation.
///
/// The camera adapter supplies normalized face rectangles, pose, and an
/// optional mouth-opening ratio. Timing and the near-face gate stay here so
/// they can be tested without a camera.
struct CameraPrivacyEvaluator {
    var configuration = CameraPrivacyConfiguration()

    private var baselineSamples: [CameraPrivacyFace] = []
    private var baseline: CameraPrivacyFace?
    private var unsafeSince: Date?
    private var safeSince: Date?
    private var trackingOwner = false
    private(set) var shouldBlur = true

    var baselineReady: Bool { baseline != nil }

    mutating func setCalibratedOwnerFaceWidth(_ width: CGFloat?) {
        configuration.calibratedOwnerFaceWidth = width
    }

    /// Installs the user's recorded working range. Nil restores the looser defaults
    /// and leaves the automatic three-frame baseline in charge.
    mutating func applyLookAwayCalibration(_ result: LookAwayCalibrationResult?) {
        guard let result else {
            configuration.yawEnterThreshold = CameraPrivacyConfiguration.defaultYawEnter
            configuration.yawExitThreshold = CameraPrivacyConfiguration.defaultYawExit
            configuration.pitchUpEnterThreshold = CameraPrivacyConfiguration.defaultPitchUpEnter
            configuration.pitchUpExitThreshold = CameraPrivacyConfiguration.defaultPitchUpExit
            return
        }
        configuration.yawEnterThreshold = result.yawEnter
        configuration.yawExitThreshold = result.yawExit
        configuration.pitchUpEnterThreshold = result.pitchUpEnter
        configuration.pitchUpExitThreshold = result.pitchUpExit
        baseline = CameraPrivacyFace(
            boundingBox: CGRect(x: 0, y: 0, width: CGFloat(max(result.nearFaceWidth, 0.01)), height: 0.3),
            yaw: result.neutralYaw,
            pitch: result.neutralPitch
        )
        baselineSamples.removeAll()
    }

    mutating func reset() {
        baselineSamples.removeAll()
        baseline = nil
        unsafeSince = nil
        safeSince = nil
        trackingOwner = false
        shouldBlur = true
    }

    mutating func process(
        faces: [CameraPrivacyFace],
        at timestamp: Date = Date()
    ) -> CameraPrivacyEvaluation {
        let owner = ownerFace(from: faces)

        if baseline == nil {
            if let owner, isPlausibleForwardPose(owner) {
                baselineSamples.append(owner)
                if baselineSamples.count >= configuration.baselineSampleCount {
                    baseline = averagedBaseline(from: baselineSamples)
                    baselineSamples.removeAll()
                    safeSince = timestamp
                }
            } else {
                baselineSamples.removeAll()
            }
            shouldBlur = true
            trackingOwner = owner != nil
            return evaluation(for: owner)
        }

        let candidateUnsafe = isUnsafe(owner)
        if candidateUnsafe {
            safeSince = nil
            if unsafeSince == nil { unsafeSince = timestamp }
            if timestamp.timeIntervalSince(unsafeSince ?? timestamp) >= configuration.unsafeDelay {
                shouldBlur = true
            }
        } else {
            unsafeSince = nil
            if safeSince == nil { safeSince = timestamp }
            if timestamp.timeIntervalSince(safeSince ?? timestamp) >= configuration.safeDelay {
                shouldBlur = false
            }
        }

        trackingOwner = owner != nil
        return evaluation(for: owner)
    }

    /// The largest face that is close enough. Other faces are ignored, including
    /// a second near face. Looking-down pitch is not a blur condition.
    private func ownerFace(from faces: [CameraPrivacyFace]) -> CameraPrivacyFace? {
        let fullThreshold = configuration.ownerFaceWidthThreshold
        let threshold = trackingOwner ? fullThreshold * 0.85 : fullThreshold
        return faces
            .filter { $0.boundingBox.width >= threshold }
            .max { $0.boundingBox.width < $1.boundingBox.width }
    }

    private func isPlausibleForwardPose(_ face: CameraPrivacyFace) -> Bool {
        let yaw = abs(wrappedAngle(face.yaw))
        return yaw <= configuration.baselineMaxAbsoluteYaw
            && face.pitch >= configuration.baselineMinPitch
            && face.pitch <= configuration.baselineMaxPitch
    }

    private func isUnsafe(_ face: CameraPrivacyFace?) -> Bool {
        guard let face, let baseline else { return true }

        let yawDelta = abs(wrappedAngle(face.yaw - baseline.yaw))
        // Positive pitch delta is looking up relative to the at-display pose.
        // Looking down stays negative and does not hide the screen.
        let pitchDelta = face.pitch - baseline.pitch
        let yawThreshold = shouldBlur
            ? configuration.yawExitThreshold
            : configuration.yawEnterThreshold
        let pitchThreshold = shouldBlur
            ? configuration.pitchUpExitThreshold
            : configuration.pitchUpEnterThreshold
        return yawDelta > yawThreshold || pitchDelta > pitchThreshold
    }

    private func evaluation(for owner: CameraPrivacyFace?) -> CameraPrivacyEvaluation {
        CameraPrivacyEvaluation(
            shouldBlur: shouldBlur,
            baselineReady: baselineReady,
            mouthOpenness: owner?.mouthOpenness,
            ownerFaceWidth: owner.map(\.boundingBox.width),
            ownerYaw: owner?.yaw,
            ownerPitch: owner?.pitch
        )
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
