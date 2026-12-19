import Combine
import Foundation

struct SimulatorDevice: Decodable, Identifiable, Sendable {
    let name: String
    let udid: String
    let state: String

    var id: String { udid }
}

private struct DeviceList: Decodable {
    let devices: [String: [SimulatorDevice]]
}

struct LocationDevice: Identifiable, Sendable {
    enum Kind: Sendable { case simulator, iphone, android }
    let name: String
    let udid: String
    let kind: Kind
    let isUSB: Bool
    let address: String?
    let needsDeveloperMode: Bool

    init(name: String, udid: String, kind: Kind, needsDeveloperMode: Bool = false, address: String? = nil, isUSB: Bool = false) {
        self.isUSB = isUSB
        self.address = address
        self.name = name
        self.udid = udid
        self.kind = kind
        self.needsDeveloperMode = needsDeveloperMode
    }
    var id: String { Self.identifier(kind: kind, udid: udid) }

    static func identifier(kind: Kind, udid: String) -> String {
        let prefix: String
        switch kind {
        case .simulator: prefix = "sim"
        case .iphone: prefix = "iphone"
        case .android: prefix = "android"
        }
        return "\(prefix):\(udid)"
    }
}

enum SimctlError: LocalizedError {
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .failed(let message): message
        }
    }
}

enum Simctl {
    static func run(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["simctl"] + arguments
        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        do {
            try process.run()
        } catch {
            throw SimctlError.failed(L("无法启动 xcrun。请先安装 Xcode 并打开一次 Xcode。\n{0}", "\(error.localizedDescription)"))
        }
        process.waitUntilExit()
        let errorData = error.fileHandleForReading.readDataToEndOfFile()
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            throw SimctlError.failed(message.flatMap { $0.isEmpty ? nil : $0 }
                                    ?? L("simctl 执行失败（退出码 {0}）。", "\(process.terminationStatus)"))
        }
        return outputData
    }

    static func bootedDevices() throws -> [SimulatorDevice] {
        let data = try run(["list", "devices", "booted", "-j"])
        let list = try JSONDecoder().decode(DeviceList.self, from: data)
        return list.devices.values.flatMap { $0 }.filter { $0.state == "Booted" }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func set(_ coordinate: Coordinate, device: String) throws {
        _ = try run(["location", device, "set", coordinate.simctlArgument])
    }

    static func clear(device: String) throws {
        _ = try run(["location", device, "clear"])
    }
}

enum DeviceBackend {
    static func availableDevices() async throws -> [LocationDevice] {
        async let booted = try? Simctl.bootedDevices()
        async let phones = Result { try PhoneBridge.connectedDevices() }
        async let androidDevices = Result { try AndroidBridge.connectedDevices() }
        let (simulatorDevices, iphones, androids) = await (booted, phones, androidDevices)
        let simulators = (simulatorDevices ?? []).map {
            LocationDevice(name: L("{0} · 模拟器", "\($0.name)"), udid: $0.udid, kind: .simulator)
        }
        let found = simulators + ((try? iphones.get()) ?? [])
            + ((try? androids.get()) ?? [])
        if found.isEmpty {
            if case .failure(let error) = iphones { throw error }
            if case .failure(let error) = androids { throw error }
        }
        return found
    }

    static func set(_ coordinate: Coordinate, device: LocationDevice) throws {
        switch device.kind {
        case .simulator: try Simctl.set(coordinate, device: device.udid)
        case .iphone: try PhoneBridge.shared.set(coordinate, udid: device.udid, address: device.address)
        case .android: try AndroidBridge.set(coordinate, serial: device.udid)
        }
    }

    static func setKeepAwake(_ enabled: Bool, device: LocationDevice) throws {
        switch device.kind {
        case .simulator: break
        case .iphone: try PhoneBridge.shared.setKeepAwake(enabled, udid: device.udid)
        case .android: try AndroidBridge.setKeepAwake(enabled, serial: device.udid)
        }
    }

    static func clear(device: LocationDevice) throws {
        switch device.kind {
        case .simulator: try Simctl.clear(device: device.udid)
        case .iphone: try PhoneBridge.shared.clear(udid: device.udid, address: device.address)
        case .android: try AndroidBridge.clear(serial: device.udid)
        }
    }
}

@MainActor
final class SimulatorController: ObservableObject {
    @Published private(set) var pair = RolePair()
    @Published private(set) var clock = PlaybackClock()
    @Published private(set) var starts = FirstWrites()
    @Published private(set) var owned = [String: LocationDevice]()
    @Published private(set) var restorePending = false
    @Published private(set) var progress = [String: Double]()
    @Published var journal = LabJournal()
    @Published var faultPlan = FaultPlan.off
    @Published private(set) var writeLog = WriteLog()
    @Published var devices: [LocationDevice] = []
    @Published private(set) var selectedDeviceIDs: Set<String> = []
    @Published var status = L("请连接设备，然后刷新。")
    @Published private(set) var isRunning = false
    @Published private(set) var isApplying = false
    @Published private(set) var previews: [String: [Coordinate]] = [:]
    @Published private(set) var isRefreshing = false
    @Published var ipConnectionError: String?
    @Published var developerModeGuideDevice: LocationDevice?
    @Published private(set) var wirelessPreparationCount = 0

    @Published private(set) var recentIPs: [RecentIPConnection]
    @Published private(set) var deviceNames: [String: String]
    private let defaults: UserDefaults

    private let writePoint: @Sendable (Coordinate, LocationDevice) throws -> Void
    private let resetPoint: @Sendable (LocationDevice) throws -> Void

    init(defaults: UserDefaults = .standard,
         write: @escaping @Sendable (Coordinate, LocationDevice) throws -> Void = { try DeviceBackend.set($0, device: $1) },
         reset: @escaping @Sendable (LocationDevice) throws -> Void = { try DeviceBackend.clear(device: $0) }) {
        writePoint = write
        resetPoint = reset
        self.defaults = defaults
        recentIPs = RecentIPConnection.load(from: defaults)
        deviceNames = defaults.dictionary(forKey: "deviceAliases") as? [String: String] ?? [:]
    }

    private var runningTask: Task<Void, Never>?
    private var liveConfigurations: [String: RouteConfiguration] = [:]
    private var refreshIPChoices: Set<String> = []
    private let tickSeconds = 0.5

    var selectedDevices: [LocationDevice] {
        devices.filter { selectedDeviceIDs.contains($0.id) }
    }

    var runTargets: [LocationDevice] {
        guard pair.enabled else { return selectedDevices }
        return [pair.a, pair.b].compactMap { id in devices.first { $0.id == id } }
    }

    func configurePair(_ value: RolePair) throws {
        guard !isBusy else { throw SimctlError.failed(L("请先解决仍在运行的设备任务。")) }
        try value.validate(available: Set(devices.map(\.id)))
        pair = value
        starts = FirstWrites()
    }

    func changeRate(_ rate: Double) {
        clock.change(ProcessInfo.processInfo.systemUptime, rate: rate)
    }

    func togglePause() {
        guard isRunning, !restorePending else { return }
        let now = ProcessInfo.processInfo.systemUptime
        clock.change(now, paused: !clock.paused)
        journal.pause(clock.paused, now: now)
        status = clock.paused ? L("已暂停，保留最后写入的位置。") : L("已继续回放。")
    }

    var hasSelectedDevices: Bool { !selectedDevices.isEmpty }
    var isBusy: Bool { isRunning || isApplying }

    func setSelected(_ id: String, isSelected: Bool) {
        guard !isBusy else { return }
        if isSelected { selectedDeviceIDs.insert(id) }
        else { selectedDeviceIDs.remove(id) }
    }

    func selectAllIPhones() {
        guard !isBusy else { return }
        selectedDeviceIDs.formUnion(devices.filter { $0.kind == .iphone }.map(\.id))
    }

    func prepareWirelessIPhones() {
        let targets = selectedDevices.filter { $0.kind == .iphone && $0.isUSB }
        guard !isBusy, !targets.isEmpty else { return }
        isApplying = true
        status = L("正在为 iPhone 开启无线连接…")
        Task {
            defer { isApplying = false }
            let failures = await Task.detached {
                targets.compactMap { device -> String? in
                    do {
                        try PhoneBridge.prepareWireless(udid: device.udid)
                        return nil
                    } catch {
                        return "\(device.name)：\(error.localizedDescription)"
                    }
                }
            }.value
            status = failures.isEmpty
                ? L("无线连接已准备好。拔掉数据线后，保持同一网络并点击刷新。")
                : failures.joined(separator: L("；"))
            if failures.isEmpty { wirelessPreparationCount += 1 }
        }
    }

    func renameConnection(_ entry: RecentIPConnection, to name: String) {
        guard let index = recentIPs.firstIndex(where: { $0.id == entry.id }) else { return }
        recentIPs[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        RecentIPConnection.save(recentIPs, to: defaults)
    }

    func renameDevice(id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        deviceNames[id] = trimmed.isEmpty ? nil : trimmed
        defaults.set(deviceNames, forKey: "deviceAliases")
    }

    func connectIP(_ input: String, expectedUDID: String? = nil) {
        guard !isBusy else { return }
        let address = input.trimmingCharacters(in: .whitespacesAndNewlines)
        isApplying = true
        status = L("正在验证 iPhone 配对和定位服务…")
        Task {
            defer { isApplying = false }
            do {
                let device = try await Task.detached { try PhoneBridge.checkIP(address, expectedUDID: expectedUDID) }.value
                recentIPs = RecentIPConnection.recording(address: address, udid: device.udid, in: recentIPs)
                RecentIPConnection.save(recentIPs, to: defaults)
                if isRefreshing { refreshIPChoices.insert(device.id) }
                devices.removeAll { $0.id == device.id }
                devices.append(device)
                selectedDeviceIDs.insert(device.id)
                status = L("已连接 {0}，定位服务可用。", "\(address)")
            } catch {
                status = error.localizedDescription
                ipConnectionError = status
            }
        }
    }

    func refresh() {
        guard !isBusy, !isRefreshing else { return }
        isRefreshing = true
        refreshIPChoices.removeAll()
        Task {
            defer { isRefreshing = false }
            do {
                var found = try await DeviceBackend.availableDevices()
                guard !isBusy else { return }
                // Preserve IP choices made during this refresh if both transports are available.
                let direct = devices.filter { device in
                    device.address != nil && (refreshIPChoices.contains(device.id)
                        || !found.contains { $0.id == device.id && $0.isUSB })
                }
                found.removeAll { item in direct.contains { $0.id == item.id } }
                found += direct
                devices = found
                selectedDeviceIDs.formIntersection(Set(found.map(\.id)))
                if selectedDeviceIDs.isEmpty, let first = found.first {
                    selectedDeviceIDs.insert(first.id)
                }
                var guided = Set(defaults.stringArray(forKey: "developerModeGuideShownUDIDs") ?? [])
                if let device = found.first(where: { $0.needsDeveloperMode && !guided.contains($0.udid) }) {
                    guided.insert(device.udid)
                    defaults.set(Array(guided).sorted(), forKey: "developerModeGuideShownUDIDs")
                    developerModeGuideDevice = device
                }
                if found.contains(where: { $0.needsDeveloperMode }) {
                    status = L("已尝试显示 iPhone 开发者模式开关。请在手机的设置 → 隐私与安全性 → 开发者模式中开启，并按提示重启确认。")
                } else {
                    status = found.isEmpty ? L("未找到设备。请启动 iOS 模拟器，或连接 iPhone / 已开启 USB 调试的 Android。") : L("找到 {0} 台可用设备。", "\(found.count)")
                }
            } catch {
                status = error.localizedDescription
            }
        }
    }

    func setPoint(_ coordinate: Coordinate, completion: ((Bool) -> Void)? = nil) {
        guard !isBusy, hasSelectedDevices else { return }
        let targets = selectedDevices
        isApplying = true
        status = L("正在向 {0} 台设备设置定位…", "\(targets.count)")
        for device in targets { owned[device.id] = device }
        let write = writePoint
        Task {
            defer { isApplying = false }
            let failures = await apply(to: targets, success: { device in
                if self.journal.sessions[device.id]?.mode != "manual" {
                    self.journal.begin(device.id, alias: self.deviceNames[device.id] ?? device.name, mode: "manual")
                }
                self.progress[device.id] = nil
                self.journal.sent(device.id, point: coordinate, now: ProcessInfo.processInfo.systemUptime)
            }) { try write(coordinate, $0) }
            status = resultStatus(action: L("设置定位"), count: targets.count, failures: failures)
            completion?(failures.isEmpty)
        }
    }

    func clear() {
        guard !isBusy, hasSelectedDevices else { return }
        clearTargets(selectedDevices)
    }

    func restoreAll() {
        guard !isApplying, !owned.isEmpty else { return }
        if isRunning {
            restorePending = true
            stop()
        } else {
            clearTargets(Array(owned.values))
        }
    }

    private func clearTargets(_ targets: [LocationDevice]) {
        isApplying = true
        let reset = resetPoint
        status = L("正在清除 {0} 台设备的模拟定位…", "\(targets.count)")
        Task {
            defer { isApplying = false }
            let failures = await apply(to: targets, success: { device in
                self.journal.clear(device.id)
                self.owned[device.id] = nil
                self.progress[device.id] = nil
            }) { try reset($0) }
            if owned.isEmpty { starts = FirstWrites() }
            status = resultStatus(action: L("清除定位"), count: targets.count, failures: failures)
        }
    }

    func updateRun(deviceID: String, configuration: RouteConfiguration) {
        guard liveConfigurations[deviceID] != nil,
              RouteLoop.closed(configuration.route).hasLength else { return }
        liveConfigurations[deviceID] = configuration
    }

    func start(configurations: [String: RouteConfiguration], held: [String: Coordinate] = [:]) {
        let targets = runTargets
        guard !pair.enabled || targets.count == 2 else { status = L("请重新连接丢失的角色设备。"); return }
        guard !isBusy, !targets.isEmpty, targets.allSatisfy({ device in
            if pair.hold(device.id) { return held[device.id]?.isValid == true }
            return configurations[device.id].map { RouteLoop.closed($0.route).hasLength } ?? false
        }) else {
            status = L("每台设备的路线至少需要两个不同的路径点。")
            return
        }
        liveConfigurations = configurations
        clock = PlaybackClock(rate: clock.rate)
        starts = FirstWrites(Set(targets.map(\.id)))
        for device in targets {
            owned[device.id] = device
            progress[device.id] = pair.hold(device.id) ? nil : 0
            let alias = pair.prefix(device.id) + (deviceNames[device.id] ?? device.name)
            journal.begin(device.id, alias: alias, mode: pair.hold(device.id) ? "hold" : "route")
        }
        isRunning = true
        status = L("正在为 {0} 台设备启动路径模拟…", "\(targets.count)")
        let plan = faultPlan
        let seed = plan.mode == .off ? UInt64.random(in: 0...UInt64.max) : plan.seed
        runningTask = Task {
            let activity = ProcessInfo.processInfo.beginActivity(
                options: .idleSystemSleepDisabled, reason: "AnyWay route simulation")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            let failures = await withTaskGroup(of: String?.self) { group in
                for (index, device) in targets.enumerated() {
                    group.addTask {
                        let failure: String?
                        do {
                            try await self.waitUntilRunning()
                            if let point = held[device.id] {
                                try await self.setRoutePoint(point, on: device)
                            } else {
                                try await self.run(device, seed: seed &+ UInt64(index) &* 0x9E3779B97F4A7C15,
                                                   index: index, count: targets.count, plan: plan)
                            }
                            failure = nil
                        } catch is CancellationError {
                            failure = nil
                        } catch {
                            failure = "\(device.name)：\(error.localizedDescription)"
                        }
                        if held[device.id] == nil { _ = await Self.setKeepAwake(false, device: device) }
                        return failure
                    }
                }
                var failures: [String] = []
                for await error in group {
                    if let error { failures.append(error) }
                }
                return failures
            }
            if !failures.isEmpty {
                status = resultStatus(action: L("路径模拟"), count: targets.count, failures: failures)
            } else if Task.isCancelled {
                status = L("路径模拟已停止。定位停留在当前点。")
            } else {
                status = L("路径模拟完成。定位停留在最后一个点。")
            }
            previews.removeAll()
            liveConfigurations.removeAll()
            isRunning = false
            runningTask = nil
            if restorePending {
                restorePending = false
                restoreAll()
            }
        }
    }

    private func waitUntilRunning() async throws {
        while clock.paused {
            try Task.checkCancellation()
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try Task.checkCancellation()
    }

    private func run(_ device: LocationDevice, seed: UInt64, index: Int, count: Int, plan: FaultPlan) async throws {
        guard let initial = liveConfigurations[device.id] else { return }
        var route = LiveRoute(configuration: initial, seed: seed, index: index, count: count,
                              reproducible: plan.mode != .off)
        var elapsed = 0.0
        var pendingFinal = false
        _ = try await deliver(route.point, to: device, plan: plan, seed: seed, previous: 0, elapsed: 0, finished: false)
        try Task.checkCancellation()
        let supportsWake = await Self.setKeepAwake(true, device: device)
        var wakeAvailable = supportsWake
        var nextWakeRenewal = ProcessInfo.processInfo.systemUptime + 15
        var lastUpdate = ProcessInfo.processInfo.systemUptime
        var sample = clock.sample(lastUpdate)
        var previousStatus = ""
        defer { previews.removeValue(forKey: device.id) }
        while !route.finished || pendingFinal {
            try Task.checkCancellation()
            if !pendingFinal, let latest = liveConfigurations[device.id] { route.update(latest) }
            if route.finished && !pendingFinal { break }
            if route.previewChanged {
                previews[device.id] = route.preview()
            }
            let name = deviceNames[device.id] ?? device.name
            let recovery = route.inLowSpeedSegment ? L(" · 低速段") : ""
            let wakeStatus = wakeAvailable ? "" : L(" · 设备端防休眠不可用")
            var progress = L("{0} · 第 {1}/{2} 次{3}{4}", "\(name)", "\(route.lap + 1)", "\(route.configuration.passes)", "\(recovery)", "\(wakeStatus)")
            if plan.mode != .off {
                progress += " · " + (pendingFinal ? L("路线已结束，等待恢复发送。") : plan.mode.title)
            }
            if progress != previousStatus {
                status = progress
                previousStatus = progress
            }
            let wait = max(0, tickSeconds - (ProcessInfo.processInfo.systemUptime - lastUpdate))
            try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            try Task.checkCancellation()
            if supportsWake && device.kind != .simulator && ProcessInfo.processInfo.systemUptime >= nextWakeRenewal {
                wakeAvailable = await Self.setKeepAwake(true, device: device)
                nextWakeRenewal = ProcessInfo.processInfo.systemUptime + (wakeAvailable ? 15 : 4)
            }
            let now = ProcessInfo.processInfo.systemUptime
            let current = clock.sample(now)
            if current.paused || current.wall <= sample.wall { lastUpdate = now; continue }
            let previous = elapsed
            let interval = current.wall - sample.wall
            let rate = (current.scaled - sample.scaled) / interval
            elapsed += interval
            sample = current
            if !pendingFinal {
                if let latest = liveConfigurations[device.id] { route.update(latest) }
                if route.finished { break }
                let delta = plan.step(previous: previous, elapsed: elapsed)
                if delta > 0 { _ = route.advance(seconds: delta * rate) }
            }
            let sent = try await deliver(route.point, to: device, plan: plan, seed: seed,
                                         previous: previous, elapsed: elapsed, finished: route.finished)
            pendingFinal = route.finished && !sent
            self.progress[device.id] = route.fractionCompleted
            lastUpdate = now
        }
    }

    private static func setKeepAwake(_ enabled: Bool, device: LocationDevice) async -> Bool {
        if device.kind == .simulator { return true }
        return await Task.detached {
            do {
                try DeviceBackend.setKeepAwake(enabled, device: device)
                return true
            } catch {
                return false
            }
        }.value
    }

    private func deliver(_ point: Coordinate, to device: LocationDevice, plan: FaultPlan, seed: UInt64,
                         previous: Double, elapsed: Double, finished: Bool) async throws -> Bool {
        if plan.mode == .off {
            try await setRoutePoint(point, on: device)
            return true
        }
        let decision = try plan.decide(point, previous: previous, elapsed: elapsed, deviceSeed: seed, finished: finished)
        var result = "skipped"
        defer {
            if let session = journal.sessions[device.id] {
                writeLog.record(decision, session: session, seed: seed, result: result)
            }
        }
        guard let actual = decision.attempted else { return false }
        result = "failed"
        try await setRoutePoint(actual, on: device)
        result = "sent"
        return true
    }

    private func setRoutePoint(_ point: Coordinate, on device: LocationDevice) async throws {
        try Task.checkCancellation()
        let write = writePoint
        try await Task.detached { try write(point, device) }.value
        let tick = ProcessInfo.processInfo.systemUptime
        starts.record(device.id, at: tick)
        journal.sent(device.id, point: point, now: tick)
    }

    func stop() {
        guard isRunning else { return }
        status = L("正在停止…")
        runningTask?.cancel()
    }

    private func apply(to targets: [LocationDevice],
                       success: @escaping @MainActor @Sendable (LocationDevice) -> Void,
                       operation: @escaping @Sendable (LocationDevice) throws -> Void) async -> [String] {
        await withTaskGroup(of: String?.self) { group in
            for device in targets {
                group.addTask {
                    do {
                        try operation(device)
                        await success(device)
                        return nil
                    } catch {
                        return "\(device.name)：\(error.localizedDescription)"
                    }
                }
            }
            var failures: [String] = []
            for await failure in group {
                if let failure { failures.append(failure) }
            }
            return failures.sorted()
        }
    }

    private func resultStatus(action: String, count: Int, failures: [String]) -> String {
        let completed = count - failures.count
        if failures.isEmpty { return L("已为 {0} 台设备{1}。", "\(count)", "\(action)") }
        return L("{0}：{1}/{2} 台成功。{3}", "\(action)", "\(completed)", "\(count)", "\(failures.joined(separator: L("；")))")
    }
}

