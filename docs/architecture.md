# 架构

## 分层

```
app/               应用装配
  app.dart         MoeApp：ProviderScope 下 MaterialApp.router、主题模式、状态栏样式
  router.dart      GoRouter：StatefulShellRoute(搜索/我的) + /daily + /fm + /playlist + /favorites + /recents + /cache + /local-playlist/:id + /settings + /design
  theme/           tokens.dart（颜色/圆角/间距/动效/触控）、theme.dart（主题与转场）
  state/           app_settings.dart（ThemeMode/触感/减弱动效/歌词字号/音质偏好）

core/              跨功能基础件
  haptics.dart
  widgets/         Moe 前缀组件：Logo、卡片、按钮、筛选胶囊、搜索框、状态页、骨架屏、底部导航、页头、可按压

features/          按功能垂直切片
  shell/           AppShell：背景 + 内容 + 悬浮底部导航 + 迷你播放器
  search/          search_controller.dart（搜索状态机/历史/分页）、search_page.dart（三源搜索页）
  player/          播放域：models（Track/Lyric）、data（HTTP、source_models、酷狗/QQ/酷我客户端、
                   play_probe、community_resolvers、aggregate_search、music_catalog、lyric_fallback、
                   device_identity（设备注册/dfid）、
                   prefs/设备标识）、engine（PlayerEngine 抽象 + MethodChannel/EventChannel 桥 + PlaybackClock）
                   player_controller.dart（Riverpod 播放状态机）、player_page.dart
                   widgets（封面、进度、歌词舞台、面板、歌曲更多操作、迷你播放器）
  account/         账号域：models/account_models.dart、data/（account_crypto、account_http、
                   kugou_account_api、secure_session_store、account_repository）、account_controller、
                   cloud_library_controller、fm_controller、login_sheet、daily_page、fm_page、
                   cloud_playlist_page、widgets/account_track_tile
  library/         本地库与离线：models（library_models、cache_models）、library_controller（收藏/本地歌单/最近播放，moe.library.v1）、
                   cache_native.dart（com.yd.kesong.music/cache + cache_events 桥）、cache_controller（自动缓存/2GB 淘汰/离线封面/索引）、
                   library_page（bento 我的页）、favorites_page、recents_page、cache_page、local_playlist_page、widgets/library_sheets
  settings/        外观与体验、关于、设计系统入口
  design/          设计系统总览（开发验收页）
```

### 播放数据流

- Dart 侧 `PlayerController` 管业务状态（队列/模式/歌词/定时/断点），`PlayerEngine` 抽象隔离原生。
- 原生 `MoPlayerCore`（Swift）独占 AVPlayer/AVAudioSession/MPNowPlayingInfoCenter/MPRemoteCommandCenter，经 `com.yd.kesong.music/player` 接收 load/play/pause/toggle/seek/setRate/stop/setLyricLines，经 `com.yd.kesong.music/player_events` 上报 state/time/buffering/ended/remote/interruption。
- `PlaybackClock` 注入原生时间基准，播放页单个 `Ticker` 每帧 `notifyFrame()`；歌词 `CustomPainter` 监听时钟与滚动 ValueNotifier 局部重绘，不触发整树 rebuild。
- 搜索：`searchAcrossSources` 并发调三源 `MusicSourceClient.search`，按各源序号交错混排；同名同歌手按 `mergeKey` 合并并把跨源引用放进 `Track.alts`；单源失败只记录 `SourceSearchState.error`，由 `MoeSearchController` 驱动加载/成功/错误/分页与本地历史。
- 取流：`MusicCatalog.resolve` 按「主源官方 → 社区解析器（vkeys/海棠）→ alts 换源 → 现场搜索其他源匹配」逐级尝试，`probePlayUrl` 用 Range 探测识别试听片段并优先完整版，失败 trace 回传播放页展示；HTTP 直链由 iOS `NSAppTransportSecurity/NSAllowsArbitraryLoads` 放行。
- 歌词：`MusicCatalog.resolveLyric` 按「主源（酷狗可获 KRC 逐字 / QQ、酷我为 LRC）→ 实际出声的换源 → 跨源匹配同名歌曲 → LrcApiLyricFallback 公共歌词库」兜底；任何一步失败都不打断播放。
- 社区解析器接口 `CommunityResolver` 独立成类、独立失败：QQ 走 vkeys 逐级降音质（风控码 110001 立即停），酷我走海棠 flac/320/128；后续新增解析器只需实现接口并加入 `defaultCommunityResolvers()`。

依赖方向：`app -> features -> core -> app/theme`。业务状态放各 feature 的 Riverpod Provider，不跨层直接改 UI。
- 账号：`KugouAccountApi` 封装酷狗账号端点（扫码/短信/风控/会员/云歌单/推荐/FM/设备注册），`AccountRepository` 管安全会话落盘、续期单飞/冷却/tokenDead、`withAuth` 自动续期重试与设备 dfid；`AccountController` 恢复会话并刷新会员/资料；`CloudLibraryController` 登录后先展示本地缓存再强制刷新歌单/每日推荐；`FmController` 将频道选择与开播分离，处理批次续播和去重。登录通过 `login_sheet.dart` 扫码/手机号/官方 H5 三种方式，风控走原生腾讯验证码弹层。云端歌单加歌（`add_song`）与新建歌单（`add_list`）走网关路径且不附加 `x-router`（实测附加会被网关返回 404）；删歌走 cloudlist 服务 `x-router` + `/v4/delete_songs`。
- 本地库与缓存：`LibraryController` 把收藏、本地歌单、最近播放（上限 60）持久化到 `moe.library.v1`；收藏本地立即生效，登录后后台同步酷狗「我喜欢」（非酷狗曲目按清洗标题/歌手搜索匹配 hash，失败保留本地并给出可关闭提示）；本地歌单可整张推送到云端（同名复用/创建、20 首一批、列出未匹配）。
- 离线缓存：`CacheController` 通过 `com.yd.kesong.music/cache` 调原生 `MoCache.swift` 下载音频/封面到 Application Support（`moe-audio` / `moe-cover`），索引存 `moe.cache.v1`；两阶段初始化（先读本地索引，再后台与原生文件对账），限制 2GB、并发 2，同源同解析器且码率不降跳过，换源码率明显更高用 `id#up` 临时文件 + promote 替换，超限优先淘汰最久没听的非收藏，收藏经 `ensureReady()` 后读取避免启动竞态；播放器起播先查缓存，命中直接 `file://` 本地播放并使用内置歌词/封面，失败自动删坏条目回退在线，在线播放成功后台自动缓存音频与歌词。


## 歌词海报与情感化细节（M9）

- 海报模型：`lib/features/player/models/poster_style.dart` 定义三种自包含风格 `PosterStyle{cream, midnight, coverTint}`、字号纯函数 `posterLyricFontSize`（按 360 逻辑宽度分档）、等分断行 `posterBalancedLyric`（只处理中文长句，避免最后一行只剩一两个字）、`posterLyricIndex`、`posterFileName`（去系统非法字符/限制标题长度/时间戳命名）；`posterLyricLines` 与 `posterMappedInitialIndex` 过滤标题行与词曲编曲制作名单，当前播放句落在制作信息上时按时间顺延到下一句真歌词，全为制作信息时回退原歌词。
- 海报渲染：`lib/features/player/widgets/lyric_poster.dart` 的 `LyricPoster` 按 3:4 设计稿（360×480）等比缩放，禁用系统文字缩放；三种风格共用头部品牌、主歌词、歌名/歌手/「可颂 · 耳朵的小面包房」页脚，差异在背景渐变、封面框（拍立得相纸 / 黑胶唱片+封套 / 半透明卡片）与手绘装饰 painter。
- 海报面板：`showLyricPosterSheet(context, ...)` 打开二进制高度自适应底部面板；`LayoutBuilder` 用剩余高度与宽度计算预览边长，风格卡、选句器与保存/分享按钮首屏可见；选句器仅歌词多于一句时展示；面板内状态行替代底层 SnackBar 报错。
- 导出与原生桥：`lib/features/player/data/poster_share.dart` 的 `capturePosterPng` 用 `RenderRepaintBoundary.toImage` 导出 PNG，按 3:4 目标尺寸取像素比例并留 1e-6 余量，保证输出严格为 1080×1440；`PosterShareService` 经 `com.yd.kesong.music/share` 调用 `saveImage`/`shareImage`，一次打开面板期间复用同一文件名。iOS `MoShare.swift`：`PHPhotoLibrary`（addOnly）保存相册，临时文件 + `UIActivityViewController` 分享（含 iPad popover），`Info.plist` 增加 `NSPhotoLibraryAddUsageDescription`；Android `MoShare.kt`：API≥29 走 MediaStore 写入 `Pictures/萌音`（IS_PENDING 占位），API≤28 申请存储权限并 MediaScanner 通知，分享走 FileProvider + `ACTION_SEND` chooser（`res/xml/file_paths.xml` 暴露 cache-path `posters/`）。
- 入口与情感化细节：歌词页顶栏右侧在歌词就绪且非空时显示星光按钮（语义「歌词海报」）；播放页喜欢按钮选中时触发 460ms 三段心跳缩放（1→1.32→0.94→1），颜色/边框随状态过渡；播放键用 `AnimatedContainer`，播放中柔光更强；两者在「减弱动效」下零时长，保存成功且开启触感时调用 `MoeHaptics.success()`。
- 测试：`test/lyric_poster_test.dart` 覆盖纯函数（字号分档、文件名清洗、制作名单过滤与顺延、等分断行）、三风格画布无溢出、面板交互/风格与选句/保存与分享参数/失败提示/空歌词与单句；`test/player_page_test.dart` 增加歌词页入口带入当前句与心跳/柔光动画可完整结束。`./scripts/check.sh` 全绿（243 个测试，format/analyze 0 问题）；`flutter build ipa --release --no-codesign` 验证 iOS 侧 `MoShare.swift` 编译通过。

## 酷狗账号级会员曲取流（M9 修复）

- 播放层解耦：`lib/features/player/data/playback_auth.dart` 定义 `PlaybackCredentials` / `PlaybackAuthSource`（当前会话、设备注册、登录续期、清授权缓存）；账号模块 `RepositoryPlaybackAuth`（`account_controller.dart`）实现它并注入 `kugouClientProvider`，播放层不反向依赖账号 UI。
- 授权链：`lib/features/player/data/kugou_play_auth.dart` 移植旧版 Capacitor 链路——`/v1/user_verify` 取用户级 auth（按 `{userid, auth}` 缓存在 `moe.playauth.v1`，概念版 3116/11621 优先、标准版 1005/20489 兜底）→ `/v1/authorization` 取单曲 `auth + open_time`（普通歌 `module_id=51`）→ `KugouClient` 用票据请求 `tracker/v5/url` 换直链。缓存用户级 auth 被拒时清缓存、换新并重试一次。
- 设备与身份：取流前 `PlaybackAuthSource.ensureDeviceRegistered` 等待正式 `dfid` 注册并重载设备身份；FM 曲目在 `Track.kugouAuthTicket` 保留 `tracker_info` 票据（队列 JSON 一并持久化），`module_id=52` 走概念版 FM 身份（appid 3116 / clientver 11621 / version 11621），普通歌按票据走概念版（3116/11561/11430）或标准版（1005/11561/11430）两套 profile。
- 回退顺序：登录账号下会员曲先走授权链，免费曲先走带 token 的 `trackercdn v2`；任一失败再依次退到带 token 的 `trackercdn v2`、官方 `/v5/url`（标准版签名，带 `kg-rc` 等内部头）和 `getSongInfo`。`20017/20018`/「登录信息失效」类响应会触发 `refresh` 续期一次并清缓存后重试；未登录会员曲的错误提示改为「登录酷狗账号后可以播放」。
- 缓存生命周期：`AccountRepository` 在登录落地、退出登录、token 续期换新时清除 `moe.playauth.v1`，避免换号或凭证轮换后沿用旧授权。
- 测试：新增 `test/kugou_vip_test.dart` 覆盖完整授权链参数与签名、缓存复用、缓存失效换新、免费曲优先接口、授权失败回退、`v5/url` 兜底、未登录提示、登录失效续期、FM 票据身份与 `Track` 持久化；`./scripts/check.sh` 全绿（253 个测试）。Android 模拟器真账号实测：概念版 VIP 账号播放周杰伦《晴天》（酷狗会员曲）成功进入播放态，生成 `moe.playauth.v1` 授权缓存与约 4.3MB 完整 mp3 离线缓存，进度正常推进至 0:06/4:29。

## 状态与导航

- Riverpod 3：`NotifierProvider`，全局设置放 `app/state/app_settings.dart`（M0 暂只保存在内存，M4 落盘并迁移）；播放控制器 `playerControllerProvider`，搜索状态 `searchControllerProvider`，音源/目录/解析器分别由 `kugouClientProvider`、`qqClientProvider`、`kuwoClientProvider`、`communityResolversProvider`、`lyricFallbackProvider`、`musicCatalogProvider` 装配。
- go_router 18：底部导航用 `StatefulShellRoute.indexedStack`，两个分支各自保留滚动与输入状态；二级页用普通 push 保留返回栈与转场。
- 主题：`MoeColors` 通过 `ThemeExtension` 挂在浅/深 `ThemeData` 上，支持 `lerp`；页面用 `MoeColors.of(context)` 取色。文字层级由 `buildMoeTextTheme` 生成，中文回退 `PingFang SC / Noto Sans SC`。

## 性能约定（M1 起执行）

- 播放进度与歌词位置：**不通过 Riverpod 每 tick 通知整棵 Widget 树**。原生内核提供基准时钟（position + 上报时刻 + rate），Dart 侧用单个 `Ticker` 做帧级插值，只有需要重绘的 `CustomPainter` / 小范围 `ValueListenableBuilder` 重绘。
- 歌词页用 `CustomPainter` 自绘文字与逐字擦色，60/120fps；滚动用单一动画管线，支持手势接管、松手回弹、点句跳转。
- 列表用 `ListView.builder` / `Sliver` 懒构建；封面图统一走带尺寸和解码缓存的图片组件。
- 动效尊重「减弱动效」开关；可交互元素用 `MoePressable`。

## 平台边界

- iOS：Swift `ios/Runner/MoPlayerCore.swift` 已接入 Flutter（方法/事件通道、AVAudioSession(.playback)、后台音频、Now Playing 与远程控制、0.05s 周期时间观测、倍速/跳转/停止，load 支持 `file://` 本地音频）；`MoPrefs` 提供 `com.yd.kesong.music/prefs` 原生键值存储；`ios/Runner/MoAccount.swift` 提供 `com.yd.kesong.music/account`：Keychain 会话存取、腾讯人机验证 WKWebView、酷狗官方 H5 登录 cookie 轮询；`ios/Runner/MoCache.swift` 提供 `com.yd.kesong.music/cache` / `com.yd.kesong.music/cache_events`：音频与封面缓存、进度事件（start/progress/done/error）、promote、列表/删除/清空/统计，原子落盘并校验 HTTP 2xx 与空文件；`Info.plist` 配置 `UIBackgroundModes: audio` 与 ATS 放行。
- Android：Kotlin + Media3 1.11.1 已接入（M5）。`MoPlaybackService.kt` 用 ExoPlayer + `MediaSessionService` 提供后台播放、音频焦点/耳机拔出暂停、前台媒体通知与自定义「上一首/下一首」按钮；`LyricPlayer` 包装播放器并按 100ms 位置计算当前歌词句，手动派发 `MediaMetadata`（title=歌词句、artist=歌手、album=歌名、artworkUri=封面），无需重启播放即可让通知栏/锁屏/蓝牙 AVRCP 歌词滚动；`onConnect` 与 `onConnectAsync` 同时下发 `mediaButtonPreferences`，耳机/媒体键与通知按钮的上一首下一首经 `MoPlaybackShared.remoteListener` → `com.yd.kesong.music/player_events` 的 `remote` 事件回到 Dart 队列逻辑。`MoPlayerCore.kt` 通过 `MediaController` 实现 `com.yd.kesong.music/player` 全方法/事件并在连接前排队；`MoCache.kt` 实现与 iOS 同义的 `com.yd.kesong.music/cache`（`files/moe-audio` / `files/moe-cover`，临时 `.part` 原子替换、进度节流、错误文案对齐）；`MoAccount.kt` 用 Android Keystore AES-256-GCM 存会话、原生 Dialog+WebView 待人机验证/官方 H5 登录；`MoPrefs.kt` 提供 `com.yd.kesong.music/prefs`；`AndroidManifest.xml` 声明网络/唤醒锁/前台媒体服务/通知权限、`MoPlaybackService` 与 `MediaButtonReceiver`。与 iOS 共享同一套 Dart 通道契约；`MoAccount.swift` 的 `save/clear` 返回 bool 与安卓一致。
- 网络与源接入：Dart 统一 HTTP 客户端（超时、5xx/429 重试一次、Range 探测、friendly 中文错误）；三源搜索并发 + 失败隔离，取流/歌词多级换源与社区解析；所有第三方请求均设超时，单个接口失效不影响其他源与 App 主流程。
## 质量与发布（M6）

- 封面兜底：`qq_client.dart` 在专辑 `albummid` 缺失时回退首位歌手头像；`kuwo_client.dart` 的 `_coverOf` 优先专辑封面，缺失时用 `starheads/500/` 歌手头像并去掉原路径中的尺寸段；`MoeCoverArt` 继续按本地封面 → 网络封面 → 品牌渐变音符占位降级。
- 无障碍：歌词舞台外层 `Semantics(container: true, liveRegion: true)` 只暴露当前歌词句与手势提示，读屏不会逐行念完整歌词。
- 品牌资源：iOS `AppIcon.appiconset` / `LaunchImage.imageset` / `LaunchScreen.storyboard` 与 Android `mipmap-*/ic_launcher.png`、`mipmap-anydpi-v26/ic_launcher.xml`、`drawable/moe_icon_foreground.xml`、`drawable/moe_splash_mark.xml`、`values*/colors.xml`、`values-v31/styles.xml` 统一为奶油底 + 蜜桃渐变 + 珊瑚音符；颜色分别落在 `moe_bg` 与 `moe_icon_bg`，深色模式只换背景不改图标。
- 发布签名：`android/app/build.gradle.kts` 在 `android/key.properties` 存在时创建 release signingConfig，否则回退 debug 签名；密钥文件被 `android/.gitignore` 排除。iOS 正式包由 Xcode Team 签名。
- 质量文档：`docs/performance.md` 记录测量数据、性能设计、模拟器 release/Impeller 限制与真机补测口径；`docs/release-checklist.md` 记录打包步骤与双端真机回归清单。

## 沉浸播放与个性化（M7）

- 设置存储：`lib/core/storage/key_value_store.dart` 提供原生键值通道与内存测试实现；`AppSettings`（`lib/app/state/app_settings.dart`）序列化为 `moe.settings.v1` JSON，`main.dart` 启动前预读并通过 `initialAppSettingsProvider` 注入，Notifier 每次修改异步落盘。
- 歌词字号：`LyricTextSize` 三档倍率经 `appSettingsProvider` 传入 `PlayerPage` → `LyricStage.fontScale`，`_LyricLayout` 缓存键包含字号倍率与系统文字缩放，行高按两者叠加计算。
- 封面主色：`cover_palette.dart` 纯函数提取主/辅色（色相分桶 + 柔和区间约束），加载器复用 Flutter 图片缓存并做 24×24 下采样与 64 条会话缓存；`PlayerPage` 按曲目封面/本地封面变化触发提取，`_PlayerBackdrop` 用 `_AmbientTintTween` 平滑过渡渐变与三处径向柔光，封面阴影叠加主色光晕；无封面时使用 `colors.accent` / `colors.sage`。
- 手势层：播放页中部 `Expanded` 内用 `SizedBox(width: double.infinity)` + `RawGestureDetector`（`HitTestBehavior.translucent`、`excludeFromSemantics: true`）撑满整宽；横向用 `_EdgeAwareHorizontalDragGestureRecognizer`（在 `addAllowedPointer` 记录按下坐标，iOS 封面页左缘 20dp/安全区让给系统原生返回手势），纵向 `VerticalDragGestureRecognizer` 仅封面页启用。横向/纵向分别累计位移并阻尼位移内容，松手按速度或位移阈值决定切歌、展开歌词或收起播放页；歌词页内层纵向手势优先用于歌词预览。外层 `PopScope(canPop: !_showLyrics)` 让系统返回/左缘右滑在歌词页先回封面、再返回才关闭；iOS 页面转场用 `CupertinoPage`（全站 `CupertinoPageTransitionsBuilder`），其它平台保留 `CustomTransitionPage` 淡化上移转场。
- 迷你播放器从 `cacheControllerProvider` 读取 `entries[track.id].coverPath`，离线时优先显示本地封面。

## 播放可控性（M8）

- 音质偏好：`lib/features/player/models/quality_preference.dart` 定义 `AudioQualityPreference{lossless, high, standard}`、码率标签（≥700kbps 无损 / ≥192kbps 高品 / >0 标准）与 `degradeHint`（无损优先低于无损提示「无损不可用」，高品优先低于 192k 提示「高品不可用」）。偏好存 `moe.settings.v1` 的 `qualityPreference` 字段，未知值回退 `lossless`。
- 取流透传：新增可选接口 `QualityAwareSourceClient` / `QualityAwareResolver`，不破坏原有 `MusicSourceClient` / `CommunityResolver` 与测试替身；`MusicCatalog.resolve(track, preference: ...)` 逐级透传。QQ 官方按 `F000`(flac)/`M800`(320k)/`M500`(128k) 逐档请求，会员/下架码（104003/101404）立即停止不再换档，其余失败回退无 `filename` 的旧请求；酷我官方映射 `flac` / `mp3+320kmp3` / `mp3+128kmp3`，URL 为 `.flac` 时回写 `format=flac`；社区解析器 vkeys 标准档只用 `4→2`（实测 8=320kbps、4≈191kbps、2 对该曲报错），海棠按 `flac/320/128` 与 `320/128` 与 `128` 分档；酷狗官方免费接口不暴露档位，仍走原 `resolve`，实际音质按返回 `bitRate` 如实显示。
- 播放状态：`PlayerState` 增加 `playbackBitrate` 与 `playbackPreference`；起播重置为当前设置偏好，取流成功或命中缓存时写入实际码率（缓存用 `entry.bitrate` 或 `kbps*1000`）。播放页顶栏副标题按实际码率显示「音质」并追加降级提示，离线时显示 `源 · 离线缓存 · 音质`。
- 队列 2.0：`PlayerController` 新增 `playNext`（当前曲忽略、已在队列先移出再插当前曲后）、`addToQueue`（去重追加）、`reorderQueue`（`newIndex` 为移除后的最终位置，匹配 `ReorderableListView.onReorderItem`，当前曲索引跟随不打断播放）、`clearUpcoming`（保留当前曲与已播历史，返回清掉数量）、`cacheTrackOffline`（按当前偏好取流并缓存，不切歌）。队列弹层改为 `ReorderableListView.builder` + 右侧把手 `ReorderableDragStartListener`，每条提供 × 移除与「更多操作」，头部「清空待播」。
- 统一歌曲更多操作：`track_actions_sheet.dart` 提供 `TrackMoreButton` 与 `showTrackActionsSheet`（下一首播放 / 喜欢 / 加入歌单 / 离线缓存，队列入口额外带「从队列移除」）；搜索结果、我的页云端条目与队列统一使用。
