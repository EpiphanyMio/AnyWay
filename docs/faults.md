# Route faults

Open **Test tools → Fault injection** before starting a route. Settings affect the next run in this window. They start off and are never added to exported route files. Use the same seed, device ordering, configuration and tick times to reproduce the chosen offsets. The underlying route engines and actual device timing can differ by platform.

| Mode | Route clock | Bridge behavior |
| --- | --- | --- |
| Skip | Keeps moving | Skip writes during the window, then send the current point without replaying the gap. If the route finished inside the gap, wait and deliver its final point. |
| Freeze | Subtracts the time inside each window | Skip writes until the window ends, then continue from the held route progress. |
| Spike | Keeps moving | Add one seeded displacement for each window. Return to the unmodified route after the window. |
| Coarse | Keeps moving | Skip intermediate writes. Use a new offset of 25–100% of the chosen distance each interval. |

Windows include the start and exclude the end. There are 2 s between windows. Coarse mode covers the full run. Elapsed time starts with the first successful point and excludes manual pauses. A slow backend may miss short windows. The first and normal completion points are unchanged. Manually stopping retains the last point actually sent, including an offset. Clear the location when finished. Only explicit pause suspends dwell measurement. Skipped writes alone never generate events.

These operations affect coordinates and timing only. They leave reported horizontal accuracy, GPS hardware and network connectivity unchanged. Mac simulator, paired iPhones and Android bridges use per-point writes. Live injection is disabled for Windows HarmonyOS. Its testhelper can also replay precomputed batches, which lack these controls. The standalone iPhone UI has no injection controls.

Choose JSON in the fault panel to export the latest 10,000 local decisions. Format 1 includes elapsed seconds, seed, session, device alias, theoretical and attempted positions, UTC timestamp and result (`sent`, `skipped`, `failed`). A sent result means the bridge returned successfully. Compare with the target app’s own traces.

## 中文

启动路线前在「测试工具 → 异常注入」选择模式。跳过发送时路线继续，恢复时直接发送当前理论点。冻结模式扣除窗口时长，再从原进度继续。毛刺每个窗口使用一次固定方向的偏移，窗口结束回归理论坐标。低精度模式覆盖整段路线，降低写入频率并在 25%～100% 的偏移范围内采样。

注入从首次成功写入后计时，窗口含开始、不含结束，间隔固定为 2 秒。设备响应慢时可能错过短窗口。首点和正常完成时的末点不做偏移。手动停止保留最后一次实际发送的坐标，可能带有偏移。仅显式暂停扣除围栏停留时间。不会关闭 GPS、断开网络或修改系统定位精度。HarmonyOS 和 iPhone 独立端不提供实时注入。记录保留最近 10000 条。
