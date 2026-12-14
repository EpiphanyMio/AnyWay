import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider {
    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        let mask = "255.255.255.255"
        let peer = Loopback.peer.map(String.init).joined(separator: ".")
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let ip = NEIPv4Settings(addresses: [Loopback.local.map(String.init).joined(separator: ".")], subnetMasks: [mask])
        ip.includedRoutes = [NEIPv4Route(destinationAddress: peer, subnetMask: mask)]
        ip.excludedRoutes = [.default()]
        settings.ipv4Settings = ip
        setTunnelNetworkSettings(settings) { [weak self] error in
            if error == nil { self?.receive() }
            completionHandler(error)
        }
    }

    private func receive() {
        packetFlow.readPackets { [weak self] packets, families in
            guard let self else { return }
            let replies = zip(packets, families).compactMap { packet, family in
                family.int32Value == AF_INET ? Loopback.reflect(packet) : nil
            }
            if !replies.isEmpty {
                self.packetFlow.writePackets(replies, withProtocols: Array(repeating: NSNumber(value: AF_INET), count: replies.count))
            }
            self.receive()
        }
    }
}
