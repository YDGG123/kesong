# 架构

## 分层

```
app/               应用装配
  app.dart         KesongApp：ProviderScope 下 MaterialApp.router、主题模式、状态栏样式
  router.dart      GoRouter：StatefulShellRoute 两 Tab（/search 发现、/library 我的）
                   + /player + /daily + /fm + /playlist + /recents + /cache + /settings + /dislikes + /design
  theme/           tokens.dart（KesongThemeStyle cream/jelly 色板、圆角、间距、动效、触控）、theme.dart（文字层级与转场）
  state/           app_settings.dart（Riverpod 设置：主题风格/明暗/触感/减弱动效/歌词字号/音质偏好，落盘 kesong.settings.v1）

core/              跨功能基础件
  app_info.dart    应用版本常量与版本比较
  haptics.dart
  storage/key_value_store.dart   原生键值通道 + 内存测试实现
  widgets/         Kesong 前缀组件：Logo、酥酥、背景、卡片、按钮、筛选胶囊、搜索框、状态页、骨架屏、底部导航、页头、
                   可按压、歌单封面兜底

features/          按功能垂直切片
  shell/           AppShell：背景 + 两 Tab + 悬浮底部导航 + 迷你播放器 + 自动检查更新触发
  search/          search_controller.dart（搜索状态机/历史/分页）、search_page.dart（发现页与聚焦搜索）
  player/          models（Track、Lyric、音质偏好、海报样式、不喜欢）
                   data（HTTP、酷狗/QQ/酷我客户端、社区解析器、聚合搜索、播放目录、酷狗播放授权、设备标识、
                         歌词兜底、海报导出分享）
                   engine（原生播放内核桥 + 播放时钟）
                   player_controller.dart、player_page.dart、dislike_controller.dart、widgets/
  account/         账号登录（酷狗概念版）、cloud_library_controller（我喜欢/账号歌单/每日推荐/封面对齐/缓存回滚）、
                   cloud_playlist_page、fm_controller + fm_page、login_sheet、daily_page、widgets/
  library/         library_controller + library_page（我的页）+ recents_page（仅最近播放）、
                   cache_controller + cache_page（离线缓存与淘汰）、widgets/library_sheets
  settings/        设置页、不喜欢页
  design/          设计系统总览（开发验收页）
  update/          应用内整包更新：update_config、update_manifest、update_network、update_bridge、
                   update_controller、update_sheet、update_format、update_meta
```

依赖方向：`features -> core -> app/theme`；`app -> features` 只做路由装配。业务状态用 Riverpod Provider 放各 feature 内，不跨层直接改 UI。

## 播放数据流

- Dart 侧 `PlayerController` 管业务状态（队列/模式/歌词/定时/断点/码率），`PlayerEngine` 抽象隔离原生。
- iOS `KesongPlayerCore.swift` 独占 AVPlayer/AVAudioSession/MPNowPlayingInfoCenter/MPRemoteCommandCenter；Android `KesongPlayerCore.kt` + `KesongPlaybackService.kt`（Media3）提供后台播放、前台媒体通知与蓝牙歌词；两端共用 `com.yd.kesong.music/player` 与 `com.yd.kesong.music/player_events` 通道。
- `PlaybackClock` 注入原生时间基准，播放页单个 `Ticker` 每帧插值；歌词 `CustomPainter` 局部重绘，不走 Riverpod 每 tick 刷新。
- 外层 `PopScope` 与 `RawGestureDetector`（`_EdgeAwareHorizontalDragGestureRecognizer`）统一处理封面/歌词切换、切歌与系统返回；iOS 使用原生推入转场与左缘右滑。

## 搜索与取流

- 搜索：`searchAcrossSources` 并发调三源 `MusicSourceClient.search`（酷狗 / QQ / 酷我），按各源序号交错混排；同名同歌手按 `mergeKey` 合并，跨源引用进 `Track.alts`；单源失败只记录 `SourceSearchState.error`。
- 取流：`MusicCatalog.resolve` 按「主源官方 → 社区解析器 → alts 换源 → 现场搜索匹配」逐级尝试，透传音质偏好（`AudioQualityPreference{lossless, high, standard}`，默认无损）并探测试听片段。
- 音质：QQ 按 `F000`/`M800`/`M500` 分档，酷我映射 `flac`/`320kmp3`/`128kmp3`，社区解析器 vkeys 标准档 `4→2`、海棠 `flac/320/128`；酷狗按 `FileHash`/`HQFileHash`/`SQFileHash` 切哈希并重新申请账号播放票据；顶栏如实显示实际码率与降级提示。
- 歌词：`MusicCatalog.resolveLyric` 按「主源（酷狗 KRC 逐字 / QQ、酷我 LRC）→ 换源曲目 → 跨源匹配 → 公共歌词库」兜底；任何一步失败不打断播放。

## 账号与酷狗生态

- 全站只按**酷狗概念版身份**登录、续期与调用账号接口（appid 3116、clientver 11440、概念版盐/UA/RSA 公钥）；`AccountRepository` 用 `kesong.login.identity.v1=concept` 标记登录态，旧标准版会话直接清掉让用户重登。登录方式只有扫码与手机号，腾讯人机验证由用户手动完成（原生弹层），无官方网页登录入口。
- 会员曲授权：`/v1/user_verify` → `/v1/authorization` → `tracker/v5/url`，只用概念版 3116 档位；用户级 auth 缓存在 `kesong.playauth.v1`，登录/退出/续期换新时清缓存；`20017/20018/35005`、`token invalid` 自动续期重试一次。免费曲先走带 token 的 `trackercdn v2`，未登录会员曲提示先登录。
- 云端库：`CloudLibraryController` 是唯一收藏/歌单体系——酷狗账号「我喜欢」+ 账号歌单，红心/加入歌单/新建歌单都写云端，失败回滚并给中文提示；本地缓存键 `kesong.cloud.liked.v1` / `kesong.cloud.lists.v1` / `kesong.fm.daily.v1`。`Track.addedAt` 存 `collecttime`，歌单默认按收藏时间倒序；歌单封面取排序后首曲封面，失败用 `KesongPlaylistCover` 兜底。
- 私人 FM：`FmController` 只使用酷狗官方 `personal_recommend`（首批 5 首，`action=play` 上报后续批），禁止本地搜索补歌；高品/无损下回查 `complexsearch` 对齐 `album_audio_id`，结果缓存 `kesong.fm.catalog.v2`（30 天）；拒绝 `.ogg/.opus` 直链；频道选择与开播分离。

## 离线缓存

- `CacheController` 经 `com.yd.kesong.music/cache` 调原生下载到 `kesong-audio` / `kesong-cover`，索引 `kesong.cache.v1`，上限 2GB、并发 2。
- 淘汰时优先保留账号喜欢，冷启动先用 `kesong.cloud.liked.v1` 兜底；起播先查缓存命中直接本地播放，在线播放成功后台自动缓存；低档缓存命中后可在线升级高音质，新文件没比缓存大 3% 则保留原文件并把偏好写入 `upgradeSkippedFor`。

## 应用内整包更新

- 编译期分正式/开发通道（`KESONG_UPDATE_CHANNEL`）：正式包只读 Gitee 正式发布仓库的 `update.json`（失败回退 GitHub），开发包只读开发仓库 `kesong-dev` 的 `update-dev.json`；`KESONG_UPDATE_MANIFEST_URL` 可注入逗号分隔列表覆盖。
- 自动检查只做「自动检查 + 轻提醒 + 手动确认」：壳层冷启动首帧后 1.5 秒触发一次、回前台按间隔补查（正式 12 小时 / 开发 30 分钟），失败静默；发现新版只在「我的」tab、我的页顶部可关闭更新条、设置按钮圆点与关于卡行尾提示，发现页不出现更新横幅。
- 安装包下载按 `url` → `mirrors` 顺序尝试，下载后强校验 `sha256`/`size`；主面板只显示最新 `notes`，旧版本从 `history` 的「查看更新历史」弹窗展示。Android 走 `FileProvider` + `ACTION_VIEW` 调系统安装器并处理安装权限；iOS 用 `UIActivityViewController` 分享 IPA 交给 TrollStore。

## 状态与导航

- Riverpod 3：全局设置放 `app/state/app_settings.dart`（启动前预读 `kesong.settings.v1` 注入，修改后异步落盘）。
- go_router：底部导航用 `StatefulShellRoute.indexedStack`，两个 Tab 各自保留滚动与输入状态；二级页用普通 push 保留返回栈与转场。
- 主题：`KesongColors` 通过 `ThemeExtension` 挂在 `ThemeData` 上，按 `KesongThemeStyle`（奶油烘焙 / 琉璃果冻）× `Brightness` 取色板；页面用 `KesongColors.of(context)` 取色。详见 `docs/design-system.md`。

## 性能约定

- 播放进度与歌词位置不通过 Riverpod 每 tick 通知整棵 Widget 树：原生内核提供基准时钟，Dart 侧单个 `Ticker` 做帧级插值，只有需要重绘的 `CustomPainter` / 小范围 `ValueListenableBuilder` 重绘。
- 列表用 `ListView.builder` / `Sliver` 懒构建；封面图统一走带尺寸和解码缓存的图片组件；动效尊重「减弱动效」开关。

## 平台边界

- **iOS（Swift）**：`KesongPlayerCore.swift`（AVPlayer/AVAudioSession/Now Playing/远程控制/倍速/歌词时间轴）、`KesongAccount.swift`（Keychain 会话、腾讯验证码弹层）、`KesongCache.swift`（缓存下载/进度/原子替换/统计）、`KesongShare.swift`（相册写入、系统分享、`getAppVersion`、`shareFile`）、`KesongPrefs`（`com.yd.kesong.music/prefs`）。`Info.plist` 已配置后台音频、ATS 与相册写入用途说明。
- **Android（Kotlin + Media3 1.11.1）**：`MainActivity.kt`、`KesongPlayerCore.kt`、`KesongPlaybackService.kt`（前台媒体服务、音频焦点、通知/蓝牙歌词滚动）、`KesongAccount.kt`（Keystore AES-GCM + 人机验证 WebView）、`KesongCache.kt`、`KesongShare.kt`（MediaStore/FileProvider、`getAppVersion`、`installApk`、`openInstallPermissionSettings`）、`KesongPrefs.kt`、`KesongAppState.kt`。相册写入 `Pictures/可颂`。与 iOS 共享同一套 Dart 通道契约。
- **原生桥**：`com.yd.kesong.music/player`、`/player_events`、`/account`、`/cache`、`/cache_events`、`/share`、`/prefs`。
- **网络**：Dart 统一 HTTP 客户端（超时、5xx/429 重试一次、Range 探测、中文错误）；所有第三方请求设超时，单接口失效不影响其他源与 App 主流程；不自动绕过人机验证。

## 质量与发布

- 质量文档：`docs/performance.md` 记录测量数据、性能设计、模拟器 release/Impeller 限制与真机补测口径；`docs/release-checklist.md` 记录打包步骤与双端真机回归清单；`docs/update-manifest.md` 记录更新清单格式与托管。
- 发布签名：`android/app/build.gradle.kts` 在 `android/key.properties` 存在时创建 release signingConfig（正式 keystore 不入库），否则回退 debug 签名。