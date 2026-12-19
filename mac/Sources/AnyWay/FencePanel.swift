import SwiftUI
import UniformTypeIdentifiers

struct FencePanel: View {
    @ObservedObject var controller: SimulatorController
    let latitude: String
    let longitude: String
    @Environment(\.dismiss) private var dismiss
    @State private var selection = ""
    @State private var lat = ""
    @State private var lon = ""
    @State private var radius = "100"
    @State private var dwell = "10"
    @State private var margin = "2"
    @State private var message = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("围栏"), systemImage: "circle.dashed").font(.title2.bold())
                Spacer()
                Button(L("完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker(L("围栏"), selection: $selection) {
                Text(L("新建围栏")).tag("")
                ForEach(controller.journal.fences) { item in
                    Text("\(item.id) · \(item.center.simctlArgument) · \(item.radius) m").tag(item.id)
                }
            }
            .onChange(of: selection) { _ in load() }
            HStack {
                entry(L("纬度"), $lat)
                entry(L("经度"), $lon)
                Button(L("使用单点坐标")) { usePoint() }
            }
            HStack {
                entry(L("半径（米）"), $radius)
                entry(L("停留（秒）"), $dwell)
                entry(L("滞回（米）"), $margin)
            }
            HStack {
                Text(message.isEmpty ? L("修改围栏会重置该围栏的进出和停留状态。") : message)
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if !selection.isEmpty {
                    Button(L("移除围栏"), role: .destructive) {
                        controller.journal.remove(selection)
                        selection = ""
                    }
                }
                Button(selection.isEmpty ? L("添加围栏") : L("保存修改")) { save() }
                    .keyboardShortcut(.defaultAction)
            }
            Divider()
            Text(L("本地参考事件")).font(.headline)
            Text(L("根据成功写入的坐标计算。设备上的应用和系统可能产生不同的事件。")).font(.callout)
            List(Array(controller.journal.events.suffix(100).reversed())) { item in
                HStack {
                    Text(String(item.timestamp.dropFirst(11))).monospacedDigit()
                    Text(item.event).fontWeight(.semibold).frame(width: 60, alignment: .leading)
                    Text(item.device).lineLimit(1)
                    Spacer()
                    Text("\(item.fence) · \(item.distanceMeters, specifier: "%.1f") m · \(item.session.prefix(8))")
                        .monospacedDigit().foregroundStyle(.secondary)
                }
                .help("\(item.latitude), \(item.longitude) · \(item.session)")
            }
            .overlay { if controller.journal.events.isEmpty { Text(L("暂无参考事件")).foregroundStyle(.secondary) } }
            HStack {
                Text(L("已保留 {0} 条，已淘汰 {1} 条", "\(controller.journal.events.count)", "\(controller.journal.dropped)"))
                    .help(L("显示最近 100 条。导出包含保留的全部事件。"))
                Spacer()
                Button("JSON") { export(csv: false) }
                Button("CSV") { export(csv: true) }
            }
        }
        .padding(22).frame(width: 680, height: 546)
        .onAppear { usePoint() }
    }

    private func entry(_ title: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            TextField(title, text: text).labelsHidden().accessibilityLabel(title)
        }
    }

    private func usePoint() {
        lat = latitude
        lon = longitude
    }

    private func load() {
        message = ""
        guard let fence = controller.journal.fences.first(where: { $0.id == selection }) else { usePoint(); return }
        lat = String(fence.center.latitude)
        lon = String(fence.center.longitude)
        radius = String(fence.radius)
        dwell = String(fence.dwell)
        margin = String(fence.hysteresis)
    }

    private func save() {
        do {
            let center = try RouteParser.coordinate(latitude: lat, longitude: lon)
            selection = try controller.journal.save(center: center, radius: Double(radius) ?? .nan,
                dwell: Double(dwell) ?? .nan, hysteresis: Double(margin) ?? .nan,
                key: selection.isEmpty ? nil : selection)
            message = ""
        } catch { message = error.localizedDescription }
    }

    private func export(csv: Bool) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [csv ? .commaSeparatedText : .json]
        panel.nameFieldStringValue = "AnyWay-events." + (csv ? "csv" : "json")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try controller.journal.export(csv: csv).write(to: url, options: .atomic)
            message = L("已导出事件。")
        } catch { message = L("导出失败。{0}", error.localizedDescription) }
    }
}
