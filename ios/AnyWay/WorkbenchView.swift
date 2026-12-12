import SwiftUI
import UniformTypeIdentifiers

struct WorkbenchView: View {
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearanceMode") private var appearance = "system"
    @AppStorage("lastShownReleaseVersion") private var lastShown = ""
    @AppStorage("ignoredUpdateVersion") private var ignoredUpdate = ""
    @AppStorage("autoRefreshDevices") private var autoRefresh = true
    @AppStorage("localDeviceName") private var deviceName = ""
    @StateObject private var model = SimulationModel()
    @StateObject private var pairing = DevicePairing()
    @StateObject private var search = PlaceSearchController()
    @StateObject private var updates = UpdateChecker()
    @State private var focus: MapFocus?
    @State private var searchPoint: Coordinate?
    @State private var coordinateEntry = false
    @State private var setup = false
    @State private var showingSearch = false
    @State private var routeEditor = false
    @State private var releaseNotes = false
    @State private var startupUpdate: String?
    @State private var didStart = false
    @State private var importing = false
    @State private var readingConfiguration = false
    @State private var exporting = false
    @State private var document: ConfigurationDocument?
    @State private var headerHeight: CGFloat = 78
    @State private var controlsHeight: CGFloat = 170
    private let accent = Color.blue

    var body: some View {
        GeometryReader { screen in
            ZStack {
                map(safeArea: screen.safeAreaInsets)
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    VStack(spacing: 8) {
                        header
                        if let startupUpdate { updateBanner(startupUpdate) }
                    }
                    .padding(.top, 6)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { headerHeight = $0 }

                    Spacer(minLength: 0)

                    controls
                        .padding(.bottom, 8)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { controlsHeight = $0 }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: 540)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .preferredColorScheme(appearance == "dark" ? .dark : appearance == "light" ? .light : nil)
        .tint(accent)
        .sheet(isPresented: $setup) {
            SetupView(pairing: pairing, model: model, search: search, updates: updates)
        }
        .sheet(isPresented: $showingSearch) {
            PlaceSearchView(search: search, canSetPoint: model.editable && model.phase != .route,
                            canAppend: model.editable && !model.textPending,
                            usePoint: selectSearchPoint, append: appendSearchPoint,
                            focus: { searchPoint = $0; focus = MapFocus(points: [$0]) })
        }
        .sheet(isPresented: $routeEditor) {
            RouteEditor(model: model, fit: fitRoute)
        }
        .sheet(isPresented: $releaseNotes, onDismiss: { lastShown = updates.currentVersion }) {
            ReleaseNotesView(version: updates.currentVersion)
        }
        .sheet(isPresented: $coordinateEntry) {
            CoordinateEntry(point: model.mode == .point ? model.selected : nil) { point in
                model.pick(point)
                focus = MapFocus(points: [point])
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .data], onCompletion: importConfiguration)
        .onOpenURL { url in
            guard url.isFileURL else { return }
            importConfiguration(.success(url))
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                      defaultFilename: model.configurationName) { result in
            if case .failure(let error) = result { model.message = error.localizedDescription }
        }
        .task { await startup() }
        .onChange(of: scenePhase) { _, value in
            if value == .background { model.flushDraft() }
        }
        .onChange(of: ignoredUpdate) { _, ignored in
            if startupUpdate == ignored { startupUpdate = nil }
        }
    }

    private func map(safeArea: EdgeInsets) -> some View {
        let covered = UIEdgeInsets(top: safeArea.top + headerHeight, left: 12,
                                   bottom: safeArea.bottom + controlsHeight, right: 12)
        return RouteMap(focus: focus, points: model.mode == .route ? model.route : [],
                        trajectory: model.mode == .route ? trajectory : [],
                        variation: variation,
                        selected: model.mode == .point ? model.selected : nil, searchPoint: searchPoint,
                        position: model.position,
                        canDrag: model.mode == .route && model.editable && !model.textPending,
                        coveredInsets: covered,
                        tap: { point in searchPoint = nil; model.pick(point) }, move: model.updatePoint)
    }

    private var trajectory: [Coordinate] {
        let active = model.phase == .route || model.phase == .stopping
        if active, !model.preview.isEmpty { return model.preview }
        return []
    }

    private var variation: Double {
        guard let value = RouteOptions.decimal(model.options.variation), value.isFinite else { return 2 }
        return min(20, max(0, value))
    }

    private var header: some View {
        GlassEffectContainer(spacing: 7) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("AnyWay")
                        .font(.title2.weight(.bold))
                        .tracking(-0.8)
                        .accessibilityAddTraits(.isHeader)
                    Text(status)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 17)
                .padding(.vertical, 10)
                .frosted(in: .capsule)

                Spacer(minLength: 0)

                Button { showingSearch = true } label: {
                    glassIcon("magnifyingglass")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("搜索地点")

                Button { importing = true } label: {
                    glassIcon(readingConfiguration ? "hourglass" : "square.and.arrow.down")
                }
                .buttonStyle(.plain)
                .disabled(!model.editable || readingConfiguration)
                .accessibilityLabel("导入配置")

                Menu {
                    Button("保存配置", systemImage: "square.and.arrow.up", action: exportConfiguration)
                        .disabled(model.selected == nil && model.route.isEmpty && !model.textPending)
                    Button("设置", systemImage: "gearshape") { setup = true }
                } label: {
                    glassIcon("ellipsis")
                }
                .accessibilityLabel("设置和配置")
            }
        }
    }

    private func updateBanner(_ version: String) -> some View {
        HStack(spacing: 6) {
            Button("可查看 AnyWay \(version) 更新", systemImage: "arrow.up.circle") { setup = true }
                .padding(.leading, 13)
                .frame(minHeight: 44)
            Spacer(minLength: 0)
            Button { startupUpdate = nil } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("稍后查看")
        }
        .buttonStyle(.plain)
        .font(.footnote.weight(.medium))
        .frosted(in: .capsule)
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 7) {
            VStack(spacing: 9) {
                modeSwitch.frame(maxWidth: .infinity, alignment: .leading)

                if model.mode == .route { routeControls }
                else { pointControls }

                if let message = model.message {
                    Text(message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(model.phase == .restore ? Color.red : Color.primary)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frosted(in: .rect(cornerRadius: 16))
                        .allowsHitTesting(false)
                }

                HStack(spacing: 9) {
                    Button(action: primaryAction) {
                        Label(actionTitle, systemImage: actionIcon)
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 49)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(primaryDisabled ? Color.secondary : Color.white)
                    .background(primaryDisabled ? Color(uiColor: .secondarySystemBackground) :
                                Color(red: 0.09, green: 0.396, blue: 0.8), in: .capsule)
                    .disabled(primaryDisabled)
                    .accessibilityIdentifier("primaryAction")

                    if model.phase == .route || model.phase == .holding {
                        Button(action: model.clearLocation) {
                            glassIcon("location.slash", size: 49)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除定位")
                    }
                }
            }
        }
    }

    private var primaryDisabled: Bool {
        pairing.isPairing || model.phase == .stopping || (model.phase == .idle && !needsSetup && !model.canStart)
    }

    private var modeSwitch: some View {
        HStack(spacing: 2) {
            ForEach(SimulationModel.Mode.allCases, id: \.self) { mode in
                let active = model.mode == mode
                Button { model.mode = mode } label: {
                    Label(mode.rawValue, systemImage: mode == .point ? "mappin" : "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 11)
                        .frame(minHeight: 44)
                        .foregroundStyle(active ? accent : Color.secondary)
                        .background(accent.opacity(active ? 0.16 : 0), in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
        .animation(.easeInOut(duration: 0.15), value: model.mode)
        .padding(3)
        .frosted(in: .capsule)
        .disabled(!model.editable || model.phase == .route)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("模拟模式")
    }

    private var routeControls: some View {
        HStack(spacing: 9) {
            Button { routeEditor = true } label: {
                summary(title: model.options.name.isEmpty ? "路线" : model.options.name,
                        subtitle: model.textPending ? "坐标文本待应用" : "\(model.route.count) 个点 · \(model.options.speed) m/s",
                        icon: "slider.horizontal.3", monospaced: !model.textPending)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("路线编辑")
            .accessibilityHint("打开路线编辑和移动参数")

            Menu {
                Button("添加坐标", systemImage: "plus") { coordinateEntry = true }
                    .disabled(model.textPending)
                Button("查看整条路线", systemImage: "viewfinder", action: fitRoute)
                    .disabled(model.route.isEmpty)
                Button("撤销路径点", systemImage: "arrow.uturn.backward", action: model.undo)
                    .disabled(model.route.isEmpty || model.textPending)
                Button("清空路线", systemImage: "trash", role: .destructive, action: model.resetRoute)
                    .disabled(model.route.isEmpty && !model.textPending)
            } label: {
                glassIcon("ellipsis", size: 52)
            }
            .accessibilityLabel("更多路线操作")
        }
        .disabled(!model.editable)
    }

    private var pointControls: some View {
        Button { coordinateEntry = true } label: {
            summary(title: model.selected == nil ? "选取位置" : "目标坐标",
                    subtitle: model.selected?.simctlArgument.replacingOccurrences(of: ",", with: ", ")
                        ?? "轻点地图或输入坐标",
                    icon: "scope", monospaced: model.selected != nil)
        }
        .buttonStyle(.plain)
        .disabled(!model.editable)
    }

    private func summary(title: String, subtitle: String, icon: String, monospaced: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(.callout, design: monospaced ? .monospaced : .default, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 9)
        .frame(minHeight: 52)
        .contentShape(.rect(cornerRadius: 20))
        .frosted(in: .rect(cornerRadius: 20), interactive: model.editable)
    }

    private func glassIcon(_ symbol: String, size: CGFloat = 46) -> some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .contentShape(.circle)
            .frosted(in: .circle, interactive: true)
    }

    private var needsSetup: Bool { !model.isPreview && !pairing.isPaired }

    private var status: String {
        switch model.phase {
        case .idle: model.isPreview ? "模拟器预览" : (pairing.isPaired
            ? (deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "本机已配对" : deviceName)
            : "本机未配对")
        case .starting: "正在连接开发者定位服务"
        case .holding: model.isPreview ? "保留预览位置" : "正在保持模拟位置"
        case .route: "第 \(model.lap) / \(model.totalLaps) 圈" + (model.recovering ? " · 低速段" : "")
        case .stopping: "正在停止"
        case .restore: "请确认真实定位已恢复"
        }
    }

    private var actionTitle: String {
        switch model.phase {
        case .idle, .holding:
            if needsSetup { return "设置本机配对" }
            if model.phase == .holding && !model.canStart { return "清除定位" }
            if model.isPreview { return "开始预览" }
            return model.mode == .point ? "设置定位" : "开始模拟"
        case .starting: return "取消启动并清除"
        case .route: return "停止路线"
        case .stopping: return "正在停止…"
        case .restore: return "恢复真实定位"
        }
    }

    private var actionIcon: String {
        switch model.phase {
        case .idle: needsSetup ? "iphone" : "play.fill"
        case .holding: model.canStart ? "play.fill" : "location.slash"
        case .restore: "location.slash"
        case .starting, .route, .stopping: "stop.fill"
        }
    }

    private func primaryAction() {
        if model.phase == .route { model.stop() }
        else if model.phase == .starting || model.phase == .restore { model.clearLocation() }
        else if needsSetup { setup = true }
        else if model.canStart { model.start() }
        else if model.phase == .holding { model.clearLocation() }
    }

    private func selectSearchPoint(_ point: Coordinate) {
        guard model.phase != .route, model.editable else { return }
        searchPoint = nil
        model.mode = .point
        model.setPoint(point)
        focus = MapFocus(points: [point])
        if !needsSetup { model.start() }
    }

    private func appendSearchPoint(_ point: Coordinate) {
        guard model.editable else { return }
        searchPoint = nil
        model.mode = .route
        model.append(point)
        focus = MapFocus(points: [point])
    }

    private func fitRoute() { focus = MapFocus(points: model.route) }

    private func startup() async {
        guard !didStart else { return }
        didStart = true
        if autoRefresh { pairing.refresh() }
        if !model.route.isEmpty { fitRoute() }
        else if let selected = model.selected { focus = MapFocus(points: [selected]) }
        if !model.isPreview, lastShown != updates.currentVersion,
           ReleaseNotes.loadIOS(currentVersion: updates.currentVersion) != nil {
            releaseNotes = true
        }
        await updates.check()
        if let latest = updates.latestVersion,
           UpdateChecker.shouldPrompt(current: updates.currentVersion, latest: latest, ignoredThrough: ignoredUpdate) {
            startupUpdate = latest
        }
    }

    nonisolated private static func readConfiguration(_ url: URL) throws -> RouteConfiguration {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        var read: Result<RouteConfiguration, Error>?
        var failure: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &failure) { file in
            read = Result { try ConfigurationCodec.decode(Data(contentsOf: file, options: .mappedIfSafe)) }
        }
        if let failure { throw failure }
        guard let read else { throw CocoaError(.fileReadUnknown) }
        return try read.get()
    }

    private func importConfiguration(_ result: Result<URL, Error>) {
        Task { await loadConfiguration(result) }
    }

    private func loadConfiguration(_ result: Result<URL, Error>) async {
        do {
            let url = try result.get()
            guard url.pathExtension.lowercased() == "json" else {
                model.message = "请选择 .json 配置文件。"
                return
            }
            guard !readingConfiguration else {
                model.message = "正在读取上一个配置，请稍后重试。"
                return
            }
            readingConfiguration = true
            defer { readingConfiguration = false }
            model.message = "正在读取配置…"
            let configuration = try await Task.detached(priority: .userInitiated) {
                try Self.readConfiguration(url)
            }.value
            guard model.editable else {
                model.message = "模拟正在启动或停止，请稍后重新导入。"
                return
            }
            model.apply(configuration)
            searchPoint = nil
            model.message = "已导入「\(configuration.name)」，共 \(configuration.route.count) 个路径点。"
            focus = MapFocus(points: configuration.route.isEmpty ? [configuration.point] : configuration.route)
        } catch is DecodingError {
            model.message = "导入失败。请选择 AnyWay 导出的 JSON 配置，检查必填字段和数据格式。"
        } catch {
            model.message = "导入失败。\(error.localizedDescription)"
        }
    }

    private func exportConfiguration() {
        do {
            document = ConfigurationDocument(data: try ConfigurationCodec.encode(model.configuration()))
            exporting = true
        } catch {
            model.message = error.localizedDescription
        }
    }
}

private extension View {
    func frosted<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
    }
}

struct CoordinateEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var latitude: String
    @State private var longitude: String
    @State private var message: String?
    let choose: (Coordinate) -> Void

    init(point: Coordinate?, choose: @escaping (Coordinate) -> Void) {
        let values = point?.simctlArgument.split(separator: ",").map(String.init)
        _latitude = State(initialValue: values?.first ?? "")
        _longitude = State(initialValue: values?.last ?? "")
        self.choose = choose
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("纬度", text: $latitude).keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("latitude")
                TextField("经度", text: $longitude).keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("longitude")
                if let message { Text(message).foregroundStyle(.red) }
            }
            .navigationTitle("输入坐标")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("使用坐标", action: apply) }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func apply() {
        do {
            choose(try RouteParser.coordinate(latitude: latitude, longitude: longitude))
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}

private struct ConfigurationDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
