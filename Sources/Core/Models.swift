import Foundation
import CoreGraphics
import AppKit

// MARK: - Icon Utilities

/// Applies macOS-style rounded corner mask to an app icon
func applyMacOSIconMask(to image: NSImage) -> NSImage {
    let size = NSSize(width: 512, height: 512)

    guard let bitmapRep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width),
        pixelsHigh: Int(size.height),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return image }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmapRep)

    let cornerRadius = size.width * 0.2237
    let rect = NSRect(origin: .zero, size: size)

    NSColor.clear.setFill()
    rect.fill()

    let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
    path.addClip()
    image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)

    NSGraphicsContext.restoreGraphicsState()

    let result = NSImage(size: size)
    result.addRepresentation(bitmapRep)
    return result
}

// MARK: - Menu Bar Icons

enum AppIdentity {
    /// Shown in the menu bar, Settings, and the app bundle. Distinct from ScreenVeil
    /// so both apps can be installed and told apart.
    static let name = "DeskShade"
    static let menuBarTitle = " DeskShade"
    static let bundleIdentifier = "com.calaborhoc.deskshade"
}

enum MenuBarIcon: CaseIterable {
    case good, bad, away, paused, calibrating

    /// How far the roller shade is pulled down over the screen glyph, from 0 to 1.
    /// The shape is a display with a shade, not an eye, so it is not ScreenVeil's icon.
    private var shadeCoverage: CGFloat {
        switch self {
        case .good: return 0.16
        case .paused: return 0.42
        case .calibrating: return 0.28
        case .bad, .away: return 1
        }
    }

    /// Menu-bar template: a wide screen with a roller bar, shade position showing state.
    var image: NSImage? {
        let size = NSSize(width: 18, height: 18)
        let coverage = shadeCoverage
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.black.set()
            let roller = NSBezierPath(roundedRect: NSRect(x: 1, y: 14.2, width: 16, height: 2.2), xRadius: 1, yRadius: 1)
            roller.fill()
            let screen = NSBezierPath(roundedRect: NSRect(x: 2, y: 1.6, width: 14, height: 12.2), xRadius: 1.6, yRadius: 1.6)
            screen.lineWidth = 1.35
            screen.stroke()
            let innerHeight = 10.4 * coverage
            if innerHeight > 0.4 {
                let shade = NSBezierPath(
                    rect: NSRect(x: 3.1, y: 2.6 + (10.4 - innerHeight), width: 11.8, height: innerHeight)
                )
                shade.fill()
            }
            if coverage < 1 {
                let pull = NSBezierPath()
                pull.move(to: NSPoint(x: 9, y: 14.2))
                pull.line(to: NSPoint(x: 9, y: 2.6 + (10.4 - innerHeight)))
                pull.lineWidth = 1
                pull.stroke()
            }
            _ = rect
            return true
        }
        image.isTemplate = true
        return image
    }
}

// MARK: - Constants

enum WarningDefaults {
    static let color = NSColor(red: 0.85, green: 0.05, blue: 0.05, alpha: 1.0)
}

extension NSWindow.Level {
    /// One below `.popUpMenu` (101). Renders above fullscreen-app content
    /// on a fullscreen Space **only** as part of the full recipe:
    ///   1. App is `.accessory` at the moment the window is created
    ///      (see `AppDelegate.withAccessoryActivationPolicy`).
    ///   2. `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`.
    ///   3. `NSApp.activate(ignoringOtherApps: true)` (only needed when the
    ///      window must be the key window, e.g. calibration).
    ///   4. `window.orderFrontRegardless()` after activation.
    ///
    /// The numeric level alone is NOT sufficient — it's lower than
    /// `.floating` and would sit under most app windows without the
    /// collection-behavior + Space-ordering dance above. We use a value
    /// just under `.popUpMenu` so system menu dropdowns still open on top.
    static let aboveFullscreen = NSWindow.Level(rawValue: 100)
}

// MARK: - Warning Mode

enum WarningMode: String, CaseIterable, Codable {
    case blur = "blur"
    case glow = "glow"
    case border = "border"
    case solid = "solid"
    case none = "none"

    /// Whether this mode uses the WarningOverlayManager for posture warnings.
    /// Glow, border, and solid use the overlay system; blur and none do not.
    var usesWarningOverlay: Bool {
        switch self {
        case .glow, .border, .solid: return true
        case .blur, .none: return false
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let rawValue = try container.decode(String.self)
        if rawValue == "vignette" {
            self = .glow
        } else if let mode = WarningMode(rawValue: rawValue) {
            self = mode
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid WarningMode: \(rawValue)")
        }
    }
}

// MARK: - Detection Mode

enum DetectionMode: String, CaseIterable, Codable {
    case responsive = "responsive"  // 10 fps - best accuracy (default)
    case balanced = "balanced"      // 4 fps - good balance
    case performance = "performance" // 2 fps - best battery life

    var frameRate: Double {
        switch self {
        case .responsive: return 10.0
        case .balanced: return 4.0
        case .performance: return 2.0
        }
    }

    var displayName: String {
        switch self {
        case .responsive: return L("detectionMode.responsive")
        case .balanced: return L("detectionMode.balanced")
        case .performance: return L("detectionMode.performance")
        }
    }
}

// MARK: - App Appearance

/// User-selected window appearance: follow the system or force light/dark.
public enum AppAppearance: String, CaseIterable, Sendable {
    case auto
    case light
    case dark

    var displayName: String {
        switch self {
        case .auto: return L("settings.appearance.auto")
        case .light: return L("settings.appearance.light")
        case .dark: return L("settings.appearance.dark")
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .auto: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}
