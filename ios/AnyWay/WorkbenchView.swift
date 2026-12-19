import SwiftUI
import UniformTypeIdentifiers

struct WorkbenchView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
    @State private var pendingGPX: SpatialGPX?
    @State private var exportType: UTType = .json
    @State private var scanningConfiguration = false
    @State private var readingConfiguration = false
    @State private var exporting = false
    @State private var document: ConfigurationDocument?
    @State private var headerHeight: CGFloat = 78
    @State private var controlsHeight: CGFloat = 170
    @Namespace private var modeSelection
    @Namespace private var glass
    @Namespace private var sheets
    private let accent = Color(red: 0.62, green: 0.51, blue: 0.94)

    private var panelMotion: Animation? { reduceMotion ? nil : .smooth(duration: 0.32) }
    private var feedbackMotion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.2) }

    var body: some View {
        GeometryReader { screen in
            ZStack {
                map(safeArea: screen.safeAreaInsets)
                    .ignoresSafeArea()
                VStack(spacing: 12) {
                    header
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
                .workbenchSheetTransition(from: "search", in: sheets, reduceMotion: reduceMotion)
        }
        .sheet(isPresented: $routeEditor) {
            RouteEditor(model: model, fit: fitRoute)
                .workbenchSheetTransition(from: "routeEditor", in: sheets, reduceMotion: reduceMotion)
        }
        .sheet(isPresented: $releaseNotes, onDismiss: { lastShown = updates.currentVersion }) {
            ReleaseNotesView(version: updates.currentVersion)
        }
        .sheet(isPresented: $scanningConfiguration) {
            ScanConfiguration { configuration, confirmed in
                guard model.editable else {
                    model.message = L("当前无法应用配置，请等定位操作结束后再导入。")
                    return
                }
                model.apply(configuration)
                searchPoint = nil
                focus = MapFocus(points: configuration.route.isEmpty ? [configuration.point] : configuration.route)
                model.message = confirmed ? L("已导入配置：{0}", configuration.name) : L("已导入配置，电脑未确认关闭。请在电脑上停止分享。")
            }
        }
        .sheet(isPresented: $coordinateEntry) {
            CoordinateEntry(point: model.mode == .point ? model.selected : nil) { point in
                model.pick(point)
                focus = MapFocus(points: [point])
            }
        }
        // File providers can tag a .json file as text or generic data.
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item], onCompletion: importConfiguration)
        .sheet(isPresented: Binding(get: { pendingGPX != nil }, set: { if !$0 { pendingGPX = nil } })) {
            if let pendingGPX {
                ScrollView {
                    GPXImportView(document: pendingGPX) { path in
                        guard model.editable, model.phase != .route else {
                            model.message = L("请先停止当前路线。")
                            return
                        }
                        model.applyCoordinates(path)
                        searchPoint = nil
                        focus = MapFocus(points: path)
                    }
                }.presentationDetents([.medium, .large])
            }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: exportType,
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
                        reduceMotion: reduceMotion,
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
            VStack(spacing: 8) {
                headerRow
                if let startupUpdate {
                    updateBanner(startupUpdate)
                        .transition(.opacity)
                }
            }
        }
        .animation(panelMotion, value: startupUpdate != nil)
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("AnyWay")
                    .font(.title2.weight(.bold))
                    .tracking(-0.8)
                    .accessibilityAddTraits(.isHeader)
                HStack(spacing: 5) {
                    if model.phase == .starting || model.phase == .stopping {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityHidden(true)
                            .transition(.opacity)
                    }
                    Text(status)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 10)
            .frosted(in: .capsule)
            .animation(feedbackMotion, value: status)

            Spacer(minLength: 0)

            Button { showingSearch = true } label: {
                glassIcon("magnifyingglass")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("搜索地点"))
            .matchedTransitionSource(id: "search", in: sheets)

            Menu {
                Button(readingConfiguration ? L("正在导入配置…") : L("导入 JSON / GPX"),
                       systemImage: "square.and.arrow.down") { importing = true }
                    .disabled(!model.editable || readingConfiguration)
                Button(L("扫码导入"), systemImage: "qrcode.viewfinder") { scanningConfiguration = true }
                    .disabled(!model.editable || readingConfiguration)
                Button(L("保存配置"), systemImage: "square.and.arrow.up", action: exportConfiguration)
                    .disabled(model.selected == nil && model.route.isEmpty && !model.textPending)
                Button(L("导出坐标 GPX"), systemImage: "point.topleft.down.to.point.bottomright.curvepath") { exportGPX() }
                    .disabled(model.selected == nil && model.route.isEmpty && !model.textPending)
                Button(L("设置"), systemImage: "gearshape") { setup = true }
            } label: {
                glassIcon("ellipsis")
            }
            .accessibilityLabel(L("设置和配置"))
        }
    }

    private func updateBanner(_ version: String) -> some View {
        HStack(spacing: 6) {
            Button(L("可查看 AnyWay {0} 更新", "\(version)"), systemImage: "arrow.up.circle") { setup = true }
                .padding(.leading, 13)
                .frame(minHeight: 44)
            Spacer(minLength: 0)
            Button { startupUpdate = nil } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel(L("稍后查看"))
        }
        .buttonStyle(.plain)
        .font(.footnote.weight(.medium))
        .frosted(in: .capsule)
        .glassEffectID("updateBanner", in: glass)
        .glassEffectTransition(reduceMotion ? .identity : .materialize)
    }

    private var controls: some View {
        GlassEffectContainer(spacing: 7) {
            VStack(spacing: 9) {
                modeSwitch.frame(maxWidth: .infinity, alignment: .leading)

                if model.mode == .route {
                    routeControls.transition(.opacity)
                } else {
                    pointControls.transition(.opacity)
                }

                if let message = model.message {
                    Text(message)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(model.phase == .restore ? Color.red : Color.primary)
                        .lineLimit(3)
                        .contentTransition(.opacity)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .frosted(in: .rect(cornerRadius: 16))
                        .glassEffectID("message", in: glass)
                        .glassEffectTransition(reduceMotion ? .identity : .materialize)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }

                actionRow
            }
        }
        .animation(panelMotion, value: model.mode)
        .animation(panelMotion, value: model.message)
    }

    private var actionRow: some View {
        HStack(spacing: 9) {
            Button(action: primaryAction) {
                Label {
                    Text(actionTitle)
                        .contentTransition(.opacity)
                } icon: {
                    Image(systemName: actionIcon)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 49)
                .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .opacity(primaryDisabled ? 0.55 : 1)
            .frosted(in: .capsule, tint: primaryDisabled ? nil : accent.opacity(0.45),
                     interactive: !primaryDisabled)
            .disabled(primaryDisabled)
            .accessibilityIdentifier("primaryAction")

            if showsClearAction {
                Button(action: model.clearLocation) {
                    glassIcon("location.slash", size: 49)
                        .glassEffectID("clearLocation", in: glass)
                        .glassEffectTransition(reduceMotion ? .identity : .materialize)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("清除定位"))
                .transition(.opacity)
            }
        }
        .animation(panelMotion, value: showsClearAction)
        .animation(feedbackMotion, value: primaryDisabled)
        .animation(feedbackMotion, value: actionTitle)
    }

    private var showsClearAction: Bool {
        model.phase == .route || (model.phase == .holding && (model.canStart || needsSetup))
    }

    private var primaryDisabled: Bool {
        pairing.isPairing || model.phase == .stopping || (model.phase == .idle && !needsSetup && !model.canStart)
    }

    private var modeSwitch: some View {
        HStack(spacing: 2) {
            ForEach(SimulationModel.Mode.allCases, id: \.self) { mode in
                let active = model.mode == mode
                Button { model.mode = mode } label: {
                    Label(L(mode.rawValue), systemImage: mode == .point ? "mappin" : "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 11)
                        .frame(minHeight: 44)
                        .foregroundStyle(active ? .primary : .secondary)
                        .background {
                            if active {
                                Capsule()
                                    .fill(accent.opacity(0.24))
                                    .matchedGeometryEffect(id: "selection", in: modeSelection)
                                    .transition(.identity)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? [.isSelected] : [])
            }
        }
        .padding(3)
        .frosted(in: .capsule)
        .disabled(!model.editable || model.phase == .route)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("模拟模式"))
    }

    private var routeControls: some View {
        let subtitle = model.textPending ? L("坐标文本待应用") : L("{0} 个点 · {1} m/s", "\(model.route.count)", "\(model.options.speed)")
        return HStack(spacing: 9) {
            Button { routeEditor = true } label: {
                summary(title: model.options.name.isEmpty ? L("路线") : model.options.name,
                        subtitle: subtitle,
                        icon: "slider.horizontal.3", monospaced: !model.textPending)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("路线编辑"))
            .accessibilityValue(subtitle)
            .accessibilityHint(L("打开路线编辑和移动参数"))
            .matchedTransitionSource(id: "routeEditor", in: sheets)

            Menu {
                Section(L("目标周长 {0} 米", "\(model.perimeter)")) {
                    ForEach([200, 400, 1000], id: \.self) { length in
                        Button("\(length) m") { model.perimeter = String(length) }
                    }
                    Button(L("自定义周长…")) { routeEditor = true }
                }
                Section(L("沿第 1 点到第 2 点的方向判断左右")) {
                    ForEach(TrackSide.allCases) { side in
                        Button(L("向{0}生成", "\(side.title)")) {
                            model.trackSide = side
                            if model.generateTrack() { fitRoute() }
                        }
                    }
                }
            } label: {
                Label(L("生成环路"), systemImage: "arrow.triangle.2.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 12)
                    .frame(minHeight: 52)
                    .frosted(in: .capsule, interactive: true)
                    .glassEffectID("track", in: glass)
                    .glassEffectTransition(reduceMotion ? .identity : .materialize)
            }
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel(L("端点生成环路"))
            .accessibilityHint(L("使用直边的两个端点和所选周长生成测试环路"))

            Menu {
                Button(L("添加坐标"), systemImage: "plus") { coordinateEntry = true }
                    .disabled(model.textPending)
                Button(L("查看整条路线"), systemImage: "viewfinder", action: fitRoute)
                    .disabled(model.route.isEmpty)
                Button(L("撤销路径点"), systemImage: "arrow.uturn.backward", action: model.undo)
                    .disabled(model.route.isEmpty || model.textPending)
                Button(L("清空路线"), systemImage: "trash", role: .destructive, action: model.resetRoute)
                    .disabled(model.route.isEmpty && !model.textPending)
            } label: {
                glassIcon("ellipsis", size: 52)
                    .glassEffectID("routeMenu", in: glass)
                    .glassEffectTransition(reduceMotion ? .identity : .materialize)
            }
            .accessibilityLabel(L("更多路线操作"))
        }
        .disabled(!model.editable)
    }

    private var pointControls: some View {
        Button { coordinateEntry = true } label: {
            summary(title: model.selected == nil ? L("选取位置") : L("目标坐标"),
                    subtitle: model.selected?.simctlArgument.replacingOccurrences(of: ",", with: ", ")
                        ?? L("轻点地图或输入坐标"),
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
                    .contentTransition(.opacity)
                Text(subtitle)
                    .font(.system(.callout, design: monospaced ? .monospaced : .default, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .contentTransition(monospaced ? .numericText() : .opacity)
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
        .glassEffectID("summary", in: glass)
        .glassEffectTransition(reduceMotion ? .identity : .matchedGeometry)
        .animation(feedbackMotion, value: subtitle)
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
        case .idle: model.isPreview ? L("模拟器预览") : (pairing.isPaired
            ? (deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? L("本机已配对") : deviceName)
            : L("本机未配对"))
        case .starting: L("正在连接开发者定位服务")
        case .holding: model.isPreview ? L("保留预览位置") : L("正在保持模拟位置")
        case .route: L("第 {0} / {1} 次", "\(model.lap)", "\(model.totalLaps)") + (model.recovering ? L(" · 低速段") : "")
        case .stopping: L("正在停止")
        case .restore: L("请确认真实定位已恢复")
        }
    }

    private var actionTitle: String {
        switch model.phase {
        case .idle, .holding:
            if needsSetup { return L("设置本机配对") }
            if model.phase == .holding && !model.canStart { return L("清除定位") }
            if model.isPreview { return L("开始预览") }
            return model.mode == .point ? L("设置定位") : L("开始模拟")
        case .starting: return L("取消启动并清除")
        case .route: return L("停止路线")
        case .stopping: return L("正在停止…")
        case .restore: return L("恢复真实定位")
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

    private func importConfiguration(_ result: Result<URL, Error>) {
        guard !readingConfiguration else { return }
        readingConfiguration = true
        Task { @MainActor in
            defer { readingConfiguration = false }
            do {
                let url = try result.get()
                let ext = url.pathExtension.lowercased()
                guard ["json", "gpx"].contains(ext) else {
                    model.message = L("请选择 .json 或 .gpx 文件。")
                    return
                }
                model.message = L("正在读取配置…")
                let data = try await Task.detached(priority: .userInitiated) {
                    try ConfigurationDocument.read(from: url)
                }.value
                if ext == "gpx" {
                    pendingGPX = try await Task.detached { try GPXCodec.decode(data) }.value
                    model.message = nil
                    return
                }
                let configuration = try ConfigurationCodec.decode(data)
                guard model.editable else {
                    model.message = L("当前无法应用配置，请等定位操作结束后再导入。")
                    return
                }
                model.apply(configuration)
                searchPoint = nil
                focus = MapFocus(points: configuration.route.isEmpty ? [configuration.point] : configuration.route)
                model.message = L("已导入配置：{0}", "\(configuration.name)")
            } catch is DecodingError {
                model.message = L("文件内容无法识别，请选择由 AnyWay 导出的 JSON 配置。")
            } catch {
                model.message = L("导入失败。{0}", "\(error.localizedDescription)")
            }
        }
    }

    private func exportGPX() {
        do {
            document = ConfigurationDocument(data: try GPXCodec.encode([model.spatialPoints()]))
            exportType = .anyWayGPX
            exporting = true
        } catch { model.message = error.localizedDescription }
    }

    private func exportConfiguration() {
        do {
            exportType = .json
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

    @ViewBuilder
    func workbenchSheetTransition(from source: String, in namespace: Namespace.ID, reduceMotion: Bool) -> some View {
        if reduceMotion {
            self
        } else {
            navigationTransition(.zoom(sourceID: source, in: namespace))
        }
    }
}

struct CoordinateEntry: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                TextField(L("纬度"), text: $latitude).keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("latitude")
                TextField(L("经度"), text: $longitude).keyboardType(.numbersAndPunctuation)
                    .accessibilityIdentifier("longitude")
                if let message { Text(message).foregroundStyle(.red) }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: message)
            .navigationTitle(L("输入坐标"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("取消")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button(L("使用坐标"), action: apply) }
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
    static let readableContentTypes: [UTType] = [.json, .anyWayGPX]
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }

    static func read(from url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { file in
            result = Result { try GPXCodec.readFile(file) }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw CocoaError(.fileReadUnknown) }
        return try result.get()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
