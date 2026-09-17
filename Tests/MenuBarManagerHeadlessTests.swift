import AppKit
import XCTest
@testable import ScreenVeilCore

/// Exercises MenuBarManager's update paths without a window server by
/// building the menu via makeMenu() instead of setup().
@MainActor
final class MenuBarManagerHeadlessTests: XCTestCase {
    private enum ItemIndex {
        static let status = 0
        static let privacyLock = 2
        static let airPodsPrivacy = 3
        static let recenterAirPods = 4
        static let cameraPrivacy = 5
    }

    func testUpdatesBeforeMenuExistsAreSafeNoOps() {
        let manager = MenuBarManager()
        manager.updateStatus(text: "ignored", icon: .good)
        manager.updateEnabledState(false)
        manager.updateRecalibrateEnabled(false)
        manager.updateShortcut(enabled: true, shortcut: .defaultShortcut)
    }

    func testUpdateStatusSetsStatusMenuItemTitle() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()
        XCTAssertFalse(menu.autoenablesItems)

        manager.updateStatus(text: "Monitoring posture", icon: .good)

        XCTAssertEqual(menu.items[ItemIndex.status].title, "Monitoring posture")
    }

    func testUpdateShortcutAppliesAndClearsKeyEquivalent() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()
        let shortcut = KeyboardShortcut.defaultShortcut

        manager.updateShortcut(enabled: true, shortcut: shortcut)
        XCTAssertEqual(menu.items[ItemIndex.privacyLock].keyEquivalent, shortcut.keyCharacter)
        XCTAssertEqual(menu.items[ItemIndex.privacyLock].keyEquivalentModifierMask, shortcut.modifiers)

        manager.updateShortcut(enabled: false, shortcut: shortcut)
        XCTAssertEqual(menu.items[ItemIndex.privacyLock].keyEquivalent, "")
        XCTAssertEqual(menu.items[ItemIndex.privacyLock].keyEquivalentModifierMask, [])
    }

    func testCameraBlurShortcutMovesToStopCameraAction() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()
        let shortcut = KeyboardShortcut.defaultShortcut
        manager.updateShortcut(enabled: true, shortcut: shortcut)

        manager.updatePrivacyMode(.camera, isBlurred: true, presentationEndsAt: nil)
        XCTAssertEqual(menu.items[ItemIndex.cameraPrivacy].keyEquivalent, shortcut.keyCharacter)
        XCTAssertEqual(menu.items[ItemIndex.privacyLock].keyEquivalent, "")

        manager.updatePrivacyMode(.camera, isBlurred: false, presentationEndsAt: nil)
        XCTAssertEqual(menu.items[ItemIndex.cameraPrivacy].keyEquivalent, "")
        XCTAssertEqual(menu.items[ItemIndex.privacyLock].keyEquivalent, shortcut.keyCharacter)
    }

    func testEveryMenuBarIconResolvesToAnImage() {
        for icon in MenuBarIcon.allCases {
            XCTAssertNotNil(icon.image, "No image for \(icon)")
        }
    }

    func testCameraItemChangesToStopWhileCameraModeIsActive() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()

        manager.updatePrivacyMode(.camera, isBlurred: true, presentationEndsAt: nil)
        XCTAssertEqual(menu.items[ItemIndex.cameraPrivacy].title, L("menu.stopCameraPrivacy"))

        manager.updatePrivacyMode(.off, isBlurred: false, presentationEndsAt: nil)
        XCTAssertEqual(menu.items[ItemIndex.cameraPrivacy].title, L("menu.useCameraPrivacy"))
    }

    func testAirPodsItemsReflectSelectionAndRecenterAvailability() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()

        manager.updatePrivacyMode(
            .airPods,
            isBlurred: false,
            presentationEndsAt: nil,
            airPodsProtectionSelected: true,
            canRecenterAirPods: true
        )
        XCTAssertEqual(menu.items[ItemIndex.airPodsPrivacy].title, L("menu.stopAirPodsPrivacy"))
        XCTAssertEqual(menu.items[ItemIndex.airPodsPrivacy].state, .on)
        XCTAssertTrue(menu.items[ItemIndex.recenterAirPods].isEnabled)

        manager.updatePrivacyMode(.off, isBlurred: false, presentationEndsAt: nil)
        XCTAssertEqual(menu.items[ItemIndex.airPodsPrivacy].title, L("menu.useAirPodsPrivacy"))
        XCTAssertEqual(menu.items[ItemIndex.airPodsPrivacy].state, .off)
        XCTAssertFalse(menu.items[ItemIndex.recenterAirPods].isEnabled)
    }

    func testRecenterMenuItemIsWiredWhenAirPodsAreConnected() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()
        manager.updatePrivacyMode(
            .airPods,
            isBlurred: false,
            presentationEndsAt: nil,
            airPodsProtectionSelected: true,
            canRecenterAirPods: true
        )

        let item = menu.items[ItemIndex.recenterAirPods]
        XCTAssertTrue(item.isEnabled)
        XCTAssertTrue(item.target === manager)
        XCTAssertEqual(item.action.map(NSStringFromSelector), "handleRecenterAirPods")
    }

    func testMenuOmitsLegacyPostureAndAnalyticsActions() {
        let manager = MenuBarManager()
        let titles = manager.makeMenu().items.map(\.title)

        XCTAssertFalse(titles.contains(L("menu.enable")))
        XCTAssertFalse(titles.contains(L("menu.recalibrate")))
        XCTAssertFalse(titles.contains(L("menu.analytics")))
    }


    func testMenuVisibilityCallbacksProvideBlurRecoveryPath() {
        let manager = MenuBarManager()
        let menu = manager.makeMenu()
        var states: [Bool] = []
        manager.onMenuVisibilityChanged = { states.append($0) }

        manager.menuWillOpen(menu)
        manager.menuDidClose(menu)

        XCTAssertEqual(states, [true, false])
    }

    func testEveryMenuBarIconTypeMapsToMatchingMenuBarIcon() {
        XCTAssertEqual(MenuBarIconType.good.menuBarIcon, .good)
        XCTAssertEqual(MenuBarIconType.bad.menuBarIcon, .bad)
        XCTAssertEqual(MenuBarIconType.away.menuBarIcon, .away)
        XCTAssertEqual(MenuBarIconType.paused.menuBarIcon, .paused)
        XCTAssertEqual(MenuBarIconType.calibrating.menuBarIcon, .calibrating)
    }
}
