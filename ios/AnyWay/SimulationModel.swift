import Foundation
import SwiftUI

@MainActor
final class SimulationModel: ObservableObject {
    enum Mode: String, CaseIterable {
        case point = "单点"
        case route = "路线"
    }

    enum Phase: Equatable {
        case idle, starting, holding, route, stopping, restore
    }

    @Published var mode: Mode = .point { didSet { draftChanged() } }
    @Published private(set) var selected: Coordinate? { didSet { draftChanged() } }
    @Published private(set) var route: [Coordinate] = [] { didSet { draftChanged() } }
    @Published private(set) var routeText = "" { didSet { draftChanged() } }
    @Published private(set) var textPending = false { didSet { draftChanged() } }
    @Published var options = RouteOptions() { didSet { draftChanged() } }
    @Published var trackSide = TrackSide.right
    @Published var perimeter = "400"
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var position: Coordinate?
    @Published private(set) var preview: [Coordinate] = []
    @Published private(set) var lap = 0
    @Published private(set) var totalLaps = 0
    @Published private(set) var recovering = false
    @Published var message: String?

    var editable: Bool { phase != .starting && phase != .stopping }
    var canStart: Bool {
        switch phase {
        case .idle, .holding: mode == .point ? selected != nil : (route.hasLength || textPending)
        case .starting, .route, .stopping, .restore: false
        }
    }
    var canChangePairing: Bool { phase == .idle }
    var configurationName: String { options.name }

    private let device: any LocationDevice
    private let activity = DeviceActivity()
    private let defaults: UserDefaults
    private let draftStore: RouteDraftStore
    private var worker: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var loaded = false
    private var draftRevision = 0
    private let recoveryKey = "simulationMayBeActive"
    let isPreview: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.draftStore = RouteDraftStore(defaults: defaults)
        #if targetEnvironment(simulator)
        isPreview = true
        device = PreviewLocation()
        #else
        isPreview = false
        device = DeviceLocation()
        if defaults.bool(forKey: recoveryKey) { phase = .restore }
        #endif
        if defaults.object(forKey: "restoreLastRoute") as? Bool ?? true,
           let draft = draftStore.load() {
            selected = try? RouteParser.coordinate(latitude: draft.latitude, longitude: draft.longitude)
            route = draft.points
            routeText = draft.routeText
            textPending = draft.textPending
            options.apply(draft)
            mode = defaults.string(forKey: "routeEditingMode").flatMap(Mode.init(rawValue:))
                ?? (route.isEmpty ? .point : .route)
        }
        loaded = true
    }

    func pick(_ point: Coordinate) {
        if mode == .route { append(point) }
        else { setPoint(point) }
    }

    func setPoint(_ point: Coordinate) {
        guard editable else { return }
        selected = point
    }

    func append(_ point: Coordinate) {
        guard canEditMap(), route.count < 10_000, route.last != point else { return }
        replaceRoute(route + [point])
    }

    func updatePoint(at index: Int, to point: Coordinate) {
        guard canEditMap(), route.indices.contains(index), route[index] != point else { return }
        var updated = route
        let closed = updated.count > 2 && updated.first == updated.last
        updated[index] = point
        if closed && index == 0 { updated[updated.count - 1] = point }
        if closed && index == updated.count - 1 { updated[0] = point }
        replaceRoute(updated)
    }

    func undo() {
        guard canEditMap(), !route.isEmpty else { return }
        replaceRoute(Array(route.dropLast()))
    }

    func resetRoute() {
        guard editable else { return }
        replaceRoute([])
    }

    func editRouteText(_ text: String) {
        guard editable else { return }
        routeText = text
        textPending = true
    }

    @discardableResult
    func applyRouteText() -> Bool {
        guard editable else { return false }
        do {
            replaceRoute(try resolvedPoints())
            message = L("已将 {0} 个路径点应用到地图。", "\(route.count)")
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func generateTrack() -> Bool {
        guard editable else { return false }
        do {
            let endpoints = try resolvedPoints()
            guard endpoints.count == 2 else {
                message = L("请先保留直边的两个端点，再生成环路。")
                return false
            }
            guard let length = RouteOptions.decimal(perimeter) else { throw TrackTemplateError.invalidLength }
            let track = try TrackTemplate.generate(from: endpoints[0], to: endpoints[1], side: trackSide, targetMeters: length)
            replaceRoute(track.points)
            options.editorMode = 0
            message = String(format: L("已生成 %.1f 米闭合环路，宽约 %.0f 米。"), track.lengthMeters, track.widthMeters)
            return true
        } catch {
            message = error.localizedDescription
            return false
        }
    }

    func apply(_ config: RouteConfiguration) {
        guard editable else { return }
        options.apply(config)
        selected = config.point
        replaceRoute(config.route)
        mode = route.isEmpty ? .point : .route
    }

    func applyCoordinates(_ points: [Coordinate]) {
        guard editable, let first = points.first else { return }
        selected = first
        replaceRoute(points.count > 1 ? points : [])
        mode = points.count > 1 ? .route : .point
        options.editorMode = 0
        message = L("已导入 GPX，共 {0} 个点。", "\(points.count)")
    }

    func spatialPoints() throws -> [Coordinate] {
        if mode == .point, let selected { return [selected] }
        let points = try resolvedPoints()
        guard !points.isEmpty else { throw GPXError.empty }
        return points
    }

    func configuration() throws -> RouteConfiguration {
        let points = try resolvedPoints()
        guard let point = selected ?? points.first else { throw RouteError.invalidCoordinate }
        return try options.configuration(point: point, route: points, forRun: false)
    }

    func flushDraft() {
        guard saving != nil else { return }
        saving?.cancel()
        saving = nil
        persistDraft()
    }

    func clearSavedDraft() {
        saving?.cancel()
        saving = nil
        draftStore.clear()
        defaults.removeObject(forKey: "routeEditingMode")
    }

    func start() {
        guard canStart else { return }
        let routePlan: RouteConfiguration?
        do {
            routePlan = mode == .route ? try routeConfiguration(points: resolvedPoints()) : nil
            if let routePlan, textPending { replaceRoute(routePlan.route) }
        } catch {
            message = error.localizedDescription
            return
        }
        guard let first = routePlan?.route.first ?? selected else { return }
        let previousPhase = phase
        let revision = draftRevision
        phase = .starting
        lap = 0
        preview = []
        recovering = false
        message = nil
        if !isPreview {
            defaults.set(true, forKey: recoveryKey)
            activity.begin(L("AnyWay 定位模拟")) {}
            activity.enableBackgroundLocation(keepScreenOn: routePlan != nil)
        }
        worker = Task {
            do {
                if let routePlan {
                    try await playRoute(routePlan, revision: revision)
                } else {
                    try await device.set(first)
                    try Task.checkCancellation()
                    position = first
                    phase = .holding
                    activity.releaseScreen()
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if phase == .starting, error is LocationNotWritten {
                    if previousPhase == .idle { defaults.removeObject(forKey: recoveryKey) }
                    phase = previousPhase
                } else {
                    phase = .restore
                }
                message = error.localizedDescription
                if phase == .holding { activity.releaseScreen() }
                else { activity.end() }
            }
        }
    }

    func stop() {
        guard phase == .route else { return }
        let previous = worker
        previous?.cancel()
        phase = .stopping
        worker = Task {
            await previous?.value
            hold(message: L("路线已停止，保留最后一次定位。"))
        }
    }

    func clearLocation() {
        guard phase != .stopping else { return }
        let previous = worker
        previous?.cancel()
        phase = .stopping
        message = nil
        if !isPreview { activity.begin(L("AnyWay 恢复真实定位")) {} }
        worker = Task {
            await previous?.value
            defer { activity.end() }
            do {
                try await device.clear()
                defaults.removeObject(forKey: recoveryKey)
                position = nil
                preview = []
                recovering = false
                phase = .idle
                message = isPreview ? L("预览已清除。") : L("已恢复真实定位。")
            } catch {
                phase = .restore
                message = error.localizedDescription
            }
        }
    }

    private func playRoute(_ config: RouteConfiguration, revision: Int) async throws {
        var playback = LiveRoute(configuration: config, seed: UInt64.random(in: .min ... .max), index: 0, count: 1)
        var revision = revision
        try await device.set(playback.point)
        try Task.checkCancellation()
        position = playback.point
        phase = .route
        lap = 1
        totalLaps = config.passes
        preview = playback.preview()

        let clock = ContinuousClock()
        var last = clock.now
        while !playback.finished {
            try await Task.sleep(for: .milliseconds(500))
            if revision != draftRevision {
                revision = draftRevision
                if let edited = try? routeConfiguration(points: route) {
                    playback.update(edited)
                    totalLaps = edited.passes
                    lap = min(totalLaps, playback.lap + 1)
                    if playback.finished { break }
                }
            }
            let now = clock.now
            let ticks = last.duration(to: now).components
            last = now
            let elapsed = min(2, Double(ticks.seconds) + Double(ticks.attoseconds) / 1e18)
            let point = playback.advance(seconds: elapsed)
            try await device.set(point)
            try Task.checkCancellation()
            position = point
            lap = min(totalLaps, playback.lap + 1)
            recovering = playback.inLowSpeedSegment
            if playback.previewChanged { preview = playback.preview() }
        }
        hold(message: isPreview ? L("路线预览已完成。") : L("路线已完成，保留最后一次定位。"))
    }

    private func hold(message: String) {
        phase = .holding
        self.message = message
        recovering = false
        activity.releaseScreen()
    }

    private func routeConfiguration(points: [Coordinate]) throws -> RouteConfiguration {
        guard points.hasLength, let first = points.first else { throw RouteError.tooFewPoints }
        return try options.configuration(point: first, route: points, forRun: true)
    }

    private func resolvedPoints() throws -> [Coordinate] {
        guard textPending else { return route }
        guard routeText.utf8.count <= 1_000_000 else { throw ConfigurationError.invalidRoute }
        let parsed = try RouteParser.parse(routeText)
        guard parsed.count <= 10_000 else { throw ConfigurationError.invalidRoute }
        return parsed
    }

    private func canEditMap() -> Bool {
        guard editable else { return false }
        if textPending { message = L("先将坐标文本应用到地图，再编辑路径点。") }
        return !textPending
    }

    private func replaceRoute(_ points: [Coordinate]) {
        route = points
        routeText = points.map(\.simctlArgument).joined(separator: "\n")
        textPending = false
    }

    private func draftChanged() {
        guard loaded else { return }
        draftRevision &+= 1
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            self.saving = nil
            self.persistDraft()
        }
    }

    private func persistDraft() {
        let draft = RouteDraft(name: options.name,
                               latitude: selected.map { String($0.latitude) } ?? "",
                               longitude: selected.map { String($0.longitude) } ?? "",
                               points: route, routeText: routeText, textPending: textPending,
                               speed: options.speed, jitter: options.jitter, passes: options.passes,
                               pathVariation: options.variation, dynamicSpeed: options.dynamic,
                               dynamicSpeedDraft: options.planDraft, editorMode: options.editorMode)
        if draftStore.save(draft) { defaults.set(mode.rawValue, forKey: "routeEditingMode") }
    }
}
