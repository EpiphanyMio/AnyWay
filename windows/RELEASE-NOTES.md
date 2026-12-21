# AnyWay 0.4.0

## Changes

- Search for places, enter WGS-84 coordinates, generate loops, and exchange routes as JSON or GPX.
- Run desktop geofence checks, inject location faults, coordinate A/B devices, and adjust coordinates from the keyboard or monitor playback in a floating window.
- Use the Windows CLI to list devices, set a point, play, stop or clear a route. Test automation with a virtual device.
- Use English or Chinese on every client. Scan a desktop QR code on iPhone to import a configuration on a trusted LAN.
- Update checks use the installer version. Existing schema 1 configuration files remain readable.
- GPX import keeps segments separate and asks before adding a return leg to an open route.

## 中文

- 支持 WGS-84 坐标、通用地点搜索、自定义闭合环路，以及 JSON 和 GPX 文件导入导出。
- 桌面端支持本地围栏参考事件、定位异常注入、A/B 设备协同、键盘微调和悬浮窗。
- Windows CLI 支持列出设备、设置坐标、回放、停止与清除，可用虚拟设备验证脚本。
- 三端可切换中英文。iPhone 可在可信局域网内扫码接收桌面配置。
- 使用安装包实际版本判断可用更新，继续兼容旧版 schema 1 配置。
- 导入开放 GPX 时明确确认回程，避免跨段静默连线。

Desktop packages and the iPhone IPA use different installation steps. The IPA is unsigned and includes a network extension that requires compatible provisioning.

[Installation and signing](https://github.com/EpiphanyMio/AnyWay/blob/main/docs/ios.md)
