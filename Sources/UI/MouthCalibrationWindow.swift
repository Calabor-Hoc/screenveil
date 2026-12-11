import AppKit
import Combine
import SwiftUI

@MainActor
final class MouthCalibrationWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var model: MouthCalibrationModel?
    private weak var appDelegate: AppDelegate?

    func show(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let model = MouthCalibrationModel(appDelegate: appDelegate)
        model.onClose = { [weak self] in
            self?.window?.close()
        }
        self.model = model

        let hostingController = NSHostingController(rootView: MouthCalibrationView(model: model))
        let fittingSize = hostingController.sizeThatFits(in: CGSize(width: 460, height: 2000))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: max(460, fittingSize.width), height: max(360, fittingSize.height)),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = L("calibration.mouth.title")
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

@MainActor
final class MouthCalibrationModel: ObservableObject {
    enum Phase: Equatable {
        case step1Intro
        case step1Recording
        case step1NeedsRetry(count: Int)
        case step2Intro
        case step2Recording
        case step2NeedsRetry(count: Int)
        case overlap(normalHigh: Double, openLow: Double)
        case success(MouthCalibrationResult)
        case cameraFailed
    }

    @Published var phase: Phase = .step1Intro
    @Published var sampleCount = 0
    @Published var secondsRemaining = 0

    var onClose: (() -> Void)?

    private var session = MouthCalibrationSession()
    private var timer: Timer?
    private var recordingEndsAt: Date?
    private weak var appDelegate: AppDelegate?
    private var didCancel = false

    init(appDelegate: AppDelegate) {
        self.appDelegate = appDelegate
    }

    func startStep1() {
        session = MouthCalibrationSession()
        sampleCount = 0
        beginCaptureThenRecord(
            duration: MouthCalibrationSession.normalRecordingDuration,
            recordingPhase: .step1Recording
        )
    }

    func startStep2() {
        session.clearOpenSamples()
        sampleCount = 0
        beginCaptureThenRecord(
            duration: MouthCalibrationSession.openRecordingDuration,
            recordingPhase: .step2Recording
        )
    }

    func restart() {
        session.discardSamples()
        sampleCount = 0
        phase = .step1Intro
    }

    func cancel() {
        guard !didCancel else { return }
        didCancel = true
        timer?.invalidate()
        timer = nil
        session.discardSamples()
        appDelegate?.endMouthCalibrationCapture()
        appDelegate = nil
    }

    func close() {
        onClose?()
    }

    private func beginCaptureThenRecord(duration: TimeInterval, recordingPhase: Phase) {
        guard let appDelegate else {
            phase = .cameraFailed
            return
        }
        appDelegate.beginMouthCalibrationCapture { [weak self] openness, width in
            self?.ingest(openness: openness, faceWidth: width)
        } completion: { [weak self] success in
            guard let self else { return }
            guard success else {
                self.phase = .cameraFailed
                return
            }
            self.beginRecording(duration: duration, phase: recordingPhase)
        }
    }

    private func beginRecording(duration: TimeInterval, phase: Phase) {
        recordingEndsAt = Date().addingTimeInterval(duration)
        secondsRemaining = Int(ceil(duration))
        self.phase = phase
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
        switch phase {
        case .step1Recording:
            if session.normalCount >= MouthCalibrationSession.minimumNormalSamples {
                phase = .step2Intro
                sampleCount = session.normalCount
            } else {
                let count = session.normalCount
                session.discardSamples()
                phase = .step1NeedsRetry(count: count)
            }
        case .step2Recording:
            switch session.evaluate() {
            case .success(let result):
                session.discardSamples()
                appDelegate?.saveMouthCalibration(result)
                phase = .success(result)
            case .failure(.notEnoughOpenSamples(let count, _)):
                session.clearOpenSamples()
                phase = .step2NeedsRetry(count: count)
            case .failure(.distributionsOverlap(let normalHigh, let openLow)):
                session.discardSamples()
                phase = .overlap(normalHigh: normalHigh, openLow: openLow)
            case .failure(.notEnoughNormalSamples(let count, _)):
                session.discardSamples()
                phase = .step1NeedsRetry(count: count)
            }
        default:
            break
        }
    }

    private func ingest(openness: Double, faceWidth: CGFloat) {
        switch phase {
        case .step1Recording:
            session.addNormal(openness: openness, faceWidth: Double(faceWidth))
            sampleCount = session.normalCount
        case .step2Recording:
            session.addOpen(openness: openness)
            sampleCount = session.openCount
        default:
            break
        }
    }
}

struct MouthCalibrationView: View {
    @ObservedObject var model: MouthCalibrationModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("calibration.mouth.privacyNote"))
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
        case .step1Intro, .step1NeedsRetry:
            Text(L("calibration.mouth.step1.title"))
                .font(.system(size: 15, weight: .semibold))
            Text(L("calibration.mouth.step1.detail"))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            if case .step1NeedsRetry(let count) = model.phase {
                Text(String(format: L("calibration.mouth.notEnoughFace"), count, MouthCalibrationSession.minimumNormalSamples))
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .step1Recording, .step2Recording:
            Text(model.phase == .step1Recording ? L("calibration.mouth.step1.recording") : L("calibration.mouth.step2.recording"))
                .font(.system(size: 15, weight: .semibold))
            Text(String(format: L("calibration.mouth.samples"), model.sampleCount))
                .font(.system(size: 12, design: .monospaced))
            Text(String(format: L("calibration.mouth.seconds"), model.secondsRemaining))
                .font(.system(size: 12))
                .foregroundColor(.secondary)
        case .step2Intro, .step2NeedsRetry:
            Text(L("calibration.mouth.step2.title"))
                .font(.system(size: 15, weight: .semibold))
            Text(L("calibration.mouth.step2.detail"))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
            if case .step2NeedsRetry(let count) = model.phase {
                Text(String(format: L("calibration.mouth.notEnoughOpen"), count, MouthCalibrationSession.minimumOpenSamples))
                    .font(.system(size: 12))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .overlap(let normalHigh, let openLow):
            Text(L("calibration.mouth.overlapTitle"))
                .font(.system(size: 15, weight: .semibold))
            Text(String(
                format: L("calibration.mouth.overlap"),
                normalHigh,
                openLow
            ))
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
        case .success(let result):
            Text(L("calibration.mouth.successTitle"))
                .font(.system(size: 15, weight: .semibold))
            Text(String(
                format: L("calibration.mouth.success"),
                result.normal.edgeValue,
                result.wideOpen.edgeValue,
                result.enterThreshold
            ))
            .font(.system(size: 12))
            .fixedSize(horizontal: false, vertical: true)
        case .cameraFailed:
            Text(L("calibration.mouth.cameraFailed"))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack {
            Button(L("common.cancel")) {
                model.close()
            }
            Spacer()
            switch model.phase {
            case .step1Intro, .step1NeedsRetry:
                Button(L("calibration.mouth.step1.start")) {
                    model.startStep1()
                }
                .keyboardShortcut(.defaultAction)
            case .step2Intro, .step2NeedsRetry:
                Button(L("calibration.mouth.step2.start")) {
                    model.startStep2()
                }
                .keyboardShortcut(.defaultAction)
            case .overlap, .cameraFailed:
                Button(L("calibration.mouth.retry")) {
                    model.restart()
                }
                .keyboardShortcut(.defaultAction)
            case .success:
                Button(L("calibration.mouth.done")) {
                    model.close()
                }
                .keyboardShortcut(.defaultAction)
            case .step1Recording, .step2Recording:
                EmptyView()
            }
        }
    }
}

extension Notification.Name {
    static let mouthCalibrationDidSave = Notification.Name("mouthCalibrationDidSave")
}
