import AppKit
import Foundation

extension AppDelegate {
    // MARK: - Global Keyboard Shortcut

    func updateGlobalKeyMonitor() {
        hotkeyManager.isEnabled = toggleShortcutEnabled
        hotkeyManager.shortcut = toggleShortcut
        menuBarManager.updateShortcut(enabled: toggleShortcutEnabled, shortcut: toggleShortcut)
    }

    // MARK: - Persistence

    func saveSettings() {
        let defaults = UserDefaults.standard
        defaults.set(useCompatibilityMode, forKey: SettingsKeys.useCompatibilityMode)
        defaults.set(appAppearance.rawValue, forKey: SettingsKeys.appAppearance)
        defaults.set(blurWhenAway, forKey: SettingsKeys.blurWhenAway)
        defaults.set(showInDock, forKey: SettingsKeys.showInDock)
        defaults.set(pauseOnTheGo, forKey: SettingsKeys.pauseOnTheGo)
        defaults.set(pauseOnBattery, forKey: SettingsKeys.pauseOnBattery)
        defaults.set(useFullScreenOverlay, forKey: SettingsKeys.useFullScreenOverlay)
        defaults.set(toggleShortcutEnabled, forKey: SettingsKeys.toggleShortcutEnabled)
        defaults.set(Int(toggleShortcut.keyCode), forKey: SettingsKeys.toggleShortcutKeyCode)
        defaults.set(Int(toggleShortcut.modifiers.rawValue), forKey: SettingsKeys.toggleShortcutModifiers)
        defaults.set(blurAppSwitchEnabled, forKey: SettingsKeys.blurAppSwitchEnabled)
        defaults.set(blurAppSwitchDelay, forKey: SettingsKeys.blurAppSwitchDelay)
        defaults.set(blurAppBundleIdentifier, forKey: SettingsKeys.blurAppBundleIdentifier)
        defaults.set(blurAppPath, forKey: SettingsKeys.blurAppPath)
        defaults.set(blurAppDisplayName, forKey: SettingsKeys.blurAppDisplayName)
        if let mouthCalibration, let data = try? JSONEncoder().encode(mouthCalibration) {
            defaults.set(data, forKey: SettingsKeys.mouthCalibration)
        } else {
            defaults.removeObject(forKey: SettingsKeys.mouthCalibration)
        }
        defaults.set(mouthAction.rawValue, forKey: SettingsKeys.mouthAction)
        defaults.set(mouthAppBundleIdentifier, forKey: SettingsKeys.mouthAppBundleIdentifier)
        defaults.set(mouthAppPath, forKey: SettingsKeys.mouthAppPath)
        defaults.set(mouthAppDisplayName, forKey: SettingsKeys.mouthAppDisplayName)
        defaults.set(decoyImagePath, forKey: SettingsKeys.decoyImagePath)
        defaults.set(decoyImageBookmark, forKey: SettingsKeys.decoyImageBookmark)
        defaults.set(decoyImageDisplayName, forKey: SettingsKeys.decoyImageDisplayName)
        defaults.set(decoyDismissMethod.rawValue, forKey: SettingsKeys.decoyDismissMethod)
        if let lookAwayCalibration, let data = try? JSONEncoder().encode(lookAwayCalibration) {
            defaults.set(data, forKey: SettingsKeys.lookAwayCalibration)
        } else {
            defaults.removeObject(forKey: SettingsKeys.lookAwayCalibration)
        }
        if let cameraID = selectedCameraID {
            defaults.set(cameraID, forKey: SettingsKeys.lastCameraID)
        }
        defaults.set(trackingSource.rawValue, forKey: SettingsKeys.trackingSource)
        defaults.set(trackingStore.withState { $0.trackingMode.rawValue }, forKey: SettingsKeys.trackingMode)
        defaults.set(trackingStore.withState { $0.preferredSource.rawValue }, forKey: SettingsKeys.preferredSource)
        defaults.set(trackingStore.withState { $0.autoReturnEnabled }, forKey: SettingsKeys.autoReturnEnabled)
        if let airPodsCalibration = airPodsCalibration,
           let data = try? JSONEncoder().encode(airPodsCalibration) {
            defaults.set(data, forKey: SettingsKeys.airPodsCalibration)
        }
    }

    func loadSettings() {
        let defaults = UserDefaults.standard
        SettingsMigrations.migrateLegacyKeysIfNeeded(userDefaults: defaults)
        settingsProfileManager.loadProfiles()
        applyActiveSettingsProfile()

        useCompatibilityMode = defaults.bool(forKey: SettingsKeys.useCompatibilityMode)
        if let appearanceString = defaults.string(forKey: SettingsKeys.appAppearance),
           let appearance = AppAppearance(rawValue: appearanceString) {
            appAppearance = appearance
        }
        blurWhenAway = defaults.bool(forKey: SettingsKeys.blurWhenAway)
        showInDock = defaults.bool(forKey: SettingsKeys.showInDock)
        pauseOnTheGo = defaults.bool(forKey: SettingsKeys.pauseOnTheGo)
        if defaults.object(forKey: SettingsKeys.pauseOnBattery) != nil {
            applyTrackingAction(.setPauseOnBatteryEnabled(defaults.bool(forKey: SettingsKeys.pauseOnBattery)))
        }
        useFullScreenOverlay = defaults.bool(forKey: SettingsKeys.useFullScreenOverlay)
        cameraDetector.selectedCameraID = defaults.string(forKey: SettingsKeys.lastCameraID)
        if let sourceString = defaults.string(forKey: SettingsKeys.trackingSource),
           let source = TrackingSource(rawValue: sourceString) {
            trackingSource = source
        }
        if let modeString = defaults.string(forKey: SettingsKeys.trackingMode),
           let mode = TrackingMode(rawValue: modeString) {
            applyTrackingAction(.setTrackingMode(mode))
        }
        if let prefString = defaults.string(forKey: SettingsKeys.preferredSource),
           let pref = TrackingSource(rawValue: prefString) {
            applyTrackingAction(.setPreferredSource(pref))
        }
        if defaults.object(forKey: SettingsKeys.autoReturnEnabled) != nil {
            applyTrackingAction(.setAutoReturnEnabled(defaults.bool(forKey: SettingsKeys.autoReturnEnabled)))
        }
        if let data = defaults.data(forKey: SettingsKeys.airPodsCalibration),
           let calibration = try? JSONDecoder().decode(AirPodsCalibrationData.self, from: data) {
            airPodsCalibration = calibration
        }
        if defaults.object(forKey: SettingsKeys.toggleShortcutEnabled) != nil {
            toggleShortcutEnabled = defaults.bool(forKey: SettingsKeys.toggleShortcutEnabled)
        }
        if defaults.object(forKey: SettingsKeys.toggleShortcutKeyCode) != nil {
            let keyCode = UInt16(defaults.integer(forKey: SettingsKeys.toggleShortcutKeyCode))
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(defaults.integer(forKey: SettingsKeys.toggleShortcutModifiers)))
            toggleShortcut = KeyboardShortcut(keyCode: keyCode, modifiers: modifiers)
        }
        blurAppSwitchEnabled = defaults.bool(forKey: SettingsKeys.blurAppSwitchEnabled)
        if defaults.object(forKey: SettingsKeys.blurAppSwitchDelay) != nil {
            blurAppSwitchDelay = max(1, defaults.double(forKey: SettingsKeys.blurAppSwitchDelay))
        }
        blurAppBundleIdentifier = defaults.string(forKey: SettingsKeys.blurAppBundleIdentifier)
        blurAppPath = defaults.string(forKey: SettingsKeys.blurAppPath)
        blurAppDisplayName = defaults.string(forKey: SettingsKeys.blurAppDisplayName)
        if let data = defaults.data(forKey: SettingsKeys.mouthCalibration),
           let calibration = try? JSONDecoder().decode(MouthCalibrationResult.self, from: data) {
            mouthCalibration = calibration
        }
        if let action = defaults.string(forKey: SettingsKeys.mouthAction).flatMap(MouthAction.init(rawValue:)) {
            mouthAction = action
        }
        mouthAppBundleIdentifier = defaults.string(forKey: SettingsKeys.mouthAppBundleIdentifier)
        mouthAppPath = defaults.string(forKey: SettingsKeys.mouthAppPath)
        mouthAppDisplayName = defaults.string(forKey: SettingsKeys.mouthAppDisplayName)
        decoyImagePath = defaults.string(forKey: SettingsKeys.decoyImagePath)
        decoyImageBookmark = defaults.data(forKey: SettingsKeys.decoyImageBookmark)
        decoyImageDisplayName = defaults.string(forKey: SettingsKeys.decoyImageDisplayName)
        if let method = defaults.string(forKey: SettingsKeys.decoyDismissMethod).flatMap(DecoyDismissMethod.init(rawValue:)) {
            decoyDismissMethod = method
        }
        if let data = defaults.data(forKey: SettingsKeys.lookAwayCalibration),
           let calibration = try? JSONDecoder().decode(LookAwayCalibrationResult.self, from: data) {
            lookAwayCalibration = calibration
        }
    }

    func saveProfile(forKey key: String, data: ProfileData) {
        let defaults = UserDefaults.standard
        var profiles = defaults.dictionary(forKey: SettingsKeys.profiles) as? [String: Data] ?? [:]

        if let encoded = try? JSONEncoder().encode(data) {
            profiles[key] = encoded
            defaults.set(profiles, forKey: SettingsKeys.profiles)
        }
    }

    func loadProfile(forKey key: String) -> ProfileData? {
        let defaults = UserDefaults.standard
        guard let profiles = defaults.dictionary(forKey: SettingsKeys.profiles) as? [String: Data],
              let data = profiles[key] else {
            return nil
        }

        return try? JSONDecoder().decode(ProfileData.self, from: data)
    }
}
