import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var controller = SimulatorController()
    @StateObject private var placeSearch = PlaceSearchController()
    @StateObject private var updateChecker = UpdateChecker()
    @AppStorage("restoreLastRoute") private var restoreLastRoute = true
    @AppStorage("autoRefreshDevices") private var autoRefreshDevices = true
    @AppStorage("language") private var language = "system"
    @AppStorage("appearanceMode") private var appearanceMode = "system"
    @AppStorage("hasAcknowledgedResearchNotice") private var hasAcknowledgedResearchNotice = false
    @AppStorage("lastShownReleaseVersion") private var lastShownReleaseVersion = ""
    @AppStorage("ignoredUpdateVersion") private var ignoredUpdateVersion = ""
    @AppStorage("hideWirelessGuide") private var hideWirelessGuide = false
    @State private var showingResearchNotice = false
    @State private var showingReleaseNotes = false
    @State private var iphoneIP = RecentIPConnection.load().first?.address ?? ""
    @State private var showingWirelessGuide = false
    @State private var showingWirelessSetup = false
    @State private var wirelessGuideDontShowAgain = false
    @State private var name = L("我的路线")
    @State private var latitude = "39.9042"
    @State private var longitude = "116.4074"
    @State private var points: [Coordinate] = []
    @State private var routeEditorID = ""
    @State private var deviceDrafts: [String: RouteDraft] = [:]
    @State private var sharedDraft: RouteDraft?
    @State private var editorBaseline: RouteDraft?
    @State private var routeText = ""
    @State private var textPending = false
    @State private var fitRevision = 0
    @State private var speed = "5"
    @State private var paceMinutes = "3"
    @State private var paceSeconds = "20"
    @State private var jitter = "15"
    @State private var passes = "2"
    @State private var pathVariation = "2"
    @State private var dynamicSpeed = false
    @State private var dynamicMode: DynamicSpeedMode = .automatic
    @State private var dynamicPreset: DynamicSpeedPreset = .standard
    @State private var recoveryEveryKm = "0.8"
    @State private var lowPaceMinutes = "10"
    @State private var lowPaceSeconds = "0"
    @State private var recoverySeconds = "25"
    @State private var trackSide: TrackSide = .right
    @State private var perimeter = "400"
    @State private var editorMode = 0
    @State private var selectingSinglePoint = false
    @State private var pendingGPX: SpatialGPX?
    @State private var showingSettings = false
    @State private var updateMessage: String?
    @State private var checkedAtStartup = false
    @State private var startupUpdate: String?
    @State private var showingUpdateDetails = false
    @State private var showingSearchHistory = false
    @State private var hasLoadedDraft = false
    @State private var hasSavedDraft = false

    @State private var shareData: Data?
    @StateObject private var monitor = MonitorHost()
    @State private var showingNudge = false
    @State private var showingRoles = false
    @State private var showingFaults = false
    @State private var showingFences = false
    private let accent = Color.indigo

    var body: some View {
        VStack(spacing: 0) {
            header
            if let version = startupUpdate, version == updateChecker.latestVersion {
                updateBanner(version)
            }
            Divider()
            HStack(alignment: .top, spacing: 18) {
                mapPanel
                sidebar.frame(width: AppLanguage.code == "en" ? 366 : 326)
            }
            .padding(20)
            Divider()
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Image(systemName: controller.isRunning ? "location.fill" : "info.circle.fill")
                        .foregroundStyle(accent)
                    Text(controller.status)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Spacer()
                }
                Text(L("仅在获授权的设备上测试。结束后请清除模拟定位。"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 22)
            .padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .sheet(isPresented: Binding(get: { pendingGPX != nil }, set: { if !$0 { pendingGPX = nil } })) {
            if let pendingGPX {
                GPXImportView(document: pendingGPX) { path in
                    guard let first = path.first else { return }
                    latitude = String(first.latitude)
                    longitude = String(first.longitude)
                    points = path.count == 1 ? [] : path
                    selectingSinglePoint = path.count == 1
                    editorMode = 0
                    syncRouteText()
                    fitRevision += 1
                    controller.status = L("已导入 GPX，共 {0} 个点。", "\(path.count)")
                }
            }
        }
        .onAppear {
            if !checkedAtStartup {
                checkedAtStartup = true
                Task {
                    await updateChecker.check()
                    if let latest = updateChecker.latestVersion,
                       UpdateChecker.shouldPrompt(current: updateChecker.currentVersion,
                                                  latest: latest, ignoredThrough: ignoredUpdateVersion) {
                        startupUpdate = latest
                    }
                }
            }
            if !hasLoadedDraft { restoreDraftIfNeeded() }
            if let notes = ReleaseNotes.load(currentVersion: updateChecker.currentVersion),
               lastShownReleaseVersion != notes.version {
                showingReleaseNotes = true
            } else {
                continueStartup()
            }
        }
        .onChange(of: controller.wirelessPreparationCount) { _ in
            if !hideWirelessGuide { showingWirelessGuide = true }
        }
        .onChange(of: routeDraft) { draft in
            guard hasLoadedDraft, draft != editorBaseline else { return }
            editorBaseline = nil
            if routeEditorID.isEmpty {
                if RouteDraftStore().save(draft) { hasSavedDraft = true }
            } else {
                deviceDrafts[routeEditorID] = draft
            }
            if controller.isRunning, let config = try? configuration(from: draft, forRun: true, includePending: false) {
                for device in controller.runTargets where device.id == routeEditorID
                    || (routeEditorID.isEmpty && deviceDrafts[device.id] == nil) {
                    controller.updateRun(deviceID: device.id, configuration: config)
                }
            }
        }
        .sheet(isPresented: Binding(get: { shareData != nil }, set: { if !$0 { shareData = nil } })) {
            if let shareData { SharePanel(snapshot: shareData) }
        }
        .sheet(isPresented: $showingNudge) {
            NudgePanel(controller: controller, latitude: $latitude, longitude: $longitude)
        }
        .onDisappear { monitor.close() }
        .sheet(isPresented: $showingRoles) { RolePanel(controller: controller) }
        .sheet(isPresented: $showingFaults) { FaultPanel(controller: controller) }
        .sheet(isPresented: $showingFences) {
            FencePanel(controller: controller, latitude: latitude, longitude: longitude)
        }
        .sheet(isPresented: $showingSettings) { settingsSheet }
        .sheet(isPresented: $showingReleaseNotes, onDismiss: {
            lastShownReleaseVersion = updateChecker.currentVersion
            continueStartup()
        }) { releaseNotesSheet }
        .sheet(isPresented: $showingWirelessGuide, onDismiss: {
            if wirelessGuideDontShowAgain { hideWirelessGuide = true }
            wirelessGuideDontShowAgain = false
        }) { wirelessGuideSheet }
        .sheet(item: $controller.developerModeGuideDevice) { developerModeGuideSheet($0) }
        .alert(L("检查更新"), isPresented: Binding(
            get: { updateMessage != nil },
            set: { if !$0 { updateMessage = nil } })) {
                Button(L("确定")) { updateMessage = nil }
            } message: {
                Text(updateMessage ?? "")
            }
        .alert(L("未能通过 IP 连接 iPhone"), isPresented: Binding(
            get: { controller.ipConnectionError != nil },
            set: { if !$0 { controller.ipConnectionError = nil } })) {
                Button(L("确定")) { controller.ipConnectionError = nil }
            } message: {
                Text((controller.ipConnectionError ?? "") + L("\n\n也可以在 iPhone 的“设置 → 个人热点”打开“允许其他人加入”，让 Mac 连接该热点，再点击“刷新”。"))
            }
        .alert(L("使用须知"), isPresented: $showingResearchNotice) {
            Button(L("我已知悉")) {
                hasAcknowledgedResearchNotice = true
                if autoRefreshDevices { controller.refresh() }
            }
        } message: {
            Text(L("模拟位置可能影响本机其他应用。请仅在获授权的设备上进行开发与测试，结束后清除定位并核对实际位置。"))
        }
    }

    private func continueStartup() {
        if !hasAcknowledgedResearchNotice {
            showingResearchNotice = true
        } else if autoRefreshDevices {
            controller.refresh()
        }
    }

    private var releaseNotesSheet: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("AnyWay {0} 更新内容", "\(updateChecker.currentVersion)")).font(.title2.bold())
            if let notes = ReleaseNotes.load(currentVersion: updateChecker.currentVersion) {
                Text(L("重大更新")).font(.headline)
                ForEach(notes.highlights, id: \.self) { Text("• \($0)") }
                Text(L("问题修复")).font(.headline)
                ForEach(notes.fixes, id: \.self) { Text("• \($0)") }
            }
            HStack {
                Spacer()
                Button(L("开始使用")) { showingReleaseNotes = false }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 540)
    }

    private func developerModeGuideSheet(_ device: LocationDevice) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("在 iPhone 上开启开发者模式")).font(.title2.bold())
            Text(L("已尝试为 {0} 显示开发者模式开关。请在手机上完成以下操作：", "\(device.name)"))
            Text(L("1. 解锁 iPhone，打开“设置 → 隐私与安全性 → 开发者模式”。"))
            Text(L("2. 打开开关并选择“重新启动”。"))
            Text(L("3. 重启后解锁手机，确认“打开开发者模式”，按提示输入锁屏密码。"))
            Text(L("4. 回到 AnyWay，点击“刷新”重新连接设备。"))
            HStack {
                Spacer()
                Button(L("稍后再说")) { controller.developerModeGuideDevice = nil }
                Button(L("完成，刷新设备")) {
                    controller.developerModeGuideDevice = nil
                    controller.refresh()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(26)
        .frame(width: 530)
    }

    private var wirelessGuideSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("iPhone 无线连接已准备好")).font(.title2.bold())
            Text(L("拔掉 USB 数据线后，选择以下任一种连接方式："))
            Text(L("方案 1：让 Mac 和 iPhone 连接同一个私人局域网。"))
            Text(L("方案 2：在 iPhone 开启个人热点，让 Mac 连接该热点。"))
            Text(L("连接后点击“刷新”。局域网搜不到设备时，可在“目标设备”中输入 iPhone 的 Wi-Fi IPv4 地址直连。"))
                .font(.caption).foregroundStyle(.secondary)
            Toggle(L("勾选后不再显示此内容"), isOn: $wirelessGuideDontShowAgain)
            HStack {
                Spacer()
                Button(L("知道了")) { showingWirelessGuide = false }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(26)
        .frame(width: 530)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "location.north.line.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 43, height: 43)
                .background(accent.gradient, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(L("定位模拟器")).font(.title2.bold())
                Text(L("绘制路径 · 模拟移动 · 保存方案"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button(L("围栏")) { showingFences = true }
                Button(L("异常注入")) { showingFaults = true }
                Button(L("多设备协同")) { showingRoles = true }.disabled(controller.isBusy)
                Button(L("键盘微调")) { showingNudge = true }.disabled(controller.isBusy)
                Button(L("悬浮窗")) { monitor.show(controller) }
                Button(L("局域网分享")) {
                    do { shareData = try ConfigurationCodec.encode(configuration(from: routeDraft)) }
                    catch { controller.status = error.localizedDescription }
                }
            } label: { Label(L("测试工具"), systemImage: "slider.horizontal.3") }.fixedSize()
            Button { showingSettings = true } label: {
                Label(L("设置"), systemImage: "gearshape")
            }
            .keyboardShortcut(",", modifiers: .command)
            Button { importConfiguration() } label: {
                Label(L("导入 JSON / GPX"), systemImage: "square.and.arrow.down")
            }
            Menu {
                Button(L("保存配置 JSON")) { saveConfiguration() }
                Button(L("导出坐标 GPX")) { saveGPX() }
            } label: { Label(L("导出"), systemImage: "square.and.arrow.up") }.fixedSize()
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }

    private var settingsSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L("设置"), systemImage: "gearshape").font(.title2.bold())
                Spacer()
                Button(L("完成")) { showingSettings = false }
                    .keyboardShortcut(.defaultAction)
            }
            Divider()
            Picker(L("语言"), selection: $language) {
                Text(L("跟随系统")).tag("system")
                Text("English").tag("en")
                Text("简体中文").tag("zh")
            }
            Text(L("重启应用后生效")).font(.caption).foregroundStyle(.secondary)
            Picker(L("外观"), selection: $appearanceMode) {
                Text(L("跟随系统")).tag("system")
                Text(L("浅色")).tag("light")
                Text(L("深色")).tag("dark")
            }
            Toggle(L("启动时恢复上次路线"), isOn: $restoreLastRoute)
            Text(L("自动记住路径点、未应用的坐标文本和移动参数；关闭后仍保存编辑内容，但启动时不自动载入。"))
                .font(.caption).foregroundStyle(.secondary)
            Toggle(L("启动时自动刷新设备"), isOn: $autoRefreshDevices)
            HStack {
                Text(L("当前版本：{0}", "\(updateChecker.currentVersion)"))
                Spacer()
                Button(updateChecker.isChecking ? L("正在检查…") : L("检查更新")) {
                    Task {
                        await updateChecker.check()
                        if let error = updateChecker.lastError {
                            updateMessage = L("无法连接 GitHub：{0}", "\(error)")
                        } else if !updateChecker.hasUpdate {
                            updateMessage = L("当前已是最新版本（{0}）。", "\(updateChecker.currentVersion)")
                        }
                    }
                }
                .disabled(updateChecker.isChecking)
            }
            if updateChecker.hasUpdate, let version = updateChecker.latestVersion {
                latestVersionRow(version)
            }
            Divider()
            HStack {
                Text(L("搜索历史：{0} 条", "\(placeSearch.history.count)"))
                Spacer()
                Button(L("清除搜索历史")) { placeSearch.clearHistory() }
                    .disabled(placeSearch.history.isEmpty)
            }
            HStack {
                Text(L("上次路线记忆"))
                Spacer()
                Button(L("清除路线记忆")) {
                    RouteDraftStore().clear()
                    hasSavedDraft = false
                }
                .disabled(!hasSavedDraft)
            }
        }
        .padding(24)
        .frame(width: 506)
        .onChange(of: updateChecker.latestVersion) { _ in showingUpdateDetails = false }
    }

    private func updateBanner(_ version: String) -> some View {
        HStack(spacing: 12) {
            Label(L("AnyWay {0} 已发布", "\(version)"), systemImage: "arrow.down.circle")
                .font(.callout.weight(.semibold))
            Spacer()
            Button(L("查看更新")) {
                startupUpdate = nil
                showingUpdateDetails = true
                showingSettings = true
            }
            Button(L("稍后")) { startupUpdate = nil }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(accent.opacity(0.1))
    }

    private func latestVersionRow(_ version: String) -> some View {
        let canIgnore = UpdateChecker.shouldPrompt(current: updateChecker.currentVersion,
                                                    latest: version, ignoredThrough: ignoredUpdateVersion)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    showingUpdateDetails.toggle()
                } label: {
                    Label(L("最新版本：{0}", "\(version)"), systemImage: showingUpdateDetails ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.plain)
                .accessibilityHint(showingUpdateDetails ? L("收起更新内容") : L("展开更新内容"))
                Spacer()
                Button(canIgnore ? L("忽略本次更新") : L("已忽略此版本")) {
                    ignoredUpdateVersion = version
                    startupUpdate = nil
                }
                .disabled(!canIgnore)
            }
            if showingUpdateDetails {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        let notes = updateChecker.releaseNotes
                        if notes.isEmpty {
                            Text(L("发布页暂无更新说明。")).foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(notes.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, line in
                                let trimmed = line.trimmingCharacters(in: .whitespaces)
                                if trimmed.hasPrefix("#") {
                                    Text(trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "# "))).font(.headline)
                                } else if !trimmed.isEmpty {
                                    let paragraph = trimmed.hasPrefix("- ") ? "• " + trimmed.dropFirst(2) : trimmed
                                    Text((try? AttributedString(markdown: paragraph, options: .init(
                                        interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(paragraph))
                                        .textSelection(.enabled)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 160)
                if let url = updateChecker.releaseURL { Link(L("打开新版下载页"), destination: url) }
            }
        }
    }

    private var mapPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("地图画布")).font(.headline)
                    Text(selectingSinglePoint ? L("单击地图选择单点定位；拖动可移动地图")
                         : L("单击添加路径点；曲线显示当前模拟轨迹"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(L("{0} 个点", "\(points.count)"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(accent.opacity(0.1), in: Capsule())
            }
            searchPanel
            RouteMapView(points: points,
                         fences: controller.journal.fences,
                         positions: controller.journal.positions,
                         previewRoute: runningPreview,
                         variationMeters: min(20, max(0, Double(pathVariation) ?? 2)),
                         previewSeed: 42,
                         fitRevision: fitRevision,
                         searchCoordinate: placeSearch.selected?.coordinate,
                         searchTitle: placeSearch.selected?.name ?? "",
                         focusRevision: placeSearch.focusRevision,
                         singlePoint: try? RouteParser.coordinate(latitude: latitude, longitude: longitude),
                         editable: !textPending,
                         onPointMoved: { index, point in
                guard !textPending, points.indices.contains(index) else { return }
                points[index] = point
                syncRouteText()
                controller.status = L("已移动第 {0} 个路径点。", "\(index + 1)")
            }) { point in
                if selectingSinglePoint {
                    latitude = String(point.latitude)
                    longitude = String(point.longitude)
                    controller.status = L("已在地图上选择单点。点击“设置定位”应用到设备。")
                    return
                }
                guard !textPending else {
                    controller.status = L("请先点击“应用到地图”，再继续在地图上添加点。")
                    return
                }
                guard points.count < 10_000 else {
                    controller.status = L("路径最多支持 10000 个点。")
                    return
                }
                points.append(point)
                syncRouteText()
                controller.status = L("已添加第 {0} 个路径点。", "\(points.count)")
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.quaternary)
                .allowsHitTesting(false))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack {
                Button {
                    guard !points.isEmpty else { return }
                    points.removeLast()
                    syncRouteText()
                } label: {
                    Label(L("撤销上一点"), systemImage: "arrow.uturn.backward")
                }
                .disabled(points.isEmpty || textPending)
                Button(L("清空路线")) {
                    points.removeAll()
                    syncRouteText()
                }
                .disabled(points.isEmpty || textPending)
                Spacer()
                Button {
                    fitRevision += 1
                } label: {
                    Label(L("适合窗口"), systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .disabled(points.isEmpty)
            }
            .buttonStyle(.borderless)
            .font(.callout)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(L("城市、地址、地标或 WGS-84 纬度, 经度"), text: $placeSearch.query)
                    .textFieldStyle(.plain)
                    .onSubmit { placeSearch.search() }
                    .onChange(of: placeSearch.query) { _ in placeSearch.queryChanged() }
                Button { showingSearchHistory = true } label: {
                    Label(L("搜索历史"), systemImage: "clock.arrow.circlepath")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.plain)
                .help(L("查看搜索历史"))
                .popover(isPresented: $showingSearchHistory, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("搜索历史")).font(.headline)
                        if placeSearch.history.isEmpty {
                            Text(L("暂无搜索记录"))
                                .font(.callout).foregroundStyle(.secondary)
                        } else {
                            ForEach(placeSearch.history, id: \.self) { item in
                                Button {
                                    placeSearch.searchHistoryItem(item)
                                    showingSearchHistory = false
                                } label: {
                                    Label(item, systemImage: "clock.arrow.circlepath")
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)
                            }
                            Divider()
                            Button(L("清除历史")) { placeSearch.clearHistory() }
                                .buttonStyle(.borderless)
                        }
                    }
                    .padding(14)
                    .frame(width: 250, alignment: .leading)
                }
                if placeSearch.isSearching {
                    ProgressView().controlSize(.small)
                }
                Button(L("搜索")) { placeSearch.search() }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 10))

            if !placeSearch.results.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(placeSearch.results) { result in
                            Button {
                                placeSearch.select(result)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(result.name)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Text(result.subtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(width: 165, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(placeSearch.selected?.id == result.id
                                            ? accent.opacity(0.12)
                                            : Color(nsColor: .controlBackgroundColor),
                                            in: RoundedRectangle(cornerRadius: 9))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .scrollIndicators(.hidden)
            }
            HStack(spacing: 10) {
                Text(placeSearch.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if placeSearch.selected != nil {
                    Button(L("设为单点")) { useSelectedAsPoint() }
                    Button(L("加入路线")) { addSelectedToRoute() }
                        .disabled(points.count >= 10_000)
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                card(L("目标设备"), icon: "iphone.gen3") {
                    HStack {
                        Text(L("已选 {0} 台", "\(controller.selectedDevices.count)"))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if controller.devices.filter({ $0.kind == .iphone }).count > 1 {
                            Button(L("全选 iPhone")) { controller.selectAllIPhones() }
                                .disabled(controller.isBusy)
                        }
                        Button {
                            controller.refresh()
                        } label: {
                            Label(controller.isRefreshing ? L("刷新中…") : L("刷新设备"), systemImage: "arrow.clockwise")
                        }
                        .disabled(controller.isBusy || controller.isRefreshing)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        if controller.devices.isEmpty {
                            Text(L("没有可用设备")).foregroundStyle(.secondary)
                        }
                        ForEach(controller.devices) { device in
                            HStack {
                                Toggle(isOn: Binding(
                                    get: { controller.selectedDeviceIDs.contains(device.id) },
                                    set: { controller.setSelected(device.id, isSelected: $0) }
                                )) {
                                    if let alias = controller.deviceNames[device.id] {
                                        VStack(alignment: .leading) {
                                            Text(alias)
                                            Text(device.name).font(.caption).foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Text(device.name)
                                    }
                                }
                                .toggleStyle(.checkbox)
                                Spacer()
                                if device.kind != .simulator {
                                    RenameButton(name: controller.deviceNames[device.id] ?? "") {
                                        controller.renameDevice(id: device.id, to: $0)
                                    }
                                }
                            }
                            .disabled(controller.isBusy)
                        }
                    }
                }

                card(L("iPhone 无线连接"), icon: "wifi") {
                    HStack {
                        TextField(L("iPhone IPv4 地址"), text: $iphoneIP)
                            .textFieldStyle(.roundedBorder)
                        Button(L("通过 IP 连接")) { controller.connectIP(iphoneIP) }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                            .disabled(iphoneIP.isEmpty || controller.isBusy)
                    }
                    if !controller.recentIPs.isEmpty {
                        Divider()
                        Text(L("最近使用")).font(.caption).foregroundStyle(.secondary)
                        ForEach(controller.recentIPs) { entry in
                            HStack {
                                Button {
                                    iphoneIP = entry.address
                                    controller.connectIP(entry.address, expectedUDID: entry.udid)
                                } label: {
                                    VStack(alignment: .leading) {
                                        Text(controller.deviceNames[entry.deviceID] ?? "iPhone · " + entry.udid.suffix(8))
                                        Text(entry.name.isEmpty ? entry.address : L("网络：{0} · {1}", "\(entry.name)", "\(entry.address)"))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.borderless)
                                .help(L("重新连接此 iPhone"))
                                Spacer()
                                RenameButton(name: controller.deviceNames[entry.deviceID] ?? "", network: (
                                    entry.name, { controller.renameConnection(entry, to: $0) }
                                )) {
                                    controller.renameDevice(id: entry.deviceID, to: $0)
                                }
                            }
                            .disabled(controller.isBusy)
                        }
                    }
                    Divider()
                    Button {
                        showingWirelessSetup.toggle()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: showingWirelessSetup ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 12)
                            Text(L("首次无线配对"))
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(showingWirelessSetup ? L("已展开") : L("已收起"))
                    if showingWirelessSetup {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(L("用 USB 连接并选中 iPhone，再开启无线连接。"))
                                .font(.caption).foregroundStyle(.secondary)
                            Button(L("开启无线连接")) { controller.prepareWirelessIPhones() }
                                .disabled(controller.isBusy || !controller.selectedDevices.contains {
                                    $0.kind == .iphone && $0.isUSB
                                })
                        }
                        .padding(.top, 6)
                    }
                }

                card(L("单点定位"), icon: "mappin.circle") {
                    Button(selectingSinglePoint ? L("退出地图选点") : L("在地图上选点")) {
                        selectingSinglePoint.toggle()
                    }
                    Text(selectingSinglePoint ? L("在左侧地图单击目标位置，坐标会自动填入下方。")
                         : L("可以输入坐标、搜索地点，或在地图上选点。"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        field(L("纬度"), text: $latitude)
                        field(L("经度"), text: $longitude)
                    }
                    HStack {
                        Button(L("设置定位")) { setPoint() }
                            .buttonStyle(.borderedProminent)
                            .tint(accent)
                        Button(L("清除定位")) { controller.clear() }
                    }
                    .disabled(!controller.hasSelectedDevices || controller.isBusy)
                }

                card(L("路径编辑"), icon: "point.topleft.down.curvedto.point.bottomright.up") {
                    Picker(L("编辑路线"), selection: Binding(
                        get: { routeEditorID }, set: { switchRouteEditor(to: $0) }
                    )) {
                        Text(L("共用配置")).tag("")
                        ForEach(controller.devices) { device in
                            Text(controller.deviceNames[device.id] ?? device.name).tag(device.id)
                        }
                        if !routeEditorID.isEmpty && !controller.devices.contains(where: { $0.id == routeEditorID }) {
                            Text(L("已断开的设备")).tag(routeEditorID)
                        }
                    }
                    if !routeEditorID.isEmpty, deviceDrafts[routeEditorID] != nil {
                        Button(L("恢复使用共用配置")) {
                            let deviceID = routeEditorID
                            switchRouteEditor(to: "")
                            deviceDrafts.removeValue(forKey: deviceID)
                            if let config = try? configuration(from: routeDraft, forRun: true, includePending: false) {
                                controller.updateRun(deviceID: deviceID, configuration: config)
                            }
                        }
                    }
                    field(L("方案名称"), text: $name)
                    Picker("", selection: $editorMode) {
                        Text(L("地图绘制")).tag(0)
                        Text(L("坐标文本")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    if editorMode == 0 {
                        Text(L("在左侧地图单击添加路径点。终点会自动连接起点，重复运行时方向不变。"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        TextEditor(text: Binding(
                            get: { routeText },
                            set: { routeText = $0; textPending = true }
                        ))
                        .font(.system(.caption, design: .monospaced))
                        .frame(height: 118)
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(.quaternary))
                        Button(L("应用到地图")) { applyRouteText() }
                            .disabled(!textPending)
                        Text(L("每行：纬度,经度"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }

                card(L("闭合环路生成器"), icon: "arrow.triangle.2.circlepath.circle") {
                    Text(L("选直边的两个端点，直边须短于目标周长的一半。"))
                        .font(.caption).foregroundStyle(.secondary)
                    field(L("目标周长（米）"), text: $perimeter)
                    Picker(L("展开方向"), selection: $trackSide) {
                        ForEach(TrackSide.allCases) { side in
                            Text(side.title).tag(side)
                        }
                    }
                    .pickerStyle(.segmented)
                    Text(L("按第 1 点到第 2 点的方向判断左右。"))
                        .font(.caption2).foregroundStyle(.secondary)
                    Button(L("由两个端点生成环路")) { generateTrack() }
                            }

                card(L("移动参数"), icon: "speedometer") {
                    HStack(spacing: 8) {
                        field(L("速度 m/s"), text: $speed)
                        field(L("抖动 ±%"), text: $jitter)
                        field(L("重复次数"), text: $passes)
                    }
                    HStack(spacing: 8) {
                        field(L("耗时 分/公里"), text: $paceMinutes)
                        field(L("秒/公里"), text: $paceSeconds)
                    }
                    .onChange(of: paceMinutes) { _ in syncSpeedFromPace() }
                    .onChange(of: paceSeconds) { _ in syncSpeedFromPace() }
                    .onChange(of: speed) { _ in syncPaceFromSpeed() }
                    Toggle(L("动态速度"), isOn: $dynamicSpeed)
                        .font(.caption)
                    if dynamicSpeed {
                        Picker(L("配置方式"), selection: $dynamicMode) {
                            ForEach(DynamicSpeedMode.allCases, id: \.self) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        if dynamicMode == .automatic {
                            Picker(L("自动范例"), selection: $dynamicPreset) {
                                ForEach(DynamicSpeedPreset.allCases, id: \.self) { preset in
                                    Text(preset.title).tag(preset)
                                }
                            }
                            .pickerStyle(.menu)
                            Text(dynamicPreset.description)
                                .font(.caption).foregroundStyle(.secondary)
                        } else {
                            field(L("每隔多少公里进入低速段"), text: $recoveryEveryKm)
                            HStack(spacing: 8) {
                                field(L("低速段耗时 分/公里"), text: $lowPaceMinutes)
                                field(L("秒/公里"), text: $lowPaceSeconds)
                            }
                            field(L("低速持续秒数"), text: $recoverySeconds)
                        }
                    }
                    field(L("路线偏移上限 m"), text: $pathVariation)
                    Text(L("每次重复时生成不同的偏移轨迹。偏移设为 0 时使用 0.5 米上限，短路线按比例缩小。"))
                        .font(.caption).foregroundStyle(.secondary)
                }

                card(L("多设备协同"), icon: "rectangle.connected.to.line.below") {
                    PlaybackControls(controller: controller, showRoles: $showingRoles)
                }
                HStack(spacing: 9) {
                    Button {
                        startRoute()
                    } label: {
                        Label(L("开始模拟"), systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(controller.runTargets.isEmpty || controller.isBusy)

                    Button {
                        controller.stop()
                    } label: {
                        Image(systemName: "stop.fill")
                    }
                    .disabled(!controller.isRunning)
                    .help(L("停止路径模拟"))
                }
                .controlSize(.large)
            }
        }
    }

    private func card<Content: View>(_ title: String, icon: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon)
                .font(.headline)
                .foregroundStyle(.primary)
            content()
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func syncRouteText() {
        routeText = points.map(\.simctlArgument).joined(separator: "\n")
        textPending = false
    }

    private var runningPreview: [Coordinate] {
        if !routeEditorID.isEmpty { return controller.previews[routeEditorID] ?? [] }
        for device in controller.runTargets where deviceDrafts[device.id] == nil {
            if let preview = controller.previews[device.id] { return preview }
        }
        return []
    }

    private var routeDraft: RouteDraft {
        RouteDraft(name: name, latitude: latitude, longitude: longitude,
                   points: points, routeText: routeText, textPending: textPending,
                   speed: speed, jitter: jitter, passes: passes,
                   pathVariation: pathVariation, dynamicSpeed: dynamicSpeed,
                   dynamicSpeedDraft: DynamicSpeedDraft(
                    mode: dynamicMode, preset: dynamicPreset,
                    intervalKilometers: recoveryEveryKm,
                    lowPaceMinutes: lowPaceMinutes,
                    lowPaceSeconds: lowPaceSeconds,
                    recoverySeconds: recoverySeconds),
                   editorMode: editorMode)
    }

    private func restoreDraftIfNeeded() {
        let store = RouteDraftStore()
        hasSavedDraft = store.hasSavedDraft
        if restoreLastRoute, let draft = store.load() {
            applyDraft(draft)
        }
        hasLoadedDraft = true
    }

    private func applyDraft(_ draft: RouteDraft) {
        name = draft.name
        latitude = draft.latitude
        longitude = draft.longitude
        points = draft.points
        routeText = draft.routeText
        textPending = draft.textPending
        speed = draft.speed
        if let speedValue = Double(draft.speed),
           let pace = SpeedConverter.components(speed: speedValue) {
            paceMinutes = String(pace.minutes)
            paceSeconds = String(pace.seconds)
        }
        jitter = draft.jitter
        passes = draft.passes
        pathVariation = draft.pathVariation
        dynamicSpeed = draft.dynamicSpeed
        if let dynamicDraft = draft.dynamicSpeedDraft {
            dynamicMode = dynamicDraft.mode
            dynamicPreset = dynamicDraft.preset
            recoveryEveryKm = dynamicDraft.intervalKilometers
            lowPaceMinutes = dynamicDraft.lowPaceMinutes
            lowPaceSeconds = dynamicDraft.lowPaceSeconds
            recoverySeconds = dynamicDraft.recoverySeconds
        }
        editorMode = draft.editorMode
        fitRevision += 1
    }

    private func switchRouteEditor(to deviceID: String) {
        guard deviceID != routeEditorID else { return }
        let current = routeDraft
        if routeEditorID.isEmpty {
            sharedDraft = current
        } else if current != editorBaseline {
            deviceDrafts[routeEditorID] = current
        }
        guard let sharedDraft else { return }
        routeEditorID = deviceID
        let next = deviceDrafts[deviceID] ?? sharedDraft
        editorBaseline = next
        applyDraft(next)
    }

    private func syncSpeedFromPace() {
        guard let minutes = Int(paceMinutes), let seconds = Int(paceSeconds),
              let paceSpeed = SpeedConverter.speed(minutes: minutes, seconds: seconds) else { return }
        if let currentSpeed = Double(speed),
           let components = SpeedConverter.components(speed: currentSpeed),
           components.minutes == minutes, components.seconds == seconds { return }
        speed = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), paceSpeed)
    }

    private func syncPaceFromSpeed() {
        guard let value = Double(speed),
              let components = SpeedConverter.components(speed: value) else { return }
        let minutes = String(components.minutes)
        let seconds = String(components.seconds)
        if paceMinutes != minutes { paceMinutes = minutes }
        if paceSeconds != seconds { paceSeconds = seconds }
    }

    private func resolvedPoints() throws -> [Coordinate] {
        if textPending { return try RouteParser.parse(routeText) }
        return points
    }

    private func applyRouteText() {
        do {
            points = try RouteParser.parse(routeText)
            textPending = false
            fitRevision += 1
            controller.status = L("已将 {0} 个路径点应用到地图。", "\(points.count)")
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func generateTrack() {
        do {
            let endpoints = try resolvedPoints()
            guard endpoints.count == 2 else {
                controller.status = L("请先只保留直边的两个端点，再生成环路。")
                return
            }
            guard let length = Double(perimeter.trimmingCharacters(in: .whitespacesAndNewlines)) else { throw TrackTemplateError.invalidLength }
            let track = try TrackTemplate.generate(from: endpoints[0], to: endpoints[1],
                                                   side: trackSide, targetMeters: length)
            points = track.points
            editorMode = 0
            selectingSinglePoint = false
            syncRouteText()
            fitRevision += 1
            controller.status = String(format: L("已生成 %.1f 米闭合环路，宽约 %.0f 米。"),
                                       track.lengthMeters, track.widthMeters)
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func setPoint() {
        do {
            controller.setPoint(try RouteParser.coordinate(latitude: latitude, longitude: longitude))
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func useSelectedAsPoint() {
        guard let selected = placeSearch.selected else { return }
        placeSearch.rememberCurrentQuery()
        latitude = String(selected.coordinate.latitude)
        longitude = String(selected.coordinate.longitude)
        if controller.isBusy || !controller.hasSelectedDevices {
            controller.status = L("已将“{0}”填入单点坐标。", "\(selected.name)")
        } else {
            controller.setPoint(selected.coordinate)
        }
    }

    private func addSelectedToRoute() {
        guard let selected = placeSearch.selected else { return }
        placeSearch.rememberCurrentQuery()
        guard !textPending else {
            controller.status = L("请先点击“应用到地图”，再加入搜索地点。")
            return
        }
        guard points.count < 10_000 else {
            controller.status = L("路径最多支持 10000 个点。")
            return
        }
        points.append(selected.coordinate)
        syncRouteText()
        controller.status = L("已将“{0}”加入路线。", "\(selected.name)")
    }

    private func configuration(from draft: RouteDraft, forRun: Bool = false,
                               includePending: Bool = true) throws -> RouteConfiguration {
        guard let speed = Double(draft.speed), let jitter = Double(draft.jitter),
              let passes = Int(draft.passes), let variation = Double(draft.pathVariation) else {
            throw ConfigurationError.invalidSettings
        }
        let route = includePending && draft.textPending ? try RouteParser.parse(draft.routeText) : draft.points
        let point = if forRun, let first = route.first {
            first
        } else {
            try RouteParser.coordinate(latitude: draft.latitude, longitude: draft.longitude)
        }
        return try RouteConfiguration(
            name: forRun ? L("路线") : draft.name,
            point: point,
            route: route,
            speedMetersPerSecond: speed,
            jitterPercent: jitter,
            passes: passes,
            pathVariationMeters: variation,
            dynamicSpeed: draft.dynamicSpeed,
            dynamicSpeedPlan: dynamicSpeedPlan(from: draft)
        )
    }

    private func dynamicSpeedPlan(from draft: RouteDraft) throws -> DynamicSpeedPlan {
        guard let settings = draft.dynamicSpeedDraft else { return .standard }
        if settings.mode == .automatic {
            return DynamicSpeedPlan(mode: .automatic, preset: settings.preset, intervalKilometers: 0.8,
                                    lowPaceSeconds: 600, recoverySeconds: 25)
        }
        guard let interval = Double(settings.intervalKilometers),
              let minutes = Int(settings.lowPaceMinutes), let seconds = Int(settings.lowPaceSeconds),
              SpeedConverter.speed(minutes: minutes, seconds: seconds) != nil,
              let duration = Double(settings.recoverySeconds) else {
            if draft.dynamicSpeed { throw ConfigurationError.invalidDynamicSpeed }
            return .standard
        }
        return DynamicSpeedPlan(mode: .custom, preset: settings.preset, intervalKilometers: interval,
                                lowPaceSeconds: minutes * 60 + seconds, recoverySeconds: duration)
    }

    private func startRoute() {
        do {
            let current = routeDraft
            let shared = sharedDraft ?? current
            var configurations: [String: RouteConfiguration] = [:]
            var held: [String: Coordinate] = [:]
            try controller.pair.validate(available: Set(controller.devices.map(\.id)))
            for device in controller.runTargets {
                let draft = routeEditorID.isEmpty ? deviceDrafts[device.id] ?? current
                    : device.id == routeEditorID && current != editorBaseline ? current
                    : deviceDrafts[device.id] ?? shared
                if controller.pair.hold(device.id) {
                    held[device.id] = try RouteParser.coordinate(latitude: draft.latitude, longitude: draft.longitude)
                    continue
                }
                guard !draft.textPending else {
                    throw SimctlError.failed(L("请先在对应路线中点击“应用到地图”，再开始模拟。"))
                }
                configurations[device.id] = try configuration(from: draft, forRun: true)
            }
            controller.start(configurations: configurations, held: held)
        } catch {
            controller.status = error.localizedDescription
        }
    }

    private func saveConfiguration() {
        do {
            let config = try configuration(from: routeDraft)
            let data = try ConfigurationCodec.encode(config)
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "\(config.name).json"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            if textPending {
                points = config.route
                textPending = false
                fitRevision += 1
            }
            controller.status = L("配置已保存：{0}", "\(url.lastPathComponent)")
        } catch {
            controller.status = L("保存失败：{0}", "\(error.localizedDescription)")
        }
    }

    private func saveGPX() {
        do {
            let route = try resolvedPoints()
            let path = try route.isEmpty ? [RouteParser.coordinate(latitude: latitude, longitude: longitude)] : route
            let data = try GPXCodec.encode([path])
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.anyWayGPX]
            panel.nameFieldStringValue = "\(name).gpx"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            try data.write(to: url, options: .atomic)
            controller.status = L("已导出 GPX 坐标。")
        } catch { controller.status = L("保存失败：{0}", "\(error.localizedDescription)") }
    }

    private func importConfiguration() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .anyWayGPX]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try GPXCodec.readFile(url)
            if url.pathExtension.lowercased() == "gpx" {
                pendingGPX = try GPXCodec.decode(data)
                return
            }
            let config = try ConfigurationCodec.decode(data)
            name = config.name
            latitude = String(config.point.latitude)
            longitude = String(config.point.longitude)
            points = config.route
            speed = String(config.speedMetersPerSecond)
            if let pace = SpeedConverter.components(speed: config.speedMetersPerSecond) {
                paceMinutes = String(pace.minutes)
                paceSeconds = String(pace.seconds)
            }
            jitter = String(config.jitterPercent)
            passes = String(config.passes)
            pathVariation = String(config.pathVariationMeters)
            dynamicSpeed = config.dynamicSpeed
            dynamicMode = config.dynamicSpeedPlan.mode
            dynamicPreset = config.dynamicSpeedPlan.preset
            recoveryEveryKm = String(config.dynamicSpeedPlan.intervalKilometers)
            lowPaceMinutes = String(config.dynamicSpeedPlan.lowPaceSeconds / 60)
            lowPaceSeconds = String(config.dynamicSpeedPlan.lowPaceSeconds % 60)
            recoverySeconds = String(config.dynamicSpeedPlan.recoverySeconds)
            syncRouteText()
            fitRevision += 1
            controller.status = L("已导入配置：{0}", "\(url.lastPathComponent)")
        } catch {
            controller.status = L("导入失败：{0}", "\(error.localizedDescription)")
        }
    }
}


private struct RenameButton: View {
    let name: String
    var network: (name: String, save: (String) -> Void)? = nil
    let save: (String) -> Void
    @State private var editing = false
    @State private var draft = ""
    @State private var networkDraft = ""

    var body: some View {
        Button {
            draft = name
            networkDraft = network?.name ?? ""
            editing = true
        } label: {
            Image(systemName: "pencil")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(network == nil ? L("编辑设备名称") : L("编辑设备和网络名称"))
        .help(network == nil ? L("编辑设备名称") : L("编辑设备和网络名称"))
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("设备名称")).font(.headline)
                TextField(L("留空恢复默认显示"), text: $draft)
                    .textFieldStyle(.roundedBorder)
                if network != nil {
                    Text(L("网络名称")).font(.headline)
                    TextField(L("例如：实验室"), text: $networkDraft)
                        .textFieldStyle(.roundedBorder)
                }
                HStack {
                    Spacer()
                    Button(L("取消")) { editing = false }.keyboardShortcut(.cancelAction)
                    Button(L("保存")) {
                        if draft != name { save(draft) }
                        if let network, networkDraft != network.name { network.save(networkDraft) }
                        editing = false
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding().frame(width: 250)
        }
    }
}
