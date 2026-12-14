import AppKit
import os.log
import UniformTypeIdentifiers

private let mouthLog = OSLog(subsystem: "com.jzymessi.screenveil", category: "MouthGesture")

extension AppDelegate {
    var mouthCalibrationStatusText: String {
        guard let mouthCalibration else { return L("settings.mouthGesture.notCalibrated") }
        return String(format: L("settings.mouthGesture.calibrated"), mouthCalibration.enterThreshold)
    }

    func beginMouthCalibrationUI() {
        guard DisplayMonitor.hasExternalDisplay() else {
            presentMouthNotice(L("settings.mouthGesture.externalDisplayRequired"))
            return
        }
        mouthCalibrationController.show(appDelegate: self)
    }

    func beginMouthCalibrationCapture(
        onSample: @escaping (Double, CGFloat) -> Void,
        completion: @escaping (Bool) -> Void
    ) {
        guard DisplayMonitor.hasExternalDisplay(),
              !cameraDetector.getAvailableCameras().isEmpty else {
            completion(false)
            return
        }

        isMouthCalibrating = true
        mouthCalibrationSampleHandler = onSample
        cameraDetector.onMouthCalibrationSample = { [weak self] openness, width in
            Task { @MainActor in
                self?.mouthCalibrationSampleHandler?(openness, width)
            }
        }
        cameraDetector.setMouthSampleCollectionEnabled(true)
        cameraDetector.setMouthGesturesEnabled(false)
        clearBlur()
        privacyBlurForced = false
        updateBlur()

        if privacyMode != .camera && !isLookAwayCalibrating {
            mouthCalibrationOwnsCamera = true
        }

        if !cameraDetector.isPrivacyDetectionEnabled {
            cameraDetector.enablePrivacyDetection()
            cameraDetector.applyMouthCalibration(mouthCalibration)
        }

        cameraDetector.start { [weak self] success, error in
            Task { @MainActor in
                guard let self else {
                    completion(false)
                    return
                }
                if !success {
                    os_log(.error, log: mouthLog, "Mouth calibration camera failed: %{public}@", error ?? "unknown")
                    self.isMouthCalibrating = false
                    self.mouthCalibrationSampleHandler = nil
                    self.mouthCalibrationOwnsCamera = false
                    self.cameraDetector.onMouthCalibrationSample = nil
                    self.cameraDetector.setMouthSampleCollectionEnabled(false)
                    self.cameraDetector.setMouthGesturesEnabled(true)
                    if self.privacyMode == .camera {
                        self.enterPrivacyOffMode()
                    } else {
                        self.cameraDetector.stop()
                    }
                }
                completion(success)
            }
        }
    }

    func endMouthCalibrationCapture() {
        isMouthCalibrating = false
        mouthCalibrationSampleHandler = nil
        cameraDetector.onMouthCalibrationSample = nil
        cameraDetector.setMouthSampleCollectionEnabled(false)
        cameraDetector.setMouthGesturesEnabled(true)

        let ownsCamera = mouthCalibrationOwnsCamera
        mouthCalibrationOwnsCamera = false

        if ownsCamera && privacyMode != .camera && !isLookAwayCalibrating {
            cameraDetector.stop()
            return
        }

        guard privacyMode == .camera else { return }
        guard DisplayMonitor.hasExternalDisplay() else {
            cameraDetector.stop()
            privacyBlurForced = false
            updateBlur()
            syncPrivacyMenuState()
            return
        }

        cameraDetector.currentPrivacyShouldBlur { [weak self] shouldBlur in
            guard let self, self.privacyMode == .camera, !self.isMouthCalibrating else { return }
            self.privacyBlurForced = shouldBlur
            self.updateBlur()
            self.syncPrivacyMenuState()
        }
    }

    func saveMouthCalibration(_ result: MouthCalibrationResult) {
        mouthCalibration = result
        cameraDetector.applyMouthCalibration(result)
        cameraDetector.setMouthSampleCollectionEnabled(false)
        saveSettings()
        NotificationCenter.default.post(name: .mouthCalibrationDidSave, object: nil)
        os_log(
            .info,
            log: mouthLog,
            "Saved mouth calibration threshold %.3f near-face width %.3f",
            result.enterThreshold,
            result.nearFaceWidth
        )
    }

    func performMouthGesture() {
        guard privacyMode == .camera,
              !isMouthCalibrating,
              !isPrivacyMenuOpen,
              mouthCalibration != nil,
              DisplayMonitor.hasExternalDisplay() else { return }

        switch mouthAction {
        case .switchApplication:
            activateMouthTargetImmediately()
        case .decoyImage:
            presentDecoyImage()
        }
    }

    func chooseMouthSwitchApplication() -> Bool {
        let panel = NSOpenPanel()
        panel.title = L("settings.mouthGesture.chooseAppTitle")
        panel.message = L("settings.mouthGesture.chooseAppMessage")
        panel.prompt = L("settings.blurAppSwitch.choose")
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return false }
        let bundle = Bundle(url: url)
        guard bundle?.bundleIdentifier != Bundle.main.bundleIdentifier else { return false }

        mouthAppPath = url.path
        mouthAppBundleIdentifier = bundle?.bundleIdentifier
        mouthAppDisplayName = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        mouthAction = .switchApplication
        saveSettings()
        return true
    }

    func chooseDecoyImageFile() -> Bool {
        let panel = NSOpenPanel()
        panel.title = L("settings.mouthGesture.chooseImageTitle")
        panel.message = L("settings.mouthGesture.chooseImageMessage")
        panel.prompt = L("settings.mouthGesture.chooseImage")
        panel.allowedContentTypes = [.png, .jpeg, .heic, .gif, .tiff, .bmp]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false

        guard panel.runModal() == .OK, let url = panel.url else { return false }
        decoyImagePath = url.path
        decoyImageDisplayName = FileManager.default.displayName(atPath: url.path)
        decoyImageBookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        mouthAction = .decoyImage
        saveSettings()
        return true
    }

    func updateMouthGestureSettings(action: MouthAction, dismissMethod: DecoyDismissMethod) {
        mouthAction = action
        decoyDismissMethod = dismissMethod
        saveSettings()
    }

    func dismissDecoyImage() {
        decoyImageOverlay.dismiss()
    }

    func refreshCameraFaceRecognitionForDisplays() {
        decoyImageOverlay.relayoutIfNeeded()

        guard DisplayMonitor.hasExternalDisplay() else {
            if isMouthCalibrating {
                endMouthCalibrationCapture()
            }
            if privacyMode == .camera {
                cameraDetector.stop()
                privacyBlurForced = false
                updateBlur()
                syncPrivacyMenuState()
            }
            return
        }

        guard privacyMode == .camera, !isMouthCalibrating else { return }
        guard !cameraDetector.isPrivacyDetectionEnabled || !cameraDetector.isActive else {
            syncPrivacyMenuState()
            return
        }

        privacyBlurForced = true
        updateBlur()
        syncPrivacyMenuState()
        cameraDetector.enablePrivacyDetection()
        cameraDetector.applyMouthCalibration(mouthCalibration)
        cameraDetector.start { [weak self] success, error in
            Task { @MainActor in
                guard let self, self.privacyMode == .camera else { return }
                if !success {
                    os_log(.error, log: mouthLog, "Camera face recognition failed: %{public}@", error ?? "unknown")
                    self.enterPrivacyOffMode()
                } else {
                    self.syncPrivacyMenuState()
                }
            }
        }
    }

    private func presentDecoyImage() {
        guard !decoyImageOverlay.isVisible else { return }
        guard let image = loadDecoyImage() else {
            os_log(.error, log: mouthLog, "Decoy image is not available")
            return
        }
        decoyImageOverlay.show(image: image, dismissMethod: decoyDismissMethod)
    }

    private func loadDecoyImage() -> NSImage? {
        guard let url = resolveDecoyImageURL() else { return nil }
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }
        guard let image = NSImage(contentsOf: url), image.isValid, image.size.width > 0 else { return nil }
        return image
    }

    private func resolveDecoyImageURL() -> URL? {
        if let bookmark = decoyImageBookmark {
            var stale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmark,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &stale
            ) {
                return url
            }
        }
        if let path = decoyImagePath {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.fileExists(atPath: path) {
                return url
            }
        }
        return nil
    }

    private func activateMouthTargetImmediately() {
        guard let targetURL = mouthTargetApplicationURL else {
            os_log(.error, log: mouthLog, "Mouth gesture has no target application")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        configuration.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: targetURL, configuration: configuration, completionHandler: nil)
    }

    private var mouthTargetApplicationURL: URL? {
        if let bundleIdentifier = mouthAppBundleIdentifier,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) {
            return url
        }
        if let path = mouthAppPath {
            return URL(fileURLWithPath: path)
        }
        return nil
    }

    private func presentMouthNotice(_ message: String) {
        let alert = NSAlert()
        alert.messageText = L("calibration.mouth.title")
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.runModal()
    }
}
