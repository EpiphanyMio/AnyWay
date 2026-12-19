# AnyWay · Windows

在 Windows 上为实体 iPhone、Android 及受支持的 HarmonyOS 7+ 设备设置坐标和回放路线。JSON 与 Mac、iPhone 共用 schema 1。地图用 Leaflet 显示 OpenStreetMap 底图。

搜索框离线解析 WGS-84 的“纬度, 经度”。地名须手动提交。首次使用会询问是否将查询发往 [Photon 演示服务](https://github.com/komoot/photon#demo-server)，只适合偶发查询，服务可随时调整。客户端在内存中缓存最近结果，限制请求间隔和响应大小。团队或频繁查询请在启动前将环境变量 `ANYWAY_PHOTON_URL` 指向自建 Photon 的 HTTPS 查询地址，或仅本机的 `http://127.0.0.1:2322/api/`。勿向公共服务发送私密地址。

“闭合环路生成器”根据两个端点生成闭合测试路线。周长默认为 400 米，可设置为 10～100000 米，至少比两倍直边多 0.01 米。直边至少长 0.1 米。

## Windows 上运行

1. 安装 Windows 10/11 和 Python 3.12（64 位）。若要连接 iPhone，可在连接后点击“检查 iOS 驱动”；缺失时使用“一键补全 iOS 驱动”安装 Apple 官方 Apple Devices。首次将 iPhone 用 USB 连接、解锁并点按“信任此电脑”；点击“刷新”后，若开发者模式未开启，程序会尝试显示手机设置中的开关。请在 iPhone 的“设置 → 隐私与安全性 → 开发者模式”中开启，并按提示重启确认。iPhone 需要 iOS 17 或更新版本。Android 和 HarmonyOS 的连接准备见下文。
2. 在 PowerShell 中运行：

   ```powershell
   py -3.12 -m venv .venv
   .\.venv\Scripts\python.exe -m pip install -r requirements.txt
   .\.venv\Scripts\python.exe -m anyway.app
   ```

3. 点击“刷新”选择设备。单点定位可直接输入坐标、在地图上选点或搜索地点；路线可在地图上逐点绘制，已绘制点可拖动调整，也可切换到“坐标文本”后应用。iPhone 和 Android 的路线约每 0.5 秒发送一次坐标；HarmonyOS 通过 testhelper 逐点更新，发送间隔至少 1 秒。“停止”保留当前坐标，“清除定位”恢复设备默认定位。退出程序会尝试清除定位并结束设备会话。

Windows 无法运行 Apple 的 Xcode iOS Simulator，因此 Mac 版的 iOS 模拟器设备选项在 Windows 上没有对应设备；本程序的 iOS 定位目标是连接的实体 iPhone。

无线连接：先用 USB 完成信任与开发者模式准备，在应用中选择 iPhone 并点击“开启 iPhone 无线连接”。成功后拔线，让电脑和手机处于同一可互通的局域网，再点击“刷新”。程序会通过 Bonjour 发现已配对设备并建立定位通道；访客网络、客户端隔离或 VPN 可能阻止发现。无线连接中断后，请恢复网络、刷新设备并重新开始定位。若设备列表为空，先确认驱动、USB 首次配对和信任状态；可用 `pymobiledevice3 usbmux list --simple --usb` 检查有线连接。服务连接失败时，检查开发者模式以及 iOS 与 pymobiledevice3 的兼容性。地图、地点搜索需要网络；手动坐标和设备通信在 USB 模式下可离线使用。

局域网搜不到已配对的 iPhone 时，拔掉 USB，在“设置 → Wi-Fi → 当前网络 ⓘ”查看手机的 IPv4 地址，在 AnyWay 的“目标设备”输入该地址并点击“通过 IP 连接”。应用会验证已配对的设备并打开开发者定位通道，成功后把地址加入“最近使用”。启动和刷新时只发现可用设备，IP 直连由用户点击发起。应用向填写的 IP 单独查询无线开发者服务，并连接手机当前公布的端口；局域网需要允许这两台设备之间的服务查询（UDP 5353）和后续 TCP 连接。若直连失败，可按提示切换热点后刷新。

在“最近使用”中可以重新连接或给每条记录起名（例如“局域网”“家里”）。在“目标设备”中可以给手机起名，同一台 iPhone 通过 USB、Wi-Fi 或 IP 连接时沿用这个名称。名称保存在当前电脑，清空名称即可恢复默认显示。

在“选择模拟设备”菜单勾选要运行的设备。在路径编辑器选择“共用配置”或某台设备，可以导入、绘制或调整该范围的路线。导出保存当前编辑的配置。运行中可拖动路径点、修改耗时或重复次数，改动会应用到对应设备，并沿当前圈的进度继续。同一配置下，各设备的起点、速度和轨迹会小幅错开，开启动态速度时的低速段也会错开。

运行路线时，AnyWay 保持电脑唤醒，并向 iPhone 或已安装新版配套 App 的 Android 设备申请限时防休眠。停止、完成或断开后会释放请求或等待请求到期。 HarmonyOS 路线仅在电脑端防休眠。

开启无线连接成功后，应用会提示两种网络方案：连接同一个私人局域网，或让电脑连接 iPhone 个人热点；提示可勾选不再显示。首次连接开发者模式未开启的 iPhone 时，应用会尝试显示手机开关并弹窗说明操作步骤。安装新版后首次打开会显示该版本的重大更新和问题修复。发现可用更新时，应用会在启动时显示可关闭的提示。在设置中展开“最新版本”可查看更新内容，点击“忽略本次更新”后，只有更高版本才会再次提示。

### iOS 驱动检测

连接 iPhone 后点击目标设备旁的“检查 iOS 驱动”，程序才检查 Apple Mobile Device Service 与 USB 驱动。检测到缺失时，可点击“一键补全 iOS 驱动”，通过 Windows 程序包管理器安装微软商店中的 Apple 官方 Apple Devices；不会安装完整 iTunes。若系统没有 `winget`，请通过 [微软商店](https://apps.microsoft.com/detail/9np83lwlpz9k) 手动安装。Apple 没有提供本项目可直接分发的独立最小驱动包，因此补全功能使用官方设备应用。安装后重新连接 iPhone，并再次点击检测。若服务已安装但未运行，可在 `services.msc` 中启动或重启 Apple Mobile Device Service；其他连接问题参见 [Apple 官方指南](https://support.apple.com/en-us/108643)。


## 打包

在 Windows PowerShell 执行 `powershell -ExecutionPolicy Bypass -File scripts\build.ps1`。输出目录为 `dist\AnyWay`；根目录有无控制台的 `AnyWay.exe` 和供 iPhone 管道通信使用的 `AnyWayBridge.exe`，两者共用 `runtime` 子目录，需连同整个目录一起分发。辅助程序由主程序隐藏启动，不会留下终端窗口。安装包默认安装到 `%LOCALAPPDATA%\Programs\AnyWay`。Android 功能还需要单独安装 ADB Platform-Tools 和下述手机配套 App。尚未在真实 Windows 主机和实体手机上完成端到端测试，分发前应在目标系统验证安装、发现设备、设置和清除定位、路线运行。程序未签名。

## iOS 实体设备

通过 Apple 开发者工具连接受信任的 iPhone 进行开发和定位测试。请遵守设备及所测试服务的使用规则。

## Android 实体设备

1. 在 Windows 安装 [Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools)，把 `adb.exe` 所在目录加入 PATH。手机开启开发者选项和 USB 调试，连接后确认 `adb devices -l` 显示状态 `device`。
2. 使用 Android Studio 打开 `android-companion`，安装 Android SDK 35 和 JDK 17+，构建 `app` 的 debug APK。也可先运行 `python android-companion/prepare_wrapper.py` 还原并校验 Gradle wrapper，再在项目目录运行 `gradlew.bat :app:assembleDebug`。生成的 APK 位于 `app\build\outputs\apk\debug\app-debug.apk`。安装：`adb install -r app\build\outputs\apk\debug\app-debug.apk`。
3. 在手机上**打开一次**“AnyWay Android 配套应用”，然后在开发者选项的“选择模拟位置信息应用”中选择它。返回 Windows 程序刷新设备，选中 Android 设备后即可使用单点定位、路线模拟、停止和清除。配套 App 支持 Android 8.0/API 26 及更新版本，不需要 root。

Windows 端通过 ADB 启动配套 App 的模拟定位服务并发送坐标。服务持续更新 Android 的 GPS、网络和融合测试位置，切换到其他手机 App 后仍可运行。使用桌面端或配套 App 的“清除定位”结束服务并恢复系统定位。ADB 定位命令要求发送者持有 Android `DUMP` 权限。USB 断开、配套 App 未安装或未被选为模拟定位应用时，Windows 程序会显示失败。部分 App 会识别模拟位置或使用其他定位来源，厂商系统行为也可能不同。

如果手机装有 Google Play 服务，可在配套 App 中点击“授权大致位置以支持 Google 地图”，让 AnyWay 同步更新 Google Play 的融合定位。

## HarmonyOS 实体设备

原生 HarmonyOS 7.0.0 及以上设备可使用华为官方 [testhelper 位置模拟命令](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/testhelper-guidelines/)。在 Windows 安装 DevEco Studio 或华为 [Command Line Tools](https://developer.huawei.com/consumer/cn/doc/harmonyos-guides/ide-commandline-get)，手机开启开发者选项和 USB 调试并授权电脑。程序会自动检查 PATH 和常见 SDK 安装目录；若找不到 `hdc`，仅在检测到连接的华为 USB 设备时，点击刷新才会询问是否打开华为官方安装说明。安装/解压后再次刷新，程序会自动发现常见 SDK 路径并在本次运行中配置 `hdc`，不必手动修改系统 PATH。也可将 SDK 的 `toolchains` 目录（包含 `hdc.exe`）加入 PATH。确认设备已授权后，选择“HarmonyOS 设备”。单点和路线都通过 hdc 向设备发送 GPX，再由 `testhelper` 回放；清除定位会恢复真实位置。

HarmonyOS 通过 testhelper 逐点接收 GPX 位置，可在运行中更新路线和参数。发送间隔至少 1 秒，实际频率取决于设备和 hdc 的响应速度。设备端若返回“不支持位置模拟”，程序会显示具体错误。程序退出时会尝试关闭通过本程序启用的模拟定位。连接方式和 hdc 安装见 [华为官方 hdc 文档](https://developer.huawei.com/consumer/en/doc/harmonyos-guides/hdc/)。

仍可安装 APK 的较早 HarmonyOS 版本可尝试上面的 Android/ADB 配套 App 路径；原生 HarmonyOS 设备不要安装该 APK。此项目尚未在实体 HarmonyOS 设备上完成端到端验证。

此次配套 App 的包名改为 AnyWay 标识。若手机已安装旧版配套 App，请先在手机设置中卸载旧版，再安装新版，并在开发者选项中重新选择新版模拟位置应用。

## 验证

运行 `python -m unittest discover -s tests -v` 验证配置兼容、轨迹、闭合环路、动态速度、ADB/HDC 命令及 iOS 驱动诊断。实体设备验证需在 Windows/iPhone/Android/HarmonyOS 环境进行。首次打开会显示使用须知，主页底部也保留简短警示；请在获授权的设备上测试。

