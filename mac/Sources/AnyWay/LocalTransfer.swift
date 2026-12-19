import Foundation
import CryptoKit
import Darwin

enum TransferError: Error, LocalizedError {
    case code, address, network, checksum, size

    var errorDescription: String? {
        switch self {
        case .code: return L("此二维码不是有效的局域网配置。")
        case .address: return L("来源不在当前局域网内。")
        case .network: return L("传输中断或二维码已失效，请检查本地网络权限后重新扫码。")
        case .checksum: return L("配置大小或校验值不符。")
        case .size: return L("分享配置最大 4 MiB。")
        }
    }
}

struct LocalInterface: Hashable, Identifiable, Sendable {
    let name: String
    let number: UInt32
    let mask: UInt32
    var id: String { name + "/" + host }
    var host: String { [24, 16, 8, 0].map { String((number >> $0) & 255) }.joined(separator: ".") }
    func contains(_ other: UInt32) -> Bool { mask != 0 && (number & mask) == (other & mask) }

    static func privateIP(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var n: UInt32 = 0
        for part in parts {
            guard let byte = UInt8(part), String(byte) == part else { return nil }
            n = (n << 8) | UInt32(byte)
        }
        guard (n >> 24) == 10 || (n >> 20) == 0xac1 || (n >> 16) == 0xc0a8 else { return nil }
        return n
    }

    static var available: [Self] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(first) }
        var result = [Self]()
        var cursor = head
        while let entry = cursor?.pointee {
            cursor = entry.ifa_next
            guard entry.ifa_flags & UInt32(IFF_UP) != 0,
                  entry.ifa_flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                  let addr = entry.ifa_addr, Int32(addr.pointee.sa_family) == AF_INET,
                  let netmask = entry.ifa_netmask else { continue }
            func number(_ ptr: UnsafeMutablePointer<sockaddr>) -> UInt32 {
                ptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                    UInt32(bigEndian: $0.pointee.sin_addr.s_addr)
                }
            }
            let iface = Self(name: String(cString: entry.ifa_name), number: number(addr), mask: number(netmask))
            if privateIP(iface.host) != nil && iface.mask > 0 { result.append(iface) }
        }
        return result
    }
}

struct ShareLink: Equatable, Sendable {
    static let limit = 4 * 1024 * 1024
    let host: String
    let port: UInt16
    let size: Int
    let token: String
    let hash: String

    var authority: String { "\(host):\(port)" }
    var route: String { "/v1/config/" + token }
    var code: String { "anyway:config:1:\(host):\(port):\(size):\(token):\(hash)" }

    static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func randomHex(bytes: Int) -> String {
        var rng = SystemRandomNumberGenerator()
        return (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: 0...255, using: &rng)) }.joined()
    }

    static func hex(_ text: String, length: Int) -> Bool {
        text.utf8.count == length && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func parse(_ code: String) throws -> Self {
        guard code.utf8.count < 256 else { throw TransferError.code }
        let parts = code.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 8, parts[0] == "anyway", parts[1] == "config", parts[2] == "1",
              LocalInterface.privateIP(parts[3]) != nil, let port = UInt16(parts[4]), port >= 49152,
              let size = Int(parts[5]), (1...limit).contains(size),
              hex(parts[6], length: 64), hex(parts[7], length: 64) else { throw TransferError.code }
        let link = Self(host: parts[3], port: port, size: size, token: parts[6], hash: parts[7])
        guard link.code == code else { throw TransferError.code }
        return link
    }

    func matchingInterface() throws -> LocalInterface {
        guard let target = LocalInterface.privateIP(host),
              let iface = LocalInterface.available.first(where: { $0.number != target && $0.contains(target) &&
                  target != (target & $0.mask) && target != (target | ~$0.mask) }) else { throw TransferError.address }
        return iface
    }

    func request(client: String, confirm: Bool) throws -> Data {
        guard Self.hex(client, length: 32) else { throw TransferError.code }
        let ack = confirm ? "X-AnyWay-Ack: \(hash)\r\n" : ""
        let header = "GET \(route) HTTP/1.1\r\nHost: \(authority)\r\nX-AnyWay-Client: \(client)\r\n"
        return Data((header + ack + "Connection: close\r\n\r\n").utf8)
    }

    func check(_ response: Data, confirm: Bool) throws -> Data {
        let delimiter = Data("\r\n\r\n".utf8)
        guard let split = response.range(of: delimiter), split.lowerBound <= 4096,
              let header = String(data: response[..<split.lowerBound], encoding: .ascii) else {
            throw TransferError.network
        }
        let lines = header.components(separatedBy: "\r\n")
        guard lines.first == (confirm ? "HTTP/1.1 204 No Content" : "HTTP/1.1 200 OK") else {
            throw TransferError.network
        }
        var headers = [String: String]()
        for line in lines.dropFirst() {
            let kv = line.components(separatedBy: ": ")
            guard kv.count == 2, headers[kv[0].lowercased()] == nil else { throw TransferError.network }
            headers[kv[0].lowercased()] = kv[1]
        }
        let body = Data(response[split.upperBound...])
        guard Set(headers.keys).isSubset(of: ["content-length", "content-type", "connection", "cache-control"]),
              headers["content-length"] == String(confirm ? 0 : size),
              body.count == (confirm ? 0 : size),
              confirm || (headers["content-type"] == "application/json" && Self.digest(body) == hash) else {
            throw TransferError.checksum
        }
        return body
    }
}

/// Numeric local IPv4 only. No resolver, proxy, redirect, cookie or file handling.
enum LocalSocket {
    static var now: Double { ProcessInfo.processInfo.systemUptime }

    static func address(_ number: UInt32, port: UInt16, _ operation: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = port.bigEndian
        a.sin_addr.s_addr = number.bigEndian
        return withUnsafePointer(to: &a) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { operation($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
    }

    static func opened() throws -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard fd >= 0 else { throw TransferError.network }
        do { try configure(fd); return fd } catch { Darwin.close(fd); throw error }
    }

    static func configure(_ fd: Int32) throws {
        var yes: Int32 = 1
        guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size)) == 0
        else { throw TransferError.network }
    }

    static func wait(_ fd: Int32, write: Bool = false, until deadline: Double,
                     canceled: () -> Bool = { false }) throws {
        var item = pollfd(fd: fd, events: Int16(write ? POLLOUT : POLLIN), revents: 0)
        while now < deadline && !canceled() {
            let n = poll(&item, 1, 100)
            if n > 0 { return }
            if n < 0 && errno != EINTR { break }
        }
        throw TransferError.network
    }

    static func send(_ data: Data, _ fd: Int32, until deadline: Double, canceled: () -> Bool) throws {
        try data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            guard let base = bytes.baseAddress else { return }
            var done = 0
            while done < data.count {
                try wait(fd, write: true, until: deadline, canceled: canceled)
                let sent = Darwin.send(fd, base.advanced(by: done), data.count - done, 0)
                if sent < 0 && (errno == EINTR || errno == EAGAIN) { continue }
                guard sent > 0 else { throw TransferError.network }
                done += sent
            }
        }
    }

    static func read(_ fd: Int32, limit: Int, until deadline: Double, headersOnly: Bool,
                     canceled: () -> Bool) throws -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: min(limit, 32768))
        while data.count <= limit {
            try wait(fd, until: deadline, canceled: canceled)
            let n = Darwin.recv(fd, &buffer, min(buffer.count, 1 + limit - data.count), 0)
            if n < 0 && (errno == EINTR || errno == EAGAIN) { continue }
            guard n >= 0 && data.count + n <= limit else { throw TransferError.network }
            if n == 0 { return data }
            data.append(buffer, count: n)
            if headersOnly && data.range(of: Data("\r\n\r\n".utf8)) != nil { return data }
        }
        throw TransferError.network
    }

    static func fetch(_ link: ShareLink, client: String, confirm: Bool) throws -> Data {
        let iface = try link.matchingInterface()
        guard let ip = LocalInterface.privateIP(link.host) else { throw TransferError.address }
        return try exchange(link, client: client, confirm: confirm, number: iface.number, target: ip)
    }

    #if DEBUG
    static func loopback(_ link: ShareLink, client: String, confirm: Bool) throws -> Data {
        guard link.host == "127.0.0.1" else { throw TransferError.address }
        return try exchange(link, client: client, confirm: confirm, number: 0x7f000001, target: 0x7f000001)
    }
    #endif

    private static func exchange(_ link: ShareLink, client: String, confirm: Bool,
                                 number: UInt32, target ip: UInt32) throws -> Data {
        let fd = try opened()
        defer { Darwin.close(fd) }
        let deadline = now + (confirm ? 4 : 15)
        let canceled = { Task.isCancelled }
        guard address(number, port: 0, { Darwin.bind(fd, $0, $1) }) == 0 else { throw TransferError.address }
        let result = address(ip, port: link.port) { Darwin.connect(fd, $0, $1) }
        guard result == 0 || errno == EINPROGRESS else { throw TransferError.network }
        try wait(fd, write: true, until: deadline, canceled: canceled)
        var error: Int32 = 0
        var n = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &n) == 0, error == 0 else { throw TransferError.network }
        try send(link.request(client: client, confirm: confirm), fd, until: deadline, canceled: canceled)
        let response = try read(fd, limit: (confirm ? 0 : link.size) + 4096, until: deadline,
                                headersOnly: false, canceled: canceled)
        return try link.check(response, confirm: confirm)
    }
}
