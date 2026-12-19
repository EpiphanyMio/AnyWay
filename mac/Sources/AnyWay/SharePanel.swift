import SwiftUI
import CoreImage
import CoreImage.CIFilterBuiltins

struct SharePanel: View {
    let snapshot: Data
    @Environment(\.dismiss) private var dismiss
    @State private var interfaces = LocalInterface.available
    @State private var selection = ""
    @State private var server: SnapshotServer?
    @State private var code: NSImage?
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(L("局域网分享"), systemImage: "qrcode").font(.title2.bold())
                Spacer()
                Button(L("完成")) { end(); dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(L("只读快照 · JSON 配置 · {0} 字节", "\(snapshot.count)"))
            Text(L("只在可信局域网使用。配置通过明文 HTTP 发送，同网可监听流量的人可能看到路线和令牌。"))
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
            Picker(L("选择本机局域网地址"), selection: $selection) {
                Text("—").tag("")
                ForEach(interfaces) { item in Text("\(item.name) · \(item.host)").tag(item.id) }
            }.disabled(server != nil)
            if interfaces.isEmpty { Text(L("未找到可用的私有 IPv4 网络。")) }
            if let code {
                Image(nsImage: code).interpolation(.none).padding(18).background(.white)
                    .frame(maxWidth: .infinity).accessibilityLabel(L("扫码导入"))
            }
            Text(L("请在 iPhone 上选择「扫码导入」。二维码 2 分钟后失效。")).font(.callout)
            Text(message).foregroundStyle(.secondary)
            HStack {
                Spacer()
                if server == nil {
                    Button(L("开始分享")) { start() }.disabled(selection.isEmpty).keyboardShortcut(.defaultAction)
                } else {
                    Button(L("停止分享")) { end() }
                }
            }
        }
        .padding(22).frame(width: 468)
        .onDisappear { end() }
        .onReceive(Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()) { _ in
            guard let server else { return }
            if server.status != .waiting { end() }
            else { message = L("等待手机确认，剩余 {0} 秒", "\(max(0, Int(ceil(server.deadline - LocalSocket.now))))") }
        }
    }

    private func start() {
        guard server == nil, let item = interfaces.first(where: { $0.id == selection }) else { return }
        do {
            let transfer = try SnapshotServer(interface: item, data: snapshot)
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(transfer.link.code.utf8)
            filter.correctionLevel = "M"
            guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 5, y: 5)),
                  let bitmap = CIContext().createCGImage(image, from: image.extent) else {
                transfer.close()
                throw TransferError.network
            }
            code = NSImage(cgImage: bitmap, size: image.extent.size)
            server = transfer
        } catch { message = error.localizedDescription }
    }

    private func end() {
        guard let server else { return }
        server.close()
        switch server.status {
        case .complete: message = L("配置已送达，分享已关闭。")
        case .expired: message = L("分享已超时，端口已关闭。")
        case .failed: message = L("传输失败，已停止分享。")
        default: message = L("分享已取消")
        }
        self.server = nil
        code = nil
    }
}
