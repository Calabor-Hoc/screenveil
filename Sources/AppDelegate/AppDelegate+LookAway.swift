import AppKit
import os.log

private let lookAwayLog = OSLog(subsystem: "com.calaborhoc.deskshade", category: "LookAway")

extension AppDelegate {
    var lookAwayCalibrationStatusText: String {
        guard let lookAwayCalibration else { return L("settings.lookAway.notCalibrated") }
        return String(format: L("settings.lookAway.calibrated"), lookAwayCalibration.yawEnterDegrees)
    }

    func beginLookAwayCalibrationUI() {
        guard DisplayMonitor.hasExternalDisplay() else {
            let alert = NSAlert()
            alert.messageText = L("calibration.lookAway.title")
            alert.informativeText = L("settings.mouthGesture.externalDisplayRequired")
            alert.alertStyle = .informational
            alert.runModal()
            return
        }
        lookAwayCalibrationController.show(appDelegate: self)
    }

    func beginLookAwayCalibrationCapture(
        onSample: @escaping (Double, Double, CGFloat) -> Void,
        completion: @escaping (Bool) -> Void
    ) {
        guard DisplayMonitor.hasExternalDisplay(),
              !cameraDetector.getAvailableCameras().isEmpty else {
            completion(false)
            return
        }

        isLookAwayCalibrating = true
        lookAwayCalibrationSampleHandler = onSample
        cameraDetector.onLookAwayCalibrationSample = { [weak self] yaw, pitch, width in
            Task { @MainActor in
                self?.lookAwayCalibrationSampleHandler?(yaw, pitch, width)
            }
        }
        cameraDetector.setLookAwaySampleCollectionEnabled(true)
        cameraDetector.setMouthGesturesEnabled(false)
        clearBlur()
        privacyBlurForced = false
        updateBlur()

        if privacyMode != .camera && !isMouthCalibrating {
            lookAwayCalibrationOwnsCamera = true
        }
        if !cameraDetector.isPrivacyDetectionEnabled {
            cameraDetector.enablePrivacyDetection()
            cameraDetector.applyMouthCalibration(mouthCalibration)
            cameraDetector.applyLookAwayCalibration(lookAwayCalibration)
        }

        cameraDetector.start { [weak self] success, error in
            Task { @MainActor in
                guard let self else {
                    completion(false)
                    return
                }
                if !success {
                    os_log(.error, log: lookAwayLog, "Look-away calibration camera failed: %{public}@", error ?? "unknown")
                    self.isLookAwayCalibrating = false
                    self.lookAwayCalibrationSampleHandler = nil
                    self.lookAwayCalibrationOwnsCamera = false
                    self.cameraDetector.onLookAwayCalibrationSample = nil
                    self.cameraDetector.setLookAwaySampleCollectionEnabled(false)
                    self.cameraDetector.setMouthGesturesEnabled(true)
                    if self.privacyMode == .camera {
                        self.enterPrivacyOffMode()
                    } else if !self.isMouthCalibrating {
                        self.cameraDetector.stop()
                    }
                }
                completion(success)
            }
        }
    }

    func endLookAwayCalibrationCapture() {
        isLookAwayCalibrating = false
        lookAwayCalibrationSampleHandler = nil
        cameraDetector.onLookAwayCalibrationSample = nil
        cameraDetector.setLookAwaySampleCollectionEnabled(false)
        cameraDetector.setMouthGesturesEnabled(true)

        let ownsCamera = lookAwayCalibrationOwnsCamera
        lookAwayCalibrationOwnsCamera = false

        if ownsCamera && privacyMode != .camera && !isMouthCalibrating {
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
            guard let self, self.privacyMode == .camera, !self.isLookAwayCalibrating, !self.isMouthCalibrating else { return }
            self.privacyBlurForced = shouldBlur
            self.updateBlur()
            self.syncPrivacyMenuState()
        }
    }

    func saveLookAwayCalibration(_ result: LookAwayCalibrationResult) {
        lookAwayCalibration = result
        cameraDetector.applyLookAwayCalibration(result)
        cameraDetector.setLookAwaySampleCollectionEnabled(false)
        saveSettings()
        NotificationCenter.default.post(name: .lookAwayCalibrationDidSave, object: nil)
        os_log(
            .info,
            log: lookAwayLog,
            "Saved look-away calibration yaw enter %.3f rad",
            result.yawEnter
        )
    }
}
