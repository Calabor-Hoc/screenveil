import AppKit
import CoreGraphics
import os.log
import UniformTypeIdentifiers

private let privacyLog = OSLog(subsystem: "com.jzymessi.screenveil", category: "PrivacyRuntime")

extension AppDelegate {
    var isAirPodsProtectionSelected: Bool {
        privacyMode == .airPods
            || (privacyMode == .locked && !privacyLockIsManual && privacyModeBeforeLock == .airPods)
    }

    func startPrivacyRuntime() {
        privacyTimer?.invalidate()
        privacyTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.privacyRuntimeTick()
            }
        }

        // An AirPods availability callback can arrive while the original
        // tracking setup is still finishing. Preserve that established mode
        // instead of obscuring the screen for a second startup grace period.
        if privacyLockIsManual
            || privacyMode == .camera
            || privacyMode == .presentation
            || (privacyMode == .locked && privacyModeBeforeLock == .airPods) {
            syncPrivacyMenuState()
            return
        }
        if airPodsDetector.isConnected {
            enterAirPodsPrivacyMode()
            return
        }

        // The headphone motion manager needs a moment to deliver its first
        // availability callback. Stay privacy-locked during that short window.
        privacyMode = .locked
        privacyLockIsManual = false
        privacyBlurForced = true
        syncPrivacyMenuState()
        let startupDelay: TimeInterval = airPodsDetector.isBluetoothConnected ? 8.0 : 1.2
        DispatchQueue.main.asyncAfter(deadline: .now() + startupDelay) { [weak self] in
            guard let self, self.privacyMode == .locked, !self.privacyLockIsManual else { return }
            self.configurePrivacyRuntimeAfterLaunch()
        }
    }

    func configurePrivacyRuntimeAfterLaunch() {
        guard privacyMode != .presentation, privacyMode != .off else { return }
        if airPodsDetector.isConnected {
            enterAirPodsPrivacyMode()
        } else {
            enterCameraPrivacyMode()
        }
    }

    func handlePrivacyAirPodsConnectionChanged(_ isConnected: Bool) {
        guard !isPrivacyScreenLocked,
              privacyMode != .presentation,
              privacyMode != .off else { return }

        if isConnected {
            // A manual lock must remain manual. An automatic lock caused by
            // removing the AirPods clears as soon as motion data returns.
            guard privacyMode != .locked || !privacyLockIsManual else { return }
            enterAirPodsPrivacyMode()
        } else if privacyMode == .airPods {
            enterPrivacyLock(manual: false)
        }
    }

    func enterAirPodsPrivacyMode() {
        let wasAirPodsMode = privacyMode == .airPods
        if !wasAirPodsMode {
            airPodsRecenterStartedAt = nil
            airPodsRecenterCompletedAt = nil
            airPodsRecenterTimedOut = false
            airPodsMotionStartedAt = Date()
            airPodsMotionRetryCount = 0
            airPodsMotionUnavailable = false
        }
        presentationEndsAt = nil
        cameraDetector.stop()
        privacyMode = .airPods
        privacyLockIsManual = false
        if !wasAirPodsMode { airPodsPrivacyIsLookingAway = false }
        // Stay fail-closed until a stable reference is captured for this
        // specific in-ear session. Core Motion can reset both pitch and yaw.
        privacyBlurForced = !airPodsDetector.hasSessionNeutralPose
        updateBlur()
        syncUIToState()
        if !wasAirPodsMode { startAirPodsPrivacyDetector() }
        os_log(.info, log: privacyLog, "Privacy mode: AirPods")
    }

    private func startAirPodsPrivacyDetector() {
        airPodsDetector.requestAuthorization { [weak self] authorized in
            Task { @MainActor in
                guard let self, self.privacyMode == .airPods else { return }
                guard authorized else {
                    self.enterPrivacyLock(manual: false)
                    return
                }

                self.airPodsDetector.start { [weak self] success, error in
                    Task { @MainActor in
                        guard let self, self.privacyMode == .airPods else { return }
                        guard success else {
                            os_log(.error, log: privacyLog, "AirPods privacy failed: %{public}@", error ?? "unknown error")
                            self.enterPrivacyLock(manual: false)
                            return
                        }

                        // Pitch and yaw are replaced by the fresh session pose in
                        // the detector. Keep the saved calibration when present,
                        // and use a neutral placeholder for first-time users.
                        let calibration = self.airPodsCalibration
                            ?? AirPodsCalibrationData(pitch: 0, roll: 0, yaw: 0)
                        self.airPodsDetector.beginMonitoring(
                            with: calibration,
                            intensity: self.activeIntensity,
                            deadZone: self.activeDeadZone
                        )
                        self.syncPrivacyMenuState()
                    }
                }
            }
        }
    }

    func toggleAirPodsPrivacyMode() {
        if isAirPodsProtectionSelected {
            enterPrivacyOffMode()
        } else {
            enterAirPodsPrivacyMode()
        }
    }

    func recenterAirPodsPrivacyPose() {
        guard isAirPodsProtectionSelected else { return }
        // Recalibration is also the recovery path when an automatic AirPods
        // lock is obscuring the desktop. The calibration window can wait for
        // motion data itself, so a transient `isConnected == false` must not
        // disable this action or leave the targets hidden behind the blur.
        clearBlur()
        // This menu action is the original four-corner calibration, not an
        // automatic snapshot of whichever direction the user faces now.
        startCalibration(for: .airpods)
    }

    func handleAirPodsSessionNeutralPoseReady() {
        guard privacyMode == .airPods else { return }
        if airPodsRecenterStartedAt != nil || airPodsRecenterTimedOut {
            airPodsRecenterCompletedAt = Date()
        }
        airPodsRecenterStartedAt = nil
        airPodsRecenterTimedOut = false
        airPodsMotionUnavailable = false
        privacyBlurForced = false
        airPodsPrivacyIsLookingAway = false
        os_log(.info, log: privacyLog, "AirPods neutral ready; clearing privacy blur")
        updateBlur()
        syncPrivacyMenuState()
    }

    func handleAirPodsPrivacyReading(_ reading: PostureReading) {
        guard privacyMode == .airPods else { return }
        if airPodsPrivacyIsLookingAway != reading.isBadPosture {
            os_log(.info, log: privacyLog, "AirPods pose changed: lookingAway=%{public}@", String(reading.isBadPosture))
        }
        airPodsPrivacyIsLookingAway = reading.isBadPosture
        updateBlur()
        syncPrivacyMenuState()
    }

    func enterPrivacyLock(manual: Bool = true) {
        if privacyMode != .locked {
            privacyModeBeforeLock = privacyMode
        }
        presentationEndsAt = privacyModeBeforeLock == .presentation ? presentationEndsAt : nil
        if cameraDetector.isPrivacyDetectionEnabled {
            cameraDetector.stop()
        }
        privacyMode = .locked
        privacyLockIsManual = manual
        privacyBlurForced = true
        airPodsPrivacyIsLookingAway = false
        updateBlur()
        syncPrivacyMenuState()
        os_log(.info, log: privacyLog, "Privacy mode: locked")
    }

    func togglePrivacyLock() {
        if privacyMode != .locked {
            enterPrivacyLock(manual: true)
            return
        }

        if privacyModeBeforeLock == .off {
            enterPrivacyOffMode()
        } else if privacyLockIsManual,
           privacyModeBeforeLock == .presentation,
           let presentationEndsAt,
           presentationEndsAt > Date() {
            privacyMode = .presentation
            privacyLockIsManual = false
            privacyBlurForced = false
            updateBlur()
            syncPrivacyMenuState()
        } else if airPodsDetector.isConnected {
            enterAirPodsPrivacyMode()
        } else {
            enterCameraPrivacyMode()
        }
    }

    func handlePrivacyShortcut() {
        if privacyMode == .camera && privacyBlurForced {
            // The green camera-use indicator belongs to macOS, not our menu.
            // Make the global shortcut a direct escape from camera blur.
            enterPrivacyOffMode()
        } else {
            togglePrivacyLock()
        }
    }

    func enterCameraPrivacyMode() {
        presentationEndsAt = nil
        privacyMode = .camera
        privacyLockIsManual = false
        // Camera startup and baseline collection are fail-closed.
        privacyBlurForced = true
        updateBlur()
        syncPrivacyMenuState()

        guard !cameraDetector.getAvailableCameras().isEmpty else {
            enterPrivacyOffMode()
            return
        }

        cameraDetector.enablePrivacyDetection()
        cameraDetector.start { [weak self] success, error in
            Task { @MainActor in
                guard let self, self.privacyMode == .camera else { return }
                if !success {
                    os_log(.error, log: privacyLog, "Camera privacy failed: %{public}@", error ?? "unknown error")
                    self.enterPrivacyOffMode()
                }
            }
        }
        os_log(.info, log: privacyLog, "Privacy mode: camera")
    }

    func toggleCameraPrivacyMode() {
        if privacyMode == .camera {
            enterPrivacyOffMode()
        } else {
            enterCameraPrivacyMode()
        }
    }

    func enterPrivacyOffMode() {
        presentationEndsAt = nil
        privacyMode = .off
        privacyLockIsManual = false
        privacyBlurForced = false
        // Stop unconditionally to cancel a start that may still be waiting on
        // camera authorization or the session queue. syncDetectorToState also
        // treats privacy-off as authoritative, so posture tracking cannot
        // reopen the camera later.
        cameraDetector.stop()
        syncDetectorToState()
        clearBlur()
        warningOverlayManager.targetIntensity = 0
        warningOverlayManager.updateWarning()
        syncPrivacyMenuState()
        os_log(.info, log: privacyLog, "Privacy mode: off")
    }

    func handleCameraPrivacyStateChange(_ shouldBlur: Bool) {
        guard privacyMode == .camera else { return }
        privacyBlurForced = shouldBlur
        updateBlur()
        syncPrivacyMenuState()
    }

    func startPresentationMode(minutes: TimeInterval) {
        privacyModeBeforePresentation = privacyMode
        if cameraDetector.isPrivacyDetectionEnabled {
            cameraDetector.stop()
        }
        privacyMode = .presentation
        privacyModeBeforeLock = .presentation
        privacyLockIsManual = false
        presentationEndsAt = Date().addingTimeInterval(minutes * 60)
        privacyBlurForced = false
        updateBlur()
        syncPrivacyMenuState()
        os_log(.info, log: privacyLog, "Privacy mode: presentation for %.0f minutes", minutes)
    }

    func endPresentationMode() {
        presentationEndsAt = nil
        if privacyModeBeforePresentation == .off {
            enterPrivacyOffMode()
        } else if airPodsDetector.isConnected {
            enterAirPodsPrivacyMode()
        } else {
            enterCameraPrivacyMode()
        }
    }

    func privacyHandleScreenLocked() {
        // macOS can emit both screensDidSleep and screenIsLocked for one lock.
        // Capture the pre-lock mode only once or a duplicate event replaces
        // `.off` with `.locked`, causing protection to restart on unlock.
        guard !isPrivacyScreenLocked else { return }
        isPrivacyScreenLocked = true
        privacyModeBeforeScreenLock = privacyMode
        privacyLockWasManualBeforeScreenLock = privacyLockIsManual
        presentationEndsAt = nil
        if cameraDetector.isPrivacyDetectionEnabled {
            cameraDetector.stop()
        }
        privacyMode = .locked
        privacyLockIsManual = false
        privacyBlurForced = false
    }

    func privacyHandleScreenUnlocked() {
        // The matching wake and screenIsUnlocked notifications can also both
        // arrive. Restore once so the second event cannot start protection.
        guard isPrivacyScreenLocked else { return }
        isPrivacyScreenLocked = false
        if privacyModeBeforeScreenLock == .off {
            enterPrivacyOffMode()
        } else if privacyModeBeforeScreenLock == .locked,
           !airPodsDetector.isConnected {
            enterPrivacyLock(manual: privacyLockWasManualBeforeScreenLock)
        } else {
            configurePrivacyRuntimeAfterLaunch()
        }
    }

    func syncPrivacyMenuState() {
        let airPodsProtectionSelected = isAirPodsProtectionSelected
        let isBlurred: Bool
        switch privacyMode {
        case .airPods:
            isBlurred = privacyBlurForced || airPodsPrivacyIsLookingAway
        case .camera, .locked:
            isBlurred = privacyBlurForced
        case .off, .presentation:
            isBlurred = false
        }
        menuBarManager.updatePrivacyMode(
            privacyMode,
            isBlurred: isBlurred,
            presentationEndsAt: presentationEndsAt,
            airPodsProtectionSelected: airPodsProtectionSelected,
            canRecenterAirPods: airPodsProtectionSelected
        )
        if privacyMode == .airPods {
            if airPodsRecenterStartedAt != nil {
                menuBarManager.updateStatus(text: L("status.airPodsRecentering"), icon: .away)
            } else if airPodsMotionUnavailable {
                menuBarManager.updateStatus(text: L("status.airPodsNoMotion"), icon: .away)
            } else if airPodsRecenterTimedOut {
                menuBarManager.updateStatus(text: L("status.airPodsRecenterNoMotion"), icon: .away)
            } else if airPodsDetector.isActive && airPodsDetector.lastMotionSampleAt == nil {
                menuBarManager.updateStatus(text: L("status.airPodsWaiting"), icon: .away)
            } else if airPodsRecenterCompletedAt != nil {
                menuBarManager.updateStatus(text: L("status.airPodsRecenterComplete"), icon: .good)
            }
        }
    }

    private func privacyRuntimeTick() {
        updateBlurApplicationSwitchTimer()

        if privacyMode == .airPods {
            if let startedAt = airPodsMotionStartedAt,
               airPodsDetector.isAuthorized,
               airPodsDetector.isActive,
               airPodsDetector.lastMotionSampleAt == nil,
               Date().timeIntervalSince(startedAt) >= 5 {
                if airPodsMotionRetryCount == 0 {
                    airPodsMotionRetryCount = 1
                    airPodsMotionStartedAt = Date()
                    airPodsDetector.resetMotionSession()
                    startAirPodsPrivacyDetector()
                    os_log(.info, log: privacyLog, "Restarting AirPods motion after no samples")
                } else if !airPodsMotionUnavailable {
                    airPodsMotionUnavailable = true
                    airPodsMotionStartedAt = nil
                    syncPrivacyMenuState()
                    os_log(.error, log: privacyLog, "AirPods motion stream produced no samples after retry")
                }
            }
            if let startedAt = airPodsRecenterStartedAt,
               Date().timeIntervalSince(startedAt) >= 6 {
                airPodsRecenterStartedAt = nil
                airPodsRecenterTimedOut = true
                syncPrivacyMenuState()
            } else if let completedAt = airPodsRecenterCompletedAt,
                      Date().timeIntervalSince(completedAt) >= 3 {
                airPodsRecenterCompletedAt = nil
                syncPrivacyMenuState()
            }
        }

        if privacyMode == .presentation {
            if let presentationEndsAt, presentationEndsAt <= Date() {
                endPresentationMode()
            } else {
                syncPrivacyMenuState()
            }
            return
        }

    }

    func handlePrivacyMenuVisibilityChanged(_ isOpen: Bool) {
        isPrivacyMenuOpen = isOpen
        if isOpen {
            blurApplicationSwitchTimer.reset()
            // The menu is the recovery path for presentation and camera-off
            // actions. Reveal it immediately even when privacy blur is active.
            clearBlur()
            warningOverlayManager.targetIntensity = 0
            warningOverlayManager.updateWarning()
        } else {
            updateBlur()
        }
    }

    func chooseBlurSwitchApplication() -> Bool {
        let panel = NSOpenPanel()
        panel.title = L("settings.blurAppSwitch.chooseTitle")
        panel.message = L("settings.blurAppSwitch.chooseMessage")
        panel.prompt = L("settings.blurAppSwitch.choose")
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return false }
        let bundle = Bundle(url: url)
        guard bundle?.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }

        blurAppPath = url.path
        blurAppBundleIdentifier = bundle?.bundleIdentifier
        blurAppDisplayName = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        blurAppSwitchEnabled = true
        blurApplicationSwitchTimer.reset()
        saveSettings()
        return true
    }

    func updateBlurAppSwitchSettings(enabled: Bool, delay: TimeInterval) {
        blurAppSwitchEnabled = enabled
        blurAppSwitchDelay = max(1, delay)
        blurApplicationSwitchTimer.reset()
        saveSettings()
    }

    private func updateBlurApplicationSwitchTimer() {
        let hasTarget = blurAppBundleIdentifier != nil || blurAppPath != nil
        let isBlurred = blurAppSwitchEnabled
            && hasTarget
            && !isPrivacyMenuOpen
            && privacyMode != .presentation
            && privacyMode != .off
            && privacyBlurConditionIsActive

        if blurApplicationSwitchTimer.update(
            isBlurred: isBlurred,
            delay: blurAppSwitchDelay
        ) {
            activateBlurTargetApplication()
        }
    }

    private var privacyBlurConditionIsActive: Bool {
        switch privacyMode {
        case .airPods:
            return privacyBlurForced || airPodsPrivacyIsLookingAway
        case .camera, .locked:
            return privacyBlurForced
        case .off, .presentation:
            return false
        }
    }

    private func activateBlurTargetApplication() {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        let transitionWindows = NSScreen.screens.map { screen in
            let window = NSWindow(
                contentRect: screen.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isOpaque = false
            window.backgroundColor = .clear
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            window.ignoresMouseEvents = true
            window.hasShadow = false
            window.alphaValue = 0

            let coverView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            coverView.wantsLayer = true
            coverView.layer?.backgroundColor = NSColor(
                calibratedWhite: 0,
                alpha: 1
            ).cgColor
            window.contentView = coverView
            window.orderFrontRegardless()
            return window
        }

        guard !transitionWindows.isEmpty else {
            activateBlurTargetApplicationImmediately()
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = reduceMotion ? 0 : 0.22
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            transitionWindows.forEach { $0.animator().alphaValue = 1 }
        } completionHandler: { [weak self] in
            DispatchQueue.main.async {
                // AppKit can finish an animation before WindowServer has
                // presented its final frame. Commit a fully opaque black frame
                // and leave it on screen briefly before changing applications.
                transitionWindows.forEach {
                    $0.alphaValue = 1
                    $0.contentView?.displayIfNeeded()
                    $0.displayIfNeeded()
                    $0.orderFrontRegardless()
                }
                CATransaction.flush()

                DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                    transitionWindows.forEach { $0.orderFrontRegardless() }
                    self?.activateBlurTargetApplicationImmediately()
                    let minimumRevealDate = Date().addingTimeInterval(reduceMotion ? 0.25 : 0.75)
                    self?.waitForBlurTargetApplicationActivation(
                        deadline: Date().addingTimeInterval(2),
                        minimumRevealDate: minimumRevealDate,
                        coverWindows: transitionWindows
                    ) {
                        // Keep the cover up for a few rendered frames after the
                        // target becomes frontmost, then reveal its blur.
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.20) {
                            transitionWindows.forEach { $0.orderFrontRegardless() }
                            NSAnimationContext.runAnimationGroup { context in
                                context.duration = reduceMotion ? 0 : 0.36
                                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                                transitionWindows.forEach { $0.animator().alphaValue = 0 }
                            } completionHandler: {
                                transitionWindows.forEach { $0.orderOut(nil) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func waitForBlurTargetApplicationActivation(
        deadline: Date,
        minimumRevealDate: Date,
        coverWindows: [NSWindow],
        completion: @escaping () -> Void
    ) {
        coverWindows.forEach {
            $0.alphaValue = 1
            $0.orderFrontRegardless()
        }
        if (blurTargetApplicationIsFrontmost && Date() >= minimumRevealDate)
            || Date() >= deadline {
            completion()
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else {
                completion()
                return
            }
            self.waitForBlurTargetApplicationActivation(
                deadline: deadline,
                minimumRevealDate: minimumRevealDate,
                coverWindows: coverWindows,
                completion: completion
            )
        }
    }

    private var blurTargetApplicationIsFrontmost: Bool {
        let frontmostApplication = NSWorkspace.shared.frontmostApplication
        if let bundleIdentifier = blurAppBundleIdentifier,
           frontmostApplication?.bundleIdentifier == bundleIdentifier {
            return true
        }
        if let path = blurAppPath,
           frontmostApplication?.bundleURL?.standardizedFileURL.path
                == URL(fileURLWithPath: path).standardizedFileURL.path {
            return true
        }
        return false
    }

    private func activateBlurTargetApplicationImmediately() {
        guard let targetURL = blurTargetApplicationURL else { return }

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(
            at: targetURL,
            configuration: configuration,
            completionHandler: nil
        )
    }

    private var blurTargetApplicationURL: URL? {
        if let bundleIdentifier = blurAppBundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return url
        }
        if let path = blurAppPath {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

}
