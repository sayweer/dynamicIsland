import AVFoundation
import AppKit
import Combine
import SwiftUI

/// Webcam mirror shown inside the island. The session only runs while the tab is visible.
@MainActor
final class CameraManager: ObservableObject {
    @Published private(set) var authorized: Bool?
    @Published private(set) var isRunning = false
    /// İzin var ama kullanılabilir kamera cihazı yok / input eklenemedi.
    @Published private(set) var unavailable = false
    /// Unutulan ayna kendini kapattı; ışık saatlerce yanmasın.
    @Published private(set) var timedOut = false

    // AVCaptureSession thread-safe ve tüm mutasyonları sessionQueue'da seri;
    // önizleme katmanı da main'de okur — bu yüzden aktör-izole değil.
    nonisolated(unsafe) let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "dynamicisland.camera")
    /// Ayna şu anda ekranda mı. İzin penceresi açıkken ada kapanabilir; izin sonradan
    /// verildiğinde görünmeyen bir ayna için kamera ışığı yanmamalı.
    private var wanted = false
    private var timeout: DispatchWorkItem?
    private static let limit: TimeInterval = 180

    func start() {
        wanted = true
        timedOut = false
        timeout?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.stop()
            self?.timedOut = true
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.limit, execute: work)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorized = true
            startSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.authorized = granted
                    if granted, self.wanted { self.startSession() }
                }
            }
        default:
            authorized = false
        }
    }

    private func startSession() {
        // Tüm session erişimi tek seri kuyrukta (yarış yok). Mevcut input'un cihazı
        // güncel varsayılan kameradan farklıysa (ilk kurulum, kopma, cihaz değişimi)
        // yeniden yapılandır — kopmuş kameranın stale input'u siyah görüntü vermesin.
        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let device = AVCaptureDevice.default(for: .video) else {
                Task { @MainActor in
                    self.unavailable = true
                    self.isRunning = false
                }
                return
            }
            let currentDevice = (self.session.inputs.first as? AVCaptureDeviceInput)?.device
            if currentDevice != device {
                self.session.beginConfiguration()
                self.session.inputs.forEach { self.session.removeInput($0) }
                // Aynanın işi ayrıntı göstermek; kamera desteklemiyorsa sıradan kalite.
                if let input = try? AVCaptureDeviceInput(device: device),
                   self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                self.session.sessionPreset = self.session.canSetSessionPreset(.high) ? .high : .medium
                self.session.commitConfiguration()
            }
            guard !self.session.inputs.isEmpty else {
                Task { @MainActor in
                    self.unavailable = true
                    self.isRunning = false
                }
                return
            }
            if !self.session.isRunning {
                self.session.startRunning()
            }
            Task { @MainActor in
                self.unavailable = false
                self.isRunning = true
            }
        }
    }

    func stop() {
        wanted = false
        timeout?.cancel()
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            Task { @MainActor in self.isRunning = false }
        }
    }
}

/// AppKit-backed preview layer, mirrored like a real mirror.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        if let connection = layer.connection {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = true
        }
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        nsView.layer?.sublayers?.first?.frame = nsView.bounds
    }
}
