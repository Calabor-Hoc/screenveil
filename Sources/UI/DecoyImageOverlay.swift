import AppKit

/// Borderless windows cannot become key unless a subclass allows it.
/// Escape is delivered here when this window is key.
final class DecoyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Draws a user-chosen image over each display, leaving the menu bar free
/// so the status item stays reachable. This view never captures the screen.
final class DecoyImageView: NSView {
    var image: NSImage?
    var onClick: (() -> Void)?
    var onEscape: (() -> Void)?

    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || event.charactersIgnoringModifiers == "\u{1b}" {
            onEscape?()
        } else {
            super.keyDown(with: event)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill()
        bounds.fill()
        guard let image, image.size.width > 0, image.size.height > 0 else { return }

        let scale = max(bounds.width / image.size.width, bounds.height / image.size.height)
        let drawSize = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let drawRect = NSRect(
            x: bounds.midX - drawSize.width / 2,
            y: bounds.midY - drawSize.height / 2,
            width: drawSize.width,
            height: drawSize.height
        )
        image.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1)
    }

    override func mouseDown(with event: NSEvent) {
        onClick?()
    }
}

/// Full-display decoy image. The picture is the file the user picked.
/// Escape always dismisses it. Click dismisses it when the setting allows.
/// The menu bar is left uncovered so "Dismiss Decoy Image" stays available.
final class DecoyImageOverlay {
    private var windows: [NSWindow] = []
    private var monitors: [Any] = []
    private var currentImage: NSImage?
    private var currentMethod: DecoyDismissMethod = .escapeOrClick
    private(set) var isVisible = false
    var onVisibilityChange: ((Bool) -> Void)?

    /// Covers the display below the menu bar. A visible menu bar stays clickable.
    static func coverFrame(screenFrame: CGRect, visibleFrame: CGRect) -> CGRect {
        var frame = screenFrame
        let menuBarHeight = screenFrame.maxY - visibleFrame.maxY
        guard menuBarHeight > 0.5 else { return frame }
        frame.size.height = max(1, frame.height - menuBarHeight)
        return frame
    }

    func show(image: NSImage, dismissMethod: DecoyDismissMethod) {
        dismiss(notify: false)
        currentImage = image
        currentMethod = dismissMethod

        for screen in NSScreen.screens {
            let frame = Self.coverFrame(screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
            let window = DecoyWindow(
                contentRect: frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.isOpaque = true
            window.backgroundColor = .black
            window.level = .aboveFullscreen
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            window.ignoresMouseEvents = false
            window.hasShadow = false
            window.hidesOnDeactivate = false
            window.isReleasedWhenClosed = false

            let imageView = DecoyImageView(frame: NSRect(origin: .zero, size: frame.size))
            imageView.image = image
            imageView.onEscape = { [weak self] in
                self?.dismiss()
            }
            if dismissMethod.acceptsClick {
                imageView.onClick = { [weak self] in
                    self?.dismiss()
                }
            }
            window.contentView = imageView
            window.setFrame(frame, display: true)
            window.initialFirstResponder = imageView
            windows.append(window)
        }

        if let keyWindow = windows.first {
            keyWindow.makeKeyAndOrderFront(nil)
            keyWindow.makeFirstResponder(keyWindow.contentView)
            NSApp.activate(ignoringOtherApps: true)
        }
        for window in windows.dropFirst() {
            window.orderFrontRegardless()
        }

        installEscapeMonitor()
        isVisible = !windows.isEmpty
        if isVisible {
            onVisibilityChange?(true)
        }
    }

    func relayoutIfNeeded() {
        guard isVisible, let currentImage else { return }
        show(image: currentImage, dismissMethod: currentMethod)
    }

    func dismiss() {
        dismiss(notify: true)
    }

    private func dismiss(notify: Bool) {
        let wasVisible = isVisible || !windows.isEmpty
        for monitor in monitors {
            NSEvent.removeMonitor(monitor)
        }
        monitors.removeAll()
        for window in windows {
            window.orderOut(nil)
        }
        windows.removeAll()
        currentImage = nil
        isVisible = false
        if notify && wasVisible {
            onVisibilityChange?(false)
        }
    }

    private func installEscapeMonitor() {
        let escape: (NSEvent) -> Bool = { event in
            event.keyCode == 53 || event.charactersIgnoringModifiers == "\u{1b}"
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard escape(event) else { return event }
            self?.dismiss()
            return nil
        }) {
            monitors.append(local)
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            guard escape(event) else { return }
            DispatchQueue.main.async {
                self?.dismiss()
            }
        }) {
            monitors.append(global)
        }
    }
}
