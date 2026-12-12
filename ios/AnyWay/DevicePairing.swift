import Foundation
import UserNotifications

#if !targetEnvironment(simulator)
import Darwin
import IDevice
#endif

@MainActor
final class DevicePairing: NSObject, ObservableObject, NetServiceDelegate {
    @Published private(set) var isPaired = PairingRecord.exists
    @Published private(set) var isPairing = false
    @Published private(set) var pin: String?
    @Published private(set) var message: String?

    private let activity = DeviceActivity()
    private var timeout: Task<Void, Never>?
    #if !targetEnvironment(simulator)
    private var host: PairingHost?
    #endif

    func refresh() { isPaired = PairingRecord.exists }

    func start() {
        guard !isPairing else { return }
        #if targetEnvironment(simulator)
        message = DeviceError.unsupported.localizedDescription
        #else
        guard #available(iOS 27, *) else {
            message = DeviceError.unsupported.localizedDescription
            return
        }
        do {
            let host = try PairingHost()
            self.host = host
            host.service.delegate = self
            host.source.setEventHandler { [weak self] in self?.acceptConnection() }
            host.source.resume()
            host.service.publish()
            isPairing = true
            message = "在系统设置的「隐私与安全性 → 开发者模式」中选择「与 AnyWay 配对」。"
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            activity.begin("AnyWay 本机配对") { [weak self] in self?.cancel() }
            activity.enableBackgroundLocation()
            timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(120))
                guard !Task.isCancelled else { return }
                self?.finish("配对超时，请检查开发者模式和本地网络权限，再试一次。")
            }
        } catch {
            message = error.localizedDescription
        }
        #endif
    }

    func cancel() {
        guard isPairing else { return }
        finish("已取消配对。")
    }

    func forget() {
        guard !isPairing, isPaired else { return }
        do {
            try FileManager.default.removeItem(at: PairingRecord.url)
            isPaired = false
            message = nil
        } catch {
            message = "无法移除本机配对记录。"
        }
    }

    private func finish(_ text: String) {
        #if !targetEnvironment(simulator)
        host?.stop()
        host = nil
        #endif
        timeout?.cancel()
        timeout = nil
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["AnyWay.pairing.pin"])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["AnyWay.pairing.pin"])
        activity.end()
        pin = nil
        isPairing = false
        isPaired = PairingRecord.exists
        message = text
    }

    nonisolated func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        Task { @MainActor in
            #if !targetEnvironment(simulator)
            guard sender === host?.service else { return }
            finish("无法发布配对服务，请在系统设置中允许 AnyWay 访问本地网络。")
            #endif
        }
    }

    #if !targetEnvironment(simulator)
    private func acceptConnection() {
        guard let host, host.accepted == nil else { return }
        var remote = sockaddr_storage()
        var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let fd = withUnsafeMutablePointer(to: &remote) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.accept(host.fd, $0, &size) }
        }
        guard fd >= 0 else { return }
        // The published service is visible on Wi-Fi; accept this iPhone's addresses only.
        guard PairingHost.isThisPhone(remote) else {
            Darwin.close(fd)
            return
        }
        host.accepted = fd
        host.service.stop()
        host.source.cancel()
        let callbacks = PairingCallbacks(owner: self, host: host)
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try host.handshake(fd: fd, callbacks: callbacks) }
            DispatchQueue.main.async { [weak self] in
                host.closeAccepted()
                guard let self, self.host === host else { return }
                do {
                    try PairingRecord.save(result.get())
                    self.finish("本机配对成功。")
                } catch {
                    self.finish(error.localizedDescription)
                }
            }
        }
    }

    fileprivate func showPIN(_ value: String, for host: PairingHost) {
        guard self.host === host else { return }
        pin = value
        let content = UNMutableNotificationContent()
        content.title = "AnyWay 本机配对验证码"
        content.body = value
        content.interruptionLevel = .timeSensitive
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "AnyWay.pairing.pin",
                                                                     content: content, trigger: nil))
    }
    #endif
}

#if !targetEnvironment(simulator)
// The remote pairing port can change after a reboot. Only accept this phone's
// advertisement; the tunnel itself always connects over LocalDevVPN.
@MainActor
final class LocalPairingPort: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private let browser = NetServiceBrowser()
    private var services: [NetService] = []
    private var port: UInt16?

    func resolve() async throws -> UInt16 {
        browser.delegate = self
        browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
        defer {
            browser.stop()
            services.forEach { $0.stop() }
        }
        for _ in 0..<20 {
            if let port { return port }
            try await Task.sleep(for: .milliseconds(100))
        }
        return port ?? 49152
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        services.append(service)
        service.delegate = self
        service.resolve(withTimeout: 2)
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard let value = UInt16(exactly: sender.port), value > 0 else { return }
        for data in sender.addresses ?? [] {
            var address = sockaddr_storage()
            guard data.count >= MemoryLayout<sockaddr>.size,
                  data.count <= MemoryLayout<sockaddr_storage>.size else { continue }
            _ = withUnsafeMutableBytes(of: &address) { data.copyBytes(to: $0) }
            if PairingHost.isThisPhone(address) {
                port = value
                return
            }
        }
    }
}

private final class PairingCallbacks: @unchecked Sendable {
    weak var owner: DevicePairing?
    let host: PairingHost

    init(owner: DevicePairing, host: PairingHost) {
        self.owner = owner
        self.host = host
    }
}

private func displayPIN(_ pin: UnsafePointer<CChar>?, _ context: UnsafeMutableRawPointer?) {
    guard let pin, let context else { return }
    let callbacks = Unmanaged<PairingCallbacks>.fromOpaque(context).takeUnretainedValue()
    let value = String(cString: pin)
    DispatchQueue.main.async { callbacks.owner?.showPIN(value, for: callbacks.host) }
}

private final class PairingHost: @unchecked Sendable {
    let fd: Int32
    let source: DispatchSourceRead
    let service: NetService
    private let handle: OpaquePointer
    // The main queue owns the descriptor. Cancellation shuts down the connection;
    // the handshake completion closes it after idevice releases its duplicate.
    var accepted: Int32?

    init() throws {
        var host: OpaquePointer?
        var name: UnsafeMutablePointer<CChar>?
        var txt: UnsafeMutablePointer<UInt8>?
        var count = 0
        try checkDevice(pairable_host_prepare("AnyWay", nil, false, &host, &name, &txt, &count, nil),
                        "无法创建本机配对身份")
        defer {
            if let name { idevice_string_free(name) }
            if let txt { idevice_data_free(txt, UInt(count)) }
        }
        let handle = try requireHandle(host, "无法创建本机配对身份")
        do {
            guard let name, let txt,
                  let fields = try PropertyListSerialization.propertyList(
                      from: Data(bytes: txt, count: count), format: nil
                  ) as? [String: String] else {
                throw DeviceError.developerService("无法读取配对服务信息。")
            }
            let (fd, port) = try Self.listen()
            self.handle = handle
            self.fd = fd
            source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
            source.setCancelHandler { Darwin.close(fd) }
            service = NetService(domain: "local.", type: "_remotepairing-pairable-host._tcp.",
                                 name: String(cString: name), port: Int32(port))
            service.setTXTRecord(NetService.data(fromTXTRecord: fields.mapValues { Data($0.utf8) }))
        } catch {
            pairable_host_free(handle)
            throw error
        }
    }

    func stop() {
        service.stop()
        source.cancel()
        if let accepted { shutdown(accepted, SHUT_RDWR) }
    }

    func closeAccepted() {
        if let accepted { Darwin.close(accepted) }
        accepted = nil
    }

    func handshake(fd: Int32, callbacks: PairingCallbacks) throws -> Data {
        var file: OpaquePointer?
        try checkDevice(pairable_host_accept_fd(handle, fd, displayPIN,
                                               Unmanaged.passUnretained(callbacks).toOpaque(), nil, &file),
                        "配对失败，请重新尝试")
        let record = try requireHandle(file, "系统未返回配对记录")
        defer { rp_pairing_file_free(record) }
        var data: UnsafeMutablePointer<UInt8>?
        var size = 0
        try checkDevice(rp_pairing_file_to_bytes(record, &data, &size), "无法保存本机配对")
        guard let data else { throw DeviceError.developerService("系统返回了空的配对记录。") }
        defer { idevice_data_free(data, UInt(size)) }
        return Data(bytes: data, count: size)
    }

    private static func listen() throws -> (Int32, UInt16) {
        let fd = Darwin.socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
        let failed = DeviceError.developerService("无法开启本机配对监听。")
        guard fd >= 0 else { throw failed }
        var v6Only: Int32 = 0
        let dualStack = setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &v6Only, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in6()
        var length = socklen_t(MemoryLayout<sockaddr_in6>.size)
        address.sin6_len = UInt8(length)
        address.sin6_family = sa_family_t(AF_INET6)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(fd, $0, length) }
        }
        let status = withUnsafeMutablePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        guard dualStack == 0, bound == 0, status == 0,
              fcntl(fd, F_SETFL, O_NONBLOCK) != -1, Darwin.listen(fd, 4) == 0 else {
            Darwin.close(fd)
            throw failed
        }
        return (fd, UInt16(bigEndian: address.sin6_port))
    }

    static func isThisPhone(_ address: sockaddr_storage) -> Bool {
        let remote = withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1, addressBytes)
        }
        guard let remote else { return false }
        if remote.count == 4, remote.first == 127 { return true }
        if remote == Array(repeating: 0, count: 15) + [1] { return true }

        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let interfaces else { return false }
        defer { freeifaddrs(interfaces) }
        var current: UnsafeMutablePointer<ifaddrs>? = interfaces
        while let interface = current?.pointee {
            if let local = interface.ifa_addr, addressBytes(local) == remote { return true }
            current = interface.ifa_next
        }
        return false
    }

    private static func addressBytes(_ pointer: UnsafePointer<sockaddr>) -> [UInt8]? {
        if pointer.pointee.sa_family == sa_family_t(AF_INET) {
            let address = pointer.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            return withUnsafeBytes(of: address, Array.init)
        }
        guard pointer.pointee.sa_family == sa_family_t(AF_INET6) else { return nil }
        let address = pointer.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
        let bytes = withUnsafeBytes(of: address, Array.init)
        if bytes.prefix(12).elementsEqual(Array(repeating: 0, count: 10) + [255, 255]) {
            return Array(bytes.suffix(4))
        }
        return bytes
    }

    deinit { pairable_host_free(handle) }
}
#endif
