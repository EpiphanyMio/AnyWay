import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let anyWayGPX = UTType(filenameExtension: "gpx") ?? UTType(importedAs: "com.topografix.gpx", conformingTo: .xml)
}

struct GPXImportView: View {
    @Environment(\.dismiss) private var dismiss
    let document: SpatialGPX
    let apply: ([Coordinate]) -> Void
    @State private var selected = 0

    var body: some View {
        let points = document.segments[selected]
        let open = points.first != points.last
        VStack(alignment: .leading, spacing: 16) {
            Text(L("导入 GPX")).font(.title2.bold())
            if document.segments.count > 1 {
                Picker(L("选择分段"), selection: $selected) {
                    ForEach(document.segments.indices, id: \.self) { index in
                        Text(L("第 {0} 段 · {1} 个点", "\(index + 1)", "\(document.segments[index].count)")).tag(index)
                    }
                }.pickerStyle(.menu)
                Text(L("只导入所选分段，不连接其他分段。"))
            }
            if let first = points.first, let last = points.last {
                Text(L("{0} 个点 · WGS-84", "\(points.count)")).font(.headline)
                Text(first.simctlArgument).font(.callout.monospaced()).textSelection(.enabled)
                if points.count > 1 {
                    Text(last.simctlArgument).font(.callout.monospaced()).textSelection(.enabled)
                }
            }
            if document.hasMetadata {
                Text(L("仅导入坐标。时间、海拔和其他元数据不会保存或控制速度。"))
            }
            if open {
                Text(L("这是开放轨迹。播放时将从终点直线返回起点。导出 GPX 时仍保留原点序。"))
                    .fontWeight(.medium)
            } else {
                Text(points.count == 1 ? L("此分段将作为单点导入。") : L("此分段已闭合。"))
            }
            Text(L("将替换当前编辑的坐标，原文件保持不变。")).font(.footnote).foregroundStyle(.secondary)
            HStack {
                Button(L("取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(open ? L("确认回程并导入") : L("导入坐标")) {
                    apply(points)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        #if os(macOS)
        .frame(width: 460)
        #endif
    }
}
