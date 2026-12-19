import SwiftUI
import UniformTypeIdentifiers

struct FaultPanel: View {
    @ObservedObject var controller: SimulatorController
    @Environment(\.dismiss) private var dismiss
    @State private var mode: FaultMode = .off
    @State private var seed = ""
    @State private var start = ""
    @State private var duration = ""
    @State private var count = ""
    @State private var offset = ""
    @State private var interval = ""
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(L("异常注入"), systemImage: "waveform.path.ecg").font(.title2.bold())
            Text(L("此模式只改变发送节奏或坐标，不会关闭 GPS、断开网络或修改系统精度值。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                Picker(L("本次模式"), selection: $mode) {
                    ForEach(FaultMode.allCases, id: \.self) { item in Text(item.title).tag(item) }
                }
                if mode != .off {
                    TextField(L("固定种子"), text: $seed)
                    if mode != .coarse {
                        TextField(L("开始时间（秒）"), text: $start)
                        TextField(L("持续时间（秒）"), text: $duration)
                        TextField(L("注入次数"), text: $count)
                    } else {
                        TextField(L("更新间隔（秒）"), text: $interval)
                    }
                    if mode == .coarse || mode == .spike { TextField(L("偏移（米）"), text: $offset) }
                }
            }.disabled(controller.isRunning)
            Text(L("两次注入之间的间隔固定为 2 秒。低精度模式覆盖整段路线。"))
                .font(.caption).foregroundStyle(.secondary)
            Divider()
            HStack {
                Text(L("发送记录")).font(.headline)
                Text("\(controller.writeLog.writes.count)").monospacedDigit()
                Spacer()
                Button("JSON") { export() }
            }
            Text(L("保留最近 10000 条注入记录。导出包含理论点、尝试写入的点和结果。")).font(.caption)
            if !message.isEmpty { Text(message).font(.callout).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button(L("取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("应用")) { save() }.disabled(controller.isRunning).keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 490)
        .onAppear {
            let plan = controller.faultPlan
            mode = plan.mode
            seed = String(plan.seed)
            start = String(plan.start)
            duration = String(plan.duration)
            count = String(plan.count)
            offset = String(plan.offset)
            interval = String(plan.interval)
        }
    }

    private func save() {
        do {
            controller.faultPlan = mode == .off ? .off : try FaultPlan(mode: mode, seed: UInt64(seed) ?? .max,
                start: mode == .coarse ? 5 : Double(start) ?? .nan,
                duration: mode == .coarse ? 3 : Double(duration) ?? .nan,
                count: mode == .coarse ? 1 : Int(count) ?? 0,
                offset: mode == .spike || mode == .coarse ? Double(offset) ?? .nan : 30,
                interval: mode == .coarse ? Double(interval) ?? .nan : 3)
            controller.status = L("异常注入") + " · " + controller.faultPlan.mode.title
            dismiss()
        } catch { message = error.localizedDescription }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "AnyWay-writes.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(controller.writeLog).write(to: url, options: .atomic)
            message = L("注入记录已导出。")
        } catch { message = L("导出失败。{0}", error.localizedDescription) }
    }
}
