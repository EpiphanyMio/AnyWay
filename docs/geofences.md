# Local geofence references

On either desktop open **Test tools → Geofences**, pick a point on the map or enter its latitude and longitude, then save a circle. Use the new-fence entry to add up to 32 circles. Editing or removing one resets only its visits. Circles and logs live in memory for this window. Export before closing.

- AnyWay samples the actual coordinate only after the bridge returns successfully. No event comes from preview points, skipped sends or failed writes. The source `local-reference/bridge-set` records a client calculation. Compare it with your own application and OS logs separately.
- An initial point at or inside radius R records ENTER. A visit ends with EXIT only when distance is strictly greater than R plus hysteresis. A later sample inside the retained visit at or after the dwell threshold records one DWELL. Leaving first skips DWELL. There is no timer-generated visit, boundary interpolation or inference about the path between samples.
- The dwell clock uses elapsed monotonic seconds and excludes explicit route pauses. A repeated manual set on the same device continues its manual session. Each new run or switch to a manual point starts a new session. Stopping keeps the last point. Clearing successfully removes the last position and resets visits for that device. No synthetic EXIT is added.
- The newest 100 events are shown. Up to 10,000 remain available for export. JSON format 1 includes the number dropped and preserves aliases. CSV quotes cells and prefixes formula-like text with an apostrophe. Times use UTC. Both include location, fence geometry, device label and a random session identifier. Share exports only with permission.

## 中文

桌面端打开「测试工具 → 围栏」。可用单点坐标或填写圆心，最多同时保留 32 个圆。围栏与事件只保存在本次窗口内，关闭前请导出。编辑或删除只重置对应围栏的状态。

桥接写入成功才参与计算，预览点、失败写入和跳过发送均不计。首个点距圆心不超过半径即 ENTER，严格超过半径加滞回距离才 EXIT。未退出且达到停留阈值时，下一次成功采样记一次 DWELL。没有采样时不凭空生成事件。请另行核对目标应用和系统日志。

停留计时使用单调时钟，扣除显式暂停时间。连续手动设置单点延续同一会话。每次启动路线或从路线改为手动时开始新会话。停止保留末点，清除成功后移除这台设备的标记及访问状态，不补写 EXIT。界面显示最近 100 条，可导出最多 10000 条。记录包含坐标、设备别名、随机会话号、围栏参数和 UTC 时间，请按需分享。
