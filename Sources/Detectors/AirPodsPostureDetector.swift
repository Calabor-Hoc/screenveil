import AppKit
import CoreMotion
import IOBluetooth
import os.log

private let log = OSLog(subsystem: "com.jzymessi.screenveil", category: "AirPodsDetector")

/// Pure head-pose evaluation used by the AirPods detector.
///
/// Privacy mode intentionally reacts to looking up or turning away from the
/// calibrated screen direction. Looking down is ignored because normal desk
/// work frequently involves glancing at the keyboard or notes.
enum AirPodsPrivacyPoseEvaluator {
    /// Looking up threshold (~16 degrees). This avoids triggering on small,
    /// natural head movements while reading near the top of the display.
    static let baseUpThreshold: Double = 0.28
    /// Turning left/right threshold (~20 degrees).
    static let baseYawThreshold: Double = 0.35
    /// Extra tolerance controlled by the existing dead-zone setting.
    static let maxDeadZoneThreshold: Double = 0.5
    /// Distance past a threshold that reaches full blur intensity.
    static let pitchRangeForFullSeverity: Double = 0.30
    static let yawRangeForFullSeverity: Double = 0.45

    static func reading(
        pitch: Double,
        yaw: Double,
        calibration: AirPodsCalibrationData,
        deadZone: CGFloat,
        timestamp: Date = Date()
    ) -> PostureReading {
        let pitchDelta = pitch - calibration.pitch
        let yawDelta = wrappedAngle(yaw - calibration.yaw)
        let extraTolerance = Double(deadZone) * maxDeadZoneThreshold
        let pitchThreshold = baseUpThreshold + extraTolerance
        let yawThreshold = baseYawThreshold + extraTolerance

        let pitchExcess = pitchDelta - pitchThreshold
        let yawExcess = abs(yawDelta) - yawThreshold
        let isLookingAway = pitchExcess > 0 || yawExcess > 0

        let pitchSeverity = max(0, pitchExcess) / pitchRangeForFullSeverity
        let yawSeverity = max(0, yawExcess) / yawRangeForFullSeverity
        // Privacy feedback must be obvious as soon as the pose is accepted;
        // a nearly invisible blur just past the threshold can expose content.
        let severity = isLookingAway
            ? min(1.0, max(0.5, max(pitchSeverity, yawSeverity)))
            : 0

        return PostureReading(
            timestamp: timestamp,
            isBadPosture: isLookingAway,
            severity: severity
        )
    }

    /// Returns the shortest signed angular distance, including across ±π.
    private static func wrappedAngle(_ angle: Double) -> Double {
        atan2(sin(angle), cos(angle))
    }
}

/// Prevents individual noisy motion frames from flashing the privacy overlay.
/// A real look-away must persist briefly, and a safe pose must remain stable
/// before the overlay is cleared.
struct AirPodsPrivacyPoseFilter {
    private static let unsafeDelay: TimeInterval = 0.5
    private static let safeDelay: TimeInterval = 0.3

    private(set) var isLookingAway = false
    private var unsafeSince: Date?
    private var safeSince: Date?
    private var lastUnsafeSeverity: Double = 0.5

    mutating func reset() {
        isLookingAway = false
        unsafeSince = nil
        safeSince = nil
        lastUnsafeSeverity = 0.5
    }

    mutating func process(_ raw: PostureReading) -> PostureReading {
        if raw.isBadPosture {
            safeSince = nil
            lastUnsafeSeverity = max(lastUnsafeSeverity, raw.severity)
            if isLookingAway {
                return raw
            }
            if unsafeSince == nil { unsafeSince = raw.timestamp }
            if raw.timestamp.timeIntervalSince(unsafeSince ?? raw.timestamp) >= Self.unsafeDelay {
                isLookingAway = true
                unsafeSince = nil
                return raw
            }
            return PostureReading(timestamp: raw.timestamp, isBadPosture: false, severity: 0)
        }

        unsafeSince = nil
        if !isLookingAway {
            lastUnsafeSeverity = 0.5
            return raw
        }
        if safeSince == nil { safeSince = raw.timestamp }
        if raw.timestamp.timeIntervalSince(safeSince ?? raw.timestamp) >= Self.safeDelay {
            isLookingAway = false
            safeSince = nil
            lastUnsafeSeverity = 0.5
            return raw
        }
        return PostureReading(
            timestamp: raw.timestamp,
            isBadPosture: true,
            severity: lastUnsafeSeverity
        )
    }
}

struct AirPodsSessionNeutralPose: Equatable {
    let pitch: Double
    let yaw: Double
}

/// Absorbs small, slow Core Motion reference drift without learning a real
/// look-away pose. Corrections are allowed only near the current neutral pose
/// and remain bounded around the neutral captured for this in-ear session.
struct AirPodsAdaptiveNeutralTracker {
    private static let pitchAdaptationWindow: Double = 0.18  // ~10 degrees
    private static let maximumPitchCorrection: Double = 0.12 // ~7 degrees
    private static let pitchCorrectionRate: Double = 0.003
    private static let yawCorrectionRate: Double = 0.015

    private let anchor: AirPodsSessionNeutralPose
    private(set) var pose: AirPodsSessionNeutralPose
    private var lastUpdateAt: Date?

    init(anchor: AirPodsSessionNeutralPose) {
        self.anchor = anchor
        self.pose = anchor
    }

    var pitchCorrection: Double { pose.pitch - anchor.pitch }
    var yawCorrection: Double { Self.wrappedAngle(pose.yaw - anchor.yaw) }

    mutating func update(
        pitch: Double,
        yaw: Double,
        rotationRate: Double = 0,
        allowYawCorrection: Bool = true,
        at timestamp: Date = Date()
    ) -> AirPodsSessionNeutralPose {
        defer { lastUpdateAt = timestamp }
        guard let lastUpdateAt else { return pose }

        let elapsed = min(1, max(0, timestamp.timeIntervalSince(lastUpdateAt)))
        let pitchDelta = pitch - pose.pitch
        let yawDelta = Self.wrappedAngle(yaw - pose.yaw)

        // A meaningful head movement must never become the new forward pose.
        guard rotationRate <= 0.12 else {
            return pose
        }

        let movedPitch: Double
        if abs(pitchDelta) <= Self.pitchAdaptationWindow {
            movedPitch = pose.pitch + Self.clamp(
                pitchDelta,
                limit: Self.pitchCorrectionRate * elapsed
            )
        } else {
            movedPitch = pose.pitch
        }
        let movedYaw = allowYawCorrection
            ? Self.wrappedAngle(
                pose.yaw + Self.clamp(
                    yawDelta,
                    limit: Self.yawCorrectionRate * elapsed
                )
            )
            : pose.yaw

        let boundedPitch = anchor.pitch + Self.clamp(
            movedPitch - anchor.pitch,
            limit: Self.maximumPitchCorrection
        )
        pose = AirPodsSessionNeutralPose(pitch: boundedPitch, yaw: movedYaw)
        return pose
    }

    private static func clamp(_ value: Double, limit: Double) -> Double {
        min(limit, max(-limit, value))
    }

    private static func wrappedAngle(_ angle: Double) -> Double {
        atan2(sin(angle), cos(angle))
    }
}

/// Builds a fresh, stable forward-facing reference after every reconnect.
/// Core Motion's headphone reference frame is session-relative, so persisted
/// Euler angles cannot safely be reused after the AirPods leave the ears.
struct AirPodsSessionNeutralCalibrator {
    private static let requiredSamples = 12
    private static let requiredStableDuration: TimeInterval = 0.75
    private static let maximumRotationRate = 0.15
    private static let maximumPitchSpread = 0.10
    private static let maximumYawDeviation = 0.12
    private var samples: [(pitch: Double, yaw: Double, timestamp: Date)] = []

    mutating func reset() {
        samples.removeAll(keepingCapacity: true)
    }

    mutating func add(
        pitch: Double,
        yaw: Double,
        rotationRate: Double = 0,
        at timestamp: Date = Date()
    ) -> AirPodsSessionNeutralPose? {
        guard rotationRate <= Self.maximumRotationRate else {
            reset()
            return nil
        }
        samples.append((pitch, yaw, timestamp))
        if samples.count > 120 { samples.removeFirst(samples.count - 120) }
        guard samples.count >= Self.requiredSamples,
              let firstTimestamp = samples.first?.timestamp,
              timestamp.timeIntervalSince(firstTimestamp) >= Self.requiredStableDuration else {
            return nil
        }

        let averagePitch = samples.map(\.pitch).reduce(0, +) / Double(samples.count)
        let sinYaw = samples.map { sin($0.yaw) }.reduce(0, +)
        let cosYaw = samples.map { cos($0.yaw) }.reduce(0, +)
        let averageYaw = atan2(sinYaw, cosYaw)
        let pitchValues = samples.map(\.pitch)
        let pitchSpread = (pitchValues.max() ?? 0) - (pitchValues.min() ?? 0)
        let maximumYawDeviation = samples
            .map { abs(atan2(sin($0.yaw - averageYaw), cos($0.yaw - averageYaw))) }
            .max() ?? 0

        guard pitchSpread <= Self.maximumPitchSpread,
              maximumYawDeviation <= Self.maximumYawDeviation else {
            samples = [(pitch, yaw, timestamp)]
            return nil
        }
        return AirPodsSessionNeutralPose(pitch: averagePitch, yaw: averageYaw)
    }
}

// MARK: - AirPods Product ID Detection

#if !APP_STORE
/// Private IOBluetooth API to access Bluetooth product/vendor IDs
@objc private protocol IOBluetoothDeviceIdentifiers {
    @objc optional var productID: UInt32 { get }
    @objc optional var vendorID: UInt32 { get }
}

private let appleVendorID: UInt32 = 0x004C

/// Apple AirPods product IDs that have motion sensors (head tracking capable)
private let compatibleProductIDs: Set<UInt32> = [
    0x200E,  // AirPods Pro (1st gen)
    0x2027,  // AirPods Pro (head-motion capable; observed on test hardware)
    0x2014,  // AirPods Pro (2nd gen) Lightning
    0x2030,  // AirPods Pro (2nd gen) USB-C
    0x2013,  // AirPods (3rd gen) Lightning
    0x2024,  // AirPods (3rd gen) MagSafe
    0x200A,  // AirPods Max (1st gen)
    0x2028,  // AirPods Max (2nd gen / USB-C)
    0x2036,  // AirPods 4 with ANC
]

/// Apple AirPods product IDs without motion sensors
private let incompatibleProductIDs: Set<UInt32> = [
    0x2002,  // AirPods (1st gen)
    0x200F,  // AirPods (2nd gen)
    0x2033,  // AirPods 4 (standard)
]
#endif

/// Represents a paired AirPods device
struct PairedAirPods {
    let name: String
    let isCompatible: Bool

    var compatibilityText: String {
        isCompatible ? L("airpods.compatible") : L("airpods.noMotionSensors")
    }
}

/// AirPods-based posture detection using head motion tracking
class AirPodsPostureDetector: NSObject, PostureDetector {
    // MARK: - PostureDetector Protocol

    let trackingSource: TrackingSource = .airpods

    var isAvailable: Bool {
        guard #available(macOS 14.0, *) else { return false }
        let manager = CMHeadphoneMotionManager()
        return manager.isDeviceMotionAvailable
    }

    private(set) var isActive: Bool = false

    var unavailableReason: String? {
        if #unavailable(macOS 14.0) {
            return L("airpods.requiresMacOS14")
        }
        if !isAvailable {
            return L("airpods.noCompatibleConnected")
        }
        return nil
    }

    /// Check if Motion & Fitness Activity permission is authorized
    var isAuthorized: Bool {
        guard #available(macOS 14.0, *) else { return false }
        return CMHeadphoneMotionManager.authorizationStatus() == .authorized
    }

    /// Observer token for app-activation notification (used to detect permission dialog dismissal).
    private(set) var activationObserver: NSObjectProtocol?

    /// Injectable status check for testing.
    /// In production this is nil and the real CMHeadphoneMotionManager API is used.
    var authorizationStatusOverride: (() -> CMAuthorizationStatus)?

    /// When true, skips creating CMHeadphoneMotionManager and starting motion updates.
    /// Used in tests where CoreMotion isn't available.
    var skipMotionUpdates: Bool = false

    /// Injectable notification name for testing. Defaults to didBecomeActiveNotification.
    var activationNotificationName: NSNotification.Name = NSApplication.didBecomeActiveNotification

    @available(macOS 14.0, *)
    private func currentAuthorizationStatus() -> CMAuthorizationStatus {
        authorizationStatusOverride?() ?? CMHeadphoneMotionManager.authorizationStatus()
    }

    /// Request Motion & Fitness Activity permission
    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        guard #available(macOS 14.0, *) else {
            completion(false)
            return
        }

        let status = currentAuthorizationStatus()
        os_log(.info, log: log, "requestAuthorization: current status = %{public}@",
               String(describing: status))

        switch status {
        case .authorized:
            os_log(.info, log: log, "Already authorized, proceeding")
            completion(true)
        case .denied, .restricted:
            os_log(.info, log: log, "Authorization denied/restricted")
            completion(false)
        case .notDetermined:
            os_log(.info, log: log, "Status notDetermined - starting motion updates to trigger dialog")
            var hasCompleted = false
            let complete: (Bool) -> Void = { [weak self] authorized in
                guard !hasCompleted else { return }
                hasCompleted = true
                if let observer = self?.activationObserver {
                    NotificationCenter.default.removeObserver(observer)
                    self?.activationObserver = nil
                }
                self?.motionManager?.stopDeviceMotionUpdates()
                self?.motionManager = nil  // Force start() to create a fresh manager
                DispatchQueue.main.async {
                    completion(authorized)
                }
            }

            // Start motion updates to trigger the system permission dialog.
            // The motion data callback also checks status, but only fires when
            // AirPods are in ears — the activation observer below covers the other case.
            if !skipMotionUpdates {
                if motionManager == nil {
                    motionManager = CMHeadphoneMotionManager()
                }
                guard motionManager != nil else {
                    completion(false)
                    return
                }

                motionManager!.startDeviceMotionUpdates(to: .main) { [weak self] _, _ in
                    guard !hasCompleted else { return }
                    guard let self else { return }
                    let newStatus = self.currentAuthorizationStatus()
                    if newStatus == .authorized {
                        os_log(.info, log: log, "Permission granted via motion callback")
                        complete(true)
                    } else if newStatus == .denied || newStatus == .restricted {
                        os_log(.info, log: log, "Permission denied via motion callback")
                        complete(false)
                    }
                }
            }

            // When the system permission dialog is dismissed, the app regains focus.
            // Check authorization status at that point to catch approval even when
            // AirPods aren't in ears (motion data callback won't fire without them).
            activationObserver = NotificationCenter.default.addObserver(
                forName: activationNotificationName,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard !hasCompleted else { return }
                guard let self else { return }
                let newStatus = self.currentAuthorizationStatus()
                os_log(.info, log: log, "App activated - checking auth status: %{public}@",
                       String(describing: newStatus))
                if newStatus == .authorized {
                    os_log(.info, log: log, "Permission granted via activation observer")
                    complete(true)
                } else if newStatus == .denied || newStatus == .restricted {
                    os_log(.info, log: log, "Permission denied via activation observer")
                    complete(false)
                }
            }
        @unknown default:
            completion(false)
        }
    }

    // MARK: - Paired AirPods Detection

    /// Get all paired AirPods devices
    func getPairedAirPods() -> [PairedAirPods] {
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return []
        }

        var airPodsList: [PairedAirPods] = []

        for device in devices {
            guard let name = device.name else { continue }
            let lowercaseName = name.lowercased()

            // Check if it's AirPods
            guard lowercaseName.contains("airpods") else { continue }

            let isCompatible = checkCompatibility(device: device, lowercaseName: lowercaseName)
            airPodsList.append(PairedAirPods(name: name, isCompatible: isCompatible))
        }

        return airPodsList
    }

    /// Check if an AirPods device has motion sensors.
    /// Uses Bluetooth product ID when available (direct distribution),
    /// falls back to name-based detection for App Store builds.
    private func checkCompatibility(device: IOBluetoothDevice, lowercaseName: String) -> Bool {
        #if !APP_STORE
        let identifiable = unsafeBitCast(device, to: IOBluetoothDeviceIdentifiers.self)
        if let vendorID = identifiable.vendorID, let productID = identifiable.productID,
           vendorID == appleVendorID {
            os_log(.debug, log: log, "AirPods '%{public}@' productID=0x%04X", device.name ?? "", productID)
            if compatibleProductIDs.contains(productID) { return true }
            if incompatibleProductIDs.contains(productID) { return false }
            // Unknown product ID — log it so we can add support later
            os_log(.info, log: log, "Unknown AirPods productID 0x%04X for '%{public}@', falling back to name check",
                   productID, device.name ?? "")
        }
        #endif

        // Fallback: name-based detection
        return lowercaseName.contains("pro") ||
               lowercaseName.contains("max") ||
               lowercaseName.contains("3") ||
               lowercaseName.contains("4")
    }

    /// Check if any paired AirPods are currently Bluetooth-connected.
    /// Unlike `isConnected` (which requires active motion tracking), this uses
    /// IOBluetooth and works without Motion permission.
    var isBluetoothConnected: Bool {
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return false
        }
        return devices.contains { device in
            guard let name = device.name?.lowercased() else { return false }
            return name.contains("airpods") && device.isConnected()
        }
    }

    var onPostureReading: ((PostureReading) -> Void)?
    var onCalibrationUpdate: ((CalibrationSample) -> Void)?

    // MARK: - Internal State

    // Store as Any? to avoid availability annotation on the class
    private var _motionManager: Any?

    @available(macOS 14.0, *)
    private var motionManager: CMHeadphoneMotionManager? {
        get { _motionManager as? CMHeadphoneMotionManager }
        set { _motionManager = newValue }
    }

    private var calibrationData: AirPodsCalibrationData?
    private var intensity: CGFloat = 1.0
    private var deadZone: CGFloat = 0.03
    private var isMonitoring = false
    private var sessionNeutralPose: AirPodsSessionNeutralPose?
    private var adaptiveNeutralTracker: AirPodsAdaptiveNeutralTracker?
    private var privacyPoseFilter = AirPodsPrivacyPoseFilter()
    private var sessionNeutralCalibrator = AirPodsSessionNeutralCalibrator()
    private var neutralCaptureNotBefore = Date.distantPast
    private var lastDiagnosticLogAt = Date.distantPast
    var onSessionNeutralPoseReady: (() -> Void)?
    var hasSessionNeutralPose: Bool { sessionNeutralPose != nil }

    // Current motion values
    private(set) var currentPitch: Double = 0.0
    private(set) var currentRoll: Double = 0.0
    private(set) var currentYaw: Double = 0.0
    private var currentRotationRateMagnitude: Double = 0.0


    // MARK: - Connection State (Protocol)

    /// Whether AirPods are actually in ears and sending motion data
    var isConnected: Bool {
        isReceivingMotionData
    }

    /// Callback when connection state changes (AirPods put in or removed from ears)
    var onConnectionStateChange: ((Bool) -> Void)? {
        get { onMotionDataAvailabilityChange }
        set { onMotionDataAvailabilityChange = newValue }
    }

    // MARK: - Internal Connection State

    /// Internal state tracking - use isConnected for external access
    private(set) var isReceivingMotionData: Bool = false
    private(set) var lastMotionSampleAt: Date?

    /// Internal callback - use onConnectionStateChange for external access
    var onMotionDataAvailabilityChange: ((Bool) -> Void)?

    func start(completion: @escaping (Bool, String?) -> Void) {
        guard #available(macOS 14.0, *) else {
            os_log(.error, log: log, "macOS 14.0+ required for AirPods tracking")
            completion(false, L("airpods.requiresMacOS14"))
            return
        }

        if motionManager == nil {
            motionManager = CMHeadphoneMotionManager()
        }

        guard let manager = motionManager else {
            completion(false, L("airpods.failedCreateManager"))
            return
        }

        guard manager.isDeviceMotionAvailable else {
            completion(false, L("airpods.noCompatiblePaired"))
            return
        }

        // Treat already-running managers as active (idempotent start)
        if isActive || manager.isDeviceMotionActive {
            isActive = true
            manager.delegate = self
            manager.startConnectionStatusUpdates()
            completion(true, nil)
            return
        }

        os_log(.info, log: log, "Starting AirPods motion tracking")

        // Mark active before starting updates so early callbacks aren't dropped
        isActive = true

        // Set delegate for connection status callbacks
        manager.delegate = self
        manager.startConnectionStatusUpdates()
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, error in
            guard let self = self, self.isActive else { return }

            if let error = error {
                os_log(.error, log: log, "Motion update error: %{public}@", error.localizedDescription)
                return
            }

            guard let motion = motion else { return }
            self.lastMotionSampleAt = Date()

            // If we're receiving motion data, AirPods are in ears
            // This is a fallback in case the delegate doesn't fire
            if !self.isReceivingMotionData {
                os_log(.info, log: log, "Received motion data - AirPods connected (fallback)")
                self.beginSessionNeutralPoseCapture()
                self.isReceivingMotionData = true
                self.onMotionDataAvailabilityChange?(true)
            }

            // Extract Euler angles (in radians)
            self.currentPitch = motion.attitude.pitch
            self.currentRoll = motion.attitude.roll
            self.currentYaw = motion.attitude.yaw
            let rate = motion.rotationRate
            self.currentRotationRateMagnitude = sqrt(
                rate.x * rate.x + rate.y * rate.y + rate.z * rate.z
            )

            if self.sessionNeutralPose == nil,
               Date() >= self.neutralCaptureNotBefore,
               let pose = self.sessionNeutralCalibrator.add(
                    pitch: self.currentPitch,
                    yaw: self.currentYaw,
                    rotationRate: self.currentRotationRateMagnitude
               ) {
                self.sessionNeutralPose = pose
                self.adaptiveNeutralTracker = AirPodsAdaptiveNeutralTracker(anchor: pose)
                os_log(.info, log: log, "Captured session neutral pose: pitch=%.3f yaw=%.3f", pose.pitch, pose.yaw)
                self.onSessionNeutralPoseReady?()
            }

            if var tracker = self.adaptiveNeutralTracker {
                self.sessionNeutralPose = tracker.update(
                    pitch: self.currentPitch,
                    yaw: self.currentYaw,
                    rotationRate: self.currentRotationRateMagnitude,
                    allowYawCorrection: !self.privacyPoseFilter.isLookingAway
                )
                self.adaptiveNeutralTracker = tracker
            }

            // Send calibration update if handler is set
            self.onCalibrationUpdate?(.airPods(AirPodsCalibrationSample(
                pitch: self.currentPitch,
                roll: self.currentRoll,
                yaw: self.currentYaw
            )))

            // Evaluate posture if monitoring
            if self.isMonitoring,
               self.sessionNeutralPose != nil,
               let calibration = self.calibrationData {
                self.evaluatePosture(calibration: calibration)
            }
        }

        // Complete immediately - calibration screen will wait for connection
        completion(true, nil)
    }

    func stop() {
        os_log(.info, log: log, "Stopping AirPods motion tracking")
        if let observer = activationObserver {
            NotificationCenter.default.removeObserver(observer)
            activationObserver = nil
        }
        if #available(macOS 14.0, *) {
            motionManager?.stopDeviceMotionUpdates()
            motionManager?.stopConnectionStatusUpdates()
            motionManager?.delegate = nil
        }
        isActive = false
        isReceivingMotionData = false
        lastMotionSampleAt = nil
        lastDiagnosticLogAt = .distantPast
        isMonitoring = false
        sessionNeutralPose = nil
        adaptiveNeutralTracker = nil
        privacyPoseFilter.reset()
        sessionNeutralCalibrator.reset()
        neutralCaptureNotBefore = .distantPast
    }

    /// Recreates Core Motion's stream after a start that yielded no samples.
    /// A Bluetooth connection alone does not prove that motion frames flow.
    func resetMotionSession() {
        stop()
        if #available(macOS 14.0, *) {
            motionManager = nil
        }
    }

    // MARK: - Connection Monitoring (for automatic mode fallback)

    /// Start monitoring AirPods connection state without full motion tracking.
    /// Used in automatic mode to detect when AirPods are put back in.
    func startConnectionMonitoring() {
        guard #available(macOS 14.0, *) else { return }

        if motionManager == nil {
            motionManager = CMHeadphoneMotionManager()
        }
        guard let manager = motionManager else { return }
        manager.delegate = self
        manager.startConnectionStatusUpdates()
        os_log(.info, log: log, "Started AirPods connection monitoring (no motion)")
    }

    /// Stop connection-only monitoring.
    func stopConnectionMonitoring() {
        guard #available(macOS 14.0, *) else { return }
        guard !isActive else { return } // Don't stop if full detector is running
        motionManager?.stopConnectionStatusUpdates()
        motionManager?.delegate = nil
        os_log(.info, log: log, "Stopped AirPods connection monitoring")
    }

    // MARK: - Calibration

    func getCurrentCalibrationValue() -> CalibrationSample {
        .airPods(AirPodsCalibrationSample(pitch: currentPitch, roll: currentRoll, yaw: currentYaw))
    }

    func createCalibrationData(from samples: [CalibrationSample]) -> CalibrationData? {
        let motionPoints: [AirPodsCalibrationSample] = samples.compactMap { sample in
            guard case .airPods(let motionSample) = sample else { return nil }
            return motionSample
        }
        guard !motionPoints.isEmpty else { return nil }

        // Average all captured points
        let avgPitch = motionPoints.map(\.pitch).reduce(0, +) / Double(motionPoints.count)
        let avgRoll = motionPoints.map(\.roll).reduce(0, +) / Double(motionPoints.count)
        // Yaw wraps at ±π, so use a circular mean instead of an arithmetic
        // mean (which would incorrectly average +π and -π to zero).
        let sinYaw = motionPoints.map { sin($0.yaw) }.reduce(0, +)
        let cosYaw = motionPoints.map { cos($0.yaw) }.reduce(0, +)
        let avgYaw = atan2(sinYaw, cosYaw)

        os_log(.info, log: log, "Created calibration: pitch=%.3f, roll=%.3f, yaw=%.3f", avgPitch, avgRoll, avgYaw)

        return AirPodsCalibrationData(pitch: avgPitch, roll: avgRoll, yaw: avgYaw)
    }

    // MARK: - Monitoring

    func beginMonitoring(with calibration: CalibrationData, intensity: CGFloat, deadZone: CGFloat) {
        guard let airPodsCalibration = calibration as? AirPodsCalibrationData else {
            os_log(.error, log: log, "Invalid calibration data type")
            return
        }

        self.calibrationData = airPodsCalibration
        self.intensity = intensity
        self.deadZone = deadZone
        self.isMonitoring = true
        if sessionNeutralPose == nil {
            beginSessionNeutralPoseCapture()
        }

        os_log(.info, log: log, "Started monitoring with intensity=%.2f, deadZone=%.2f", intensity, deadZone)
    }

    func updateParameters(intensity: CGFloat, deadZone: CGFloat) {
        self.intensity = intensity
        self.deadZone = deadZone
    }

    // MARK: - Posture Evaluation

    private func evaluatePosture(calibration: AirPodsCalibrationData) {
        guard let sessionNeutralPose else { return }
        let sessionCalibration = AirPodsCalibrationData(
            pitch: sessionNeutralPose.pitch,
            roll: calibration.roll,
            yaw: sessionNeutralPose.yaw
        )
        let rawReading = AirPodsPrivacyPoseEvaluator.reading(
            pitch: currentPitch,
            yaw: currentYaw,
            calibration: sessionCalibration,
            deadZone: deadZone
        )
        let reading = privacyPoseFilter.process(rawReading)
        let now = Date()
        if now.timeIntervalSince(lastDiagnosticLogAt) >= 2 {
            let pitchDelta = currentPitch - sessionNeutralPose.pitch
            let yawDelta = atan2(
                sin(currentYaw - sessionNeutralPose.yaw),
                cos(currentYaw - sessionNeutralPose.yaw)
            )
            os_log(
                .debug,
                log: log,
                "AirPods motion rawPitch=%{public}.4f rawYaw=%{public}.4f neutralPitch=%{public}.4f neutralYaw=%{public}.4f deltaPitch=%{public}.4f deltaYaw=%{public}.4f correctionPitch=%{public}.4f correctionYaw=%{public}.4f rotationRate=%{public}.4f rawLookingAway=%{public}@ filteredLookingAway=%{public}@",
                currentPitch,
                currentYaw,
                sessionNeutralPose.pitch,
                sessionNeutralPose.yaw,
                pitchDelta,
                yawDelta,
                adaptiveNeutralTracker?.pitchCorrection ?? 0,
                adaptiveNeutralTracker?.yawCorrection ?? 0,
                currentRotationRateMagnitude,
                String(rawReading.isBadPosture),
                String(reading.isBadPosture)
            )
            lastDiagnosticLogAt = now
        }
        onPostureReading?(reading)
    }

    private func beginSessionNeutralPoseCapture() {
        sessionNeutralPose = nil
        adaptiveNeutralTracker = nil
        privacyPoseFilter.reset()
        sessionNeutralCalibrator.reset()
        // Ignore the first moments while the earbud is still being adjusted.
        neutralCaptureNotBefore = Date().addingTimeInterval(0.6)
    }

    /// Relearns the forward-facing reference for the current in-ear session.
    /// This preserves the original AirPods calibration while correcting the
    /// session-relative Core Motion axes after the earbuds have moved.
    func recenterSessionNeutralPose() {
        beginSessionNeutralPoseCapture()
    }

    /// The four-corner calibration averages to the user's screen-facing pose
    /// in the current Core Motion session.
    func useCalibrationAsSessionNeutralPose(_ calibration: AirPodsCalibrationData) {
        sessionNeutralCalibrator.reset()
        let pose = AirPodsSessionNeutralPose(
            pitch: calibration.pitch,
            yaw: calibration.yaw
        )
        sessionNeutralPose = pose
        adaptiveNeutralTracker = AirPodsAdaptiveNeutralTracker(anchor: pose)
        privacyPoseFilter.reset()
    }
}

// MARK: - CMHeadphoneMotionManagerDelegate

@available(macOS 14.0, *)
extension AirPodsPostureDetector: CMHeadphoneMotionManagerDelegate {
    func headphoneMotionManagerDidConnect(_ manager: CMHeadphoneMotionManager) {
        os_log(.info, log: log, "AirPods connected (in ears)")
        beginSessionNeutralPoseCapture()
        isReceivingMotionData = true
        let callback = onMotionDataAvailabilityChange
        DispatchQueue.main.async {
            callback?(true)
        }
    }

    func headphoneMotionManagerDidDisconnect(_ manager: CMHeadphoneMotionManager) {
        os_log(.info, log: log, "AirPods disconnected (removed from ears)")
        isReceivingMotionData = false
        let callback = onMotionDataAvailabilityChange
        DispatchQueue.main.async {
            callback?(false)
        }
    }
}
