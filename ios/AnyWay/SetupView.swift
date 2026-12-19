import SwiftUI
import UIKit

struct SetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("language") private var language = "system"
    @AppStorage("appearanceMode") private var appearance = "system"
    @AppStorage("restoreLastRoute") private var restore = true
    @AppStorage("autoRefreshDevices") private var autoRefresh = true
    @AppStorage("ignoredUpdateVersion") private var ignoredUpdate = ""
    @AppStorage("localDeviceName") private var deviceName = ""
    @ObservedObject var pairing: DevicePairing
    @ObservedObject var model: SimulationModel
    @ObservedObject var search: PlaceSearchController
    @ObservedObject var updates: UpdateChecker
    @State private var showReleaseNotes = false
    @State private var confirmForget = false
    @State private var confirmClearDraft = false
    @State private var draftCleared = false
    @State private var checkedForUpdates = false

    private var feedbackMotion: Animation? { reduceMotion ? nil : .easeInOut(duration: 0.22) }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("外观与启动")) {
                    Picker(L("语言"), selection: $language) {
                        Text(L("跟随系统")).tag("system")
                        Text("English").tag("en")
                        Text("简体中文").tag("zh")
                    }
                    Text(L("重启应用后生效")).font(.caption).foregroundStyle(.secondary)
                    Picker(L("外观"), selection: $appearance) {
                        Text(L("跟随系统")).tag("system")
                        Text(L("浅色")).tag("light")
                        Text(L("深色")).tag("dark")
                    }
                    Toggle(L("启动时恢复上次路线"), isOn: $restore)
                    Toggle(L("启动时刷新本机状态"), isOn: $autoRefresh)
                }
                Section(L("本机配对")) {
                    if model.isPreview {
                        Text(L("系统定位模拟需使用 iOS 27 或更新版本的实体 iPhone。"))
                    } else if #available(iOS 27, *) {
                        pairingControls
                    } else {
                        Text(DeviceError.unsupported.localizedDescription)
                    }
                }
                if !model.isPreview {
                    Section(L("本机隧道")) {
                        TunnelControls()
                        Button(L("打开 LocalDevVPN"), action: openVPN)
                        Text(L("两种方式任选其一。内置隧道只处理 10.7.0.1，首次连接请允许添加 VPN 配置。连接可能中断其他 VPN。首次模拟可能需要联网安装 Apple 开发者组件。"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Section(L("本机数据")) {
                    Button(L("清除搜索历史（{0} 条）", "\(search.history.count)"), role: .destructive) {
                        search.clearHistory()
                    }
                    .disabled(search.history.isEmpty)
                    Button(draftCleared ? L("路线记忆已清除") : L("清除路线记忆"), role: .destructive) {
                        confirmClearDraft = true
                    }
                    .disabled(draftCleared)
                }
                Section(L("版本")) { updateControls }
            }
            .animation(feedbackMotion, value: pairing.isPaired)
            .animation(feedbackMotion, value: pairing.isPairing)
            .animation(feedbackMotion, value: pairing.pin)
            .animation(feedbackMotion, value: pairing.message)
            .animation(feedbackMotion, value: updates.isChecking)
            .animation(feedbackMotion, value: updates.latestVersion)
            .animation(feedbackMotion, value: checkedForUpdates)
            .navigationTitle(L("设置"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(L("完成")) { dismiss() } } }
            .sheet(isPresented: $showReleaseNotes) { ReleaseNotesView(version: updates.currentVersion) }
            .confirmationDialog(L("移除这台 iPhone 的 AnyWay 配对记录？"), isPresented: $confirmForget) {
                Button(L("移除配对记录"), role: .destructive, action: pairing.forget)
            }
            .confirmationDialog(L("清除启动时载入的路线记忆？"), isPresented: $confirmClearDraft) {
                Button(L("清除路线记忆"), role: .destructive) {
                    model.clearSavedDraft()
                    draftCleared = true
                }
            }
        }
    }

    private var pairingControls: some View {
        Group {
            TextField(L("设备名称"), text: $deviceName)
            Button(L("刷新本机状态"), systemImage: "arrow.clockwise") { pairing.refresh() }
            if pairing.isPaired {
                Label(L("已保存本机配对记录"), systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            if let pin = pairing.pin {
                Text(pin).font(.system(.largeTitle, design: .monospaced, weight: .bold)).textSelection(.enabled)
            }
            if let message = pairing.message {
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                    .contentTransition(.opacity)
            } else if !pairing.isPaired {
                Text(L("打开 Wi-Fi。开始配对后，请先在 AnyWay 允许本地网络、通知和使用期间的定位权限，再到系统设置的「开发者模式」选择「与 AnyWay 配对」。"))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if pairing.isPairing {
                Button(L("取消配对"), role: .cancel, action: pairing.cancel)
            } else if model.canChangePairing {
                Button(pairing.isPaired ? L("重新配对") : L("开始配对"), action: pairing.start)
                if pairing.isPaired {
                    Button(L("移除配对记录"), role: .destructive) { confirmForget = true }
                }
            }
            if model.phase == .idle && pairing.isPaired {
                Button(L("清除定位"), systemImage: "location.slash", action: model.clearLocation)
            }
        }
    }

    private var updateControls: some View {
        Group {
            LabeledContent(L("当前版本"), value: updates.currentVersion)
            if ReleaseNotes.loadIOS(currentVersion: updates.currentVersion) != nil {
                Button(L("查看本版本更新")) { showReleaseNotes = true }
            }
            Button {
                Task {
                    await updates.check()
                    checkedForUpdates = true
                }
            } label: {
                HStack {
                    Text(updates.isChecking ? L("正在检查…") : L("检查更新"))
                        .contentTransition(.opacity)
                    Spacer()
                    if updates.isChecking {
                        ProgressView().accessibilityHidden(true)
                    }
                }
            }
            .disabled(updates.isChecking)
            if let latest = updates.latestVersion {
                DisclosureGroup(L("项目最新版本 {0}", "\(latest)")) {
                    if let url = updates.releaseURL { Link(L("打开 GitHub 发布页"), destination: url) }
                    let body = updates.releaseNotes
                    if !body.isEmpty {
                        Text((try? AttributedString(markdown: body, options: .init(
                            interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(body))
                            .font(.footnote)
                    }
                    if updates.hasUpdate {
                        Button(ignoredUpdate == latest ? L("已忽略此版本") : L("忽略本次更新")) {
                            ignoredUpdate = latest
                        }
                        .disabled(ignoredUpdate == latest)
                    }
                }
            }
            if let error = updates.lastError, checkedForUpdates {
                Text(L("检查更新失败。{0}", "\(error)")).font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func openVPN() {
        UIApplication.shared.open(URL(string: "localdevvpn://")!) { opened in
            if !opened {
                UIApplication.shared.open(URL(string: "https://apps.apple.com/app/id6755608044")!)
            }
        }
    }
}
