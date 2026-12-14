import AppKit
import Combine
import SwiftUI

@MainActor
final class LookAwayCalibrationWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: LookAwayCalibrationModel?
    private weak var appDelegate: AppDelegate?

    func show(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let model = LookAwayCalibrationModel(appDelegate: appDelegate)
        model.onClose = { [weak self] in
            self?.window?.close()
        }
        self.model = model

        let hostingController = NSHostingController(rootView: LookAwayCalibrationView(model: model))
        let fittingSize = hostingController.sizeThatFits(in: CGSize(width: 460, height: 2000))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: max(460, fittingSize.width), height: max(380, fittingSize.height)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L("calibration.lookAway.title")
        window.contentViewController = hostingController
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.centerOnActiveScreen()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func windowWillClose(_ notification: Notification) {
        model?.cancel()
        model = nil
        window = nil
        if let window = notification.object as? NSWindow {
            appDelegate?.restoreAccessoryActivationPolicyIfNeeded(excluding: window)
        }
    }
}

extension Notification.Name {
    static let lookAwayCalibrationDidSave = Notification.Name("lookAwayCalibrationDidSave")
}

@MainActor
final class LookAwayCalibrationModel: ObservableObject {
    enum Phase: Equatable {
        case intro
        case recording
        case notEnough(count: Int)
        case tooStill(degrees: Double)
        case tooWide(degrees: Double)
        case success(LookAwayCalibrationResult)
        case cameraFailed
    }

    @Published var phase: Phase = .intro
    @Published var sampleCount = 0
    @Published var secondsRemaining = 0

    var onClose: (() -> Void)?

    private var session = LookAwayCalibrationSession()
    private var timer: Timer?
    private var recordingEndsAt: Date?
    private weak var appDelegate: AppDelegate?
    private var didCancel = false

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
    }

    func start() {
        session = LookAwayCalibrationSession()
        sampleCount = 0
        guard let appDelegate else {
            phase = .cameraFailed
            return
        }
        appDelegate.beginLookAwayCalibrationCapture { [weak self] yaw, pitch, width in
            self?.ingest(yaw: yaw, pitch: pitch, faceWidth: width)
        } completion: { [weak self] success in
            guard let self else { return }
            guard success else {
                self.phase = .cameraFailed
                return
            }
            self.beginRecording()
        }
    }

    func restart() {
        session.discardSamples()
        sampleCount = 0
        phase = .intro
    }

    func cancel() {
        guard !didCancel else { return }
        didCancel = true
        timer?.invalidate()
        timer = nil
        session.discardSamples()
        appDelegate?.endLookAwayCalibrationCapture()
        appDelegate = nil
    }

    func close() {
        onClose?()
    }

    private func beginRecording() {
        let duration = LookAwayCalibrationSession.recordingDuration
        recordingEndsAt = Date().addingTimeInterval(duration)
        secondsRemaining = Int(ceil(duration))
        phase = .recording
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func tick() {
        guard let recordingEndsAt else { return }
        let remaining = recordingEndsAt.timeIntervalSinceNow
        secondsRemaining = max(0, Int(ceil(remaining)))
        if remaining <= 0 {
            finishRecording()
        }
    }

    private func finishRecording() {
        timer?.invalidate()
        timer = nil
        recordingEndsAt = nil
        switch session.evaluate() {
        case .success(let result):
            session.discardSamples()
            appDelegate?.saveLookAwayCalibration(result)
            phase = .success(result)
        case .failure(.notEnoughSamples(let count, _)):
            session.discardSamples()
            phase = .notEnough(count: count)
        case .failure(.rangeTooStill(let yawEdge)):
            session.discardSamples()
            phase = .tooStill(degrees: yawEdge * 180 / .pi)
        case .failure(.rangeIncludesLookAway(let yawEdge)):
            session.discardSamples()
            phase = .tooWide(degrees: yawEdge * 180 / .pi)
        }
    }

    private func ingest(yaw: Double, pitch: Double, faceWidth: CGFloat) {
        guard phase == .recording else { return }
        session.add(yaw: yaw, pitch: pitch, faceWidth: Double(faceWidth))
        sampleCount = session.count
    }
}

struct LookAwayCalibrationView: View {
    @ObservedObject var model: LookAwayCalibrationModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("calibration.lookAway.privacyNote"))
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            content
            Spacer(minLength: 0)
            buttons
        }
        .padding(20)
        .frame(width: 460, alignment: .topLeading)
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .intro:
            Text(L("calibration.lookAway.title"))
                .font(.system(size: 15, weight: .semibold))
            Text(L("calibration.lookAway.detail"))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        case .recording:
            Text(L("calibration.lookAway.recording"))
                .font(.system(size: 15, weight: .semibold))
            Text(String(format: L("calibration.lookAway.samples"), model.sampleCount))
                .font(.system(size: 12, design: .monospaced))
            Text(String(format: L("calibration.lookAway.seconds"), model.secondsRemaining))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        case .notEnough(let count):
            Text(String(
                format: L("calibration.lookAway.notEnough"),
                count,
                LookAwayCalibrationSession.minimumSamples
            ))
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
        case .tooStill(let degrees):
            Text(String(format: L("calibration.lookAway.tooStill"), degrees))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        case .tooWide(let degrees):
            Text(String(format: L("calibration.lookAway.tooWide"), degrees))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        case .success(let result):
            Text(L("calibration.lookAway.successTitle"))
                .font(.system(size: 15, weight: .semibold))
            Text(String(
                format: L("calibration.lookAway.success"),
                result.normalYawEdgeDegrees,
                result.yawEnterDegrees
            ))
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
        case .cameraFailed:
            Text(L("calibration.lookAway.cameraFailed"))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack {
            Button(L("common.cancel")) { model.close() }
            Spacer()
            switch model.phase {
            case .intro:
                Button(L("calibration.lookAway.start")) { model.start() }
                    .keyboardShortcut(.defaultAction)
            case .notEnough, .tooStill, .tooWide, .cameraFailed:
                Button(L("calibration.lookAway.retry")) { model.restart() }
                    .keyboardShortcut(.defaultAction)
            case .success:
                Button(L("calibration.lookAway.done")) { model.close() }
                    .keyboardShortcut(.defaultAction)
            case .recording:
                EmptyView()
            }
        }
    }
}
