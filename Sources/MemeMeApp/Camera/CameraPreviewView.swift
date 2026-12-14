import AppKit
import AVFoundation
import QuartzCore
import SwiftUI

/// Observes `session.isRunning` from a nonisolated context, so the KVO callback is never
/// treated as main-actor code; `onChange` runs on whatever thread AVFoundation reports from.
private func observePreviewSessionRunning(
    _ session: AVCaptureSession,
    onChange: @escaping @Sendable (Bool) -> Void
) -> NSKeyValueObservation {
    session.observe(\.isRunning, options: [.initial, .new]) { observed, _ in
        onChange(observed.isRunning)
    }
}

/// The live, mirrored camera preview. It takes no clicks.
struct CameraPreviewView: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> PreviewHostView {
        PreviewHostView(session: session)
    }

    func updateNSView(_ nsView: PreviewHostView, context: Context) {
        nsView.attach(session)
    }
}

extension CameraPreviewView {
    /// Layer-backed view showing the session, aspect fill, mirrored.
    final class PreviewHostView: NSView {
        let previewLayer: AVCaptureVideoPreviewLayer
        private var runningObservation: NSKeyValueObservation?

        private static let backdrop = CGColor(red: 38.0 / 255.0, green: 40.0 / 255.0, blue: 46.0 / 255.0, alpha: 1)

        init(session: AVCaptureSession) {
            previewLayer = AVCaptureVideoPreviewLayer(session: session)
            super.init(frame: NSRect(x: 0, y: 0, width: 120, height: 120))
            wantsLayer = true
            previewLayer.videoGravity = .resizeAspectFill
            installLayerIfNeeded()
            watchRunningState(of: session)
        }

        required init?(coder: NSCoder) {
            return nil
        }

        override var isFlipped: Bool { false }

        func attach(_ session: AVCaptureSession) {
            guard previewLayer.session !== session else { return }
            previewLayer.session = session
            watchRunningState(of: session)
        }

        // MARK: Layout

        override func layout() {
            super.layout()
            layoutLayer()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            layoutLayer()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            installLayerIfNeeded()
            applyMirroring()
        }

        // MARK: Private

        private func installLayerIfNeeded() {
            guard let root = layer, previewLayer.superlayer == nil else { return }
            root.backgroundColor = PreviewHostView.backdrop
            root.masksToBounds = true
            previewLayer.frame = bounds
            root.addSublayer(previewLayer)
        }

        private func watchRunningState(of session: AVCaptureSession) {
            runningObservation = observePreviewSessionRunning(session) { [weak self] _ in
                let view = self
                Task { @MainActor in
                    view?.applyMirroring()
                }
            }
        }

        /// Mirrors the preview through its connection once the connection exists (after the session gets its input).
        private func applyMirroring() {
            guard let connection = previewLayer.connection, connection.isVideoMirroringSupported else { return }
            if connection.automaticallyAdjustsVideoMirroring {
                connection.automaticallyAdjustsVideoMirroring = false
            }
            if !connection.isVideoMirrored {
                connection.isVideoMirrored = true
            }
        }

        private func layoutLayer() {
            installLayerIfNeeded()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            CATransaction.commit()
        }
    }
}
