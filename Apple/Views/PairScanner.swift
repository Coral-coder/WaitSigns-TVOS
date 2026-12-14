import SwiftUI
import AVFoundation
import Vision

/// Reads the code the Windows app shows and hands back its parkwait://pair link.
final class QRCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.lightwave.wait.qr")
    private var found = false
    var onLink: ((URL) -> Void)?

    enum Problem: Error { case noCamera }

    func start() throws {
        #if os(iOS)
        let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
            ?? AVCaptureDevice.default(for: .video)
        #else
        let device = AVCaptureDevice.default(for: .video)
        #endif
        guard let device else { throw Problem.noCamera }
        let input = try AVCaptureDeviceInput(device: device)
        session.beginConfiguration()
        if session.canAddInput(input) { session.addInput(input) }
        let out = AVCaptureVideoDataOutput()
        out.alwaysDiscardsLateVideoFrames = true
        out.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(out) { session.addOutput(out) }
        session.commitConfiguration()
        queue.async { self.session.startRunning() }
    }

    func stop() {
        queue.async { self.session.stopRunning() }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !found, let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
        let req = VNDetectBarcodesRequest()
        req.symbologies = [.qr]
        try? VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform([req])
        guard let text = req.results?.compactMap(\.payloadStringValue).first(where: { $0.lowercased().hasPrefix("parkwait://pair") }),
              let url = URL(string: text) else { return }
        found = true
        DispatchQueue.main.async { self.onLink?(url) }
    }
}

struct PairScannerView: View {
    @Environment(\.dismiss) private var dismiss
    let onLink: (URL) -> Void
    @State private var camera = QRCamera()
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let problem {
                    Text(problem).foregroundStyle(.white).multilineTextAlignment(.center).padding()
                } else {
                    CameraPreview(session: camera.session).ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 22)
                        .stroke(Theme.gold, lineWidth: 3)
                        .frame(width: 250, height: 250)
                }
            }
            .navigationTitle("Scan the server's code")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 440)
        #endif
        .task { await begin() }
        .onDisappear { camera.stop() }
    }

    private func begin() async {
        var allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard allowed else {
            problem = "Camera access is off for ParkWait in Settings."
            return
        }
        camera.onLink = { url in
            onLink(url)
            dismiss()
        }
        do { try camera.start() } catch { problem = "No camera found on this device." }
    }
}

#if os(iOS)
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ v: PreviewView, context: Context) {}
}
#else
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        let root = CALayer()
        v.layer = root
        v.wantsLayer = true
        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        preview.frame = v.bounds
        root.addSublayer(preview)
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        v.layer?.sublayers?.first?.frame = v.bounds
    }
}
#endif
