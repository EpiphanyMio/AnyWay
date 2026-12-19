# Desktop sessions

Use the usual device selection for shared or independent routes. For exactly two roles open **Test tools → Multi-device control** and enable **Run only A / B**. Select two different connected devices. Each role can hold a point or follow a route. The assignment affects playback, leaving the manual point selector independent. Disable the pair to return to normal selection.

- The shared editor supplies each device until its draft is changed. An independent device draft stays in this window. Switch back to the shared configuration to discard the override. The saved startup draft is the shared one. A stationary role writes its point once at startup. Change it before starting the next run. A moving role takes valid edits during playback, retaining normalized route progress. Unapplied text cannot start a moving route.
- First writes are dispatched concurrently. Timing depends on USB, Wi-Fi and device setup. The displayed spread is the greatest difference between monotonic timestamps of first successful writes. It is only shown after all targets succeed. Distance uses the latest two successfully written positions. They need not be simultaneous. The map shows those positions alongside the route preview.
- Pause suspends new position writes and the route clock. A command already in flight can finish. Device keep-awake renewals may continue. Resume excludes paused time. Speed factors 0.25× through 4× change motion time, leaving the bridge cadence and fault windows in unpaused real seconds. A failure ends that device's worker. Other devices continue. Reconnect and restart to include it again.
- Stop retains the last simulated point. **Restore all** waits for workers, then requests a reset for devices addressed from this window. A failed reset remains available to retry. Check the location on the device after a disconnection.

| Desktop backend | Interval target | Pause, rate, moving route edits | Live faults |
| --- | --- | --- | --- |
| Mac simulator | 0.5 s | Yes | Yes |
| iPhone and Android on either desktop | 0.5 s | Yes | Yes |
| Windows HarmonyOS, single point testhelper calls | 1 s | Between calls | Disabled |
| Separate precomputed HarmonyOS batch helper | Integer seconds | No | Disabled |

## 中文

普通选择沿用共用路线和每台设备在窗口内的独立草稿。打开「测试工具 → 多设备协同」，启用「仅运行 A / B」可明确指定两台不同设备。静止角色使用对应草稿中的单点坐标，启动时写一次。移动角色可实时编辑。关闭 A/B 后恢复普通设备选择。

首次写入时间差按桥接首次成功返回的单调时间计算。距离使用最近两次成功写入的位置，未必同时。暂停会停止新的位置写入，已发出的请求可能完成。倍速改变路线进度，暂停时间不计入路线或注入时钟。HarmonyOS 桌面端按单点命令间隔控制，单独批量回放不支持中途编辑。单台失败时其余设备继续。停止保留末点，全部恢复先等待写入任务结束，再逐台清除，失败可重试。
