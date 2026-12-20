import AVFoundation
import AppKit
import SwiftUI

/// A quick front-camera mirror. The session only runs while the mirror is shown,
/// so the camera light is off the rest of the time.
final class CameraMirror: ObservableObject, @unchecked Sendable {
    enum Access { case unknown, granted, denied, noCamera }

    @Published private(set) var access: Access = .unknown
    let session = AVCaptureSession()

    /// One preview layer for the app's lifetime. Each time the mirror opens,
    /// SwiftUI builds a new host view; if every view made its own layer, the
    /// fading-out old layer would still own the session's video connection and
    /// the new one would stay gray. Re-parenting this single layer avoids that.
    let previewLayer: AVCaptureVideoPreviewLayer

    private let queue = DispatchQueue(label: "inlet.camera")
    private var configured = false
    private var wanted = false

    init() {
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        previewLayer.videoGravity = .resizeAspectFill
        // The connection only exists once the session has an input.
        NotificationCenter.default.addObserver(forName: AVCaptureSession.didStartRunningNotification,
                                               object: session, queue: .main) { [weak self] _ in
            self?.applyMirroring()
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: access = .granted
        case .notDetermined: access = .unknown
        default: access = .denied
        }
    }

    func start() {
        wanted = true
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.access = granted ? .granted : .denied
                    if granted && self.wanted { self.run() }
                }
            }
        default:
            access = .denied
        }
    }

    /// Asks for camera permission without turning the camera on.
    func requestAccess() {
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async { self?.access = granted ? .granted : .denied }
        }
    }

    /// Re-reads the permission (e.g. after the user changes it in System Settings).
    func refreshAccess() {
        guard access != .noCamera else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: access = .granted
        case .notDetermined: access = .unknown
        default: access = .denied
        }
    }

    func stop() {
        wanted = false
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")!)
    }

    private func run() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured && !self.configure() {
                DispatchQueue.main.async { self.access = .noCamera }
                return
            }
            if self.wanted && !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func configure() -> Bool {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video, position: .unspecified)
        // Prefer the built-in FaceTime camera over Continuity/external cameras.
        guard let device = discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera })
                ?? AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        session.sessionPreset = .high
        if session.canAddInput(input) { session.addInput(input) }
        session.commitConfiguration()
        configured = true
        DispatchQueue.main.async { self.access = .granted }
        return true
    }
}

/// Mirrored, aspect-filled live preview hosting the shared preview layer.
struct CameraPreview: NSViewRepresentable {
    let camera: CameraMirror

    func makeNSView(context: Context) -> HostView {
        let view = HostView()
        view.adopt(camera.previewLayer)
        camera.applyMirroring()
        return view
    }

    func updateNSView(_ nsView: HostView, context: Context) {
        nsView.adopt(camera.previewLayer)
    }

    final class HostView: NSView {
        private weak var hosted: CALayer?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
        }

        required init?(coder: NSCoder) { fatalError() }

        /// Moves the layer here (removing it from any previous host view).
        func adopt(_ preview: CALayer) {
            guard preview.superlayer !== layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview.removeFromSuperlayer()
            layer?.addSublayer(preview)
            preview.frame = bounds
            CATransaction.commit()
            hosted = preview
        }

        override func layout() {
            super.layout()
            guard let hosted, hosted.superlayer === layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            hosted.frame = bounds
            CATransaction.commit()
        }
    }
}

extension CameraMirror {
    func applyMirroring() {
        guard let c = previewLayer.connection, c.isVideoMirroringSupported else { return }
        c.automaticallyAdjustsVideoMirroring = false
        c.isVideoMirrored = true
    }
}
