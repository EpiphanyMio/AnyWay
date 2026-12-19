import Foundation

final class PhoneBridge: @unchecked Sendable {
    static let shared = PhoneBridge()

    private let lock = NSLock()
    private var sessions: [String: Session] = [:]

    private static var projectDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static var supportDirectory: URL {
        let candidates = [
            Bundle.main.resourceURL,
            Bundle.main.bundleURL.deletingLastPathComponent(),
            projectDirectory.appendingPathComponent(".build"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(".build")
        ].compactMap { $0 }
        if let installed = candidates.first(where: {
            FileManager.default.isExecutableFile(
                atPath: $0.appendingPathComponent("iphone-venv/bin/python").path
            )
        }) {
            return installed
        }
        return projectDirectory.appendingPathComponent(".build")
    }

    private static var pythonURL: URL {
        supportDirectory.appendingPathComponent("iphone-venv/bin/python")
    }

    private static var bridgeURL: URL {
        let candidates = [
            Bundle.main.url(forResource: "iphone_location_bridge", withExtension: "py"),
            projectDirectory.appendingPathComponent("scripts/iphone_location_bridge.py"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("scripts/iphone_location_bridge.py")
        ].compactMap { $0 }
        return candidates.first(where: { FileManager.default.fileExists(atPath: $0.path) })
            ?? projectDirectory.appendingPathComponent("scripts/iphone_location_bridge.py")
    }

    static func connectedDevices() throws -> [LocationDevice] {
        guard FileManager.default.isExecutableFile(atPath: pythonURL.path) else { return [] }
        let task = Process()
        task.environment = ProcessInfo.processInfo.environment.merging(["ANYWAY_LANGUAGE": AppLanguage.code]) { _, new in new }
        task.executableURL = pythonURL
        task.arguments = [bridgeURL.path, "--list-devices"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            throw SimctlError.failed(L("无法读取 iPhone。请检查 USB 或无线网络连接及信任状态。"))
        }
        guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let udids = response["devices"] as? [String] else {
            throw SimctlError.failed(L("iPhone 设备列表格式无效。"))
        }
        let needsDeveloperMode = Set(response["developerModeRequired"] as? [String] ?? [])
        let transports = response["transports"] as? [String: String] ?? [:]
        return udids.map {
            let hint = needsDeveloperMode.contains($0) ? L(" · 请开启开发者模式") : ""
            let transport = transports[$0].map { " · \($0)" } ?? ""
            return LocationDevice(name: L("iOS 设备 · {0}{1}{2}", "\(String($0.suffix(8)))", "\(transport)", "\(hint)"),
                                  udid: $0, kind: .iphone,
                                  needsDeveloperMode: needsDeveloperMode.contains($0), isUSB: transports[$0] == "USB")
        }
    }

    static func checkIP(_ address: String, expectedUDID: String? = nil) throws -> LocationDevice {
        let response = try wirelessRequest(["--check-ip", address] + (expectedUDID.map { [$0] } ?? []))
        guard let udid = response["udid"] as? String, !udid.isEmpty else {
            throw SimctlError.failed(L("无法验证 iPhone 身份。"))
        }
        return LocationDevice(name: "iPhone · \(udid.suffix(8)) · \(address)",
                              udid: udid, kind: .iphone, address: address)
    }

    static func prepareWireless(udid: String) throws {
        _ = try wirelessRequest(["--prepare-wireless", udid])
    }

    private static func wirelessRequest(_ arguments: [String]) throws -> [String: Any] {
        guard FileManager.default.isExecutableFile(atPath: pythonURL.path) else {
            throw SimctlError.failed(L("缺少 iPhone Python 支持组件。"))
        }
        let task = Process()
        task.environment = ProcessInfo.processInfo.environment.merging(["ANYWAY_LANGUAGE": AppLanguage.code]) { _, new in new }
        task.executableURL = pythonURL
        task.arguments = [bridgeURL.path] + arguments
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        let response = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard task.terminationStatus == 0, let response else {
            let detail = response?["error"] as? String ?? L("请先用 USB 连接、解锁并信任 iPhone。")
            throw SimctlError.failed(detail)
        }
        return response
    }

    func set(_ coordinate: Coordinate, udid: String, address: String?) throws {
        try session(for: udid).set(coordinate, address: address)
    }

    func clear(udid: String, address: String?) throws {
        try session(for: udid).clear(address: address)
    }

    func setKeepAwake(_ enabled: Bool, udid: String) throws {
        try session(for: udid).setKeepAwake(enabled)
    }

    private func session(for udid: String) -> Session {
        lock.lock()
        defer { lock.unlock() }
        if let session = sessions[udid] { return session }
        let session = Session(udid: udid)
        sessions[udid] = session
        return session
    }

    private final class Session {
        private let udid: String
        private let lock = NSLock()
        private var process: Process?
        private var activeAddress: String?
        private var input: FileHandle?
        private var output: FileHandle?

        init(udid: String) { self.udid = udid }

        func set(_ coordinate: Coordinate, address: String?) throws {
            lock.lock()
            defer { lock.unlock() }
            do {
                try connect(address: address)
                try send(["action": "set", "latitude": coordinate.latitude,
                          "longitude": coordinate.longitude])
            } catch {
                disconnect()
                throw error
            }
        }

        func clear(address: String?) throws {
            lock.lock()
            defer { lock.unlock() }
            defer { disconnect() }
            try connect(address: address)
            try send(["action": "clear"])
        }

        func setKeepAwake(_ enabled: Bool) throws {
            lock.lock()
            defer { lock.unlock() }
            guard process?.isRunning == true else { return }
            try send(["action": enabled ? "keep-awake" : "allow-sleep"])
        }

        private func connect(address: String?) throws {
            if process?.isRunning == true, activeAddress == address { return }
            disconnect()
            guard FileManager.default.isExecutableFile(atPath: PhoneBridge.pythonURL.path) else {
                throw SimctlError.failed(L("缺少 iPhone Python 支持组件。请运行 scripts/install-iphone-support.sh 后重新打开应用。"))
            }
            guard FileManager.default.fileExists(atPath: PhoneBridge.bridgeURL.path) else {
                throw SimctlError.failed(L("缺少 iPhone 桥接脚本。请重新构建应用。"))
            }
            let task = Process()
            task.environment = ProcessInfo.processInfo.environment.merging(["ANYWAY_LANGUAGE": AppLanguage.code]) { _, new in new }
            task.executableURL = PhoneBridge.pythonURL
            task.arguments = [PhoneBridge.bridgeURL.path, udid] + (address.map { [$0] } ?? [])
            let inputPipe = Pipe()
            let outputPipe = Pipe()
            task.standardInput = inputPipe
            task.standardOutput = outputPipe
            task.standardError = FileHandle.nullDevice
            try task.run()
            process = task
            activeAddress = address
            input = inputPipe.fileHandleForWriting
            output = outputPipe.fileHandleForReading
            let response: [String: Any]
            do {
                response = try readResponse()
            } catch {
                disconnect()
                throw error
            }
            guard response["ready"] as? Bool == true else {
                let detail = response["error"] as? String ?? L("连接失败")
                disconnect()
                throw SimctlError.failed(L("无法连接 iPhone 开发者定位服务：{0}。请确认已信任 Mac、开启开发者模式并在 Xcode 中完成设备准备。", "\(detail)"))
            }
        }

        private func send(_ request: [String: Any]) throws {
            guard process?.isRunning == true, let input else {
                throw SimctlError.failed(L("iPhone 定位会话已断开。"))
            }
            let data = try JSONSerialization.data(withJSONObject: request)
            try input.write(contentsOf: data + Data([0x0A]))
            let response = try readResponse()
            guard response["ok"] as? Bool == true else {
                throw SimctlError.failed(response["error"] as? String ?? L("iPhone 定位操作失败。"))
            }
        }

        private func readResponse() throws -> [String: Any] {
            guard let output else { throw SimctlError.failed(L("iPhone 定位会话已断开。")) }
            var data = Data()
            while true {
                let byte = output.readData(ofLength: 1)
                guard !byte.isEmpty else { throw SimctlError.failed(L("iPhone 定位服务意外退出。")) }
                if byte[0] == 0x0A { break }
                data.append(byte)
            }
            guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw SimctlError.failed(L("iPhone 定位服务返回无效数据。"))
            }
            return response
        }

        private func disconnect() {
            input?.closeFile()
            output?.closeFile()
            if process?.isRunning == true { process?.terminate() }
            process = nil
            activeAddress = nil
            input = nil
            output = nil
        }
    }
}
