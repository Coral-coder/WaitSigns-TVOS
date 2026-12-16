import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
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

    /// Looks for a code again after one was read.
    func rearm() {
        queue.async { self.found = false }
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

/// Stays open after a code is read and shows the result, so nothing closes until the person taps Done.
struct PairScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PlannerModel.self) private var model
    @State private var camera = QRCamera()
    @State private var problem: String?
    @State private var needsSettings = false
    @State private var ready = false
    @State private var read = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let problem {
                    VStack(spacing: 16) {
                        Text(problem).foregroundStyle(.white).multilineTextAlignment(.center)
                        if needsSettings {
                            Button("Open Settings") { openCameraSettings() }
                                .buttonStyle(.borderedProminent)
                        }
                        #if os(iOS)
                        Text("The iPhone Camera app can also scan the code and open Park Pulse.")
                            .font(.footnote).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                        #endif
                    }
                    .padding()
                } else if read {
                    VStack(spacing: 16) {
                        Image(systemName: "qrcode").font(.system(size: 44)).foregroundStyle(Theme.gold)
                        if let r = model.homeServer.pairResult {
                            Text(r).foregroundStyle(.white).multilineTextAlignment(.center)
                            Button("Done") { dismiss() }.buttonStyle(.borderedProminent)
                            Button("Scan again") {
                                read = false
                                camera.rearm()
                            }
                            .foregroundStyle(.white)
                        } else {
                            Text("Code read. Connecting to the home server…").foregroundStyle(.white)
                            ProgressView().tint(.white)
                        }
                    }
                    .padding()
                } else if ready {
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
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else {
                needsSettings = true
                problem = "Park Pulse needs the camera to read the server's code."
                return
            }
        case .denied:
            needsSettings = true
            problem = "Camera access is off for Park Pulse. Turn it on in Settings."
            return
        case .restricted:
            problem = "The camera is restricted on this device (Screen Time or a profile)."
            return
        @unknown default:
            problem = "Park Pulse can't use the camera on this device."
            return
        }
        camera.onLink = { url in
            if model.homeServer.apply(link: url, announce: false) {
                read = true
            } else {
                camera.rearm()
            }
        }
        do {
            try camera.start()
            ready = true
        } catch QRCamera.Problem.noCamera {
            problem = "No camera found on this device."
        } catch {
            problem = "The camera didn't start: \(error.localizedDescription)"
        }
    }

    private func openCameraSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #else
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") { NSWorkspace.shared.open(url) }
        #endif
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
