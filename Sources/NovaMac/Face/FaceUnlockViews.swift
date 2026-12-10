import AVFoundation
import AppKit
import SwiftUI

extension FaceUnlock.Hint {
    var key: String {
        switch self {
        case .lookStraight: "face.hint.straight"
        case .turnSide: "face.hint.side"
        case .turnOtherSide: "face.hint.otherSide"
        case .closer: "face.hint.closer"
        case .oneFace: "face.hint.oneFace"
        case .scanning: "face.scanning"
        }
    }
}

extension FaceUnlock.Problem {
    var key: String {
        switch self {
        case .cameraDenied: "face.cameraDenied"
        case .noCamera: "face.noCamera"
        case .model: "face.model.failed"
        case .noMatch: "face.test.fail"
        case .enrolment: "face.enrol.failed"
        }
    }
}

/// One line under the curtain or lock gate while the camera looks for the face.
struct FaceStatusLine: View {
    private var face: FaceUnlock { .shared }

    var body: some View {
        Group {
            switch face.phase {
            case .scanning(let hint):
                Label(L(hint.key), systemImage: "face.dashed")
                    .symbolEffect(.pulse, options: .repeating)
            case .failed(let problem):
                Label(L(problem.key), systemImage: "exclamationmark.circle")
            default:
                EmptyView()
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .combine)
    }
}

/// Settings → Nova Lock → Face unlock.
struct FaceUnlockSection: View {
    @Bindable var store: AppStore
    @State private var consent = false
    @State private var enrolling = false
    @State private var testResult: Bool?
    private var face: FaceUnlock { .shared }
    private var model: FaceModelStore { .shared }
    private var lock: NovaLock { .shared }
    private var preferences: SecurityPreferences { store.document.security }

    var body: some View {
        settingsSection
        .sheet(isPresented: $consent) { FaceConsentSheet { accepted in consent = false; if accepted { Task { await turnOn() } } } }
        .sheet(isPresented: $enrolling) { FaceEnrolSheet { enrolling = false } }
        .task { await face.refresh(); face.prewarm() }
    }

    private var settingsSection: some View {
        Section {
            Toggle(isOn: Binding(get: { preferences.faceUnlock }, set: { on in
                if on { consent = true } else { Task { await turnOff() } }
            })) { Label(L("face.title"), systemImage: "face.smiling") }
                .toggleStyle(.nova)
                .disabled(lock.isAuthenticating || face.isBusy)
            if preferences.faceUnlock {
                // The model: state, size, download with progress, cancel and delete. The form row is its card.
                FaceModelCard(theme: store.mode.theme, inForm: true)
                if model.isReady {
                    LabeledContent {
                        Button(L(face.enrolled ? "face.reenroll" : "face.enroll")) { enrolling = true }
                            .disabled(face.isBusy)
                    } label: {
                        Label(L(face.enrolled ? "face.enrolled" : "face.notEnrolled"),
                              systemImage: face.enrolled ? "checkmark.circle" : "person.crop.circle.badge.questionmark")
                    }
                    if face.enrolled {
                        Picker(selection: Binding(get: { preferences.faceStrictness }, set: { value in
                            var next = preferences; next.faceStrictness = value
                            Task { await lock.apply(next) }
                        })) {
                            ForEach(FaceMatchStrictness.allCases, id: \.self) { Text(L("face.strictness." + $0.rawValue)).tag($0) }
                        } label: { Label(L("face.strictness"), systemImage: "dial.medium") }
                        LabeledContent {
                            Button(L("face.test")) { Task { testResult = nil; testResult = await face.verify() } }
                                .disabled(face.isBusy)
                        } label: { testLabel }
                    }
                }
                if FaceScanner.cameraDenied {
                    LabeledContent {
                        Button(L("settings.systemSettings")) {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
                        }
                    } label: { Label(L("face.cameraDenied"), systemImage: "video.slash") }
                }
            }
        }
    }

    @ViewBuilder private var testLabel: some View {
        switch (face.phase, testResult) {
        case (.scanning(let hint), _): Label(L(hint.key), systemImage: "face.dashed")
        case (_, true?): Label(L("face.test.ok"), systemImage: "checkmark.seal")
        case (_, false?): Label(L("face.test.fail"), systemImage: "xmark.seal")
        default: Label(L("face.test"), systemImage: "viewfinder")
        }
    }

    private func turnOn() async {
        var next = preferences; next.faceUnlock = true
        guard await lock.apply(next) else { return }
        await model.download()
        await face.refresh()
        if model.isReady, !face.enrolled { enrolling = true }
    }

    private func turnOff() async {
        var next = preferences; next.faceUnlock = false
        guard await lock.apply(next) else { return }
        await face.removeAll()
        testResult = nil
    }
}

/// What turning face unlock on means, in four short lines, before anything is downloaded.
struct FaceConsentSheet: View {
    let done: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L("face.title"), systemImage: "face.smiling").font(.system(size: 19, weight: .semibold))
            VStack(alignment: .leading, spacing: 10) {
                row("camera", "face.consent.camera")
                row("exclamationmark.shield", "face.consent.notFaceID")
                row("lock.laptopcomputer", "face.consent.local")
                row("touchid", "face.consent.fallback")
                row("arrow.down.circle", "face.consent.download")
            }
            HStack {
                Spacer()
                Button(L("action.cancel")) { done(false) }.keyboardShortcut(.cancelAction)
                Button(L("face.consent.continue")) { done(true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func row(_ symbol: String, _ key: String) -> some View {
        Label { Text(L(key)) } icon: { Image(systemName: symbol).frame(width: 22) }
            .font(.system(size: 13))
    }
}

/// Camera preview with a progress ring while the face is recorded from three poses.
private struct FaceEnrolSheet: View {
    let done: () -> Void
    private var face: FaceUnlock { .shared }

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                // The placeholder stays under the preview until the camera's first frame covers it.
                Circle().fill(Color.primary.opacity(0.06))
                Image(systemName: "face.dashed").font(.system(size: 54, weight: .light)).foregroundStyle(.secondary)
                if let session = face.previewSession {
                    CameraPreview(session: session).clipShape(Circle())
                }
                Circle().trim(from: 0, to: progress)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.25), value: progress)
            }
            .frame(width: 220, height: 220)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("face.enroll"))
            .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
            Text(status).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.center).frame(minHeight: 20)
            HStack {
                Button(L("action.cancel")) { face.cancel(); done() }.keyboardShortcut(.cancelAction)
                if case .failed = face.phase {
                    Button(L("face.model.retry")) { Task { await record() } }.buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(28)
        .frame(width: 340)
        .task { await record() }
        .onDisappear { face.endEnrolment() }
    }

    private var progress: Double { if case .enrolling(let value, _) = face.phase { value } else { face.enrolled && face.phase == .idle ? 1 : 0 } }
    private var status: String {
        switch face.phase {
        case .enrolling(_, let hint): L(hint.key)
        case .failed(let problem): L(problem.key)
        default: L(face.enrolled ? "face.enrolled" : "face.hint.straight")
        }
    }

    private func record() async {
        face.clearProblem()
        if await face.enroll() {
            try? await Task.sleep(for: .seconds(0.8))
            done()
        }
    }
}

/// The live camera image, mirrored like a mirror so turning reads naturally. The layer may be made before
/// the session has its camera; its connection appears when the session starts, and is mirrored then.
private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewView { PreviewView(session: session) }

    func updateNSView(_ nsView: PreviewView, context: Context) {
        if nsView.preview.session !== session { nsView.preview.session = session }
        nsView.mirror()
    }

    final class PreviewView: NSView {
        let preview: AVCaptureVideoPreviewLayer

        init(session: AVCaptureSession) {
            preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.backgroundColor = .clear
            super.init(frame: .zero)
            layer = preview
            wantsLayer = true
            // Selector observers are removed with the view.
            NotificationCenter.default.addObserver(self, selector: #selector(sessionStarted),
                                                   name: AVCaptureSession.didStartRunningNotification, object: session)
            mirror()
        }

        required init?(coder: NSCoder) { nil }

        /// Posted on the camera queue.
        @objc nonisolated private func sessionStarted(_ notification: Notification) {
            DispatchQueue.main.async { [weak self] in self?.mirror() }
        }

        func mirror() {
            guard let connection = preview.connection, connection.isVideoMirroringSupported, !connection.isVideoMirrored else { return }
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
    }
}

/// Settings → Face unlock → the embedding model: its state, its size and the one action that fits
/// (download, cancel, retry, delete). Without a published address it says so plainly.
struct FaceModelCard: View {
    var theme: Theme
    /// Inside a grouped Form the row already draws the card surface.
    var inForm = false
    @State private var confirmDelete = false
    private var model: FaceModelStore { .shared }

    var body: some View {
        Group {
            if inForm { content.padding(.vertical, 4) } else { NovaCard(theme: theme, padding: 14) { content } }
        }
        .accessibilityElement(children: .contain)
        .confirmationDialog(L("face.model.delete.confirm"), isPresented: $confirmDelete) {
            Button(L("face.model.delete"), role: .destructive) { model.remove() }
        }
    }

    private var content: some View {
            HStack(spacing: 12) {
                NovaIconTile(symbol: symbol, color: tint, size: inForm ? 30 : 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("face.model.title")).font(.system(size: 13, weight: .semibold))
                    Text(status)
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(isFailure ? Color.orange : Color.secondary)
                        .contentTransition(.numericText())
                }
                Spacer(minLength: 8)
                trailing
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: model.state)
    }

    @ViewBuilder private var trailing: some View {
        switch model.state {
        case .missing:
            Button { model.startDownload() } label: { Label(L("face.model.download"), systemImage: "arrow.down") }
                .buttonStyle(.novaProminent(tint, large: false))
        case .failed:
            Button { model.startDownload() } label: { Label(L("face.model.retry"), systemImage: "arrow.clockwise") }
                .buttonStyle(.novaProminent(tint, large: false))
        case .downloading(let fraction):
            FaceModelDownloadRing(fraction: fraction, tint: tint) { model.cancelDownload() }
        case .verifying, .installing:
            ProgressView().controlSize(.small).accessibilityLabel(status)
        case .ready:
            Button { confirmDelete = true } label: { Label(L("face.model.delete"), systemImage: "trash") }
                .buttonStyle(.novaPlain(.red))
        case .unavailable:
            Image(systemName: "icloud.slash")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
    }

    private var isFailure: Bool { if case .failed = model.state { true } else { false } }

    private var symbol: String {
        switch model.state {
        case .ready: "checkmark.seal.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .unavailable: "icloud.slash"
        case .downloading: "arrow.down.circle.fill"
        default: "cpu"
        }
    }

    private var tint: Color {
        switch model.state {
        case .ready: .green
        case .failed: .orange
        case .unavailable: .gray
        default: .indigo
        }
    }

    private var status: String {
        let total = Self.bytes(model.downloadBytes)
        switch model.state {
        case .unavailable: return L("face.model.unavailable")
        case .missing: return L("face.model.missing") + " · " + total
        case .downloading(let fraction):
            let done = Self.bytes(Int64(Double(model.downloadBytes) * fraction))
            return fraction.formatted(.percent.precision(.fractionLength(0))) + " · " + done + " / " + total
        case .verifying: return L("face.model.verifying")
        case .installing: return L("face.model.installing")
        case .ready: return L("face.model.ready") + (model.installedBytes.map { " · " + Self.bytes($0) } ?? "")
        case .failed(let failure): return L("face.model.failed." + failure.rawValue)
        }
    }

    private static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

/// The App Store style download control: a ring that fills, with a stop square to cancel.
private struct FaceModelDownloadRing: View {
    let fraction: Double
    let tint: Color
    let cancel: () -> Void

    var body: some View {
        Button(action: cancel) {
            ZStack {
                Circle().stroke(tint.opacity(0.2), lineWidth: 3)
                Circle().trim(from: 0, to: max(0.02, min(1, fraction)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tint).frame(width: 9, height: 9)
            }
            .frame(width: 28, height: 28)
            .contentShape(Circle())
            .animation(.smooth(duration: 0.3), value: fraction)
        }
        .buttonStyle(.plain)
        .help(L("face.model.cancel"))
        .accessibilityLabel(L("face.model.cancel"))
        .accessibilityValue(Text(fraction, format: .percent.precision(.fractionLength(0))))
    }
}
