# AnyWay 0.3.1

本次仅更新 iPhone 独立版。Mac、Windows 和两个 Android 配套包沿用 0.3.0，已安装的用户无需更新。

## iPhone 独立版

- 在「设置 → 本机隧道」中直接连接、断开或查看状态，无需另装 LocalDevVPN。也可以继续使用原来的 LocalDevVPN。
- 修复本机配对时验证码窗口可能提前关闭的问题，超时后会提示如何重新配对。

## 安装与使用

下载 `AnyWay-0.3.1-iOS-unsigned.ipa` 后自行签名。内置隧道已通过 P12 签名真机验证。请保留 AnyWayTunnel.appex，并确保主应用和扩展的签名及描述文件均支持 Network Extensions 的 packet-tunnel-provider 权限。

首次连接时请允许添加 VPN 配置。内置隧道仅处理本机地址 `10.7.0.1` 的流量，连接可能中断其他 VPN。

[查看 iPhone 安装与配对说明](https://github.com/EpiphanyMio/AnyWay/blob/v0.3.1/docs/ios.md)
