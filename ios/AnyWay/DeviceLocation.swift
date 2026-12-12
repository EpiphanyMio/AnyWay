import Foundation
#if !targetEnvironment(simulator)
import IDevice
import Darwin
#endif

struct LocationNotWritten: LocalizedError {
    let underlying: Error
    var errorDescription: String? { underlying.localizedDescription }
}

protocol LocationDevice: Sendable {
    func set(_ point: Coordinate) async throws
    func clear() async throws
}

#if targetEnvironment(simulator)
actor DeviceLocation: LocationDevice {
    func set(_ point: Coordinate) async throws { throw DeviceError.unsupported }
    func clear() async throws { throw DeviceError.unsupported }
}

actor PreviewLocation: LocationDevice {
    private var point: Coordinate?
    func set(_ point: Coordinate) { self.point = point }
    func clear() { point = nil }
}
#else
final class DeviceLocation: LocationDevice, @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.anyway.ios.location", qos: .userInitiated)
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var server: OpaquePointer?
    private var simulation: OpaquePointer?
    private var pairingPort: UInt16 = 49152

    func set(_ point: Coordinate) async throws {
        try await perform {
            var attemptStarted = false
            do {
                try self.transact {
                    attemptStarted = true
                    try checkDevice(location_simulation_set($0, point.latitude, point.longitude), "写入定位失败")
                }
            } catch is DeveloperImage.DownloadRequired where !attemptStarted {
                throw DeveloperImage.DownloadRequired()
            } catch {
                if !attemptStarted { throw LocationNotWritten(underlying: error) }
                throw error
            }
        }
    }

    func clear() async throws {
        try await perform {
            defer { self.close() }
            try self.transact { try checkDevice(location_simulation_clear($0), "恢复真实定位失败") }
        }
    }

    private func perform(_ operation: @escaping @Sendable () throws -> Void) async throws {
        let needsConnection = await withCheckedContinuation { continuation in
            queue.async { continuation.resume(returning: self.simulation == nil) }
        }
        if needsConnection && PairingRecord.exists {
            let port = try await LocalPairingPort().resolve()
            try Task.checkCancellation()
            try await onDeviceQueue { self.pairingPort = port }
        }
        do {
            try await onDeviceQueue(operation)
        } catch is DeveloperImage.DownloadRequired {
            do {
                try await DeveloperImage.fetch()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw LocationNotWritten(underlying: error)
            }
            try Task.checkCancellation()
            try await onDeviceQueue(operation)
        }
    }

    private func onDeviceQueue(_ operation: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: operation)) }
        }
    }

    private func transact(_ operation: (OpaquePointer) throws -> Void) throws {
        if let simulation {
            do {
                try operation(simulation)
                return
            } catch {
                close()
            }
        }
        do {
            try connect()
            try operation(requireHandle(simulation, "打开定位模拟服务失败"))
        } catch {
            close()
            throw error
        }
    }

    private func connect() throws {
        guard #available(iOS 27, *) else { throw DeviceError.unsupported }
        guard PairingRecord.exists else { throw DeviceError.unpaired }
        var pairing: OpaquePointer?
        try checkDevice(rp_pairing_file_read(PairingRecord.url.path, &pairing), "配对记录已失效，请重新配对")
        let record = try requireHandle(pairing, "读取配对记录失败")
        defer { rp_pairing_file_free(record) }

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = pairingPort.bigEndian
        _ = inet_pton(AF_INET, "10.7.0.1", &address.sin_addr)
        try openTunnel(record: record, address: &address)
        let connection = try requireHandle(adapter, "打开本机隧道失败")
        let services = try requireHandle(handshake, "读取开发者服务失败")
        var hasLocationService = false
        try checkDevice(rsd_service_available(services, "com.apple.instruments.dtservicehub", &hasLocationService),
                        "检查开发者定位服务失败")
        if !hasLocationService {
            try DeveloperImage.install(using: connection, services: services)
            // A handshake is a snapshot. Refresh it until the installed service appears.
            for delay in [0.0, 0.5, 1.0, 2.0] {
                close()
                Thread.sleep(forTimeInterval: delay)
                try openTunnel(record: record, address: &address)
                let updated = try requireHandle(handshake, "读取开发者服务失败")
                try checkDevice(rsd_service_available(updated, "com.apple.instruments.dtservicehub", &hasLocationService),
                                "检查开发者定位服务失败")
                if hasLocationService { break }
            }
            guard hasLocationService else {
                throw DeviceError.developerService("开发者组件已安装，定位服务尚未就绪。请解锁手机后重试。")
            }
        }
        try checkDevice(remote_server_connect_rsd(try requireHandle(adapter, "打开本机隧道失败"),
                                                  try requireHandle(handshake, "读取开发者服务失败"), &server),
                        "打开开发者定位服务失败，请检查设备并重试")
        try checkDevice(location_simulation_new(try requireHandle(server, "打开开发者服务失败"), &simulation),
                        "打开定位模拟服务失败")
    }

    private func openTunnel(record: OpaquePointer, address: inout sockaddr_in) throws {
        let error = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                tunnel_create_rppairing($0, socklen_t(MemoryLayout<sockaddr_in>.size),
                                       "AnyWay", record, nil, nil, &adapter, &handshake)
            }
        }
        try checkDevice(error, "连接本机端口 \(pairingPort) 失败，请检查 LocalDevVPN、本地网络权限和配对状态")
    }

    private func close() {
        if let simulation { location_simulation_free(simulation) }
        if let server { remote_server_free(server) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        simulation = nil
        server = nil
        handshake = nil
        adapter = nil
    }

    deinit { close() }
}
#endif
