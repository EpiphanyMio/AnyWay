import SwiftUI
import NetworkExtension

struct TunnelControls: View {
    @Environment(\.scenePhase) private var phase
    @State private var manager: NETunnelProviderManager?
    @State private var status: NEVPNStatus = .invalid
    @State private var busy = false
    @State private var failure: String?

    private var providerID: String { (Bundle.main.bundleIdentifier ?? "") + ".tunnel" }

    private var label: String {
        switch status {
        case .connected: return L("已连接")
        case .connecting, .reasserting: return L("连接中")
        case .disconnecting: return L("断开中")
        default: return L("未连接")
        }
    }

    var body: some View {
        LabeledContent(L("内置隧道"), value: label)
        Button(status == .connected ? L("断开内置隧道") : L("连接内置隧道")) {
            if status == .connected {
                manager?.connection.stopVPNTunnel()
            } else {
                Task { await refresh(connect: true) }
            }
        }
        .disabled(busy || [.connecting, .reasserting, .disconnecting].contains(status))
        .task(id: phase) {
            if phase == .active { await refresh(connect: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NEVPNStatusDidChange)) { event in
            guard let connection = manager?.connection,
                  event.object as? NEVPNConnection === connection else { return }
            status = connection.status
        }
        if let failure {
            Text(failure).font(.footnote).foregroundStyle(.secondary)
        }
    }

    @MainActor
    private func refresh(connect: Bool) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let managers = try await NETunnelProviderManager.loadAllFromPreferences()
            manager = managers.first {
                ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == providerID
            }
            status = manager?.connection.status ?? .invalid
            guard connect else { return }
            failure = nil
            let current = manager ?? NETunnelProviderManager()
            if manager == nil || !current.isEnabled {
                let config = NETunnelProviderProtocol()
                config.providerBundleIdentifier = providerID
                config.serverAddress = "10.7.0.1"
                current.protocolConfiguration = config
                current.localizedDescription = L("AnyWay 本机隧道")
                current.isEnabled = true
                try await current.saveToPreferences()
                try await current.loadFromPreferences()
                manager = current
            }
            if current.connection.status == .disconnected {
                try current.connection.startVPNTunnel()
            }
            status = current.connection.status
        } catch {
            failure = L("内置隧道不可用（{0}）。请检查 VPN 授权和网络扩展签名，或使用 LocalDevVPN。", "\(error.localizedDescription)")
        }
    }
}
