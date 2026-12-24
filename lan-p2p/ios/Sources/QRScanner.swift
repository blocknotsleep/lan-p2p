import SwiftUI
import AVFoundation

struct QRScanner: View {
    let onCode: (String) -> Void
    let onCancel: () -> Void
    @State private var permission = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var error: String?
    @State private var invalid = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if permission == .authorized && error == nil {
                CameraPreview { code in
                    guard code.hasPrefix("lanp2p://"), code.utf8.count <= 512 else {
                        invalid = true
                        return false
                    }
                    onCode(code)
                    return true
                } onError: { error = "无法使用相机，请返回输入配对码。" }
                .ignoresSafeArea()
                RoundedRectangle(cornerRadius: 26)
                    .stroke(.mint, lineWidth: 3)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 320)
                    .padding(52)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 16) {
                HStack {
                    Button(action: onCancel) {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                            .background(.black.opacity(0.45), in: Circle())
                    }.accessibilityLabel("取消扫码")
                    Spacer()
                }
                Spacer()
                if let error { Text(error) }
                else if permission == .denied || permission == .restricted {
                    Text("请在设置中允许相机访问，或返回输入配对码。")
                } else if permission == .authorized {
                    Text(invalid ? "请使用局域互传的配对二维码" : "将电脑上的配对二维码对准取景框")
                        .padding(14).background(.black.opacity(0.55), in: Capsule())
                }
                if error != nil || permission == .denied || permission == .restricted {
                    Button("返回配对", action: onCancel).buttonStyle(.borderedProminent)
                    Spacer()
                }
            }
            .padding().multilineTextAlignment(.center).foregroundStyle(.white)
        }
        .task {
            if permission == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
                permission = AVCaptureDevice.authorizationStatus(for: .video)
            }
        }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let onCode: (String) -> Bool
    let onError: () -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var video: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let connection = video.connection, connection.isVideoOrientationSupported else { return }
            switch window?.windowScene?.interfaceOrientation {
            case .landscapeRight: connection.videoOrientation = .landscapeRight
            case .landscapeLeft: connection.videoOrientation = .landscapeLeft
            case .portraitUpsideDown: connection.videoOrientation = .portraitUpsideDown
            default: connection.videoOrientation = .portrait
            }
        }
    }

    final class Camera: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        let queue = DispatchQueue(label: "dev.lanp2p.scanner")
        let config: CameraPreview
        var finished = false

        init(_ config: CameraPreview) { self.config = config }

        func start() {
            queue.async {
                let output = AVCaptureMetadataOutput()
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input), self.session.canAddOutput(output) else {
                    DispatchQueue.main.async { if !self.finished { self.config.onError() } }
                    return
                }
                self.session.addInput(input)
                self.session.addOutput(output)
                guard output.availableMetadataObjectTypes.contains(.qr) else {
                    DispatchQueue.main.async { if !self.finished { self.config.onError() } }
                    return
                }
                output.setMetadataObjectsDelegate(self, queue: .main)
                output.metadataObjectTypes = [.qr]
                self.session.startRunning()
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard !finished, let qr = objects.first as? AVMetadataMachineReadableCodeObject,
                  let value = qr.stringValue, config.onCode(value) else { return }
            stop()
        }

        func stop() {
            finished = true
            queue.async { self.session.stopRunning() }
        }
    }

    func makeCoordinator() -> Camera { Camera(self) }
    func makeUIView(context: Context) -> Preview {
        let preview = Preview()
        preview.video.session = context.coordinator.session
        preview.video.videoGravity = .resizeAspectFill
        context.coordinator.start()
        return preview
    }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: Camera) { coordinator.stop() }
}
