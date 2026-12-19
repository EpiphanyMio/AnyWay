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

## Keyboard and floating monitor

Select one idle device, enter the starting single point, then open **Test tools → Keyboard nudge**. Enable it and focus the control area. WASD and arrow keys move north, west, south or east by the chosen step (0.1–100 m). Shift multiplies the step by five. Diagonals keep the same step length. Holding repeats at most five times a second, or once a second on HarmonyOS. A busy bridge is never queued with more nudges. Releasing the keys or changing focus stops repeats. A failed write disables nudging. The input updates after a successful write.

**Floating monitor** is a resizable, always-on-top view of the same workbench. It shows the last successful coordinates, route progress, selected fault mode and status. Pause, stop and restore act on that window’s session. Closing the monitor only hides the panel.

选择一台空闲设备，填写起始单点坐标，在「测试工具 → 键盘微调」启用并聚焦控制区。WASD 或方向键按步长（0.1～100 米）移动，Shift 为 5 倍，斜向合成步长不变。最多每秒 5 次，HarmonyOS 每秒 1 次。忙碌时不排队，松键或失焦停止连续移动，写入失败停用微调。悬浮窗可缩放、置顶，直接查看并控制原会话，关闭它不停止回放。
