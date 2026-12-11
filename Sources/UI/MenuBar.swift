import AppKit

// MARK: - Menu Bar Manager

@MainActor
final class MenuBarManager: NSObject, NSMenuDelegate {
    static let afdianSupportURL = URL(string: "https://afdian.com/a/Leo_xiyuan")!
    static let koFiSupportURL = URL(string: "https://ko-fi.com/leo_xiyuan")!
    private(set) var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private var enabledMenuItem: NSMenuItem?
    private var privacyLockMenuItem: NSMenuItem!
    private var airPodsPrivacyMenuItem: NSMenuItem!
    private var recenterAirPodsMenuItem: NSMenuItem!
    private var cameraPrivacyMenuItem: NSMenuItem!
    private var dismissDecoyMenuItem: NSMenuItem!
    private var presentationMenuItem: NSMenuItem!
    private var endPresentationMenuItem: NSMenuItem!
    private var recalibrateMenuItem: NSMenuItem?
    private var privacyShortcutEnabled = false
    private var privacyShortcut = KeyboardShortcut.defaultShortcut
    private var cameraIsBlurred = false

    // Callbacks
    var onToggleEnabled: (() -> Void)?
    var onTogglePrivacyLock: (() -> Void)?
    var onUseAirPodsPrivacy: (() -> Void)?
    var onRecenterAirPods: (() -> Void)?
    var onUseCameraPrivacy: (() -> Void)?
    var onDismissDecoyImage: (() -> Void)?
    var onStartPresentation: ((TimeInterval) -> Void)?
    var onEndPresentation: (() -> Void)?
    var onMenuVisibilityChanged: ((Bool) -> Void)?
    var onRecalibrate: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onQuit: (() -> Void)?
    #if !APP_STORE && !NO_UPDATER
    var onCheckForUpdates: (() -> Void)?
    #endif

    func setup() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        if let button = statusItem.button {
            button.image = MenuBarIcon.good.image
        }

        statusItem.menu = makeMenu()
    }

    /// Builds the status menu and retains its mutable items. Separate from
    /// `setup()` because NSMenu needs no window server connection, so
    /// headless tests can build the menu and exercise the update methods.
    @discardableResult
    func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        // Several actions are available only in specific privacy modes.
        // AppKit's automatic validation otherwise re-enables items that we
        // explicitly disabled when the menu opens.
        menu.autoenablesItems = false

        // Status
        statusMenuItem = NSMenuItem(title: L("menu.status.starting"), action: nil, keyEquivalent: "")
        statusMenuItem.isEnabled = false
        menu.addItem(statusMenuItem)

        menu.addItem(NSMenuItem.separator())

        privacyLockMenuItem = NSMenuItem(title: L("menu.privacyLock"), action: #selector(handleTogglePrivacyLock), keyEquivalent: "")
        privacyLockMenuItem.target = self
        privacyLockMenuItem.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: L("menu.privacyLock"))
        menu.addItem(privacyLockMenuItem)

        airPodsPrivacyMenuItem = NSMenuItem(title: L("menu.useAirPodsPrivacy"), action: #selector(handleUseAirPodsPrivacy), keyEquivalent: "")
        airPodsPrivacyMenuItem.target = self
        airPodsPrivacyMenuItem.image = NSImage(systemSymbolName: "airpods", accessibilityDescription: L("menu.useAirPodsPrivacy"))
        menu.addItem(airPodsPrivacyMenuItem)

        recenterAirPodsMenuItem = NSMenuItem(title: L("menu.recenterAirPods"), action: #selector(handleRecenterAirPods), keyEquivalent: "")
        recenterAirPodsMenuItem.target = self
        recenterAirPodsMenuItem.image = NSImage(systemSymbolName: "scope", accessibilityDescription: L("menu.recenterAirPods"))
        recenterAirPodsMenuItem.indentationLevel = 1
        recenterAirPodsMenuItem.isEnabled = false
        menu.addItem(recenterAirPodsMenuItem)

        cameraPrivacyMenuItem = NSMenuItem(title: L("menu.useCameraPrivacy"), action: #selector(handleUseCameraPrivacy), keyEquivalent: "")
        cameraPrivacyMenuItem.target = self
        cameraPrivacyMenuItem.image = NSImage(systemSymbolName: "video.fill", accessibilityDescription: L("menu.useCameraPrivacy"))
        menu.addItem(cameraPrivacyMenuItem)

        dismissDecoyMenuItem = NSMenuItem(title: L("menu.dismissDecoy"), action: #selector(handleDismissDecoyImage), keyEquivalent: "")
        dismissDecoyMenuItem.target = self
        dismissDecoyMenuItem.image = NSImage(systemSymbolName: "photo", accessibilityDescription: L("menu.dismissDecoy"))
        dismissDecoyMenuItem.isEnabled = false
        menu.addItem(dismissDecoyMenuItem)

        presentationMenuItem = NSMenuItem(title: L("menu.presentation"), action: nil, keyEquivalent: "")
        presentationMenuItem.image = NSImage(systemSymbolName: "rectangle.inset.filled.and.person.filled", accessibilityDescription: L("menu.presentation"))
        let presentationMenu = NSMenu()
        presentationMenu.addItem(actionItem(title: L("menu.presentation5"), action: #selector(handlePresentation5)))
        presentationMenu.addItem(actionItem(title: L("menu.presentation15"), action: #selector(handlePresentation15)))
        presentationMenu.addItem(actionItem(title: L("menu.presentation30"), action: #selector(handlePresentation30)))
        presentationMenu.addItem(NSMenuItem.separator())
        endPresentationMenuItem = actionItem(title: L("menu.endPresentation"), action: #selector(handleEndPresentation))
        endPresentationMenuItem.isEnabled = false
        presentationMenu.addItem(endPresentationMenuItem)
        presentationMenuItem.submenu = presentationMenu
        menu.addItem(presentationMenuItem)

        menu.addItem(NSMenuItem.separator())

        // Settings
        let settingsItem = NSMenuItem(title: L("menu.settings"), action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: L("menu.settings"))
        menu.addItem(settingsItem)

        #if !APP_STORE && !NO_UPDATER
        // Check for Updates (direct-distribution builds only; the App Store
        // delivers updates for Mac App Store installs)
        let updatesItem = NSMenuItem(title: L("menu.checkForUpdates"), action: #selector(handleCheckForUpdates), keyEquivalent: "")
        updatesItem.target = self
        updatesItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: L("menu.checkForUpdates"))
        menu.addItem(updatesItem)
        #endif

        let supportItem = NSMenuItem(title: L("menu.support"), action: nil, keyEquivalent: "")
        supportItem.image = NSImage(systemSymbolName: "heart", accessibilityDescription: L("menu.support"))
        let supportMenu = NSMenu()
        supportMenu.addItem(actionItem(title: "爱发电 / AFDIAN", action: #selector(handleOpenAfdian)))
        supportMenu.addItem(actionItem(title: "Ko-fi (PayPal)", action: #selector(handleOpenKoFi)))
        supportItem.submenu = supportMenu
        menu.addItem(supportItem)

        menu.addItem(NSMenuItem.separator())

        // Quit
        let quitItem = NSMenuItem(title: L("menu.quit"), action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    // MARK: - Updates

    private var isSetUp: Bool { statusMenuItem != nil }

    func updateStatus(text: String, icon: MenuBarIcon) {
        guard isSetUp else { return }
        statusMenuItem.title = text
        statusItem?.button?.image = icon.image
        statusItem?.button?.setAccessibilityLabel(text)
    }

    func updateEnabledState(_ enabled: Bool) {
        guard isSetUp else { return }
        enabledMenuItem?.state = enabled ? .on : .off
    }

    func updateRecalibrateEnabled(_ enabled: Bool) {
        guard isSetUp else { return }
        recalibrateMenuItem?.isEnabled = enabled
    }

    func updateShortcut(enabled: Bool, shortcut: KeyboardShortcut) {
        privacyShortcutEnabled = enabled
        privacyShortcut = shortcut
        applyPrivacyShortcut(cameraBlurred: cameraIsBlurred)
    }

    private func applyPrivacyShortcut(cameraBlurred: Bool) {
        guard isSetUp else { return }
        for item in [privacyLockMenuItem, cameraPrivacyMenuItem] {
            item?.keyEquivalent = ""
            item?.keyEquivalentModifierMask = []
        }
        guard privacyShortcutEnabled else { return }
        let item = cameraBlurred ? cameraPrivacyMenuItem : privacyLockMenuItem
        item?.keyEquivalent = privacyShortcut.keyCharacter
        item?.keyEquivalentModifierMask = privacyShortcut.modifiers
    }

    func updatePrivacyMode(
        _ mode: PrivacyRuntimeMode,
        isBlurred: Bool,
        presentationEndsAt: Date?,
        airPodsProtectionSelected: Bool = false,
        canRecenterAirPods: Bool = false,
        cameraWaitingForDisplay: Bool = false
    ) {
        guard isSetUp else { return }
        cameraIsBlurred = mode == .camera && isBlurred

        // macOS shows its own green camera-use indicator while capture is
        // active. Label ScreenVeil explicitly so the two menu bar items cannot be
        // mistaken for each other, especially while the desktop is blurred.
        switch mode {
        case .camera, .locked, .presentation:
            statusItem?.button?.title = " ScreenVeil"
        case .airPods, .off:
            statusItem?.button?.title = ""
        }

        privacyLockMenuItem.title = mode == .locked ? L("menu.privacyUnlock") : L("menu.privacyLock")
        privacyLockMenuItem.image = NSImage(
            systemSymbolName: mode == .locked ? "lock.open.fill" : "lock.fill",
            accessibilityDescription: privacyLockMenuItem.title
        )
        airPodsPrivacyMenuItem.title = airPodsProtectionSelected
            ? L("menu.stopAirPodsPrivacy")
            : L("menu.useAirPodsPrivacy")
        airPodsPrivacyMenuItem.state = airPodsProtectionSelected ? .on : .off
        recenterAirPodsMenuItem.isEnabled = canRecenterAirPods
        cameraPrivacyMenuItem.title = mode == .camera
            ? L("menu.stopCameraPrivacy")
            : L("menu.useCameraPrivacy")
        cameraPrivacyMenuItem.state = mode == .camera ? .on : .off
        endPresentationMenuItem.isEnabled = mode == .presentation

        switch mode {
        case .airPods:
            updateStatus(
                text: L(isBlurred ? "status.airPodsPrivacyBlurred" : "status.airPodsPrivacy"),
                icon: isBlurred ? .away : .good
            )
        case .camera:
            if cameraWaitingForDisplay {
                updateStatus(text: L("status.cameraNeedsExternalDisplay"), icon: .paused)
            } else {
                updateStatus(
                    text: L(isBlurred ? "status.cameraPrivacyBlurred" : "status.cameraPrivacy"),
                    icon: isBlurred ? .away : .good
                )
            }
        case .off:
            updateStatus(text: L("status.privacyOff"), icon: .paused)
        case .locked:
            updateStatus(text: L("status.privacyLocked"), icon: .away)
        case .presentation:
            let remaining = max(0, Int(ceil((presentationEndsAt?.timeIntervalSinceNow ?? 0) / 60)))
            updateStatus(text: String(format: L("status.presentation"), remaining), icon: .paused)
        }
        applyPrivacyShortcut(cameraBlurred: cameraIsBlurred)
    }

    func setDecoyImageVisible(_ visible: Bool) {
        guard isSetUp else { return }
        dismissDecoyMenuItem.isEnabled = visible
    }

    func menuWillOpen(_ menu: NSMenu) {
        onMenuVisibilityChanged?(true)
    }

    func menuDidClose(_ menu: NSMenu) {
        onMenuVisibilityChanged?(false)
    }

    func showMenu() {
        statusItem?.button?.performClick(nil)
    }

    // MARK: - Actions

    @objc private func handleToggleEnabled() {
        onToggleEnabled?()
    }

    @objc private func handleTogglePrivacyLock() {
        onTogglePrivacyLock?()
    }

    @objc private func handleUseAirPodsPrivacy() {
        onUseAirPodsPrivacy?()
    }

    @objc private func handleRecenterAirPods() {
        onRecenterAirPods?()
    }

    @objc private func handleUseCameraPrivacy() {
        onUseCameraPrivacy?()
    }

    @objc private func handleDismissDecoyImage() {
        onDismissDecoyImage?()
    }

    @objc private func handlePresentation5() {
        onStartPresentation?(5)
    }

    @objc private func handlePresentation15() {
        onStartPresentation?(15)
    }

    @objc private func handlePresentation30() {
        onStartPresentation?(30)
    }

    @objc private func handleEndPresentation() {
        onEndPresentation?()
    }

    @objc private func handleRecalibrate() {
        onRecalibrate?()
    }

    @objc private func handleOpenSettings() {
        onOpenSettings?()
    }

    @objc private func handleOpenAfdian() {
        NSWorkspace.shared.open(Self.afdianSupportURL)
    }

    @objc private func handleOpenKoFi() {
        NSWorkspace.shared.open(Self.koFiSupportURL)
    }

    @objc private func handleQuit() {
        onQuit?()
    }

    #if !APP_STORE && !NO_UPDATER
    @objc private func handleCheckForUpdates() {
        onCheckForUpdates?()
    }
    #endif

    private func actionItem(title: String, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }
}
