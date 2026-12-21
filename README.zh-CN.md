# AnyWay

面向移动开发与 QA 的定位与路线调试工具。在获授权的测试设备上设置坐标、回放路线、比较 A/B 设备表现。

| 运行端 | 连接范围 |
| --- | --- |
| Apple 芯片 Mac，macOS 13+ | 实体 iPhone、Android、Xcode iOS 模拟器 |
| Windows 10/11 x64 | 实体 iPhone、Android、支持 testhelper 的 HarmonyOS 7+，另有自动化 CLI |
| iPhone 独立版 | 仅本机。实体机应用检查 iOS 27+，IPA 需自行签名并保留隧道扩展 |

桌面端可设置单点、生成闭合环路、导入导出 JSON 或 GPX、记录本地围栏参考事件、注入模拟异常、控制 A/B 设备。停止路线会保留末点。点击「清除定位」请求恢复设备正常定位。导入的开放 GPX 需要确认回程后才能按闭合路线播放。

- [安装与连接](README.md#choose-a-host)
- [iPhone 安装、签名与配对](docs/ios.md)
- [Windows CLI](docs/cli.md)
- [配置格式](docs/configuration.md)
- [隐私](docs/privacy.md)
- [第三方许可](THIRD_PARTY.md)
