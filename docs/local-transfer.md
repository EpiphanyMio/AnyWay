# Local route transfer

1. On Mac or Windows, open **Test tools → Share over LAN**. Review the size, choose one private IPv4 interface, then start sharing. The snapshot contains only the active editor’s schema 1 JSON. Changes made later are excluded.
2. On the standalone iPhone app choose **… → Scan configuration**. Only scan a code on your own computer. Check the source and size, confirm replacement, then allow local access. The imported configuration does not start a simulation.
3. The desktop closes the listener after the receipt. If the iPhone reports a missing confirmation, stop sharing on the computer. Close the panel or choose Stop sharing to cancel. Expiration is two minutes.

Use a trusted network. Plain HTTP exposes the route and token to network observers. A random 256-bit bearer token limits guessing. Neither the token nor the SHA-256 integrity check authenticates the computer or encrypts the route. Someone with a copy of a valid code could claim it first.

Both ends require private IPv4 and matching subnets. The client rejects noncanonical addresses, names, redirects and ports below 49152. Only one GET path can serve the bounded 4 MiB in-memory snapshot. A random client identifier binds the first request and up to three retries. A second GET with the same client identifier and a matching digest acknowledges the validated transfer. The receiver does not initiate pairing or bridge commands. No global ATS exception is added. On guest Wi-Fi, restricted networks or machines with a firewall, use a JSON file if direct access is unavailable.

## 中文

电脑端进入「测试工具 → 局域网分享」，手动选择连接手机所在局域网的 IPv4 地址并开始分享。iPhone 从「… → 扫码导入」核对来源和字节数，再确认替换。导入不会自动执行。当前编辑器生成的只读快照上限为 4 MiB，不含配对文件。

仅在可信网络使用。HTTP 明文传输，令牌与校验值无法阻止同网窃听或二维码被复制。首个接收端可重试三次，电脑收到有效确认后关闭端口，未确认时最多保留两分钟。可主动停止分享或关闭窗口。若系统拦截连接，请使用 JSON 文件导入。
