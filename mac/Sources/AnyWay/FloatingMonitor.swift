import SwiftUI

@MainActor
final class MonitorHost: ObservableObject {
    private var panel: NSPanel?

    func show(_ controller: SimulatorController) {
        if let panel {
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let created = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 378, height: 298),
                              styleMask: [.titled, .closable, .utilityWindow, .resizable],
                              backing: .buffered, defer: false)
        created.title = "AnyWay · " + L("悬浮窗")
        created.level = .floating
        created.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        created.hidesOnDeactivate = false
        created.isReleasedWhenClosed = false
        created.contentViewController = NSHostingController(rootView: MonitorContent(controller: controller))
        created.contentMinSize = NSSize(width: 332, height: 235)
        created.setContentSize(NSSize(width: 378, height: 298))
        created.center()
        panel = created
        created.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.close(); panel = nil }
}

private struct MonitorContent: View {
    @ObservedObject var controller: SimulatorController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(controller.isRunning ? (controller.clock.paused ? L("已暂停") : L("运行中")) : L("当前未回放"))
                    .font(.headline)
                Spacer()
                Text(String(format: "%g×", controller.clock.rate)).monospacedDigit()
            }
            Text(L("异常注入") + " · " + controller.faultPlan.mode.title).font(.callout)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if controller.journal.positions.isEmpty { Text(L("尚无成功写入的位置")).foregroundStyle(.secondary) }
                    ForEach(controller.journal.positions.keys.sorted(), id: \.self) { key in
                        if let value = controller.journal.positions[key] {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(value.alias).font(.body.weight(.medium))
                                Text(value.point.simctlArgument).font(.callout.monospacedDigit()).textSelection(.enabled)
                                if let progress = controller.progress[key] {
                                    HStack {
                                        ProgressView(value: progress).accessibilityLabel(L("模拟进度"))
                                        Text(String(format: "%.1f%%", progress * 100)).monospacedDigit()
                                    }
                                }
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(controller.status).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(controller.status)
            HStack {
                Button(controller.clock.paused && controller.isRunning ? L("继续") : L("暂停")) { controller.togglePause() }
                    .disabled(!controller.isRunning || controller.restorePending)
                Button(L("停止")) { controller.stop() }.disabled(!controller.isRunning)
                Spacer()
                Button(L("全部恢复")) { controller.restoreAll() }
                    .disabled(controller.owned.isEmpty || controller.isApplying || controller.restorePending)
            }
        }
        .padding(16)
        .frame(minWidth: 332, minHeight: 235)
        .accessibilityHint(L("关闭悬浮窗不会停止模拟。"))
    }
}
