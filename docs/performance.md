# 性能与质量复盘（M6）

目标基准机：iOS 16.4 真机 + 安卓低端真机。当前开发机没有这两类真机，下面把**已经测到的数据、测量口径和还不能下结论的部分**分开写清楚，不用模拟器数据冒充真机结论。

## 已测数据（2026-12-16）

| 项目 | 环境 | 结果 | 说明 |
| --- | --- | --- | --- |
| Android 调试包体积 | `flutter build apk --debug` | 181 MB | 含 JIT 内核与全 ABI，仅开发用 |
| Android 发布包体积（全 ABI） | `flutter build apk --release` | 54 MB（日志 56.9 MB） | 当前用调试签名；分 ABI 打包见发布检查表 |
| Android 调试包冷启动 | API 35 无头模拟器 `moe35`（720×1600@320，4 核 / 4 GB，软件 GPU） | `TotalTime 7054 ms`（重启模拟器后复测；另一次 7252 ms） | debug JIT + 软件渲染，不能代表真机 |
| Android 调试包运行内存 | 同上，首屏静止 6 秒后 | `TOTAL PSS 333866 KB`（约 326 MB） | debug 包含 JIT、调试服务与未裁剪资源，不代表 release |
| Android 发布包冷启动 | 同上，无 Vulkan | 未取得有效数据 | 见下方「已知限制」 |
| 单测 / 静态检查 | 本机 | 417 个测试全绿，`analyze` 0 问题，`format` 干净 | `./scripts/check.sh`（M19 自动检查更新后复测） |

## 已落实的性能设计

- **播放进度与歌词不整树刷新**：原生 0.05s / 0.1s 上报时间基准，Dart 用单个 `Ticker` 帧级插值；歌词用 `CustomPainter` + `ValueNotifier` 局部重绘，只有当前句变化才触发小范围重建。
- **系统媒体元数据节流**：Android `LyricPlayer` 每 100ms 算一次当前句，句号变化才更新 `MediaMetadata`，避免通知栏/蓝牙反复刷元数据。
- **缓存进度节流**：原生下载进度事件按约 120ms 节流；缓存索引与原生文件对账放后台，不阻塞首屏。
- **列表与图片**：长列表统一 `ListView.builder` / `Sliver` 懒构建；封面走带尺寸和解码缓存的图片组件，本地封面优先，网络封面失败回退品牌渐变占位。
- **启动链路**：搜索页/我的页无网络阻塞启动；本地库、缓存索引、上次播放会话先读本地再后台对账或刷新。
- **动效降级**：尊重系统「减弱动效」，全局页面转场与按压动效统一由设置开关控制。
- **自动检查更新**：冷启动后延迟 1.5 秒且仅在 `idle/upToDate/error/unconfigured` 状态检查，不回前台阻塞 UI、不并发下载；正式通道 12 小时 / 开发通道 30 分钟节流，发现新版只更新状态与提示点，不自动下载安装包。
- **封面主色不拖慢播放页**：主色提取复用 Flutter 已缓存的封面图，先画到 24×24 再读像素（每次约 2KB 数据），结果按封面地址/本地路径缓存（上限 64 条），6 秒超时自动回退品牌色；切换歌曲只做一次 900ms 渐变动画，常驻零额外动画 ticker。
- **歌词海报按需导出，不增加常驻开销**：海报只在打开面板时构建，导出时用 `RepaintBoundary.toImage` 一次性渲染到 1080×1440 PNG，完成后释放图片对象；风格切换不重新解码封面，复用图片缓存。喜欢心跳为 460ms 单次动画，播放键柔光用 `AnimatedContainer` 隐式过渡，开启「减弱动效」时为 0ms。
- **音质与队列不增加常驻开销**：音质标签直接用取流结果/缓存索引里的码率，无轮询；队列排序只在拖拽松手时重排一次，拖拽过程由 `ReorderableListView` 自身完成。

## 已知限制与待真机验证

- **发布包在无 Vulkan 的无头模拟器上会卡在启动页**：当前 Flutter 发布模式默认走 Impeller（Vulkan），`moe35` 以 `-feature -Vulkan` + 软件 GPU 启动，release 进程持续占满渲染线程且系统图形服务被拖死，最后只能重启模拟器；调试包加 `--ez enable-impeller false` 能正常回退 Skia，所以模拟器验收统一用调试包。没有为了模拟器把正式包的 Impeller 关掉——真实设备开启 Impeller 的帧率与功耗更好。
- **真机指标尚未采集**：iOS 16.4 真机、安卓低端真机的冷启动时间、首屏与歌词页帧率、内存占用、连续播放 30 分钟后的内存曲线，需要在拿到设备后按下方口径补测并回填本文件。
- **`cupertino_icons` 字体警告**：发布构建会提示字体未使用；`lib/` 未引用 `CupertinoIcons`，待确认无隐性依赖后从 `pubspec.yaml` 移除。
- **无障碍范围**：歌词舞台已加 `Semantics(liveRegion)`，读屏只播报当前歌词句；其余页面的字号缩放（系统大字体）与对比度已在设计令牌层满足 AA，但全页面 TalkBack / VoiceOver 走查仍需在真机上做。

## 真机补测口径（拿到设备后照做）

Android：

```bash
adb shell am force-stop com.yd.kesong.music
adb shell am start -W -n com.yd.kesong.music/.MainActivity          # TotalTime：冷启动
adb shell dumpsys meminfo com.yd.kesong.music | grep -E "TOTAL PSS|TOTAL RSS"
adb shell dumpsys gfxinfo com.yd.kesong.music reset                 # 滑动搜索页/歌词页后看 Janky frames
```

iOS：用 Xcode Instruments（App Launch、Core Animation、Allocations）在 iOS 16.4 真机录冷启动、搜索页滚动、播放页进度、歌词逐字滚动各 30 秒，记录启动耗时、掉帧率、稳定内存。

验收参考线：

- 冷启动（到搜索页可交互）：安卓低端机 ≤ 2.5s，iOS 16.4 ≤ 3s。
- 搜索页长列表滚动、歌词页逐字滚动：掉帧率 < 1%，无明显卡顿。
- 连续播放 + 缓存下载 30 分钟：内存不持续增长，无被系统回收。