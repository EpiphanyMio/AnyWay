# AnyWay iPhone 独立版

实体 iPhone 需要 iOS 27 或更新版本。AnyWay 使用手机自己的开发者定位服务。单点模拟、路线模拟和恢复真实定位均从手机上操作。

## 在同一台 iPhone 上安装和配对

1. 把构建生成的 AnyWay IPA 保存到「文件」。使用支持 iOS 27 本机安装的工具签名并安装，例如 [BariStore](https://barismd.github.io/BariStore/)。首次安装时按安装工具的指引连接 Wi‑Fi、开启开发者模式，并在系统设置里确认。免费 Apple 账户签名的应用需定期续签。
2. 安装 [LocalDevVPN](https://apps.apple.com/app/id6755608044) 并保持默认网络配置。它在同一台 iPhone 上提供本机隧道。
3. 打开 AnyWay，点「设置本机配对」和「开始配对」，允许本地网络权限。在系统「设置 → 隐私与安全性 → 开发者模式」点「与 AnyWay 配对」。验证码会显示在 AnyWay 中，允许通知后也会显示在通知上。若设置里没有配对项，返回 AnyWay 重新开始配对。
4. 在 LocalDevVPN 点连接，回到 AnyWay 开始模拟。首次使用或重启后，AnyWay 会在需要时从固定版本下载 Apple 开发者组件，并由 Apple 签发设备专用票据后安装。

定位权限用于在切换到系统设置或其他 App 时维持操作。锁屏、退到后台或切换 VPN 时，iOS 仍可能暂停应用或中断连接；回到 AnyWay 可查看状态并恢复真实定位。配对记录只写入 AnyWay 私有目录，配对记录目录不参与备份。

## 使用

- **单点**　轻点地图、输入经纬度，或在搜索结果中选择「设为单点」。点「设置定位」向系统提交坐标。
- **地点搜索**　可搜索地点、学校或校区，查看学校附近的运动场地，并重用最近 12 条搜索记录。可在地图中查看结果、设为单点或加入路线。
- **路线编辑**　轻点地图添加点，长按并拖动调整。路线编辑器也支持逐点输入或粘贴坐标文本，每行一个 `纬度,经度`。400 米跑道模板根据长直边的两个端点和左右方向生成闭合路线。
- **移动参数**　可设置速度或每公里配速、圈数、速度抖动、路线偏移上限，以及自动或自定义动态速度。路线运行期间可以调整路径点、配速和圈数，模拟沿当前圈进度继续。
- **停止与清除**　停止路线和路线正常结束都保留最后位置。点「清除定位」才会恢复真实定位。隧道中断后可重新连接 LocalDevVPN，再尝试恢复。
- **配置与记忆**　可在模拟期间导入或导出桌面端的 `schemaVersion: 1` JSON。设置里可以选择恢复上次路线、清除记录、切换外观或查看更新。

iPhone 版的目标设备是运行 AnyWay 的这台 iPhone。

## 构建

在项目根目录执行。Xcode SDK 26.2 或更新版本可以构建。实体设备运行时会检查 iOS 27，模拟器可用于预览地图和操作流程。

```sh
bash ios/scripts/build.sh device
bash ios/scripts/build.sh simulator
```

设备构建首次下载并校验 [idevice v0.1.68](https://github.com/jkcoxson/idevice/releases/tag/v0.1.68)，生成 `ios/.build/AnyWay-<VERSION>-iOS-unsigned.ipa`。版本来自根目录 `VERSION`。IPA 需要签名才能安装。开发时也可在运行设备构建后打开 `ios/AnyWay.xcodeproj`，选择自己的签名团队。命令行构建会从 `VERSION` 注入版本。

本机配对和开发者服务基于 [idevice](https://github.com/jkcoxson/idevice)。开发者组件按 SHA-256 校验后下载自 [DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage/tree/dcec53989fa57695c2b3d3e11c2585f4735b2fef/PersonalizedImages/Xcode_iOS_DDI_Cryptex)。

## 真机验收

当前构建已通过模拟器流程验证。iOS 27 真机上的首次配对、系统定位和恢复还待验收。

1. 在一台未配对的 iOS 27 iPhone 上完成手机端安装和配对。
2. 在 AnyWay 选一个与当前位置不同的坐标，启动后切到 Apple 地图确认位置。回到 AnyWay 清除定位，确认地图回到真实位置。
3. 启动两圈路线。运行中拖动路径点并调整配速，确认圈数进度。停止或完成后先验证最后位置仍保留，再清除定位。
4. 分别检查锁屏、后台、关闭隧道、强制退出后重新打开，以及重启后首次启动的恢复流程。
