import SwiftUI
import AVFoundation

struct ScanConfiguration: View {
    let imported: (RouteConfiguration, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link: ShareLink?
    @State private var client = ShareLink.randomHex(bytes: 16)
    @State private var message: String?
    @State private var reading = false
    @State private var transfer: Task<Void, Never>?
    @State private var scannerID = UUID()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let link {
                        Image(systemName: "doc.text").font(.largeTitle)
                        Text(L("只读快照 · JSON 配置 · {0} 字节", "\(link.size)")).font(.headline)
                        LabeledContent(L("来源")) {
                            Text(link.authority).font(.body.monospacedDigit()).textSelection(.enabled)
                        }
                        Text(L("导入将替换当前路线和参数，不会自动开始模拟。"))
                        Text(L("只在可信局域网使用。配置通过明文 HTTP 发送，同网可监听流量的人可能看到路线和令牌。"))
                            .font(.callout).foregroundStyle(.secondary)
                        if reading { ProgressView(L("接收中…")) }
                        Button(message == nil ? L("导入并替换当前配置") : L("重新尝试")) { receive(link) }
                            .buttonStyle(.borderedProminent).disabled(reading)
                    } else if message == nil {
                        CameraScanner { result in
                            guard link == nil, message == nil else { return }
                            do {
                                link = try ShareLink.parse(result.get())
                                client = ShareLink.randomHex(bytes: 16)
                            } catch { message = error.localizedDescription }
                        }
                        .id(scannerID).frame(height: 320).clipShape(RoundedRectangle(cornerRadius: 18))
                        .accessibilityLabel(L("扫码导入"))
                        Text(L("确认后才会连接电脑。")).foregroundStyle(.secondary)
                    }
                    if let message { Text(message).foregroundStyle(.secondary) }
                    if link != nil || message != nil {
                        Button(L("重新扫描")) { link = nil; message = nil; scannerID = UUID() }.disabled(reading)
                    }
                }.padding()
            }
            .navigationTitle(L("扫码导入"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("取消")) { transfer?.cancel(); dismiss() }
                }
            }
        }
        .onDisappear { transfer?.cancel() }
    }

    private func receive(_ link: ShareLink) {
        guard !reading else { return }
        reading = true
        message = nil
        let nonce = client
        transfer = Task { @MainActor in
            defer { reading = false }
            let request = Task.detached(priority: .userInitiated) { () throws -> (RouteConfiguration, Bool) in
                let data = try LocalSocket.fetch(link, client: nonce, confirm: false)
                try Task.checkCancellation()
                let configuration = try ConfigurationCodec.decode(data)
                try Task.checkCancellation()
                let confirmed = (try? LocalSocket.fetch(link, client: nonce, confirm: true)) != nil
                return (configuration, confirmed)
            }
            do {
                let (configuration, confirmed) = try await withTaskCancellationHandler(
                    operation: { try await request.value }, onCancel: { request.cancel() })
                guard !Task.isCancelled else { return }
                imported(configuration, confirmed)
                dismiss()
            } catch is DecodingError {
                message = L("文件内容无法识别，请选择由 AnyWay 导出的 JSON 配置。")
            } catch { message = error.localizedDescription }
        }
    }
}

private struct CameraScanner: UIViewControllerRepresentable {
    let result: (Result<String, Error>) -> Void
    func makeUIViewController(context: Context) -> CameraController {
        let controller = CameraController()
        controller.completion = result
        return controller
    }
    func updateUIViewController(_ uiViewController: CameraController, context: Context) {}
    static func dismantleUIViewController(_ controller: CameraController, coordinator: ()) {
        controller.finish()
    }
}

private final class CameraController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var completion: ((Result<String, Error>) -> Void)?
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "AnyWay.scan")
    private var preview: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
            DispatchQueue.main.async {
                guard let self, self.completion != nil else { return }
                if granted { self.start() }
                else { self.fail(L("请允许访问相机以扫描二维码。")) }
            }
        }
    }

    private func start() {
        let output = AVCaptureMetadataOutput()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input), session.canAddOutput(output) else {
            fail(L("无法启动相机。请在实体 iPhone 上检查相机授权。"))
            return
        }
        session.addInput(input)
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: .main)
        guard output.availableMetadataObjectTypes.contains(.qr) else {
            fail(L("无法启动相机。请在实体 iPhone 上检查相机授权。"))
            return
        }
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        preview = layer
        let capture = session
        queue.async { capture.startRunning() }
    }

    private func fail(_ message: String) {
        completion?(.failure(NSError(domain: "AnyWay.Camera", code: 1,
                                     userInfo: [NSLocalizedDescriptionKey: message])))
        finish()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard let match = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let text = match.stringValue else { return }
        completion?(.success(text))
        finish()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    func finish() {
        completion = nil
        let capture = session
        queue.async { if capture.isRunning { capture.stopRunning() } }
    }
}
