import SwiftUI

struct RouteEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: SimulationModel
    let fit: () -> Void
    @State private var minutes = ""
    @State private var seconds = ""
    @State private var editingPoint: Int?
    @State private var showPointList = false

    private var sectionMotion: Animation? { reduceMotion ? nil : .smooth(duration: 0.28) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(L("方案名称"), text: $model.options.name)
                    Picker(L("编辑方式"), selection: $model.options.editorMode) {
                        Text(L("地图绘制")).tag(0)
                        Text(L("坐标文本")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    if model.options.editorMode == 1 {
                        TextEditor(text: Binding(get: { model.routeText }, set: model.editRouteText))
                            .font(.system(.callout, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 116)
                            .accessibilityLabel(L("路径坐标文本"))
                        Button(L("应用到地图")) {
                            if model.applyRouteText() { fit(); dismiss() }
                        }
                        .disabled(!model.textPending)
                    } else {
                        Button(L("编辑路径点"), systemImage: "list.number") { showPointList = true }
                            .disabled(model.route.isEmpty || model.textPending)
                        Button(L("返回地图绘制"), systemImage: "map") { dismiss() }
                    }
                } header: { Text(L("路线")) } footer: {
                    Text(model.options.editorMode == 1 ? L("每行输入一个纬度,经度。") : L("轻点地图添加路径点，长按路径点拖动。每次结束时回到起点。"))
                        .contentTransition(.opacity)
                }

                Section {
                    decimal(L("目标周长（米）"), value: $model.perimeter)
                    Picker(L("展开方向"), selection: $model.trackSide) {
                        ForEach(TrackSide.allCases) { Text($0.title).tag($0) }
                    }
                    Button(L("由两个端点生成环路")) {
                        if model.generateTrack() { fit(); dismiss() }
                    }
                    .disabled(!model.editable)
                } header: { Text(L("闭合环路生成器")) } footer: {
                    Text(L("选直边的两个端点，直边须短于目标周长的一半。"))
                }

                Section(L("移动参数")) {
                    decimal(L("速度（米/秒）"), value: $model.options.speed)
                    HStack {
                        Text(L("每公里耗时"))
                        Spacer()
                        numeric(L("分"), value: paceBinding(minutes: true), width: 42)
                        Text(L("分")).foregroundStyle(.secondary)
                        numeric(L("秒"), value: paceBinding(minutes: false), width: 34)
                        Text(L("秒")).foregroundStyle(.secondary)
                    }
                    decimal(L("速度抖动（±%）"), value: $model.options.jitter)
                    TextField(L("重复次数"), text: $model.options.passes).keyboardType(.numberPad)
                        .labeled(L("重复次数"))
                    decimal(L("路线偏移上限（米）"), value: $model.options.variation)
                }

                Section(L("动态速度")) {
                    Toggle(L("动态速度"), isOn: $model.options.dynamic)
                    if model.options.dynamic {
                        Picker(L("配置方式"), selection: $model.options.dynamicMode) {
                            ForEach(DynamicSpeedMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        if model.options.dynamicMode == .automatic {
                            Picker(L("自动范例"), selection: $model.options.preset) {
                                ForEach(DynamicSpeedPreset.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            Text(model.options.preset.description)
                                .foregroundStyle(.secondary)
                                .contentTransition(.opacity)
                        } else {
                            decimal(L("低速间隔（公里）"), value: $model.options.interval)
                            HStack {
                                Text(L("低速段每公里耗时"))
                                Spacer()
                                numeric(L("低速分钟"), value: $model.options.lowMinutes, width: 42)
                                Text(L("分")).foregroundStyle(.secondary)
                                numeric(L("低速秒数"), value: $model.options.lowSeconds, width: 34)
                                Text(L("秒")).foregroundStyle(.secondary)
                            }
                            decimal(L("低速持续（秒）"), value: $model.options.duration)
                        }
                    }
                }
                if let message = model.message {
                    Section {
                        Text(message).font(.footnote).foregroundStyle(.secondary)
                            .contentTransition(.opacity)
                    }
                }
            }
            .animation(sectionMotion, value: model.options.editorMode)
            .animation(sectionMotion, value: model.options.dynamic)
            .animation(sectionMotion, value: model.options.dynamicMode)
            .animation(sectionMotion, value: model.options.preset)
            .animation(sectionMotion, value: model.message)
            .navigationTitle(L("路线编辑"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
            .onAppear(perform: readPace)
            .onChange(of: model.options.speed) { _, _ in readPace() }
            .navigationDestination(isPresented: $showPointList) {
                List(Array(model.route.enumerated()), id: \.offset) { index, point in
                    Button {
                        editingPoint = index
                    } label: {
                        LabeledContent(L("路径点 {0}", "\(index + 1)"), value: point.simctlArgument)
                    }
                }
                .navigationTitle(L("路径点"))
            }
            .sheet(isPresented: Binding(get: { editingPoint != nil },
                                        set: { if !$0 { editingPoint = nil } })) {
                if let index = editingPoint, model.route.indices.contains(index) {
                    CoordinateEntry(point: model.route[index]) { point in
                        model.updatePoint(at: index, to: point)
                        fit()
                    }
                }
            }
        }
    }

    private func decimal(_ label: String, value: Binding<String>) -> some View {
        TextField(label, text: value).keyboardType(.decimalPad).labeled(label)
    }

    private func numeric(_ label: String, value: Binding<String>, width: CGFloat) -> some View {
        TextField(label, text: value)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .frame(width: width)
            .accessibilityLabel(label)
    }

    private func readPace() {
        guard let speed = RouteOptions.decimal(model.options.speed),
              let pace = SpeedConverter.components(speed: speed) else { return }
        if Int(minutes) != pace.minutes { minutes = String(pace.minutes) }
        if Int(seconds) != pace.seconds { seconds = String(pace.seconds) }
    }

    private func paceBinding(minutes editingMinutes: Bool) -> Binding<String> {
        Binding(get: { editingMinutes ? minutes : seconds }, set: { value in
            if editingMinutes { minutes = value }
            else { seconds = value }
            guard let mins = Int(minutes), let secs = Int(seconds),
                  let speed = SpeedConverter.speed(minutes: mins, seconds: secs) else { return }
            model.options.speed = String(speed)
        })
    }
}

private extension View {
    func labeled(_ label: String) -> some View {
        LabeledContent(label) { self.multilineTextAlignment(.trailing) }
    }
}
