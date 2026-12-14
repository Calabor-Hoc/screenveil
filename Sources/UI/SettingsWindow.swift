import AppKit
import Combine
import ServiceManagement
import SwiftUI

@MainActor
struct SettingsView: View {
    let appDelegate: AppDelegate

    @State private var selectedCameraID: String
    @State private var availableCameras: [(id: String, name: String)]
    @State private var showInDock: Bool
    @State private var useCompatibilityMode: Bool
    @State private var useFullScreenOverlay: Bool
    @State private var launchAtLogin: Bool
    @State private var appAppearance: AppAppearance
    #if !APP_STORE && !NO_UPDATER
    @State private var autoCheckForUpdates: Bool
    #endif
    @State private var toggleShortcutEnabled: Bool
    @State private var toggleShortcut: KeyboardShortcut
    @State private var blurAppSwitchEnabled: Bool
    @State private var blurAppSwitchDelay: Double
    @State private var blurAppDisplayName: String
    @State private var mouthAction: MouthAction
    @State private var mouthAppDisplayName: String
    @State private var decoyImageDisplayName: String
    @State private var decoyDismissMethod: DecoyDismissMethod
    @State private var mouthCalibrationSummary: String
    @State private var lookAwayCalibrationSummary: String

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        let cameras = appDelegate.cameraDetector.getAvailableCameras()
        let cameraList = cameras.map { (id: $0.uniqueID, name: $0.localizedName) }
        _selectedCameraID = State(initialValue: appDelegate.selectedCameraID ?? cameras.first?.uniqueID ?? "")
        _availableCameras = State(initialValue: cameraList)
        _showInDock = State(initialValue: appDelegate.showInDock)
        _useCompatibilityMode = State(initialValue: appDelegate.useCompatibilityMode)
        _useFullScreenOverlay = State(initialValue: appDelegate.useFullScreenOverlay)
        _launchAtLogin = State(initialValue: SMAppService.mainApp.status == .enabled)
        _appAppearance = State(initialValue: appDelegate.appAppearance)
        #if !APP_STORE && !NO_UPDATER
        _autoCheckForUpdates = State(initialValue: appDelegate.updaterManager?.automaticallyChecksForUpdates ?? false)
        #endif
        _toggleShortcutEnabled = State(initialValue: appDelegate.toggleShortcutEnabled)
        _toggleShortcut = State(initialValue: appDelegate.toggleShortcut)
        _blurAppSwitchEnabled = State(initialValue: appDelegate.blurAppSwitchEnabled)
        _blurAppSwitchDelay = State(initialValue: appDelegate.blurAppSwitchDelay)
        _blurAppDisplayName = State(initialValue: appDelegate.blurAppDisplayName ?? L("settings.blurAppSwitch.noApp"))
        _mouthAction = State(initialValue: appDelegate.mouthAction)
        _mouthAppDisplayName = State(initialValue: appDelegate.mouthAppDisplayName ?? L("settings.mouthGesture.noApp"))
        _decoyImageDisplayName = State(initialValue: appDelegate.decoyImageDisplayName ?? L("settings.mouthGesture.noImage"))
        _decoyDismissMethod = State(initialValue: appDelegate.decoyDismissMethod)
        _mouthCalibrationSummary = State(initialValue: appDelegate.mouthCalibrationStatusText)
        _lookAwayCalibrationSummary = State(initialValue: appDelegate.lookAwayCalibrationStatusText)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(spacing: 10) {
                    privacyProtectionCard
                    mouthGestureCard
                    blurAppSwitchCard
                    behaviorCard
                }
            }
            .frame(width: 448, height: 640)
        }
        .padding(16)
        .frame(width: 480)
        .onReceive(NotificationCenter.default.publisher(for: .mouthCalibrationDidSave)) { _ in
            mouthCalibrationSummary = appDelegate.mouthCalibrationStatusText
        }
        .onReceive(NotificationCenter.default.publisher(for: .lookAwayCalibrationDidSave)) { _ in
            lookAwayCalibrationSummary = appDelegate.lookAwayCalibrationStatusText
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let appIcon = NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: appIcon)
                    .resizable()
                    .frame(width: 28, height: 28)
            }
            Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? AppIdentity.name)
                .font(.system(size: 15, weight: .semibold))
            Spacer()
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
                Text("v\(version)")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.05)))
            }
        }
        .padding(.bottom, 12)
    }

    private var privacyProtectionCard: some View {
        SettingsCard(
            icon: "eye.slash.fill",
            title: L("settings.privacyProtection"),
            helpText: L("settings.privacyProtection.help")
        ) {
            HStack(spacing: 8) {
                Text(L("trackingSource.camera"))
                    .font(.system(size: 11))
                Spacer()
                if availableCameras.isEmpty {
                    Text(L("settings.noCameras"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                } else {
                    Picker("", selection: $selectedCameraID) {
                        ForEach(availableCameras, id: \.id) { camera in
                            Text(camera.name).tag(camera.id)
                        }
                    }
                    .labelsHidden()
                    .frame(minWidth: 180, maxWidth: 260)
                    .onChange(of: selectedCameraID) { newValue in
                        guard newValue != appDelegate.selectedCameraID else { return }
                        appDelegate.selectedCameraID = newValue
                        appDelegate.saveSettings()
                        if appDelegate.privacyMode == .camera {
                            appDelegate.restartCamera()
                        }
                    }
                }
            }
            Text(L("settings.privacyProtection.detail"))
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(lookAwayCalibrationSummary)
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Button(appDelegate.lookAwayCalibration == nil
                ? L("settings.lookAway.calibrate")
                : L("settings.lookAway.recalibrate")) {
                appDelegate.beginLookAwayCalibrationUI()
            }
            Text(L("settings.lookAway.detail"))
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var mouthGestureCard: some View {
        SettingsCard(
            icon: "mouth",
            title: L("settings.mouthGesture"),
            helpText: L("settings.mouthGesture.help")
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("settings.mouthGesture.detail"))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(mouthCalibrationSummary)
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)

                Button(appDelegate.mouthCalibration == nil
                    ? L("settings.mouthGesture.calibrate")
                    : L("settings.mouthGesture.recalibrate")) {
                    appDelegate.beginMouthCalibrationUI()
                }

                Picker(L("settings.mouthGesture.action"), selection: $mouthAction) {
                    ForEach(MouthAction.allCases, id: \.self) { action in
                        Text(action.displayName).tag(action)
                    }
                }
                .onChange(of: mouthAction) { newValue in
                    appDelegate.updateMouthGestureSettings(action: newValue, dismissMethod: decoyDismissMethod)
                }

                if mouthAction == .switchApplication {
                    HStack(spacing: 8) {
                        Text(L("settings.mouthGesture.target"))
                            .font(.system(size: 11))
                        Spacer()
                        Button {
                            if appDelegate.chooseMouthSwitchApplication() {
                                mouthAppDisplayName = appDelegate.mouthAppDisplayName ?? L("settings.mouthGesture.noApp")
                                mouthAction = appDelegate.mouthAction
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "app.dashed")
                                Text(mouthAppDisplayName).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: 220)
                    }
                } else {
                    HStack(spacing: 8) {
                        Text(L("settings.mouthGesture.image"))
                            .font(.system(size: 11))
                        Spacer()
                        Button {
                            if appDelegate.chooseDecoyImageFile() {
                                decoyImageDisplayName = appDelegate.decoyImageDisplayName ?? L("settings.mouthGesture.noImage")
                                mouthAction = appDelegate.mouthAction
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "photo")
                                Text(decoyImageDisplayName).lineLimit(1)
                            }
                        }
                        .frame(maxWidth: 220)
                    }

                    Picker(L("settings.mouthGesture.dismiss"), selection: $decoyDismissMethod) {
                        ForEach(DecoyDismissMethod.allCases, id: \.self) { method in
                            Text(method.displayName).tag(method)
                        }
                    }
                    .onChange(of: decoyDismissMethod) { newValue in
                        appDelegate.updateMouthGestureSettings(action: mouthAction, dismissMethod: newValue)
                    }

                    Text(L("settings.mouthGesture.dismissHelp"))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var blurAppSwitchCard: some View {
        SettingsCard(
            icon: "arrow.right.app",
            title: L("settings.blurAppSwitch"),
            helpText: L("settings.blurAppSwitch.help")
        ) {
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    CompactToggle(
                        title: L("settings.blurAppSwitch.enabled"),
                        helpText: L("settings.blurAppSwitch.enabledHelp"),
                        isOn: $blurAppSwitchEnabled
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: blurAppSwitchEnabled) { newValue in
                        if newValue, appDelegate.blurAppPath == nil,
                           appDelegate.blurAppBundleIdentifier == nil {
                            if appDelegate.chooseBlurSwitchApplication() {
                                blurAppDisplayName = appDelegate.blurAppDisplayName ?? L("settings.blurAppSwitch.noApp")
                            } else {
                                blurAppSwitchEnabled = false
                            }
                        }
                        appDelegate.updateBlurAppSwitchSettings(
                            enabled: blurAppSwitchEnabled,
                            delay: blurAppSwitchDelay
                        )
                    }

                    Picker(L("settings.blurAppSwitch.delay"), selection: $blurAppSwitchDelay) {
                        ForEach([5.0, 10.0, 15.0, 30.0, 60.0], id: \.self) { seconds in
                            Text(String(format: L("settings.blurAppSwitch.seconds"), Int(seconds)))
                                .tag(seconds)
                        }
                    }
                    .frame(width: 145)
                    .onChange(of: blurAppSwitchDelay) { newValue in
                        appDelegate.updateBlurAppSwitchSettings(
                            enabled: blurAppSwitchEnabled,
                            delay: newValue
                        )
                    }
                }

                HStack(spacing: 8) {
                    Text(L("settings.blurAppSwitch.target"))
                        .font(.system(size: 11))
                    Spacer()
                    Button {
                        if appDelegate.chooseBlurSwitchApplication() {
                            blurAppDisplayName = appDelegate.blurAppDisplayName ?? L("settings.blurAppSwitch.noApp")
                            blurAppSwitchEnabled = true
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "app.dashed")
                            Text(blurAppDisplayName).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: 220)
                }
            }
        }
    }

    private var behaviorCard: some View {
        SettingsCard(icon: "switch.2", title: L("settings.section.behavior")) {
            CompactSegmentedPicker(
                selection: Binding(
                    get: { appAppearance },
                    set: { newValue in
                        appDelegate.appAppearance = newValue
                        appDelegate.saveSettings()
                        appDelegate.applyAppearance()
                        appAppearance = newValue
                    }
                ),
                options: AppAppearance.allCases.map { ($0, $0.displayName) }
            )
            .frame(width: 170)
            .help(L("settings.appearance"))
        } content: {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    CompactToggle(
                        title: L("settings.launchAtLogin"),
                        helpText: L("settings.launchAtLogin.help"),
                        isOn: $launchAtLogin
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: launchAtLogin) { newValue in
                        do {
                            if newValue { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }

                    CompactToggle(
                        title: L("settings.showInDock"),
                        helpText: L("settings.showInDock.help"),
                        isOn: $showInDock
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: showInDock) { newValue in
                        appDelegate.showInDock = newValue
                        appDelegate.saveSettings()
                        NSApp.setActivationPolicy(newValue ? .regular : .accessory)
                        DispatchQueue.main.async {
                            appDelegate.settingsWindowController.window?.makeKeyAndOrderFront(nil)
                            NSApp.activate(ignoringOtherApps: true)
                        }
                    }
                }

                #if !APP_STORE && !NO_UPDATER
                HStack(spacing: 0) {
                    CompactToggle(
                        title: L("settings.autoUpdates"),
                        helpText: L("settings.autoUpdates.help"),
                        isOn: $autoCheckForUpdates
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: autoCheckForUpdates) { newValue in
                        appDelegate.updaterManager?.automaticallyChecksForUpdates = newValue
                    }

                    CompactToggle(
                        title: L("settings.compatibilityMode"),
                        helpText: L("settings.compatibilityMode.help"),
                        isOn: $useCompatibilityMode
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: useCompatibilityMode) { newValue in
                        appDelegate.useCompatibilityMode = newValue
                        appDelegate.saveSettings()
                        appDelegate.clearBlur()
                    }
                }
                #endif

                HStack(spacing: 0) {
                    CompactToggle(
                        title: L("settings.fullScreenOverlay"),
                        helpText: L("settings.fullScreenOverlay.help"),
                        isOn: $useFullScreenOverlay
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: useFullScreenOverlay) { newValue in
                        appDelegate.useFullScreenOverlay = newValue
                        appDelegate.saveSettings()
                        appDelegate.rebuildOverlayWindows()
                    }
                    Spacer().frame(maxWidth: .infinity)
                }

                CompactShortcutRecorder(
                    shortcut: $toggleShortcut,
                    isEnabled: $toggleShortcutEnabled,
                    onShortcutChange: {
                        appDelegate.toggleShortcutEnabled = toggleShortcutEnabled
                        appDelegate.toggleShortcut = toggleShortcut
                        appDelegate.saveSettings()
                        appDelegate.updateGlobalKeyMonitor()
                    }
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
