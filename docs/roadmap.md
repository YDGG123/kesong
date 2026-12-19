# 里程碑与验收标准

目标：把萌音做成**整个 App 都达到大厂优秀播放器水准**的 iOS/Android 双端成品。每个里程碑都要有可验证的交付，不接受「能跑就行」。

## 总体验收线（所有里程碑适用）

- **视觉/交互**：设计令牌统一、浅深色一致、每页加载/空/错误/离线状态齐全、按压与触感一致、无障碍最少 44pt + AA 对比度 + 语义标签。
- **性能**：iOS 16.4 真机为基准机；冷启动、页面切换、长列表滚动、歌词逐字/滚动以 0 掉帧为目标，并给出测量数据。
- **稳定性**：第三方接口超时/失败/风控/断网有确定行为；App 被杀、缓存损坏、账号失效可恢复；本地诊断能定位失败步骤。
- **工程**：`./scripts/check.sh` 全绿；新增逻辑有单测和边界用例；关键页面有截图或真机验证；文档随代码更新。
- **安卓**：不是事后补丁，每个里程碑验收都同时确认 Android 可构建/可运行；M5 做到功能与体验对齐。

## M0 底座（已完成）

- Flutter 3.50.3 + Dart 3.14.3、Android SDK 36 / JDK 17 安装完成，`flutter doctor` Android 工具链通过。
- 新工程 `moe-flutter`：bundle id `com.yd.kesong.music`，显示名「萌音」，版本 2.0.0+1；旧工程 `moe` 保持不动。
- 设计系统：颜色/文字/间距/圆角/动效令牌、浅深主题、页面转场、12 个通用组件；文字对比度单测满足 WCAG AA。
- 壳层与页面：双 Tab（搜索/我的）保留状态 + 设置页（主题实时切换/触感/减弱动效/关于）+ 设计系统预览页。
- 质量：`flutter analyze` 0 问题；单测 + 界面流程测试覆盖快捷搜索、输入提交、清空、Tab 切换、主题切换、开关、返回、设计页滚动；报告本机 Intel 上 `frontend_server_aot` 退出的规避脚本。
- 验收（2026-12-16）：
  - iOS 模拟器（iPhone 17 / iOS 26.3）实际运行，9 张验收截图见 `docs/screenshots/`（搜索/我的/设置/设计系统，浅色 + 深色，含搜索等待态与设计页骨架屏/空状态）。
  - Android `flutter build apk --debug` 通过，产物 `build/app/outputs/flutter-apk/app-debug.apk`（160MB debug，包名 `com.yd.kesong.music`、应用名「萌音」、versionName 2.0.0、minSdk 24 / targetSdk 36）。
  - 本机 Android 构建环境补记：已安装 NDK 28.2.13676358；Gradle 9.5.0 走腾讯镜像、仓库走阿里云镜像；首次下载大依赖时如遇代理断流，优先确认镜像仓库生效（Flutter SDK 自带的 `:gradle` 插件构建读取 `~/.gradle/init.d` 的临时镜像脚本）。

## M1 播放 + 歌词（iOS 已完成，安卓 M5 对齐）

- 原生 iOS 音频内核接进 Flutter（Swift `MoPlayerCore`）：后台音频、锁屏/控制中心 Now Playing（播放时 title=当前歌词、artist=只放歌手、album=歌名）、线控/耳机/蓝牙路由、来电/其他音频打断、倍速、睡眠定时、断点续播、失败重试。
- 播放页：封面/信息/进度/播放控制/队列/睡眠/倍速；封面点击切歌词页（上滑淡入转场 + 迷你播放器）；封面使用本地/在线封面与圆角阴影；浅色/深色双主题。
- 歌词引擎：酷狗候选排序、KRC 解密解析、LRC 兜底；`CustomPainter` 逐字两遍绘制 + 裁切高亮（不依赖 `background-clip`，规避 iOS 16.4 当前字不可见）、当前句放大、自动居中缓动滚动、点句跳转、上下拖拽预览松手跳转、偏移校准、舞台边界裁剪。
- 状态与稳定性：加载/播放/暂停/缓冲/空歌词/歌词错误/曲目错误七态；HTTP 音频流 ATS 放行；断点恢复（idle）点播放键自动取流续播；5xx/429 自动重试一次；播放进度帧级插值不整页刷新。
- 测试：`flutter analyze` 0 问题；`./scripts/check.sh` 全绿（83 个测试，覆盖 KRC/LRC、候选排序、控制器 22 例、播放页 10 例、应用流程 11 例、数据与持久化边界）。
- 验收（2026-12-16，iPhone 17 模拟器 iOS 26.3 实测）：
  - 搜索「稻香」返回 480 首，点免费曲《稻香 (童声版)》进入播放页开始播放，进度 0:05→3:41 实时推进，播完自动切下一首并继续播放。
  - 断点续播：杀掉重开恢复上次歌曲与进度，点播放从 2:25 续播到 2:30，无重复取流失败。
  - 逐字歌词：KRC 词级时间生效，当前句部分字珊瑚色高亮、其余灰字；随播放自动滚动、当前句放大居中；点封面可来回切换封面/歌词。
  - 浅色/深色播放页与歌词页截图见 `docs/screenshots/m1-*.png`（搜索、播放页、歌词页浅/深色）。
- 暂未纳入 M1（后续里程碑）：
  - 预加载下一首、歌词本地缓存与离线歌词升级 → M4 离线与持久化。
  - iOS 16.4 真机帧率/逐字对齐回归（当前仅 iPhone 17 模拟器实测）→ M6 真机回归清单。
  - 安卓侧播放内核（Kotlin Media3）→ M5 对齐。

## M2 搜索 / 三源 / 取流 / 换源 / 社区解析（已完成）

- 统一音源层 `MusicSourceClient`：酷狗、QQ 音乐、酷我三源接入 Dart 重写实现，支持搜索、官方取流、歌词与诊断 trace；`Track.alts` 保存跨源镜像。
- 聚合搜索 `aggregate_search.dart`：三源并发、按各源第 1/2/3… 条交错混排、同名同歌手合并为一条并保留最多 3 个 alts、VIP 取交集、音质取高、补封面/专辑/时长；单源异常只标失败不拖垮其他源；分页 `hasMore` 判定。
- 取流换源 `music_catalog.dart`：主源官方 → 社区解析（QQ 走 vkeys 逐级降音质 + 110001 风控停；酷我走海棠 flac→320→128）→ alts 换源 → 主源失败时现场搜索其他源按歌名/时长 ±8s/歌手包含匹配 → 试听片段兜底；`probePlayUrl` 用 Range 探测总大小，按码率 < 40kbps 判定试听片段，全程记录步骤 trace；全部失败抛出各源原因。
- 歌词兜底：主源 → 实际出声的换源（via）→ 跨源找同名歌曲借歌词 → 公共 LrcAPI 最后兜底；酷我歌词接口带 `httpsStatus=1`/`reqId` 并针对随机 301 重试 3 次，仍失败才抛明确错误。
- 搜索页：450ms 防抖实时搜索、提交即搜、来源筛选胶囊（全部/酷狗/QQ/酷我）、搜索历史本地持久化（上限 12、置顶去重、长按删除、清空）、各源状态胶囊与失败重试提示、合并曲目 `+N 源` 与 VIP/无损/HQ 标记、按源品牌色角标、滚动近底自动加载更多（去重、整页重复收尾、部分源失败保留已有结果可重试）、骨架/空/错误/重试/加载更多状态齐全。
- 测试：`flutter analyze` 0 问题；`./scripts/check.sh` 全绿（109 个测试），新增三源客户端解析、社区解析降级、聚合合并、换源链、歌词兜底、搜索历史与分页边界测试；期间修复「换源成功丢失前序诊断」「加载更多部分源失败被误判到底」两个缺陷。
- 验收（2026-12-16，iPhone 17 模拟器 iOS 26.3 实测真实接口）：
  - 搜索「稻香」：三源并发 442–788ms 返回 4677 首，状态胶囊显示酷狗/QQ 音乐/酷我各 20 条；《稻香》合并显示 `+2 源`，切「酷我」筛选只返回酷我 3597 首。
  - 播放合并《稻香》：酷狗官方失败 → QQ 会员曲 → vkeys 解析成功，播放页副标题显示 `QQ 音乐 · 无损 · vkeys解析`，进度实时推进（0:21 / 3:43）。
  - 播放酷我原版《稻香》：官方只给 181KB 试听片段被探测拦截 → 海棠解析完整音频，副标题显示 `酷我 · 无损 · 海棠解析`，进度 0:15 / 3:43 正常推进。
  - 歌词：酷狗/QQ 通道正常显示 KRC/LRC；酷我原版及特殊合唱版在主接口 301 失败后经跨源/公共歌词库兜底正常显示歌词。
  - 截图见 `docs/screenshots/m2-search-light.png`、`m2-player-resolver-light.png`、`m2-lyrics-light.png`、`m2-lyrics-dark.png`。
- 暂未纳入 M2：账号歌单/每日推荐/FM → M3；歌词本地缓存/离线 → M4；安卓侧与 iOS 16.4 真机回归 → M5/M6。

## M3 账号体系与酷狗生态（已完成）

- 账号内核 `features/account/`：酷狗登录加密签名（MD5/AES-CBC/RSA/base64ToHex）、扫码创建/轮询/续期、短信风控事件、多账号选择（secu_params 解密）、会员信息与每日概念版 VIP 领取、设备注册与 dfid 落盘续期、云端歌单/歌曲/每日推荐/私人 FM/官方频道。
- 仓库层 `AccountRepository`：`withAuth` 到期续期单飞 + 失败冷却 + 12h stale 顺手续期 + tokenDead 判定；登录后记录 loginAt 允许首次失效续期一次；安全会话 `SecureSessionStore` 走 iOS Keychain（`MoAccount.swift`），原生不可用时回落本地 JSON（兼容旧管道格式）。
- 控制器：`AccountController`（恢复/接受登录/刷新会员与资料/重试/退出）、`CloudLibraryController`（歌单缓存秒开 + 后台强制刷新、跨账号不串缓存、每日推荐缓存）、`FmController`（选频道与开播分离、多频道、批次续播、历史去重、未登录明确提示）。
- iOS 原生 `ios/Runner/MoAccount.swift`：`com.yd.kesong.music/account` 通道实现 Keychain `save/load/clear`、腾讯人机验证 WKWebView（`moe-captcha://ok` 截获 ticket/randstr）、酷狗官方 H5 网页登录（清旧 cookie + 轮询 cookie 取 token/userid，兜底解析回调参数）。
- UI：重写「我的」页（未登录账号卡、统计、每日推荐/私人 FM/云端歌单入口、设置、退出登录确认）；登录弹层（扫码带二维码加载/扫码中/过期刷新，手机号表单与倒计时，多账号选择，风控验证弹层，官方网页登录）；新增每日推荐页、私人 FM 页（频道胶囊、换一批、当前曲目、工作原理说明）、云端歌单详情页（按收藏顺序、VIP 标记、播放全部）。
- 测试：`flutter analyze` 0 问题；`./scripts/check.sh` 全绿（151 个测试），其中 `test/account_test.dart` 37 项覆盖加密向量、API、仓库续期/tokenDead、缓存兜底、FM 状态机与原生回落；`test/account_ui_test.dart` 5 项覆盖我的页未登录/已登录、登录弹层扫码与手机号、歌单详情、每日推荐、FM 选频道不自动开播；修复设备注册 AES-128 IV、withAuth 续期后再失效未标 tokenDead、缓存恢复后不强制刷新、安全存储回落格式、FM 开播来源竞态、trans_param 封面扫描等缺陷。
- 验收（2026-12-16）：
  - `flutter build ios --simulator --debug` 通过，Swift `MoAccount.swift` 在 Xcode 26.3 编译通过。
  - iPhone 17 模拟器（iOS 26.3）实测：「我的」页未登录态卡片与入口、登录弹层真实拉取到酷狗二维码、切手机号表单禁用态正确、浅色/深色截图正常。
  - 真实账号扫码登录验收：用酷狗概念版扫码确认后，会话写入 Keychain；杀进程重开仍保持登录，显示昵称「益达」、概念版 VIP 标签与到期时间、喜欢 4 首、云端歌单 3 张、「我喜欢的歌单」90 首按收藏顺序加载、每日推荐 30 首并成功播放 VIP 曲、私人 FM 选「智能红心」开播加载 30 首并播放。
  - 验收中发现并修复登录弹层卡在「已扫码」不关闭的问题：`acceptLogin` 不再同步等待设备注册，设备注册/续期移到后台完成；`AccountController.acceptLogin` 不再 await 会员/资料刷新，凭证落盘后立即关闭弹层并后台刷新；扫码登录错误也在扫码面板显示。
  - 截图见 `docs/screenshots/m3-library-guest-light.png`、`m3-library-guest-dark.png`、`m3-login-qr-light.png`、`m3-login-sms-light.png`。
- 暂未纳入 M3 / 后续补充：
  - 手机号短信登录、腾讯人机验证真实触发与官方网页登录的真实账号验收尚未走通（扫码登录已实测）；旧版三身份诊断面板 UI 暂未接（API 层保留 `cloudListsTrace` 两路诊断）。
  - 歌单详情内部按钮组件可换用核心 `MoeIconButton`。

## M4 本地库、离线缓存与数据持久化（已完成）

- 本地库 `LibraryController`：收藏、本地歌单（新建/重命名/加入去重/移出/删除）、最近播放（上限 60、置顶去重）持久化到 `moe.library.v1`；启动读取具备 `ensureReady()`，缓存淘汰等流程会等待本地收藏恢复完成，避免把收藏误判为非收藏。
- 酷狗云端同步：收藏本地立即生效，登录后后台同步「我喜欢」（加歌/删歌、非酷狗曲目按清洗标题/歌手匹配 hash、失败不撤回本地并可关闭提示）；本地歌单整张推送到云端（同名复用/20 首一批/列出未匹配）；修复云端加歌 `add_song` 与新建歌单 `add_list` 错误附加 `x-router` 导致线上 404 的缺陷（删歌仍走 cloudlist 服务），已在真实账号验证「我喜欢」加歌 4→5、取消收藏 5→4。
- 原生缓存内核 `ios/Runner/MoCache.swift`：`com.yd.kesong.music/cache` + `com.yd.kesong.music/cache_events`，目录 Application Support `moe-audio` / `moe-cover`，音频/封面下载、进度事件（start/progress/done/error）、promote、列表/删除/清空/统计；原子落盘、HTTP 2xx 校验、空文件拒绝、文件名安全化；`AppDelegate.swift` 注册并加入 Xcode 工程，M4 首次真实编译通过。
- 缓存控制器 `CacheController`：索引 `moe.cache.v1`，两阶段初始化（先读索引，后台与原生文件对账、清孤儿与 `#up` 残留）；2GB 上限、并发 2；同源同解析器且码率不降跳过，换源更高码率用 `id#up` 临时文件 + promote 替换（3% 内差异丢弃保留旧文件）；容量淘汰优先最久没听的非收藏，收藏也超限时淘汰最旧收藏；自动缓存音频、封面回填、离线歌词 pending/随缓存落盘、进度事件归一与失败重试；`clearAll` 原生失败保留条目并提示。
- 离线全流程：播放器起播先 `ensureReady()` 并查缓存，命中直接 `file://` 本地音频 + 本地封面 + 内置歌词起播（`resolverName='离线缓存'`、`resolveNote='离线缓存 · 音质'`）；缓存文件损坏自动删坏条目回退在线；在线播放成功后台自动缓存并写最近播放，歌词获取后缓存。
- UI：我的页重做为 bento（本地库三格统计、接着听、本地歌单横滑、云端歌单、设置）；新增收藏页、本地歌单页、最近播放页、离线缓存页（容量环/收藏优先保留/换源自动升级/离线歌词标记/删除与清空确认）、加入歌单/新建歌单底部弹层；播放页新增操作药丸（喜欢/已喜欢、加入歌单、自动缓存/缓存中/已离线·音质/缓存失败，点离线状态进缓存页）。
- UI 细节修正（验收中按设计奖标准检查）：全局 Snackbar 改为 floating + 20 圆角 + 左右 20 边距 + 底部安全留白，不再贴底压住 Home Indicator/迷你播放器；搜索页「听点什么」去掉「即将上线」占位，三张渐变卡直达每日推荐/私人 FM/云端歌单；收藏页副标题缩短不再被「播放全部」挤到截断；连续操作先 `hideCurrentSnackBar` 再展示新提示。
- 测试：`flutter analyze` 0 问题；`./scripts/check.sh` 全绿（188 个测试），新增 `test/library_test.dart` 10 项、`test/cache_test.dart` 16 项、`test/library_ui_test.dart` 9 项，以及云端加歌/新建歌单不带 `x-router` 的回归测试、搜索发现卡导航测试；覆盖本地库 JSON 损坏/脏数据、同步失败保留本地、分页推送、封面失败不影响音频、并发上限、容量淘汰、离线起播、歌词 pending、缓存损坏回退、清空失败保留、操作撤销与确认弹窗等边界。
- 验收（2026-12-16，iPhone 17 模拟器 iOS 26.3 实测真实账号）：
  - `flutter build ios --simulator --debug` 通过，`MoCache.swift` 首次真实编译成功；覆盖安装保留本地数据与 Keychain 登录态。
  - 新建本地歌单 → 播放《稻香》自动缓存（8.5MB · 高品）→ 收藏 → 加入歌单 → 缓存页展示（容量环 0%、8.5MB、离线歌词、收藏优先保留/换源自动升级）→ 杀进程重开：本地统计/歌单/最近播放/缓存索引/断点续播全部保留。
  - 离线播放：重启后点播放页播放，副标题变为 `QQ 音乐 · 离线缓存`，进度从 0:58 推进到 1:00，歌词正常显示；缓存页点歌离线起播、迷你播放器同步。
  - 云端同步：真实账号收藏《稻香》后云端「我喜欢」4→5 首，取消收藏后刷新回到 4 首；修复前抓到的 `add_song` HTTP 404 已通过回归测试锁定。
  - 截图见 `docs/screenshots/m4-cache-light.png`、`m4-cache-dark.png`、`m4-player-offline-light.png`。
- 暂未纳入 M4：云端歌单新建 `add_list` 的真实账号建单验收（接口头已按上游同步修复并有单测，未在用户账号新建测试歌单）；Android 侧离线缓存内核与播放内核 → M5 对齐；iOS 16.4 真机磁盘满/弱网/超长缓存回归 → M6。

## M5 安卓 Kotlin Media3 原生内核与全功能对齐（已完成）

- 依赖与构建：`androidx.media3` 1.11.1（exoplayer / session / common）；`compileDebugKotlin` 与 `flutter build apk --debug` 通过，minSdk 24 / targetSdk 36。
- 原生内核 `android/app/src/main/kotlin/com/yd/kesong/music/`：
  - `MoPlaybackService.kt`：ExoPlayer + MediaSessionService + 前台媒体通知；音频焦点、耳机拔出自动暂停、网络唤醒；自定义通知栏「上一首 / 下一首」按钮（同时提供 `onConnect` 与 `onConnectAsync` 的 mediaButtonPreferences，避免默认不携带按钮）。
  - `LyricPlayer` 包装 ExoPlayer：按播放位置每 100ms 计算当前歌词句并手动派发 MediaMetadata（title=当前歌词句、artist 恒为歌手、album=歌名，封面来自本地/在线 artworkUri），不重启播放即可让通知栏/锁屏/蓝牙 AVRCP 随歌词滚动。
  - `MoPlayerCore.kt`：`com.yd.kesong.music/player` + `player_events` 完整对齐 iOS（load/play/pause/toggle/seek/setRate/stop/getState/setLyricLines，state/time/buffering/ended/remote 事件）；耳机/通知栏/媒体键上一首下一首经 `remote` 事件回到 Dart 队列逻辑（保留「播放超过 3 秒先回本曲开头」的统一习惯）。
  - `MoCache.kt`：`com.yd.kesong.music/cache` + `cache_events`，与 iOS 同目录结构（`files/moe-audio`、`files/moe-cover`）、同错误文案/错误码，原子落盘与进度节流；`cachePromote/List/Delete/Clear/Stat` 全实现。
  - `MoAccount.kt`：Android Keystore AES-256-GCM + SharedPreferences 密文存会话；腾讯人机验证与酷狗官方 H5 登录用原生 Dialog + WebView，取消返回 `cancelled`。
  - `MoPrefs.kt`、`MoAppState.kt`、`MainActivity.kt`：偏好存储、前台可见性、权限与通知（Android 13+ POST_NOTIFICATIONS）；Manifest 声明网络/唤醒/前台媒体服务权限、`MoPlaybackService` 与 `MediaButtonReceiver`。
- 通道契约修复：`ios/Runner/MoAccount.swift` 的 `save`/`clear` 改为返回 bool，与 Dart `invokeMethod<bool>` 和安卓实现一致（原返回 map 会导致 iOS 真机登录/退出落盘抛类型错误）。
- 测试与门禁：Dart 层无安卓特判；`./scripts/check.sh` 全绿（188 个测试，format/analyze 0 问题）。
- 验收（2026-12-16，Android 15 / API 35 模拟器 `moe35` 720×1600，真实网络 + 无头运行）：
  - 首页、三源搜索「稻香」、播放页、歌词页（点击封面切换、逐字歌词与高亮）、我的页 bento 渲染正常；点击迷你播放器可进入播放页。
  - 播放 QQ 会员曲（vkeys 解析）成功，进度实时推进；自动缓存落盘 `files/moe-audio/...mp3`（8.9MB）与 `files/moe-cover/...jpg`（92KB），舞台显示「已离线·高品」。
  - 系统媒体会话与通知栏：通知显示本地封面背景、当前歌词句（如「随着稻香河流继续奔跑」）、歌手「周杰伦」、上一首/暂停/下一首与系统进度条；按 HOME 退后台后标题继续随歌词变化；`dumpsys media_session` 元数据同步滚动。
  - 媒体键与通知控制：`KEYCODE_MEDIA_NEXT` 切到下一首、连按两次 `KEYCODE_MEDIA_PREVIOUS` 切回上一首；`cmd media_session dispatch pause/play` 正常暂停/续播；点击通知栏「下一首」按钮切歌成功（自定义 SessionCommand 链路）。
  - 断网（关闭 Wi-Fi/数据）后点迷你播放器播放：命中离线缓存继续播放，进度推进；恢复联网后歌词元数据继续滚动；杀进程重开：最近搜索、迷你播放器、本地收藏/最近播放/缓存索引均恢复，恢复态为暂停。
  - 截图见 `docs/screenshots/m5-android-search.png`、`m5-android-player.png`、`m5-android-lyrics.png`、`m5-android-notification.png`、`m5-android-mine.png`、`m5-android-restart.png`。
- 暂未纳入 M5（留给 M6 真机回归）：真实蓝牙手表/车机歌词显示与实体耳机按键（模拟器仅验证到 MediaSession/通知层）；安卓端真实账号扫码/短信/人机验证与官方 H5 登录（避免污染用户账号，通道已对齐并有单测覆盖 Dart 侧）；低端安卓机帧率与内存；iOS 16.4 真机回归；安卓启动页仍为默认 Flutter 启动主题。

## M6 质量门禁与发布收口（已完成）

- 封面兜底：`qq_client.dart` 在专辑 `albummid` 为空时回退首位歌手头像（`T001R300x300M000<mid>.jpg`）；`kuwo_client.dart` 新增 `_coverOf`，专辑封面为空时用歌手头像 `starheads/500/<去掉尺寸段后的路径>`（实测带原尺寸段会 404）。`test/sources_test.dart` 覆盖两源各 3 例（专辑封面 / 歌手头像兜底 / 无封面返回 null）。
- 无障碍语义：歌词舞台用 `Semantics(liveRegion: true)` 包住当前句，读屏只播报「当前歌词：…」，并提示点按跳转、上下拖动预览、左右滑切歌；`test/player_page_test.dart` 增加语义标签断言。
- 品牌图标与启动页：
  - iOS：按 `MoeLogoMark` 同款路径重绘并替换 `AppIcon.appiconset` 全部 15 张 PNG（奶油渐变底 + 珊瑚音符，音符视觉居中约 56%）；`LaunchImage` 1x/2x/3x 换为圆角品牌标志；`LaunchScreen.storyboard` 背景改奶油色。
  - Android：替换 `mipmap-*/ic_launcher.png` 5 张；新增自适应图标 `mipmap-anydpi-v26/ic_launcher.xml`（奶油底 + 矢量前景 + monochrome）、`drawable/moe_icon_foreground.xml`、`drawable/moe_splash_mark.xml`、`values/colors.xml`（含深色 `values-night`）；`launch_background` 与 `NormalTheme` 使用 `@color/moe_bg`；新增 `values-v31` / `values-night-v31` 配置 Android 12+ 系统启动页背景与图标。
- 发布签名与打包：`android/app/build.gradle.kts` 支持从 `android/key.properties`（已忽略）读取正式 keystore，未配置时回退 debug 签名；`flutter build apk --release` 通过，全 ABI 包 54MB（日志 56.9MB），`flutter build apk --debug` 181MB。
- 文档：新增 `docs/performance.md`（已测数据、性能设计、无 Vulkan 模拟器上 release 卡启动页的限制、真机补测口径）、`docs/release-checklist.md`（版本与门禁、Android/iOS 正式打包步骤、iOS 16.4 与安卓低端机及蓝牙设备回归清单）。
- 质量门禁：`./scripts/check.sh` 全绿（188 个测试，format/analyze 0 问题）；`flutter build ios --simulator --debug` 在图标/启动页/`MoAccount.swift` 改动后编译通过；`flutter build apk --debug` 在签名脚本改动后构建通过。
- 验收（2026-12-16）：
  - Android 15 模拟器 `moe35`：启动瞬间为奶油底 + 蜜桃圆 + 珊瑚音符；应用抽屉显示「萌音」新图标；搜索「稻香」中无专辑封面的条目回退显示歌手照片。截图 `docs/screenshots/m6-android-splash.png`、`m6-android-icon.png`、`m6-android-search-covers.png`。
  - 性能数据：调试包冷启动 `TotalTime 7252 ms`（无头软件模拟器，非真机）；release 包在无 Vulkan 的软件模拟器上因 Impeller 持续占用渲染线程无法进入首屏，已记录为模拟器限制并停止用 release 包做模拟器验收，正式包保留 Impeller。
- 暂未纳入 M6（发版前须完成，见 `docs/release-checklist.md`）：iOS 16.4 真机、安卓低端真机、蓝牙手表/车机歌词回归；真机冷启动/帧率/内存数据回填；iOS 真机签名与 Android 正式 keystore；`cupertino_icons` 字体警告清理；版本号、tag 与 Release 在发版时统一执行。
## M7 设计奖级体验升级：沉浸播放与个性化（已完成）

- 设置真正落盘：抽出 `lib/core/storage/key_value_store.dart`（`KeyValueStore` / `NativeKeyValueStore` / `MemoryKeyValueStore` / `keyValueStoreProvider`），`features/player/data/prefs.dart` 与 `player_controller.dart` 保留兼容导出；`AppSettings` 新增 `lyricTextSize` 与 `toJson` / `fromJson` / `load` / `save`（脏数据、类型错误、未知枚举均逐项回退默认）；`main.dart` 在 `runApp` 前预读 `moe.settings.v1`（800ms 超时兜底），避免首帧主题闪烁；设置页版本改为 `2.0.0`，页脚改为「萌音 2.0.0」。
- 歌词字号：`LyricTextSize` 三档（较小 0.9 / 标准 1.0 / 较大 1.15）；设置页新增「歌词」卡片（三档选择 + 实时预览 + 读屏语义与 `selected` 状态）；`LyricStage.fontScale` 同时缩放字号、行高与句间距，并与系统字体缩放叠加（上限 1.5 防溢出）。
- 动态封面氛围：`cover_palette.dart` 的纯函数 `extractCoverPalette` 按 12 色相桶加权提取主色/辅助色并收进柔和饱和度/明度区间；`CoverPaletteLoader` 复用 Flutter 图片缓存、24×24 下采样解码、会话缓存上限 64、6 秒超时与失败回退；播放页 `_PlayerBackdrop` 用 `TweenAnimationBuilder` 900ms 渐变过渡（减弱动效 0ms），封面投影追加主色柔光；无封面/加载失败回退品牌珊瑚与鼠尾草色。
- 播放页手势：封面页与歌词页左右滑切上一首/下一首（松手速度 ≥360px/s 或横向拖动 ≥88px，带阻尼跟手位移与触感，<88px 慢拖不误触）；封面页上滑展开歌词（≥56px 或速度 ≥360）、下滑收起播放页（≥48px 或速度 ≥360）；歌词页的上下拖拽保留给歌词预览；外层手势 `excludeFromSemantics: true`，保留封面与歌词的读屏语义。
- 迷你播放器封面优先使用本地缓存封面。
- 测试：新增 `test/settings_test.dart`（7 例）、`test/cover_palette_test.dart`（6 例）；`test/player_page_test.dart` 增加 4 例（快慢滑切歌与误触阈值、歌词页滑动/上滑开歌词、字号传递、无封面回退）；`test/app_flow_test.dart` 增加 2 例（设置页改字号落盘、播放页上滑展开/下滑收起）并验证主题切换落盘。`./scripts/check.sh` 全绿（207 个测试，format/analyze 0 问题）。
- 验收（2026-12-16，Android 15 模拟器 `moe35` 调试包）：
  - 《稻香 (吉他版)》播放页背景随封面变粉紫并带封面柔光；切到《稻香 (Remix摇滚版)》歌词页背景变青绿；无封面曲回退品牌色。
  - 封面上滑进入歌词、点「封面」返回后下滑收起播放页；歌词页与封面页左右滑切歌经 `adb input touchscreen swipe` 验证（切到下一首并写入本地会话）。模拟器 `input swipe` 合成的松手速度为 0，因此手势同时按拖动距离判定，真手指慢拖也能响应。
  - 设置页「歌词」卡片点「较大」后 `moe.settings.v1` 落盘为 `{"themeMode":"system","hapticsEnabled":true,"reduceMotion":false,"lyricTextSize":"large"}`。
  - 截图 `docs/screenshots/m7-android-player-ambience.png`、`m7-android-lyrics-ambience.png`、`m7-settings-lyrics.png`。
- 真机回归（iOS 16.4 / 安卓低端机 / 蓝牙设备）按 `docs/release-checklist.md` 留待发版前执行。

## M8 播放体验可控性：音质偏好、队列 2.0 与统一歌曲操作（已完成）

- 音质偏好：新增 `QualityPreference` 三档（无损优先 / 高品优先 / 标准省流）与 `qualityLabelForBitrate`、`degradeHint` 纯函数，偏好存 `moe.settings.v1`（未知值回退无损）；设置页新增「音质」三档卡片与选中说明条，切换立即落盘。
- 音源分档：QQ 官方 `resolveWithQuality` 按 `F000`/`M800`/`M500` 逐档请求，会员/下架（104003/101404）立即停止，其余失败回退无 `filename` 旧请求；酷我官方映射 `flac`/`320kmp3`/`128kmp3` 并识别 `.flac` URL，失败回退默认 `mp3`；社区解析器 vkeys 标准档只用 `4→2`（基于 vkeys 实测 8=320kbps、4≈191kbps、2 异常），无损/高品保持 `8→4→2`；海棠 lossless `flac/320/128`、high `320/128`、standard `128`；酷狗官方不暴露档位，实际音质按接口 `bitRate` 显示。
- 播放页与缓存：`PlayerState` 增加 `playbackBitrate` / `playbackPreference`，起播按当前偏好取流并记录实际码率；顶栏副标题按实际码率显示音质（离线为 `源 · 离线缓存 · 音质`），降级追加「无损不可用 / 高品不可用」；缓存写入条目码率，离线播放沿用缓存实际音质。
- 队列 2.0：`PlayerController` 新增 `playNext`、`addToQueue`、`reorderQueue`（按移除后的最终索引重排，当前曲跟随且不打断）、`clearUpcoming`、`cacheTrackOffline`。队列面板支持拖拽右侧把手排序、单曲 × 移除、头部「清空待播」与清空数量提示，副标题为「共 N 首 · 模式 · 拖动右侧把手排序」。
- 统一歌曲更多操作：新增 `TrackMoreButton` / `showTrackActionsSheet`，面板提供「下一首播放 / 喜欢（取消带撤销）/ 加入歌单（连续打开歌单选择）/ 离线缓存（按当前偏好）」，队列内额外提供「从队列移除」；已接入搜索结果、我的页云端歌单条目与播放队列。
- 测试：新增 `test/quality_preference_test.dart`（6 例）；补充设置存取与回退、QQ/酷我/社区解析器分档顺序与回退、目录偏好透传、队列 `playNext/addToQueue/reorderQueue/clearUpcoming/cacheTrackOffline` 与码率状态、队列 2.0 与更多操作面板 widget 测试、设置页音质切换落盘。`./scripts/check.sh` 全绿（227 个测试，format/analyze 0 问题）。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包）：设置页音质卡片切换并落盘；搜索页「更多」入口布局无溢出；播放《稻香》命中离线高品缓存时顶栏显示 `QQ 音乐 · 离线缓存 · 高品`；队列面板展示 44 首、清空待播、移除/更多/拖拽把手；当前曲与非当前曲的更多操作面板分别展示四宫格与「从队列移除」。
- 截图见 `docs/screenshots/m8-android-search-more.png`、`m8-android-player-quality.png`、`m8-android-queue.png`、`m8-android-track-actions.png`、`m8-android-settings-quality.png`。
- 暂未纳入 M8：真机（iOS 16.4 / 安卓低端机 / 蓝牙设备）回归仍按 `docs/release-checklist.md` 留待发版前执行；酷狗官方取流档位待有可用接口后再接。

## M9 歌词海报与情感化细节（已完成）

- 歌词海报入口：歌词页顶栏右侧新增 `Icons.auto_awesome_rounded` 星光按钮（tooltip `歌词海报`），仅在歌词就绪且非空时出现；点开底部面板 `lyric-poster-sheet`，默认带入当前播放句。
- 三种风格：奶油手账（暖奶油底、轻旋转拍立得相框与手账装饰）、夜色黑胶（暖黑渐变、黑胶唱片与封套、星光）、封面氛围（跟随封面主色/辅色与白色混合的浅色渐变、半透明卡片）；每种风格都有色卡缩略、说明与选中态，读屏语义含「海报风格：xx，已选中」。
- 3:4 高清导出：面板内 `RepaintBoundary` 预览按 360×480 设计稿等比缩放并禁用系统文字缩放；`capturePosterPng` 输出严格 1080×1440 PNG（模拟器导出文件已核对尺寸），长歌词按行数等分断行，不留下孤字；文件名规则 `萌音_<标题>_yyyyMMdd_HHmmss.png`（清理系统非法字符、标题最多 24 字），一次打开面板内保存与分享复用同一文件名。
- 选句：默认跳过歌名/词曲/编曲/制作人等标题与制作行，当前句落在制作名单上时顺延到下一句真歌词，全部为制作信息时回退原歌词；面板提供上一句/下一句与「第 x / n 句」预览，仅多于一句时显示。
- 保存与分享：Dart `PosterShareService` 经 `com.yd.kesong.music/share` 调原生；iOS `MoShare.swift` 用 `PHPhotoLibrary(addOnly)` 保存、`UIActivityViewController` 分享（`Info.plist` 增 `NSPhotoLibraryAddUsageDescription`）；Android `MoShare.kt` API≥29 用 MediaStore 写入 `Pictures/萌音`，API≤28 申请存储权限并 MediaScanner，分享走 FileProvider + `ACTION_SEND` chooser；操作状态在面板内提示（保存中/保存成功/已打开分享面板/失败原因），异步期间防重复点击。
- 情感化细节：喜欢按钮选中触发 460ms 心跳缩放（1→1.32→0.94→1）并伴随颜色/描边过渡；播放键播放中柔光更强（`AnimatedContainer`）；「减弱动效」下零时长；保存成功且开启触感时调用 `MoeHaptics.success()`。
- 测试：新增 `test/lyric_poster_test.dart`（纯函数、三风格画布、面板交互、保存/分享参数、错误路径、空歌词与单句、制作名单过滤与顺延）；`test/player_page_test.dart` 增加入口带入当前播放句与心跳/柔光动效用例。`./scripts/check.sh` 全绿（243 个测试，format/analyze 0 问题）；`flutter build ipa --release --no-codesign` 通过（验证 Swift 原生代码编译）。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包）：《稻香》歌词页点星光打开海报面板，默认选句为「对这个世界如果你有太多的抱怨」（自动跳过标题/词曲制作行），自适应高度下预览、三张风格卡、选句器、保存/分享按钮首屏完整可见；切换第二句后长句等分两行展示；保存到相册后 `/sdcard/Pictures/萌音/` 生成 PNG（实测 1080×1440、约 590KB），面板提示「海报已保存到相册」；点分享后系统 `ChooserActivity` 弹出并提示「已打开分享面板」。
- 截图见 `docs/screenshots/m9-android-lyrics.png`、`m9-android-poster-cream.png`、`m9-android-poster-midnight.png`、`m9-android-poster-cover.png`。
- 暂未纳入 M9：iOS 真机相册保存/系统分享与 Android API≤28 旧机型权限流程仍按 `docs/release-checklist.md` 留待真机回归；本机无 iOS 签名身份，新 iOS 包仍以未签名 IPA 提供，需自签安装。

## M9 修复：酷狗会员曲播放授权（已完成）

- 问题根因：Flutter 重写时漏移植旧版 Capacitor 的账号级取流链路，`KugouClient.resolve` 只走公开 `trackercdn v2` / `getSongInfo`，登录态与会员权益完全没参与取流，导致 M8、M9 的包即使登录并领取每日概念版 VIP，会员曲仍报「需要付费」（并回退到 QQ/社区解析，QQ 侧又因 vkey 风控失败）。
- 账号授权取流：新增 `KugouPlayAuth`，按旧版协议实现 `/v1/user_verify`（概念版 3116 优先、标准版 1005 兜底，用户级 auth 缓存在 `moe.playauth.v1`）→ `/v1/authorization`（单曲票据）→ `tracker/v5/url`（概念版/标准版双 profile 签名），并在取流前 `ensureDeviceRegistered` 拿正式 `dfid`。
- FM 票据：`Track` 新增 `kugouAuthTicket`（持久化到队列 JSON），账号接口解析 `tracker_info` 的 `auth/open_time/module_id`；`module_id=52` 自动走 FM 身份（3116/11621/11621），不再丢弃票据。
- 回退与容错：登录状态下会员曲先走账号授权，免费曲先走带 token 的 `trackercdn v2`；失败依次退到带 token 的 `trackercdn`、官方 `/v5/url`、`getSongInfo`。识别 `20017/20018`/「登录信息失效」后调用 `refresh` 续期一次、清缓存并重试；缓存 user auth 被拒时自动换新重试。未登录提示改为「登录酷狗账号后可以播放」。
- 缓存清理：登录、退出、token 续期换新时清理 `moe.playauth.v1`。
- 测试：新增 `test/kugou_vip_test.dart` 10 个用例（授权链参数与签名、缓存复用/失效换新、免费曲优先、失败回退、`v5/url` 兜底、未登录提示、登录续期、FM 票据、票据持久化）；`./scripts/check.sh` 全绿（253 个测试，format/analyze 0 问题）。
- 实测（2026-12-17，Android 15 模拟器，概念版 VIP 账号）：搜索《晴天》点击周杰伦版，播放页显示「正在播放 · 酷狗 · 标准」，进度推进到 0:06/4:29，`moe.playauth.v1` 授权缓存已生成，`files/moe-audio` 生成约 4.3MB 完整 mp3 离线缓存，截图 `docs/screenshots/m9-android-vip-play.png`；随后打开私人 FM 智能红心，成功播放《宽心 · 田园》并推进到 0:14/2:51，FM 票据路径同时验证通过，截图 `docs/screenshots/m9-android-fm-play.png`。
- iOS 仍以未签名 IPA 交付（本机无签名身份），需自签安装；iOS 真机账号登录 + 会员曲播放待真机实测确认。

## M10 信息架构重构与酷狗会员无损取流（已完成）

- 会员音质（高品至无损）：酷狗同一首歌的 128k / 320k / 无损是不同文件哈希（搜索接口 `SQFileHash` / `HQFileHash`，FM 与推荐接口 `hash_flac` / `hash_320`），此前只用 `FileHash` 请求 flac/320，服务端只能降级返回 128k。现在 `Track` 持久化 `kugouHqHash` / `kugouSqHash`，`KugouClient` 按音质档位切换哈希，并按哈希重新申请单曲播放票据；概念版 3116 与标准版 1005 两套身份在每档都参与尝试，同档位拿到最高档结果后不再重复请求另一身份。
- 缓存升级：当前音质偏好高于缓存码率时先在线尝试更高音质（如高品缓存升级到无损），失败再回退缓存；缓存条目码率统一按 `bitrate ?? kbps * 1000` 读取。
- 搜索发现信息架构：底部 Tab 改为「发现」；首页只保留「听点什么」发现内容，不再常驻平台筛选、最近搜索、试试搜。点击搜索框才进入聚焦搜索态（收起品牌头、显示取消按钮、全部/酷狗/QQ/酷我筛选、最近搜索与试试搜），点取消恢复发现页。发现页改为 2+1 Bento 卡片（每日推荐 / 私人 FM 并排，账号歌单通栏），不再横向裁切入口。
- 我的页去重：移除与发现页重复的每日推荐 / 私人 FM 入口，以及底部重复设置区与设计系统预览入口（顶部齿轮仍可进设置）；未登录时在发现页点每日推荐 / 私人 FM 会先拉起登录。
- 测试：新增酷狗多音质哈希取流、FM 曲库映射持久化复用、快速连切上报防抖、账号喜欢/歌单读写与失败回滚、旧本地库迁移清理、冷启动喜欢缓存兜底淘汰、播放页登录引导与账号歌单交互等用例；`./scripts/check.sh` 全绿（270 个测试，format/analyze 0 问题）。期间修复搜索态收起品牌头时列表子项错位导致搜索框被重建、输入未触发搜索的问题（改为固定列表槽位 + `AnimatedSize` 平滑收起）。
- 私人 FM 推荐纠正：酷狗官方 `personal_recommend` 首批只返回 5 首，之后每次切歌用 `action=play` 回传上一首 hash / songid / 播放秒数与 `remain_songcnt`，余量不足 4 首时才补下一批 5 首。此前为把队列凑满 30 首，用队列歌手去酷狗搜索补歌（`_localFill`），种子歌手为「MJ」时会搜出大量名为 MJ 的不同歌手歌曲，也会让某一位歌手的歌刷屏；现已彻底移除本地搜索补歌，并修复开播替换队列时把旧曲误当上一首回传的问题。实测小众 FM 首批 5 首风格分散（熙宝、一只白羊、Lancelot_兰斯洛、阿悠悠、薛之谦/张靓颖），切一首后官方补齐到 10 首。
- 私人 FM 播放兼容：M10 为对齐 App 请求在授权取流里加了 `need_ogg=1`，FM 标准票据会返回 Ogg Vorbis（`ext=ogg bit=94000`），iOS AVPlayer 不支持该格式，于是出现「诊断全成功但 Cannot Open」。现已移除 `need_ogg` 请求，并在取流层拒绝 `.ogg` / `.opus` 地址回退 mp3 / flac；实测 FM 票据返回 `ext=mp3 bit=128000`，播放页正常计时播放。新增 FM 票据 OGG 回退测试与 FM 控制器官方补歌测试。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包，酷狗概念版 VIP）：`Set Fire to the Rain` 在无损偏好下返回 `ext=flac / bitRate=969000`，播放页顶栏显示「酷狗 · 无损」；`When We Were Young` 高品偏好返回 `320k mp3`，无损偏好返回 flac，低档缓存可在线升级；发现、搜索态、结果页与播放页截图见 `docs/screenshots/m10-android-discover.png`、`m10-android-search.png`、`m10-android-results.png`、`m10-android-lossless.png`、`m10-android-fm.png`、`m10-android-fm-lossless.png`。
- 私人 FM 会员曲高品至无损：FM 响应里的 `mixsongid` 只是 FM 专属 ID，普通账号授权不认，直接拿 `hash_flac` / `hash_320` 去申请会失败；现在高品/无损偏好下先用 FM 曲目的 128 / 高品 / 无损哈希回查酷狗官方曲库，按哈希精确命中同一版本并换成正式 `Audioid`（如《霸王别姬》从 FM 的 794064241 对齐到 493750243），再走账号授权拿高音质票据。模拟器实测 FM 会员曲《霸王别姬》在无损偏好下显示「酷狗 · 无损」并正常播放，截图 `docs/screenshots/m10-android-fm-lossless.png`；回查不到同一版本时自动回退 FM 标准票据，不影响播放。新增 FM 曲库对齐授权回归测试。
- 私人 FM 风控防护：FM 曲目正式 ID 映射持久化到本机 `moe.fm.catalog.v1`（30 天 TTL，内存 miss 防重复搜索），换新客户端实例也复用已有映射，不再每首歌都回查官方搜索；切歌上报 `action=play` 改为 2.5 秒防抖合并，快速连切只回传最后一首，余量不足触发补批前立即冲刷，切换会话后的旧响应按 generation 丢弃。
- 账号歌单与收藏成为唯一体系：删除本地收藏页、本地歌单页、`LocalPlaylist` 与 `/favorites`、`/local-playlist/:id` 路由；`LibraryController` 只保留最近播放，旧版本地库 JSON 的收藏/歌单字段自动忽略并在下次保存时清理。`CloudLibraryController` 新增账号「我喜欢」加载与缓存（`mo.cloud.liked.v1`）、红心切换 `toggleLike`（酷狗曲目按哈希、跨源按清洗后歌名/歌手匹配，写酷狗「我喜欢」，失败回滚不虚标并给中文错误）、加入账号歌单 `addTrackToPlaylist`（先查重再写入并更新数量）、新建账号歌单 `createPlaylist`（排在「我喜欢」之后并持久化）。
- 我的页与交互重构：账号卡之后直接是「我喜欢」Hero 卡（显示账号收藏数量、酷狗账号同步标识，整卡进详情、播放按钮直接开播）→ 账号歌单 2 列网格（我的/收藏分组标识，支持新建）→ 最近播放/离线缓存；未登录时账号歌单区与喜欢卡先引导登录。播放页与歌曲更多操作的红心改为账号收藏，未登录先拉起登录弹层；歌曲更多操作的歌单选择弹层改为账号歌单并支持当场新建。发现页快捷入口同步改称「账号歌单」。离线缓存淘汰优先保留账号喜欢，冷启动时先读本机喜欢缓存兜底，避免账号喜欢尚在加载时误删。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包，真实账号「益达」概念版 VIP）：我的页显示概念版 VIP、我喜欢 4 首与酷狗账号同步标识、账号歌单 2 张网格，发现页展示「账号歌单 / 同步酷狗歌单与我喜欢」，截图 `docs/screenshots/m10-android-library-account.png`、`m10-android-discover.png`。点「我喜欢」卡播放按钮直接开播账号收藏首曲《失控》（媒体会话进入 PLAYING 且进度推进）；在私人 FM 播放页 1 秒内连点 4 次下一首，队列由 5 首补到 10 首，最终曲目经换源回退后正常播放、进度推进，未出现卡死或重复上报异常。
- 暂未纳入 M10：iOS 仍以未签名 IPA 交付（本机无签名身份），需自签安装；Android/iOS 真机回归由用户实机验证。

## M11 「不喜欢」与蓝牙歌词回归修复（已完成）

- 不喜欢（本地 + 酷狗官方内容黑名单）：本地持久化 `mo.dislike.v1`（`{ref,title,artist,at,mixsongid,synced}`，上限 500 首按时间倒序裁剪）；跨源匹配抽到 `song_match.dart`（去括号备注、歌手包含、小写归一）。登录酷狗账号后同步官方「内容黑名单」：写接口 `POST https://relationuser.kugou.com/v1/edit_list_items`（`source=3`、`label=song`、`items=[{k: hash 小写, v: {"n":"歌手 - 歌名","m":mixsongid,"t":秒}}]`、`action=add|delete`、`p=RSA(JSON{clienttime,token})`、`Cookie: token=..; userid=..`、`KG-TID: 473`），**并且查询参数必须同时带 `token`/`userid`**（对照 KuGouMusicApi 默认参数集发现；缺失时官方返回「操作成功」却不落库）；读接口 `POST /v2/get_list_items` 分页。官方写入失败抛错且不改本地状态；未登录只在本机生效并提示登录后会同步。
- 控制器与联动 `DislikeController`：喜欢互斥（已喜欢先取消喜欢）；跨源曲目先搜酷狗同款匹配 hash 再写官方，匹配不到则本地生效并提示「仅在本机生效」；`undislike/clearAll` 登录时先删官方再改本地；建控制器/手动刷新 `refreshFromAccount` 拉官方列表：官方为准（synced 本地条目官方已无的丢弃），拉取期间本地发生改动时保留刚写入的条目避免旧快照覆盖（竞态修复），未同步本地条目有 hash 的批量补传。`PlayerController.dismissTrack` 按播放模式切下一首（随机 / 顺序不回绕 / 循环回绕）并清掉队列同款；`FmController.onTrackDisliked` 个人频道发 `action=garbage` 反馈并过滤后续补歌；每日推荐展示层隐藏不喜欢的歌并提示「已隐藏 N 首不喜欢的歌 · 管理」，全隐藏时给空态。
- 入口与恢复管理：播放页操作栏新增「不喜欢」图标药丸（已不喜欢时高亮，可再点恢复）；歌曲更多操作面板底部「不喜欢这首歌 / 取消不喜欢，恢复推荐」；标记后 SnackBar 可「撤销」（撤销时若原本喜欢会恢复喜欢）；设置页「推荐」分区新增「不喜欢的歌」入口 → `/dislikes` 管理页（列表、逐条恢复推荐、清空二次确认、空态、同步失败重试）。
- 蓝牙歌词回归修复：根因是 `_loadAndPlay` 先发歌词请求再 `await resolve` 取流，M10 多档取流变慢后歌词几乎总是先回来，`_syncLyricToNative()` 在 `_engine.load` 之前执行，而原生 `loadTrack` 会清空 `lyricRows / lyricLine`，之后没人重新下发 → 蓝牙 / 手表只显示歌名。现在 `await lyricFuture` 后在 token 未过期时重新 `_syncLyricToNative()`。
- 测试：新增 `test/dislike_test.dart` 23 例（条目模型与跨源匹配、官方接口请求体 / 查询参数 / 分页 / 错误、控制器未登录 / 已登录 / 回滚 / 互斥 / 清空 / 合并 / 失败重试 / 拉取竞态）；`player_controller_test.dart` 增加 `dismissTrack` 5 例与蓝牙歌词回归 1 例；`account_test.dart` FM `garbage` 2 例；`player_page_test.dart` 2 例；`account_ui_test.dart` 2 例；`library_ui_test.dart` 1 例。`./scripts/check.sh` 全绿（306 个测试，format / analyze 0 问题）。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包，真实账号「益达」概念版 VIP）：播放页点「不喜欢」药丸切到下一首并提示「已标为不喜欢，会少推类似的歌」+ 撤销；队列页「⋯」面板底部显示「不喜欢这首歌 · 少推类似的」，点后队列 33→32 并移除同款；重启 App 后官方 `/v2/get_list_items` 返回新增条目（《一眼清澈》范倪Liu），本地与官方均为 2 首；在「不喜欢的歌」页恢复推荐后官方 `delete` 成功，重启后仅剩账号原有 1 首（测试条目已清回原状，净变化 0）；清空二次确认弹窗正常。截图见 `docs/screenshots/m11-android-player.png`、`m11-android-dislike-snack.png`、`m11-android-actions-sheet.png`、`m11-android-settings-dislikes.png`、`m11-android-dislikes.png`、`m11-android-clear-dialog.png`。
- 暂未纳入 M11：蓝牙设备 / 手表的歌词显示需真机验证（模拟器无蓝牙）；iOS 仍以未签名 IPA 交付。

## M11 修复：私人 FM 会员曲取流与错歌（已完成）

- 根因：`_trackFromSearchItem` 把酷狗 `complexsearch` 搜索结果里的 `Audioid` 当成 `album_audio_id`，但 `Audioid` 实为 `Scid`（可能是另一首歌的 ID；如《如果月亮会写诗》余又 `Audioid=291546170` 对应俄文歌，真正的 `album_audio_id` 是 `MixSongID=567098940`）。M10 为 FM 高品/无损做的「回查搜索对齐曲库 ID」于是把 FM 的 `mixsongid` 换成错误数字，授权/取流请求的 `album_audio_id` 与实际 `hash` 不一致：有时服务端按错误 ID 放出另一首歌（播放页显示 A、实际播 B，且会被离线缓存成「已离线·高品」），有时授权/取流被拒（`授权取流（FM票据）: status=2`、`trackercdn v2+token: 2`、`getSongInfo: 需要付费` 整链失败）。
- 修复：① 搜索结果曲目 `cloudAudioId` 改取 `MixSongID`（`_firstPositiveInt([MixSongID, MixSongId, mixsongid, ID, AlbumAudioID, Audioid])`，`Audioid` 仅作最后兜底）；② FM 曲库对齐映射键升级为 `moe.fm.catalog.v2`，作废设备上旧版本持久化的错误映射；③ 对齐后的高品/无损全程失败时，回退用原始 FM 曲目（原始 `mixsongid` + FM 票据）再试一次，至少保证标准音质可播；④ 离线缓存条目新增 `rv` 解析版本（`kCacheResolveRev = 2`），启动时作废没有 `rv`、来自酷狗且码率 ≥192k 的旧条目（清理此前错歌/错 ID 留下的高品与无损缓存），新缓存写入带 `rv`。
- 测试：`test/kugou_vip_test.dart` 新增「搜索结果 ID 取 MixSongID 而非 Audioid」「FM 对齐后取不到流回退原始 FM 曲目」，并更新 FM 对齐 fixture；`test/cache_test.dart` 新增「旧版无 rv 的酷狗高品/无损缓存启动作废并删文件，标准音质与其他源保留」。`./scripts/check.sh` 全绿（309 个测试，format / analyze 0 问题）。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包，真实账号「益达」概念版 VIP）：私人 FM 连续切歌《追赶风的云》《像雾》《车窗上的雾》《手心的温度》《一万零一次日落》等，播放页标题/歌手/封面与实际播放一致，不再出现整链失败；FM 会员曲经 FM 标准票据可播（128k），截图 `docs/screenshots/m11-fix-android-fm-standard.png`。
- 已知限制（非本次引入，全部酷狗会员曲一致）：账号的 VIP 是「概念版 VIP（赠送）」，权益挂在概念版 appid 3116 身份上，而当前登录态是标准版 1005 的 token，`/v1/user_verify` 用 3116 校验返回 `35005 token invalid`，因此授权票据均来自标准版身份，会员曲的高品（320k）/无损在 `tracker/v5/url` 被拒 `status=2`，顶栏如实显示「无损不可用」并降到 128k 播放。要解除需接入概念版身份的登录/令牌（待评估）。


## M11 修订：账号与取流全站切到酷狗概念版身份（已完成）

- 背景：账号 VIP 是「概念版 VIP（赠送）」，权益挂在概念版 appid 3116 上；旧版用原版酷狗（1005）token 登录，`/v1/user_verify` 用 3116 校验总被拒 `35005 token invalid`，账号歌单/FM/会员曲高品无损都受限。用户拍板：以后一律以酷狗概念版为准。
- 账号身份：`kugou_account_api.dart` 改用概念版 appid 3116、clientver 11440、概念版盐（`LnT6xpN3khm36zse0QzvmgTZ3waWdRSA`）、概念版 UA `Android16-1070-11440-130-0-LOGIN-wifi`；短信登录改为概念版 lite 体（`t1/t2` 用 lite T1/T2 密钥加密、带 `dfid/dev/gitversion`、无 `t3`）；扫码 `qrcode_txt` 用 3116；令牌续期 `login_by_token` 带 `dev`、`t1/t2` 与 p3 均用 lite 密钥；`signParamsKey` 默认概念版；`isAuthDeadText` 识别 `35005` / `token invalid`。
- 旧登录态处理：`AccountRepository` 新增登录身份标记 `moe.login.identity.v1=concept`；`restore()` 发现已登录但没有该标记（旧标准版 token）→ 清会话、清 `moe.playauth.v1` 与元信息，要求用户用概念版重新登录。标准版 token 实测无法用 lite `login_by_token` 续成概念版 token（返回 20018），必须重登。
- 账号接口：`fetchCloudPlaylists` 去掉「标准版尝试 + 概念版兜底」，只发概念版签名请求；`_youthRequest`（会员领取等）只保留概念版档。
- 播放授权与取流：`kugou_play_auth.dart` 授权档只剩概念版两条 `{3116, 11621}` / `{3116, 11440}`；`kugou_client.dart` 删除标准版 `tracker/v5/url` profile 与 `trackercdn v2` 的 `20489`，统一 3116 + 概念版参数（pid 411 / page 967177915 / ppage / 概念版 keySalt 与签名盐）。
- 登录弹层：移除「用酷狗官方网页登录」入口及 `_webLogin`，提示改用酷狗概念版 App 扫码或短信登录；`loginWithOfficialWeb` 公开方法暂留但无 UI 入口。
- 测试：`account_test.dart` 新增概念版短信登录请求体（t1/t2 可解、无 t3、lite key/签名）、概念版令牌续期（p3 用 lite 密钥可解、带 dev）、旧标准版会话升级后清空、带标记会话保留、`35005/token invalid` 判失效；`kugou_vip_test.dart` 新增「授权只走概念版（首档被拒换 3116 另一档，不碰 1005）」；更新云歌单/登录弹层断言。`./scripts/check.sh` 全绿（314 个测试，format / analyze 0 问题）。
- 未实测（需真机人工完成）：概念版短信验证码 / 扫码登录本身需要用户手机与腾讯人机验证或概念版 App 扫码，模拟器只做了协议对照与单测；扫码建议用酷狗概念版 App。

## M11 修订 2：概念版手机号登录修复与登录弹层 UI（已完成）

- 手机号登录失败根因：概念版身份下登录 `pk`、续期 `pk`、风控 `v4/verify_user_info` 的 `pk`、设备注册 `p`、`get_my_info` 的 `p`、内容黑名单 `p` 仍用原版酷狗标准版 RSA 公钥加密，概念版服务端解不开，登录只返回无文案的失败被兜底成「验证码可能过期」。`account_crypto.dart` 模数换成概念版公钥 `rsaLiteModulusHex`（从 KuGouMusicApi `publicLiteRasKey` 的 DER 解析），全部接口统一走它。
- 实测验证：用真实接口发 `login_by_verifycode`（错误验证码探测）从之前的无文案失败变为 `errcode=20020`（验证码失效），说明签名/加密/参数已被服务端接受；`createQr` / `pollQr` 也实测返回 key 与 waiting。登录失败时会把服务端 `error` / `errmsg` / `errcode` 带出来，不再一律提示过期。
- 登录弹层 UI：`showLoginSheet` / `showRiskVerifySheet` 加 `useRootNavigator: true`，弹层盖在迷你播放条与底部导航之上，不再被挡；删掉弹层外层重复渲染的 `_smsError`（之前表单内外各一份）；手机号/验证码输入仅在「按钮可用状态变化」时 `setState`（不再每字符重建整页），包一层 `AnimatedSize` 平滑高度变化，输入框关闭自动更正与联想并缩小 `scrollPadding`，解决输入验证码时闪屏/跳动；风控验证码输入同样处理。
- 测试：`account_test.dart` 固定概念版公钥密文断言、概念版短信登录 `pk` 密文断言、登录失败错误码文案；`account_ui_test.dart` 新增「登录失败提示只显示一份，继续改验证码不抖动」。`./scripts/check.sh` 全绿（316 个测试，format / analyze 0 问题）。
- 待真机确认：需用户在 iPhone 上用新验证码再登录一次（协议层已用真实接口验证到验证码校验一步）。

## M12：主题风格可选——奶油烘焙 / 琉璃果冻（已完成）

- 背景：方案 A「奶油烘焙」与方案 B「琉璃果冻」（去紫后的青提汽水版）定稿后确定两套都要、做成主题风格可选，默认奶油烘焙，设置页切换即时生效并写入本地。
- 令牌（`lib/app/theme/tokens.dart`）：新增枚举 `MoeThemeStyle { cream('奶油烘焙'), jelly('琉璃果冻') }` 与 `fromName`（未知/缺失回退 cream）；`MoeColors` 新增 `style / accent2 / glassLine / glassShine / meshA / meshB / meshC` 与 `isJelly`，静态色板 `MoeColors.jellyLight`（青提汽水：bg `#F4FBF8`、accent `#087868` 等）与 `MoeColors.jellyDark`（午夜青提：bg `#0D2226`、accent `#5BDCC4` 等），`MoeColors.forTheme(style, brightness)` 分发，`light/dark` 保持奶油烘焙；`surfaceAt` / `surfaceOver` 处理琉璃果冻自带的半透明表面，深色下不会把玻璃卡片叠成灰白。
- 主题与设置：`buildMoeTheme` 支持 `style` 参数，新增 `moeThemeFor(style, brightness)`，`moeLightTheme/moeDarkTheme` 仍为奶油烘焙；`AppSettings` 新增 `themeStyle`（JSON 键 `themeStyle`，旧数据/未知值回退 cream）并落盘 `moe.settings.v1`；`main.dart` 首帧预读 800ms 超时时把未完成的读取交给 `initialAppSettingsLoadProvider`，`MoeApp` 在首帧后 `adoptLoaded` 补挂本地设置（用户已手动改过则不覆盖），慢设备冷启动也不会丢皮肤。
- 设置页与设计页：`settings_page.dart` body 改用 `MoeBackground`；「外观」拆成「主题风格」双列卡片（每套显示浅+深预览、选中描边与勾选、说明）与「明暗模式」（三档预览按当前主题风格实时取色，副标题显示「当前是『X』」）；设计系统页标语随风格切换。
- 全站皮肤：`MoeBackground` 琉璃果冻为底色 + 蜜桃/薄荷/天蓝三颗柔光色团；`MoeCard` 玻璃渐变 + 亮边 + 柔光落影；`MoePrimaryButton / MoeGhostButton / MoeBottomNav / MoePillChip / MoeIconButton / MoeSearchField / MoeSkeleton` 按风格取色；播放页操作药丸、库页/缓存页/搜索页/登录弹层/歌词海报的半透明表面统一改走 `surfaceAt`，库页/缓存渐变走 `surfaceOver`，空态插画在琉璃果冻下改青提色晕。
- 测试：`test/design_tokens_test.dart` 对比度循环扩到 4 套色板，新增两风格挂载/默认奶油/玻璃令牌齐全/`surfaceAt` 与 `surfaceOver` 深色不洗白；`test/settings_test.dart` 覆盖 `themeStyle` 还原、旧数据与未知值回退、`setThemeStyle` 落盘、迟到补挂不覆盖用户修改；`test/app_flow_test.dart` 覆盖设置页切琉璃果冻立即换肤、浅深叠加、切回奶油保持深色并落盘、预读超时后补挂本地皮肤。`./scripts/check.sh` 全绿（322 个测试，format / analyze 0 问题）。
- 验收（2026-12-17，Android 15 模拟器 `moe35` 调试包，启动加 `--ez enable-impeller false` 走 Skia/GL）：设置页切奶油烘焙 / 琉璃果冻 × 浅色 / 深色均立即换肤，强制停止后重启两套风格都能从本地读出并保持；截图 `docs/screenshots/m12-theme-cream-discover.png`、`m12-theme-cream-settings.png`、`m12-theme-jelly-light-discover.png`、`m12-theme-jelly-light-settings.png`、`m12-theme-jelly-light-player.png`、`m12-theme-jelly-dark-discover.png`、`m12-theme-jelly-dark-settings.png`、`m12-theme-jelly-dark-player.png`、`m12-theme-jelly-dark-library.png`。期间修复：深色琉璃果冻下播放页药丸/库页卡片把半透明 surface 再乘透明度导致灰白；空态插画泥褐色；首帧预读超时后本地设置被静默丢弃（重启回奶油烘焙）。
- 备注：本轮模拟器里账号登录态已失效，未重走二维码/短信登录（主题切换不涉及账号与取流接口，播放页用之前缓存的《世界之旅》展示）。App 图标与原生启动页仍为原奶油图标，未随主题风格切换。


## M13：设计稿完整落地——酥酥、新图标与页面布局（已完成）

- 素材与图标：从方案 A/B 原图生成 420px 透明 PNG，`assets/mascot/cream/*` 与 `assets/mascot/jelly/*` 各七种姿态（hero/sleep/search/sun/radio/heart/sad）；应用内图标 `assets/branding/app_icon.png`（奶油）/`app_icon_jelly.png`（青提），同步到 iOS `AppIcon.appiconset`、`LaunchImage.imageset`、Android `mipmap-*` 与 `drawable-nodpi/moe_splash_icon.png`、`docs/branding` 母版，Android `moe_icon_bg` 改 `#F6EDE2`。
- 通用组件：`lib/core/widgets/moe_mascot.dart` 新增 `MoeMascotPose`、`MoeMascot`（按 `colors.isJelly` 取素材；呼吸动画受 `reduceMotion` 与 `kDebugMode` 控制，测试/调试不常驻，release 正常呼吸）、`MoeMascotTip`；`MoeLogoMark` 随皮肤切换两枚新图标，`MoeStateView` 新增可选 `mascot` 参数。
- 发现与搜索：品牌头「可颂/自己搜，自己听」，琉璃果冻改为按小时问候（`moeGreetingForHour`）的「夜深了/早上好/中午好/下午好/晚上好，昵称」+「想听点什么？」；Bento 每日推荐/私人 FM 卡片右下角探头 `sun`/`radio`（缩小并预留文字区不压文案）；新增「接着听」横向渐变封面卡（读最近播放，最多 6 张，点击直接起播并进播放页）；新增酥酥提示气泡，无最近播放时引导聚焦搜索，有最近播放时点按播第一首；搜索聚焦态底部搜索酥酥、搜索无结果/错误用 `search`/`sad`。
- 播放与 FM：奶油保持圆角方封面 + 烤色底边播放键；琉璃果冻改圆形玻璃唱片（玻璃环 + 圆形封面 + 歌词药丸）、渐变进度条 `[accent, accent2]` 与果冻播放键；私人 FM 头部改 190 高玻璃环电台酥酥舞台（`radio` 姿态、左侧提示胶囊、底部注明选台与开播分离）。
- 我的、每日与其余接入：登录后「我喜欢」Hero 改深色渐变 + 反白文字（果冻 `[accent, accent2]`）；未登录邀请卡使用 `sun` 酥酥；每日推荐促销横幅改渐变卡 + 右侧 `sun` 酥酥；登录弹层头部 `heart` 酥酥与二维码贴可颂图标；设置页底部 `heart` 酥酥 + 玻璃气泡落款；最近播放/离线缓存/不喜欢/云歌单/歌曲面板空态与错误态分别接入 `sleep`/`sad`/`sun` 等姿态。
- 测试：新增 `test/mascot_test.dart`（两套皮肤 14 张酥酥素材与两枚图标打包校验、按皮肤切素材、双 logo 切换、`MoeStateView` 传/不传 `mascot`、问候语 10 个边界）；`test/app_flow_test.dart` 新增发现页酥酥与琉璃问候头切换、预置最近播放后出现「接着听」并点封面卡起播。`./scripts/check.sh` 全绿（329 个测试，format / analyze 0 问题）。
- 验收（2026-12-18，Android 15 模拟器 `moe35` 调试包，启动加 `--ez enable-impeller false`，真实账号「益达」概念版 VIP）：奶油浅色/深色与琉璃浅色/深色发现页、奶油/琉璃播放页与私人 FM、琉璃每日推荐/我的/设置、搜索聚焦酥酥均实机截图核对；截图 `docs/screenshots/m13-cream-discover.png`、`m13-cream-player.png`、`m13-cream-fm.png`、`m13-cream-dark-discover.png`、`m13-jelly-discover.png`、`m13-jelly-player.png`、`m13-jelly-fm.png`、`m13-jelly-library.png`、`m13-jelly-daily.png`、`m13-jelly-settings.png`、`m13-jelly-search-idle.png`、`m13-jelly-dark-discover.png`。期间修复发现页 Bento 酥酥过大压住副标题（缩小探头并给文字区预留右侧空间）。
- 备注：安装器图标固定为奶油版「可颂唱片 2.0」，应用内 Logo 随主题切换（若安装器图标也要跟主题变需走 iOS alternate icons，未做）；iOS 未签名 IPA 交付，真机回归待做。


## M13 修订：酥酥尺寸、导航选中态、主题预览与歌单封面（已完成）

- 酥酥放大与压字可读：发现页 Bento 卡片酥酥由 60 放大到 82，保持从右下角探头并置于文字下层；标题与副标题改用更亮的 `colors.ink`、加重字重并加背景色柔光描边（`Shadow` 光晕），即使压到酥酥也能看清；搜索聚焦态酥酥 112→126，提示气泡默认酥酥 46→54，登录弹层抱心酥酥 66→78。
- 底部导航：`MoeBottomNav` 选中胶囊之前只包住图标和文字、呈细长一条；`_NavButton` 改为 `SizedBox.expand` + 居中布局，选中渐变胶囊撑满整格高度（52），未选中项同整格可点。
- 主题风格预览：设置页主题选择卡由左右半块色块改为迷你场景预览——奶油烘焙画暖色底 + 圆角方封面卡片 + 探头酥酥 + 白色导航；琉璃果冻画青提光晕 + 玻璃环唱片/电台酥酥 + 渐变进度条与果冻播放键 + 玻璃导航；卡片高度 96→122，仍保留右上角选中勾。
- 歌单封面：新增 `lib/core/widgets/moe_playlist_cover.dart`（`MoePlaylistCover`），远端封面为空或加载失败时按歌单名哈希生成渐变底色 + 唱片圆弧纹路 + 音符/心形图标 + 首字水印；接入我的页账号歌单网格与「加入歌单」面板行，喜欢歌单固定使用心形暖色封面。
- 测试：新增 `test/polish_test.dart`（底部导航选中胶囊高度与渐变、歌单封面兜底与空格名处理）；`test/app_flow_test.dart` 新增「主题选择卡分别渲染奶油/琉璃场景且视觉素材对应皮肤」。`./scripts/check.sh` 全绿（332 个测试，format / analyze 0 问题）。
- 验收（2026-12-18，Android 15 模拟器 `moe35` 调试包）：琉璃深色 / 奶油浅色发现页（酥酥放大、文字仍清晰、导航胶囊撑满）、两套主题预览卡、琉璃深色我的页渐变歌单封面；截图 `docs/screenshots/m13-cream-discover.png`、`m13-theme-previews.png`、`m13-theme-previews-cream.png`、`m13-jelly-library-covers.png`。


## M13.2 修订：播放键、接着听封面、歌单封面与排序、酥酥动效（已完成）

- 播放键错位：播放页 `_ControlsRow` 圆形播放键的 `Stack` 之前未撑满 76×76，配合 `alignment: center` 被压缩成 38×38，导致琉璃主题高光药丸按 38 宽坐标系跑到三角正上方、`play_arrow` 字形本身视觉偏右上。现将 `Stack` 包进 76×76 `SizedBox`，高光缩小并移到左上（`top 9 / left 14 / 18×5.5`），播放三角用 `Transform.translate(Offset(-1.5, 2.5))` 视觉居中；暂停图标对称不补偿。
- 「接着听」封面：`search_page.dart` `_RecentCoverCard` 使用 `MoeCoverArt` 展示真实封面并优先取离线缓存封面（128→108 方图，列表高度 132→156），保留歌名/歌手文字与点击起播。
- 歌单封面取第一首歌：`CloudLibraryController` 在 `loadPlaylists` 后逐个歌单拉取曲目（`fetchPlaylistTracks` / `loadLiked` 也回写），按收藏顺序取第一首歌的 `cover` 写回 `CloudPlaylist.cover` 并持久化 `mo.cloud.lists.v1`；加歌到歌单后新歌成为最新，封面同步为新歌封面；取消喜欢/移出后按剩余第一首更新或清空。「我喜欢」Hero 左侧图标块改用第一首喜欢歌曲封面（失败回退心形）。
- 云歌单排序：`Track` 新增 `addedAt`（云端 `collecttime`，秒，兼容毫秒自动折算；JSON 读写与 `copyWith` 同步），`kugou_account_api._mapCloudRow` 解析收藏时间；新增 `CloudPlaylistSort`（收藏顺序 / 歌名 / 歌手 / 时长）与稳定排序 `sortCloudPlaylistTracks`，默认按 `addedAt` 倒序（缺时间保持原顺序），时长排序缺时长垫底；`loadLiked`、`fetchPlaylistTracks` 与歌单详情页统一使用该顺序；详情页顶部静态说明换成「排序：X」药丸，点开底部面板选择，替换原有静态文案。
- 酥酥会动：`MoeMascot` 动效由仅在 release 播放改为只在 Widget 测试绑定下停住（`MoeMascotMotion.isTestBinding`），真机 debug/release 与模拟器均持续播放，仍遵守「减弱动效」；动作由 1.6px 微呼吸升级为按姿态区分的上下轻弹（最大约 4.4px）、左右轻摆（±2–3°）、非等比缩放呼吸（1→1.04–1.075），打盹最轻、抱心最快，发现页 Bento 卡片上的酥酥也放开动效。
- 测试：`test/library_test.dart` 新增排序规则（倒序/稳定/缺时长垫底）、第一首封面解析与持久化、加歌/取消喜欢后封面联动；`test/account_test.dart` 断言 `collecttime` 解析为 `addedAt`；`test/library_ui_test.dart` / `test/account_ui_test.dart` 适配排序药丸并验证打开排序面板切换；`test/mascot_test.dart` 校验动效幅度与测试环境停住。`./scripts/check.sh` 全绿（336 个测试，format / analyze 0 问题）。
- 验收（2026-12-18，Android 15 模拟器 `moe35` 调试包，真实账号「益达」概念版 VIP）：奶油/琉璃播放键实机截图核对并像素测量三角中心与圆心偏差 ≤0.5px；发现页「接着听」显示真实专辑封面；我的页「我喜欢」Hero 与 90 首歌单卡片显示首曲封面；歌单详情默认最新收藏在最上（Superstar 首曲与封面一致），切「歌名」按 A→Z 重排；发现页连续两帧对比 Bento 酥酥有持续位移动画。截图 `docs/screenshots/m13.2-cream-discover-covers.png`、`m13.2-cream-player.png`、`m13.2-jelly-player.png`、`m13.2-jelly-library-covers.png`、`m13.2-playlist-sort.png`、`m13.2-sort-sheet.png`。

## M14：App 内整包更新（已完成）

- 方案确定：不做增量更新，iOS 与 Android 都走「App 内检查新版 → 下载完整安装包 → 覆盖安装、无需卸载重装并保留本地数据」。iOS 下载 IPA 后弹出系统分享面板交给 TrollStore（或轻松签等签名工具）安装；Android 下载 APK 后调起系统安装器覆盖安装。版本信息与安装包托管地址暂不写死，先通过编译期 `MOE_UPDATE_MANIFEST_URL`（或改 `update_config.dart` 默认值）配置，未配置时设置页明确提示「更新服务还没配置」。
- 版本与清单：新增 `lib/core/app_info.dart`（`AppVersion`、版本号归一化与比较、`isRemoteVersionNewer`：先比版本名，同名再比 build；当前版本从原生读取，异常回退 `2.0.0 / 1`）、`lib/features/update/update_manifest.dart`（清单解析、必填校验、至少一个平台包、`sha256` / `size` / 安全文件名校验、`UpdateHistoryEntry`）。主面板只显示最新版本 `notes`，旧版本说明统一放进「查看更新历史」；详细格式见 `docs/update-manifest.md`。
- 网络与控制器：`update_network.dart` 基于 `dart:io HttpClient` 查清单、带进度下载、取消与超时处理，不新增第三方依赖；`update_controller.dart` 用 `UpdatePhase`（idle / unconfigured / checking / upToDate / available / downloading / downloaded / error）管理状态，下载后校验 SHA-256 与大小，失败或取消删除临时包；下载完成自动安装/分享，Android 缺安装权限返回后支持「重试安装」，已下载文件丢失时提示重新下载；`update_sheet.dart` 实现设置页更新弹层（检查中、未配置、已最新、错误重试、发现新版、下载进度/取消、安装包已准备、iOS 分享到 TrollStore、Android 权限引导与重试安装、更新历史弹窗）；`settings_page.dart` 关于区版本号改读原生包版本并新增「检查更新」入口。
- 原生通道：沿用 `com.yd.kesong.music/share`，新增 `getAppVersion`、`shareFile`、`installApk`、`openInstallPermissionSettings`。`ios/Runner/MoShare.swift` 读取 Bundle 版本号并用 `UIActivityViewController` 分享文件；`android/.../MoShare.kt` 读取 `versionName/versionCode`、后台复制 APK 到 `cacheDir/updates/`、通过 `FileProvider` 调起系统安装器、缺权限返回 `NEED_INSTALL_PERMISSION` 并打开安装未知应用设置页；`AndroidManifest.xml` 增加 `REQUEST_INSTALL_PACKAGES` 与 package-archive 查询，`file_paths.xml` 增加 `update_cache`。
- 测试：新增 `test/update_test.dart` 30 个用例，覆盖版本比较与构建号、体积格式化、清单解析与校验、文件名清理、未配置、新版/最新/缺平台包、检查失败重试、Android/iOS 下载与通道调用、SHA/大小不匹配、取消下载清理、权限异常与设置引导、重试安装、下载失败重下、安装包失效、设置入口与更新面板各状态、历史版本弹窗、下载进度与校验失败 UI、原生桥接参数与异常。`./scripts/check.sh` 全绿（366 个测试，format / analyze 0 问题）。
- 验收（2026-12-18，Android 15 模拟器 `moe35` 调试包 + 本地 HTTP 更新服务）：设置→关于→检查更新展示新版 v2.0.0、最新说明、更新历史入口与 APK 大小/日期；下载显示百分比与已下载 MB，取消下载后服务端连接断开、临时文件清理并回到可更新态；重新下载 release APK 完成并显示「已下载 · 已校验」；首次缺安装权限时面板引导「去开启安装权限」→ 系统「Install unknown apps → 可颂」开权限 → 返回点「重试安装」→ 系统安装器「Do you want to update this app?」→ App installed；`dumpsys package com.yd.kesong.music` 确认 `versionCode=2`、`versionName=2.0.0`（由 build 1 覆盖升到 build 2）。截图见 `docs/screenshots/m14-settings-update.png`、`m14-update-available.png`、`m14-update-downloading.png`、`m14-update-permission.png`、`m14-update-permission-settings.png`、`m14-update-installer.png`、`m14-update-installed.png`。
- 已知限制与本机怪癖：release 包在该 headless 模拟器（SwiftShader）上启动到 splash 后界面会卡住，adb 截图与输入挂起，无法在模拟器内确认覆盖安装后的首屏与数据保留（安装确认与版本号已通过 `dumpsys package` 验证）；真机覆盖安装保留数据需用户实测。iOS 分享到 TrollStore 的流程尚未真机实测，Swift 改动需随未签名 IPA 构建验证。Android 正式发布需固定签名 keystore，并在每版递增版本名与构建号。

## M13.3 修订：播放键居中与琉璃高光（已完成）

- 播放键字形偏低：M13.2 给 `play_arrow_rounded` 加的 `Offset(-1.5, 2.5)` 把三角整体压低了约 2.5dp（实测字形包围盒本身只比 38dp 图标框偏右 1.6dp、纵向基本居中），且 `AnimatedSwitcher` 的 key 挂在内层 `Icon` 上、外层 `Transform` 同类型无 key，播放/暂停切换实际不会触发缩放淡入。现改为 `Offset(-1, 0)` 只做水平视觉补偿（保留约 0.6dp 右偏），key 移到 `Transform` 上让切换动效真正生效；暂停图标保持零偏移。
- 琉璃主题「未知元素」：圆内 `top 9 / left 14 / 18×5.5` 的悬浮高光小胶囊像一枚多余 UI 元素；现改为铺满 76×76 按钮的 `Positioned.fill` 圆形渐变高光（`glassShine` 自左上角向圆心渐隐，随圆形裁切），不再有独立小条。
- 奶油主题落影：`accentDeep` 无模糊、`Offset(0, 5)` 的硬边落影在浅色底上呈生硬月牙、像错位重影；改为 `alpha 0.45 / blur 12 / Offset(0, 6)` 的柔和暖影。
- 测试：`test/player_page_test.dart` 新增「播放键字形居中」「果冻主题播放键高光铺满圆形按钮」两项回归（`_PageHarness.pump` 支持传入主题）。`./scripts/check.sh` 全绿（372 个测试，format / analyze 0 问题）。README / 截图里的旧播放键画面待下次真机或模拟器验收时更新。

## M13.4 修订：播放收尾、账号态刷新与启动恢复竞态（已完成）

- 单曲队列循环失效：`PlayerController._handleEnded` 只在 `repeatOne` 时重播；队列只有一首歌且模式为列表循环/随机播放时，`next()` 命中 `queue.length == 1` 只 `seek(0)` 不 `play()`，播完就停住但状态仍显示播放中。现统一走 `_restartCurrent()`（seek 0 → play，异常收口为错误态），`repeatOne` 与单曲队列的循环/随机都从头重播。
- 播完停在结尾再点播放不重播：顺序播放到队尾后状态为暂停且位置停在 `duration`，`toggle()` 直接调原生 `play()`，AVPlayer/ExoPlayer 在结尾不会自动从头播。现暂停态点击时若已到结尾先 `seek(0)` 再播放（睡眠定时播完本曲后再点播放同理）。
- 启动恢复覆盖最近播放：`LibraryController._restore` 读盘返回后直接覆盖 `state.recents`，恢复完成前点播的新歌会被旧快照冲掉。现改为内存中的最新记录优先、再补磁盘里没有的条目。
- 账号资料刷新/令牌续期清空云端状态：`CloudLibraryController` 与 `DislikeController` 之前订阅整个 `AccountSession`，昵称/头像刷新或 token 续期都会触发 Notifier 重建并返回空状态；`CloudLibraryController` 在 token 未变时 key 不变不会重新加载，已加载的歌单/喜欢/每日推荐会直接消失。现两者都只订阅登录用户 id，会话对象变化不再清空状态。
- 文案：缓存不可用提示不再写「安卓端后续版本接入」；「不喜欢的歌」管理页按实际同步情况显示「N 首已同步，其余仅本机生效」。
- 测试：新增 4 项回归（单曲列表循环/随机播完重播、顺序播完再点播放从头重播、恢复竞态保留新最近播放、资料刷新不清空云端歌单与喜欢）。`./scripts/check.sh` 全绿（376 个测试，format / analyze 0 问题）。

## M13.5 修订：队列操作、FM 插播与缓存重复取流（已完成）

- 没在播歌时点「下一首播放」：歌曲只进隐藏队列（index = -1），播放页打不开、之后点别的歌还会整列替换，等于白点。现改为没有当前曲时直接当「现在播放这首」；歌曲更多操作面板的提示同步改为「开始播放《…》」。
- 私人 FM 里点「下一首播放」：`playNext` 把队列来源改成 `normal`，FM 控制器监听到后关掉电台，后面不再自动补歌。现插播时保留原队列来源（`fm`），电台继续推歌。
- 缓存升级的无效重试：在线文件没比缓存大 3% 时只删临时文件，元数据不变，下次起播仍判定「需要升级」再取一次流。现给缓存条目加 `upgradeSkippedFor` 标记，记录已试过但没换到更好文件的音质偏好；同偏好起播直接播本地，换偏好仍会重试，标记随索引持久化。
- 发现页 Bento 卡片副标题右侧留白从 12dp 提到 26dp，末字不再压到探头的酥酥。
- 测试：新增 4 项回归（无当前曲点下一首直接起播、FM 插播保留来源、升级无改善记标记且换偏好可覆盖、带标记起播不再在线取流）。`./scripts/check.sh` 全绿（380 个测试，format / analyze 0 问题）。同步更新 performance.md 的测试数。
- 验收截图：Android `moe35` 模拟器（720×1600，debug 包）重拍 README 引用的 4 张图 —— `m13.2-cream-discover-covers.png`、`m13.2-cream-player.png`、`m13-jelly-discover.png`、`m13.2-jelly-player.png`，播放键已显示修复后的居中图标与柔和阴影/高光，发现页副标题不再压到酥酥。

## M13.6 修订：播放页操作药丸换行与登录态截图（已完成）

- 播放页操作药丸被裁：歌曲已喜欢时首枚文案由「喜欢」变「已喜欢」，整行变宽，360dp 窄屏下最后一枚「已离线 · 标准」被裁到屏幕右缘之外（旧截图是未登录态才刚好放下）。现四枚药丸改用 `Wrap`（居中、`spacing 3`、`runSpacing 6`），内边距收到 6dp；正常宽度仍是一行，窄屏或系统大字体时才换行，不会再被裁切。
- 测试：新增「360dp 窄屏下四枚操作药丸仍完整落在屏幕内」（`_PageHarness.pump` 增加 `width` 参数，按语义标签与图标定位药丸）。`./scripts/check.sh` 全绿（381 个测试，format / analyze 0 问题）。
- 验收截图：登录酷狗概念版账号（益达 · 概念版 VIP）后在 `moe35` 模拟器重拍 README 的 4 张图，发现页显示登录问候与真实封面，播放页四枚药丸完整一行。

## M13.7 文案：品牌标语换成烘焙方向（已完成）

- 旧标语「自己搜，自己听」读起来像功能说明、缺少与「可颂」和酥酥的呼应，统一替换：主标语「耳朵的小面包房」用于 README、未登录时琉璃果冻头部、歌词海报页脚、设计系统页示例与 `pubspec.yaml` 描述；副标语「好歌趁热听」用于奶油烘焙发现页副标题。测试断言同步更新。

## M14.1 发布准备：双源更新回退与清单生成（已完成）

- 远端仓库：GitHub 主仓 `YDGG123/kesong`、Gitee 发布仓 `DsgGyida/kesong` 均已创建并公开。
- 双清单回退：`update_config.dart` 的 `MOE_UPDATE_MANIFEST_URL` 改为支持逗号分隔的地址列表，默认 `gitee.com/DsgGyida/kesong/raw/main/update.json`（主）+ `raw.githubusercontent.com/YDGG123/kesong/main/update.json`（回退）；`check()` 主清单连不上、HTTP 非 200 或内容解析失败时自动试下一个，全部失败才报错。
- 安装包双镜像：`UpdateArtifact` 新增 `mirrors` 字段（合法 http/https、去重，非法项忽略）；下载按 `url` → `mirrors` 顺序尝试，网络错误、HTTP 非 200、大小不符或 SHA-256 不匹配都会删除临时包并换下一个地址，全部失败回到可更新态；用户取消下载不会继续尝试镜像。
- 清单生成脚本：新增 `scripts/gen_update_json.py`，传入 `--version/--build/--tag/--notes` 与三个安装包，自动算 `size` / `sha256`、填 Gitee 主地址与 GitHub 镜像，并用 `--previous` 把上一版收进 `history`。
- 文档：`docs/update-manifest.md`（配置、示例、`mirrors` 字段）、`docs/release-checklist.md`（构建命令、发版顺序）、`README.md`（Releases 链接与默认构建命令）。
- 测试：新增 9 项（镜像地址解析、清单地址配置、主清单失败回退/主清单正常不请求回退、主备都失败重试成功、主下载失败切镜像成功、镜像校验失败不安装、主备下载都失败清理、取消不试镜像）。`./scripts/check.sh` 全绿（390 个测试，format / analyze 0 问题）。

## M15：播放页两行歌词、歌词居中与拖拽箭头跳转（已完成）

- 播放页两行歌词：`_PlayerPanel` 在歌名/歌手/专辑与操作药丸行之间新增 `_PlayerLyricPreview`，显示当前句（主色加粗）+ 下一句（灰色），随播放时钟局部刷新（仅在当前句变化时重建，不触发整页 setState），点按进入歌词页；无歌词时隐藏。
- 歌词页居中：`_LyricLayout._wrap` 之前按「扣除左右留白后的内容宽」居中再从 x=0 起画，整块歌词偏左 32dp；现改为按舞台整宽居中（`lyricRowStartX`，左右留白对称）。
- 歌词交互：点击歌词不再直接跳转。上下拖动进入预览（松手不 seek、保留预览位置），舞台底部浮出「跳到 m:ss →」箭头按钮，点它才 seek 到预览句并恢复自动跟随；未滑动时轻点歌词返回封面；预览态轻点空白取消预览回到跟随；提示文案更新为「上下拖动预览 · 点箭头跳转 · 轻点返回封面」。
- 测试：新增「歌词行按舞台整宽居中，左右留白对称」「播放页封面下方显示两行歌词并随播放切换，点歌词预览进入歌词页」，改写歌词页点击/拖动回归（轻点返回封面、拖动只出箭头不跳转、点箭头才跳到 6.0s 并收起箭头、轻点空白取消预览）。`./scripts/check.sh` 全绿（392 个测试，format / analyze 0 问题）。
- 验收（2026-12-19，Android 15 模拟器 `moe35` 调试包，真实账号「益达」概念版 VIP）：播放《晴天》封面页显示当前句「我好想再淋一遍」+ 下一句「没想到失去的勇气我还留着」；歌词页各行左右留白对称居中；上滑预览出现「跳到 1:17 →」，点击后进度跳到 1:17 并恢复逐字高亮；未滑动轻点歌词返回封面。截图 `docs/screenshots/m15-player-lyric-lines.png`、`docs/screenshots/m15-lyrics-centered.png`、`docs/screenshots/m15-lyrics-jump-arrow.png`、`docs/screenshots/m15-lyrics-after-jump.png`。

## M16：1.0.1 发布（已完成）

- 版本号：`pubspec.yaml` 升到 `1.0.1+3`，兜底常量 `kAppVersion`/`kAppBuild` 同步为 `1.0.1`/`3`。
- 安装包：`kesong-1.0.1-arm64-v8a.apk`、`kesong-1.0.1-armeabi-v7a.apk`、`kesong-1.0.1-unsigned.ipa`，已上传到 Gitee 与 GitHub 两边 Release 并打 tag `v1.0.1`；`update.json` 主面板只显示 1.0.1 一条更新说明，1.0.0 收进「查看更新历史」。
- 测试：`./scripts/check.sh` 全绿（392 个测试，format / analyze 0 问题）。
- App 内更新回归：iOS 真机已验证 1.0.0 → 1.0.1 App 内更新，覆盖安装后登录与本地数据保留。

## M17：原生返回手势与迷你播放条切歌（已完成）

- 版本号：`pubspec.yaml` 升到 `1.0.2+4`，兜底常量 `kAppVersion`/`kAppBuild` 同步为 `1.0.2`/`4`。
- 更新通道分离：正式包与开发版在编译期分开（`MOE_UPDATE_CHANNEL`），正式包只读发布清单 `update.json`，开发版只读独立的开发清单，普通用户不会收到开发版。
- 播放页返回：左上角由向下箭头改为返回箭头（`arrow_back_ios_new_rounded`，tooltip「返回」）；新增 `PopScope`，系统返回在歌词页先回封面、再返回才关闭播放页。
- iOS 原生转场与返回手势：全站 iOS 页面改用 `CupertinoPageTransitionsBuilder`，`/player` 在 iOS 使用 `CupertinoPage`，支持系统左缘向右滑返回；歌词页内左缘右滑先回封面。播放页手势层改为撑满整宽的 `RawGestureDetector` + `_EdgeAwareHorizontalDragGestureRecognizer`，iOS 封面页把左缘 20dp/安全区让给系统手势，其它平台保留自绘左缘右滑关闭。
- 迷你播放条：右侧新增「上一首 / 下一首」两个 44×44 控件（保留居中播放/暂停与缓冲态），360dp 窄屏不溢出。
- 测试：新增 8 项回归（开发/正式通道清单隔离、iOS/Android 转场、返回箭头、系统返回与左缘滑动、歌词页左缘右滑、迷你播放条切歌与窄屏布局等）。`./scripts/check.sh` 全绿（400 个测试，format / analyze 0 问题）。
- 验收（2026-12-19，Android 15 模拟器 `moe35` debug 包）：首页迷你播放条显示「上一首 / 暂停·播放 / 下一首」三键；播放页左上角显示返回箭头，封面下方显示两行歌词预览（当前句「晴天 - 周杰伦 (Jay Chou)」+ 下一句「词：周杰伦」）；点返回箭头回到首页。截图 `docs/screenshots/m17-home-mini-player.png`、`docs/screenshots/m17-player-back-lyrics.png`。iOS 原生滑返由用户真机验收。

## M18：设置页布局收敛（已完成）

- 分组与信息架构：原 7 个分组（外观/体验/歌词/音质/推荐/关于）收敛为「外观 / 播放 / 体验 / 关于」4 组；歌词字号、音质偏好与「不喜欢的歌」入口合并进播放卡。外观两张独立大卡合并为一张：主题风格预览 122dp → 88dp 迷你场景（保留奶油/琉璃的排版与材质差异、酥酥图片数量不变），说明文案缩成单行短句；明暗模式从三张 92dp 预览卡改为与歌词/音质一致的三段胶囊，去掉「当前是…」与多余提示。
- 控件与触控：新增 `_ControlHeader`（徽章 + 标题 + 副说明）与 `_SegmentOption`（`Semantics` selected + 按压反馈 + `minHeight 44pt`）供明暗模式、歌词字号、音质偏好共用；歌词字号原 42pt 按钮补到 44pt+；音质档位角标字号回归 `labelSmall`。
- 头部与页脚：设置页头改为固定 `_SettingsHeader` 毛玻璃（`BackdropFilter` 20 + `colors.bg` 86% + `colors.line` 底部分隔线），滚动时列表在分隔线处裁切，不再直接贴在副标题下；页脚移除重复版本号，版本号只在关于卡显示一次，第三方组件许可仍按原样放在页脚底部小字（11sp 灰色文字，保留 ≥44pt 触控区域）。设置入口只保留在「我的」页右上角，移除发现页品牌头右侧的调节按钮，发现页头部只留品牌与问候语。
- 测试：新增「设置页收敛为四个分组、版本号只在关于卡出现一次」「固定头部带毛玻璃与底部分隔线、滚动后不贴内容」「分段控件触控高度 ≥44 且即时生效」「360dp 窄屏 + 1.3 倍字体滚动到底无溢出」4 项回归，触感开关用例补滚动到「体验」；`./scripts/check.sh` 全绿（404 个测试，format / analyze 0 问题）。
- 验收（2026-12-19，Android 15 模拟器 `moe35` debug 包）：首屏完整展示外观卡与播放卡上半，向下滚动头部毛玻璃/分隔线正常，播放卡合并歌词字号、音质偏好与不喜欢的歌，体验卡与关于卡完整，页脚只留酥酥提示；截图 `docs/screenshots/m18-settings-top.png`、`m18-settings-mid.png`、`m18-settings-bottom.png`、`m18-discover-header.png`。


## M19：自动检查更新与轻量提示（已完成）

- 触发与节流：`AppShell` 改为 `ConsumerStatefulWidget + WidgetsBindingObserver`，冷启动首帧后延迟 1.5 秒调用 `UpdateController.autoCheckIfDue(coldStart: true)`，回到前台（`resumed`）时按间隔补查；正式通道 12 小时一次，开发通道 30 分钟一次（`updateAutoCheckIntervalProvider`）；Widget 测试默认关闭自动检查，专项用例显式注入假网络与时钟。
- 静默检查语义：`UpdateController` 抽出公共的 `_resolveUpdate`（主清单→回退清单→当前版本/ABI→选包→比较版本），新增 `autoCheckIfDue`。自动检查不进入 `checking/error`，失败和缺当前平台安装包都完全静默，只记录尝试时间；不覆盖手动检查中、`downloading`、`downloaded`、`available` 或安装中状态。冷启动时若上次存在未处理的新版提醒会忽略节流补查一次，避免重启后提醒因 12 小时节流消失。
- 持久化：新增 `lib/features/update/update_meta.dart`，键 `moe.update.meta.v1` 保存 `lastCheckedAtMs`、`notifiedVersion`、`dismissedVersion`；版本标识用「版本名+构建号」区分同名不同构建，解析宽松容错。`check()` 手动检查成功也会更新检查时间与通知版本。
- 轻提示 UI：发现新版不弹窗。底部「我的」tab 图标右上角出现提示点（`MoeNavItem.showBadge`，`nav-update-dot`）；「我的」页顶部出现可关闭更新条「可颂 x.y.z 可更新 · 查看 ›」（`_UpdateBanner`，主区域视觉高度 ≥44pt，关闭按钮 44×44pt，`library-update-banner` / `library-update-dismiss`），点主区域打开现有 `UpdateSheet` 并直接复用已拿到的清单与安装包状态（不重复请求清单，也不会因临时断网把已发现的新版盖成错误）；我的页设置按钮右上角与设置页关于卡「检查更新」行尾显示「有新版本 x.y.z」（主色加粗）。发现页不出现任何更新横幅。关闭更新条即忽略当前版本（含构建号），提示点、更新条与关于行提示全部消失，手动检查仍展示新版；更高版本发布后重新提示。
- 测试：新增 13 项 —— `test/update_test.dart` 8 项（元信息编解码容错与构建号版本键、首次自动检查写入元信息、12 小时节流、重启冷启动补查与普通回前台节流、失败静默且手动检查报错、缺平台包静默、忽略版本后同版本不提示与更高版本重提示、不覆盖手动检查/下载中/已下载状态）；`test/app_flow_test.dart` 5 项（自动检查发现新版后的轻提示与点更新条直接进入面板、关闭更新条忽略版本、自动检查失败静默且手动检查报错、回到前台按间隔节流、360dp 窄屏 + 1.3 倍字体不溢出）。`./scripts/check.sh` 全绿（417 个测试，format / analyze 0 问题）。
- 验收（2026-12-19，Android 15 模拟器 `moe35` debug 包，真实账号「益达」概念版 VIP，本地更新服务提供演示清单）：首次冷启动后模拟器日志/本地 HTTP 服务记录自动 `GET /update.json` 200；发现页保持干净，仅底部「我的」tab 显示提示点；「我的」页顶部显示「可颂音乐 1.0.3 可更新 · 查看」更新条、设置按钮右上角圆点与底部「我的」tab 提示点；设置→关于页「检查更新」行尾显示主色「有新版本 1.0.3」；点击更新条打开更新面板显示「发现新版本 v1.0.3」；点更新条关闭按钮后更新条与所有提示点消失，偏好文件写入已提醒与已忽略版本。截图 `docs/screenshots/m19-auto-update-discover.png`、`m19-auto-update-library.png`、`m19-auto-update-settings.png`、`m19-auto-update-dismissed.png`。


## M21：显示名「可颂音乐」与发现页统一问候头（已完成）

- 系统显示名：Android `AndroidManifest.xml` 的 `android:label` 与 iOS `Info.plist` 的 `CFBundleDisplayName` / `CFBundleName` 统一改为「可颂音乐」；`MaterialApp.title`、第三方许可页 `applicationName` 与安卓/iOS 安装、相册权限提示同步使用「可颂音乐」，应用内日常品牌简称仍保留「可颂」。
- 关于页洋气感：设置→关于卡新增首行「可颂音乐 / Kesong Music」，版本与检查更新顺延；README 标题改为「可颂音乐 · Kesong Music」。
- 发现页头部：奶油烘焙不再使用大号「可颂」+ 小字「好歌趁热听」的旧排版，与琉璃果冻共用同一问候式品牌头——第一行按小时问候（登录后「中午好，昵称」/未登录「可颂 · 耳朵的小面包房」），第二行 24sp「想听点什么？」；更新条文案改为「可颂音乐 x.y.z 可更新」。
- 测试与验收：更新首页品牌头、主题切换与更新条相关断言，关于卡断言新增「可颂音乐」「Kesong Music」；`./scripts/check.sh` 全绿（417 个测试，format / analyze 0 问题）。构建调试包用 `aapt2` 核对 `application-label:'可颂音乐'`、`Info.plist` 两项均为「可颂音乐」；Android 模拟器 `moe35` 实拍奶油发现页新问候头与设置关于卡，截图 `docs/screenshots/m21-cream-discover.png`、`docs/screenshots/m21-about-brand.png`。

## M22：1.0.2 正式发布（已完成）

- 版本号：对外正式版按 `1.0.1 → 1.0.2` 顺号，`pubspec.yaml` 为 `1.0.2+7`，兜底常量同步 `1.0.2`/`7`；`./scripts/check.sh` 全绿（417 个测试，format / analyze 0 问题）。
- 安装包：`kesong-1.0.2-arm64-v8a.apk`、`kesong-1.0.2-armeabi-v7a.apk`、`kesong-1.0.2-unsigned.ipa`，核对版本号 `1.0.2`/构建号 `7`、标签「可颂音乐」、分架构仅含各自 ABI，Android 签名与正式 keystore 一致。
- 更新清单：`update.json` 主面板只展示 1.0.2 更新说明，1.0.1 与 1.0.0 收进更新历史；安装包上传到 Gitee 与 GitHub 两边 Release 并打 tag `v1.0.2`。
