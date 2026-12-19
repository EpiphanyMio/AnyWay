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
                    TextField("方案名称", text: $model.options.name)
                    Picker("编辑方式", selection: $model.options.editorMode) {
                        Text("地图绘制").tag(0)
                        Text("坐标文本").tag(1)
                    }
                    .pickerStyle(.segmented)
                    if model.options.editorMode == 1 {
                        TextEditor(text: Binding(get: { model.routeText }, set: model.editRouteText))
                            .font(.system(.callout, design: .monospaced))
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .frame(minHeight: 116)
                            .accessibilityLabel("路径坐标文本")
                        Button("应用到地图") {
                            if model.applyRouteText() { fit(); dismiss() }
                        }
                        .disabled(!model.textPending)
                    } else {
                        Button("编辑路径点", systemImage: "list.number") { showPointList = true }
                            .disabled(model.route.isEmpty || model.textPending)
                        Button("返回地图绘制", systemImage: "map") { dismiss() }
                    }
                } header: { Text("路线") } footer: {
                    Text(model.options.editorMode == 1 ? "每行输入一个纬度,经度。" : "轻点地图添加路径点，长按路径点拖动。每次结束时回到起点。")
                        .contentTransition(.opacity)
                }

                Section {
                    decimal("目标周长（米）", value: $model.perimeter)
                    Picker("展开方向", selection: $model.trackSide) {
                        ForEach(TrackSide.allCases) { Text($0.title).tag($0) }
                    }
                    Button("由两个端点生成环路") {
                        if model.generateTrack() { fit(); dismiss() }
                    }
                    .disabled(!model.editable)
                } header: { Text("闭合环路生成器") } footer: {
                    Text("选直边的两个端点，直边须短于目标周长的一半。")
                }

                Section("移动参数") {
                    decimal("速度（米/秒）", value: $model.options.speed)
                    HStack {
                        Text("每公里耗时")
                        Spacer()
                        numeric("分", value: paceBinding(minutes: true), width: 42)
                        Text("分").foregroundStyle(.secondary)
                        numeric("秒", value: paceBinding(minutes: false), width: 34)
                        Text("秒").foregroundStyle(.secondary)
                    }
                    decimal("速度抖动（±%）", value: $model.options.jitter)
                    TextField("重复次数", text: $model.options.passes).keyboardType(.numberPad)
                        .labeled("重复次数")
                    decimal("路线偏移上限（米）", value: $model.options.variation)
                }

                Section("动态速度") {
                    Toggle("动态速度", isOn: $model.options.dynamic)
                    if model.options.dynamic {
                        Picker("配置方式", selection: $model.options.dynamicMode) {
                            ForEach(DynamicSpeedMode.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        if model.options.dynamicMode == .automatic {
                            Picker("自动范例", selection: $model.options.preset) {
                                ForEach(DynamicSpeedPreset.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            Text(model.options.preset.description)
                                .foregroundStyle(.secondary)
                                .contentTransition(.opacity)
                        } else {
                            decimal("低速间隔（公里）", value: $model.options.interval)
                            HStack {
                                Text("低速段每公里耗时")
                                Spacer()
                                numeric("低速分钟", value: $model.options.lowMinutes, width: 42)
                                Text("分").foregroundStyle(.secondary)
                                numeric("低速秒数", value: $model.options.lowSeconds, width: 34)
                                Text("秒").foregroundStyle(.secondary)
                            }
                            decimal("低速持续（秒）", value: $model.options.duration)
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
            .navigationTitle("路线编辑")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
            .onAppear(perform: readPace)
            .onChange(of: model.options.speed) { _, _ in readPace() }
            .navigationDestination(isPresented: $showPointList) {
                List(Array(model.route.enumerated()), id: \.offset) { index, point in
                    Button {
                        editingPoint = index
                    } label: {
                        LabeledContent("路径点 \(index + 1)", value: point.simctlArgument)
                    }
                }
                .navigationTitle("路径点")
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
