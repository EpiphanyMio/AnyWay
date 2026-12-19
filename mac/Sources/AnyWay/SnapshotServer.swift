import Foundation
import Darwin

/// A read-only, single-client HTTP transfer. Only the worker accesses the socket.
final class SnapshotServer: @unchecked Sendable {
    enum State { case waiting, complete, failed, expired, canceled }
    let link: ShareLink
    let deadline: Double
    private let fd: Int32
    private let network: LocalInterface
    private var bytes: Data
    private let lock = NSLock()
    private let group = DispatchGroup()
    private var canceled = false
    private var result = State.waiting
    private var receiver: String?
    private var delivered = false
    private var attempts = 0

    var status: State { lock.withLock { result } }
    private var stopped: Bool { lock.withLock { canceled } }

    convenience init(interface: LocalInterface, data: Data) throws {
        guard LocalInterface.available.contains(interface) else { throw TransferError.address }
        try self.init(selected: interface, data: data, lifetime: 120)
    }

    #if DEBUG
    static func localTest(_ data: Data, lifetime: Double = 2) throws -> SnapshotServer {
        try SnapshotServer(selected: LocalInterface(name: "test", number: 0x7f000001, mask: 0xff000000),
                           data: data, lifetime: lifetime)
    }
    #endif

    private init(selected: LocalInterface, data: Data, lifetime: Double) throws {
        guard (1...ShareLink.limit).contains(data.count) else { throw TransferError.size }
        let listener = try Self.listenOn(selected)
        fd = listener.0
        network = selected
        bytes = data
        deadline = LocalSocket.now + lifetime
        link = ShareLink(host: selected.host, port: listener.1, size: data.count,
                         token: ShareLink.randomHex(bytes: 32), hash: ShareLink.digest(data))
        DispatchQueue.global(qos: .utility).async(group: group) { [self] in serve() }
    }

    private static func listenOn(_ interface: LocalInterface) throws -> (Int32, UInt16) {
        for _ in 0..<24 {
            let fd = try LocalSocket.opened()
            var bound = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let success = LocalSocket.address(interface.number, port: 0) { Darwin.bind(fd, $0, $1) } == 0
            let read = withUnsafeMutablePointer(to: &bound) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
            }
            let port = UInt16(bigEndian: bound.sin_port)
            if success, read == 0, port >= 49152, Darwin.listen(fd, 4) == 0 { return (fd, port) }
            Darwin.close(fd)
        }
        throw TransferError.network
    }

    func close() {
        lock.withLock { canceled = true }
        group.wait()
    }

    private func serve() {
        var outcome = State.expired
        defer {
            Darwin.close(fd)
            bytes = Data()
            lock.withLock { result = canceled && outcome != .complete ? .canceled : outcome }
        }
        while !stopped && LocalSocket.now < deadline {
            do { try LocalSocket.wait(fd, until: deadline, canceled: { self.stopped }) }
            catch {
                if !stopped && LocalSocket.now < deadline { outcome = .failed }
                return
            }
            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let peer = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(fd, $0, &len) }
            }
            if peer < 0 {
                if errno == EAGAIN || errno == EINTR { continue }
                outcome = .failed
                return
            }
            defer { Darwin.close(peer) }
            guard network.contains(UInt32(bigEndian: addr.sin_addr.s_addr)) else { continue }
            do {
                try LocalSocket.configure(peer)
                if let done = try handle(peer) { outcome = done; return }
            } catch {
                if attempts >= 4 && !delivered { outcome = .failed; return }
            }
        }
    }

    private func handle(_ peer: Int32) throws -> State? {
        let data = try LocalSocket.read(peer, limit: 4096, until: min(deadline, LocalSocket.now + 3),
                                        headersOnly: true, canceled: { self.stopped })
        guard let text = String(data: data, encoding: .ascii), text.hasSuffix("\r\n\r\n"),
              !stopped, LocalSocket.now < deadline else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        var headers = [String: String]()
        for row in lines.dropFirst().dropLast(2) {
            let kv = row.components(separatedBy: ": ")
            guard kv.count == 2, headers[kv[0].lowercased()] == nil else { return nil }
            headers[kv[0].lowercased()] = kv[1]
        }
        func send(_ body: Data) throws {
            try LocalSocket.send(body, peer, until: deadline, canceled: { self.stopped })
        }
        guard lines.first == "GET \(link.route) HTTP/1.1", headers["host"] == link.authority,
              Set(headers.keys).isSubset(of: ["host", "connection", "x-anyway-client", "x-anyway-ack"]),
              let client = headers["x-anyway-client"], ShareLink.hex(client, length: 32),
              receiver == nil || receiver == client else {
            try send(Data("HTTP/1.1 404 Not Found\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8))
            return nil
        }
        if let ack = headers["x-anyway-ack"] {
            guard delivered && ack == link.hash else { return nil }
            try send(Data("HTTP/1.1 204 No Content\r\nConnection: close\r\nContent-Length: 0\r\n\r\n".utf8))
            return .complete
        }
        guard attempts < 4 else { return .failed }
        receiver = client
        attempts += 1
        let response = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n"
            + "Content-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        try send(Data(response.utf8))
        try send(bytes)
        delivered = true
        return nil
    }
}
