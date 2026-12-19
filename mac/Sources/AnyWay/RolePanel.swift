import SwiftUI

struct RolePanel: View {
    @ObservedObject var controller: SimulatorController
    @Environment(\.dismiss) private var dismiss
    @State private var pair = RolePair()
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(L("多设备协同"), systemImage: "rectangle.connected.to.line.below").font(.title2.bold())
            Toggle(L("仅运行 A / B"), isOn: $pair.enabled)
            row("A", id: $pair.a, hold: $pair.holdA)
            row("B", id: $pair.b, hold: $pair.holdB)
            Text(L("静止点使用对应草稿的单点坐标，仅在启动时写入。移动路线支持实时编辑。"))
                .fixedSize(horizontal: false, vertical: true)
            Text(L("一台设备失败时其余设备继续运行。") + " " + L("开始时间差以成功写入为准。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if !message.isEmpty { Text(message).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("应用")) {
                    do { try controller.configurePair(pair); dismiss() }
                    catch { message = error.localizedDescription }
                }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 540)
        .onAppear {
            pair = controller.pair
            if pair.a.isEmpty { pair.a = controller.devices.first?.id ?? "" }
            if pair.b.isEmpty { pair.b = controller.devices.dropFirst().first?.id ?? "" }
        }
    }

    private func row(_ letter: String, id: Binding<String>, hold: Binding<Bool>) -> some View {
        HStack {
            Picker(letter, selection: id) {
                Text("—").tag("")
                ForEach(controller.devices) { device in
                    Text(controller.deviceNames[device.id] ?? device.name).tag(device.id)
                }
                if !id.wrappedValue.isEmpty && !controller.devices.contains(where: { $0.id == id.wrappedValue }) {
                    Text(L("已断开的设备")).tag(id.wrappedValue)
                }
            }
            Picker(L("角色"), selection: hold) {
                Text(L("移动路线")).tag(false)
                Text(L("静止点")).tag(true)
            }.labelsHidden().frame(width: 170).accessibilityLabel(letter + " · " + L("角色"))
        }.disabled(!pair.enabled)
    }
}

struct PlaybackControls: View {
    @ObservedObject var controller: SimulatorController
    @Binding var showRoles: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Button(L("角色") + " A / B") { showRoles = true }.disabled(controller.isBusy)
                Spacer()
                Picker(L("倍速"), selection: Binding(get: { controller.clock.rate }, set: controller.changeRate)) {
                    ForEach(PlaybackClock.rates, id: \.self) { value in
                        Text(String(format: "%g×", value)).tag(value)
                    }
                }.fixedSize()
            }
            if controller.pair.enabled {
                role("A", id: controller.pair.a)
                role("B", id: controller.pair.b)
                if let a = controller.journal.positions[controller.pair.a],
                   let b = controller.journal.positions[controller.pair.b] {
                    Text(L("A / B 距离 {0} 米", String(format: "%.1f", a.point.distance(to: b.point))))
                        .monospacedDigit()
                }
            }
            if let spread = controller.starts.spread {
                Text(L("首次写入相差 {0} 毫秒", String(format: "%.0f", spread))).font(.caption)
            }
            if controller.isRunning && controller.clock.paused {
                Text(L("已暂停，保留最后写入的位置。")).font(.caption)
            }
            HStack {
                Button(controller.clock.paused && controller.isRunning ? L("继续") : L("暂停")) {
                    controller.togglePause()
                }.disabled(!controller.isRunning || controller.restorePending)
                Button(L("全部恢复")) { controller.restoreAll() }
                    .disabled(controller.isApplying || controller.restorePending || controller.owned.isEmpty)
                    .help(L("停止写入后恢复本窗口操作过的设备。"))
            }
        }
    }

    private func role(_ letter: String, id: String) -> some View {
        let device = controller.devices.first { $0.id == id }
        let name = controller.deviceNames[id] ?? device?.name ?? L("已断开的设备")
        return VStack(alignment: .leading, spacing: 2) {
            Text(letter + " · " + name + " · " + (controller.pair.hold(id) ? L("静止点") : L("移动路线")))
                .font(.callout.weight(.medium))
            if let sent = controller.journal.positions[id] {
                Text(sent.point.simctlArgument).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
        }
    }
}
