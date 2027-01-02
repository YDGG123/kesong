# 架构

可颂音乐是 Flutter 双端客户端（Android / iOS），共享一套 Dart 业务层、插件运行时与设计系统；平台相关能力全部经原生通道实现。

## 分层

```
app/               应用装配
  app.dart         KesongApp：ProviderScope 下 MaterialApp.router、主题模式、状态栏样式
  router.dart      GoRouter：StatefulShellRoute 两 Tab（/search 发现、/library 我的）+ 自定义整页横滑切页
                   二级路由：/player /daily /fm /playlist /public-playlist /recents /cache /settings
                   /plugins /plugins/:id /open-source /diagnostics /audio-effects /dislikes /design
                   /local-music /local-music/collection /local-music/playlist/:id（本地音乐、共用合集详情与纯本机歌单）
  theme/           tokens.dart（KesongThemeStyle.cream/jelly 四套色板、圆角、间距、动效、触控）、theme.dart（文字层级与转场）
  state/           app_settings.dart（Riverpod 设置：主题风格/明暗/触感/减弱动效/左右滑动切页/歌词字号/音质偏好/
                   搜索播放音质/缓存上限/仅 Wi-Fi 下载/音效参数，落盘 kesong.settings.v1）、app_lifecycle.dart

core/              跨功能基础件
  app_info.dart    应用版本常量与版本比较
  contact_links.dart / project_links.dart   官方 QQ 群与开源主页链接
  haptics.dart     触感反馈
  diagnostics/     KesongLog 全局诊断日志（分级、脱敏、环形缓冲、JSONL 滚动落盘、按时间段导出）与顶层异常处理
  artifacts/       安装包 / 插件包下载：进度、取消与 SHA-256 校验
  storage/         原生键值通道 + 内存测试实现 + 旧键自动迁移（legacy_keys.dart）
  widgets/         Kesong 前缀通用组件与 kesong_responsive.dart 横竖屏判定

features/          按功能垂直切片
  shell/           AppShell：背景 + 两 Tab + 悬浮底部导航 + 迷你播放器 + 自动检查更新触发；
                   kesong_branch_pager.dart 整页跟手横滑切页；矮横屏切换左侧常驻 Rail 与停靠迷你条
  search/          发现页 + 聚焦搜索；search_controller（状态机/历史/分页）、search_page、搜索音质弹层与歌单视图
  player/          models（Track、Lyric、音质偏好、海报样式、点歌条目、歌曲评论等）
                   data（聚合搜索、播放目录取流与换源、来源注册、社区解析器、歌词兜底、加密格式守卫、
                      HTTP、试听/码率探测、解析器健康度、海报导出分享）
                   engine（原生播放内核桥 + 播放时钟）
                   player_controller（队列/播放/失败重试跳歌/预取）、player_page、评论控制器与草稿、
                   dislike_controller、widgets（播放页组件、歌词舞台、歌词海报、评论弹层、迷你播放器）
  account/         账号全部来自声明 auth@1 的插件：active_account（多账号切换与持久化）、source_membership（按来源推导会员三态）、
                   plugin_account_cloud（账号能力可用性与推荐入口）、cloud_library_controller（我喜欢/账号歌单/每日推荐/
                   封面对齐/缓存回滚）、recommended_playlists_controller（发现页推荐歌单当天缓存）、fm_controller + fm_page、
                   cloud_playlist_page、public_playlist_page、daily_page、kugou_session_migration（旧会话一次性迁移）
  local_music/     设备音频曲库（不是音源插件）：local_music_controller（索引 kesong.localMusic.v1、扫描/导入/改名/删除/标签编辑）、
                   local_playlist_controller（纯本机歌单 kesong.localPlaylists.v1）、data/local_music_native（原生通道）、
                   data/local_music_repository（标签读取/写回，Android MediaStore、iOS audio_metadata_reader）、
                   data/local_music_tags（isolate 批量读标签/封面/内嵌歌词，写标签备份+回读校验+失败回滚）、
                   data/local_music_paths（iOS 容器路径变化后重挂 /Documents 路径）、local_music_page、local_playlist_pages、
                   local_search_section（搜索页本地分组）、local_track_actions（本地更多菜单）
  library/         library_controller + library_page（我的页）+ recents_page（仅最近播放）、
                   cache_controller + cache_page（下载与缓存、淘汰与导出）、download_queue_controller + 队列面板
                   （账号歌单/公开歌单批量离线下载：暂停/继续/重试/取消、仅 Wi-Fi、音质、空间估算）、
                   data/audio_export（导出原始音频）、widgets（歌单选择、批量下载、导出弹层）
  plugins/         本地 JS 插件系统（账号与音源全插件化），详见下文「插件系统」
  audio_effects/   实时音效：10 段图形 EQ、低/高搁架、M/S 声场宽度、前级与限幅、12 个内置预设 + 自定义预设导入导出、
                   24 款内置 AutoEq 耳机校正、插件 effects 数据接入；控制器、页面与弹层
  update/          应用内整包更新：update_config、update_manifest、update_network、update_bridge、update_controller、
                   update_sheet、update_format、update_meta
  settings/        设置页、诊断与日志页、不喜欢的歌页、开源主页
  design/          设计系统总览（开发验收页）
```

依赖方向：`features -> core -> app/theme`；`app -> features` 只做路由装配。业务状态用 Riverpod Provider 放各 feature 内，不跨层直接改 UI。

## 插件系统

- 账号、音源（搜索 / 取流 / 歌词 / 评论）、音效数据全部由插件提供，宿主不内置任何音乐平台 API 客户端。
- 插件是 `.mplugin` 包（`plugin.json` 清单 + JS 脚本 + 可选签名），跑在独立 QuickJS 运行时（Android NDK 编译 `kesong_qjs`，iOS `QuickJSKit` 本地 SwiftPM），只交出数据、不绘制界面。
- 能力契约分源级 `search@1` / `songs@1` / `playback.audio@1` / `lyrics@1` / `comments@1`，账号级 `auth@1` / `library@1` / `recommendations@1` / `mutations@1`，数据扩展 `playback.effects@1`。
- `host.*` 能力桥：HTTPS + 域名白名单网络（重定向逐跳校验、不覆盖插件 UA）、WSS 443 白名单 WebSocket、Cookies、加解密、编解码、插件私有存储与日志、原生安全存储 `secrets`、隔离网页弹层 `ui.openWebSession`（网页登录 / 人机验证，由用户手动完成）。
- 签名与信任：插件包顶层 `kesong.sig.json` 为 Ed25519 签名，`contentDigest` 绑定 `approvedDigest`；首次安装固定签名方（TOFU），更新须同密钥且不能丢签名；内置官方插件使用内置公钥 `kesong-official-v1`，保留来源 id（如 `kugou` / `qq` / `netease`）仅官方签名可用。
- 分发渠道编译期分开：正式版读正式插件源 `index.json`，开发版读开发插件源 `index-dev.json`；内置官方插件随包分发，冷启动验签安装并启用（已装更高版本保留用户版本，用户主动停用的不强制启用）。
- 洛雪（LX Music）自定义音源脚本作为独立清单类型 `kind: lx-script`：一个脚本只注册一个来源/解析器，内部按平台分发；只支持 `musicUrl` 明文直链并按音质逐档降级；`host.lx.fetch` 单独允许公网 HTTP/HTTPS（每跳重定向与 DNS 解析结果均校验为公网地址，仅转发脚本自己的请求头，不携带可颂 Cookie）。
- 上游限流 `PluginUpstreamThrottle`：按策略域名聚合子域状态桶（`vkeys.cn` 串行单发；`y.qq.com` / `music.163.com` / `kugou.com` 低并发、短间隔与退避；未列入策略的普通 host 保留并发帽与 HTTP 429 冷却），对 `net.fetch` / `lx.fetch` 的真实请求做在途合并（同请求共享同一 Future），宿主另有全局并发安全阀。

## 搜索与取流

- 搜索：`searchAcrossSources` 并发调所有运行中的音源插件，按各来源序号交错混排；同名同歌手按 `mergeKey` 合并，跨源引用放入 `Track.alts`；单源失败只标失败状态，不影响其他来源；来源筛选使用顶部来源胶囊。
- 取流：`MusicCatalog.resolve` 按「主源官方 → 社区补源解析器 → alts 换源 → 现场搜索匹配」逐级尝试，透传生效音质并探测试听片段。
- 会员策略：来源会员为 `active` 时官方优先，官方达标直接播放、不主动补源；官方失败 / 仅试听 / 已知低于目标档位时再并发补源并保留官方兜底。会员为 `inactive` 或 `unknown` 时官方与匹配补源并发；非会员当前账号的 VIP 曲目走官方取流后置（官方最多让补源先跑 3 秒，提前全失败立即官方兜底，到点并行竞速）。
- 竞速调度：按插件优先级 → 健康度（连续失败短冷却）→ 原顺序排序；首轮最多并发 2 个洛雪脚本，超时或提前失败再按序补发；出现达标完整流立即结束并取消在途调用；总预算 18 秒。无损偏好时高品完整流先到有短暂宽限等待无损；后台缓存升级与下一首预取使用更长宽限，不阻塞当前播放。
- 音质：`AudioQualityPreference{lossless, high, standard}`，新用户默认高品 320K；生效档位分三层「单曲指定 > 搜索播放音质 > 全局偏好」，作用于播放、下载与导出；播放页如实显示实际码率与降级提示。
- 安全与容错：加密音频格式（QQ `mgg` / `mflac` / `qmc*`、网易云 `ncm` 等）在探测与适配层直接拦截为失败候选；播放失败时先原地重试一次（并跳过刚失败的解析器），仍失败自动跳下一首。
- 歌词：主源（酷狗 KRC / QQ QRC / 网易云 YRC 逐字优先）→ 实际出声的换源 → 跨源匹配 → 公共歌词兜底；歌词失败不打断播放。

## 播放与音效

- Dart 侧 `PlayerController` 管业务状态（队列/模式/歌词/定时/断点/码率/预取）；`PlayerEngine` 抽象隔离原生。
- iOS `KesongPlayerCore.swift` 独占 AVPlayer / AVAudioSession / Now Playing / 远程控制；Android `KesongPlayerCore.kt` + `KesongPlaybackService.kt`（Media3）提供后台播放、前台媒体通知、音频焦点与蓝牙歌词；两端共用 `com.yd.kesong.music/player` 与 `player_events` 通道。
- 播放进度与歌词位置不通过 Riverpod 每 tick 刷新：原生内核提供基准时钟，Dart 侧单个 `Ticker` 做帧级插值，歌词 `CustomPainter` 局部重绘。
- 手势与转场：`PopScope` + `RawGestureDetector` 统一处理封面/歌词切换、切歌与系统返回；iOS 用原生推入转场与左缘右滑。
- 音效：共享 C++ DSP 核在 `native/dsp/`（主机单测独立运行）；Android 经 Media3 `AudioProcessor` + JNI 接入播放管线（`KesongAudioEffects.kt` / `KesongAudioProcessor.kt`），iOS 经 `KesongAudioEffects.swift` + `KesongAudioTap` 接入 AVPlayer；Flutter 控制器下发参数并驱动界面，支持 AutoEq 参数滤波级。

## 账号与云端

- 账号由声明 `auth@1` 的插件提供（扫码 / 手机号 / 网页等登录方式由插件声明），宿主负责登录弹层、网页隔离弹层与验证码流程；凭证存原生安全存储（Android Keystore AES-GCM / iOS Keychain），KV 只存展示资料。
- `activeAccountProvider` 管理多账号来源切换并持久化；`source_membership` 按播放来源单独推导会员三态，不把激活账号的会员身份套用到其他来源。
- 云端能力统一经 `PluginCloudGateway` 调 `library@1` / `recommendations@1` / `mutations@1`：我喜欢、账号歌单、每日推荐、不喜欢的歌同步；缓存按来源（非默认来源追加后缀）与用户隔离，切换来源清空重载。
- 推荐：发现页动态入口来自 `recommendations@1.getRecommendationEntries`；推荐歌单来自 `recommendations@1.getRecommendedPlaylists`，按来源单份保存当天缓存，空结果也写缓存，过期缓存兜底并后台刷新，退出登录清除该来源缓存。
- 评论：`comments@1` 提供读取（最热/最新、楼中楼）与写入（发主楼、回复、删除，支持点赞的插件提供点赞）；宿主负责评论入口角标、弹层与主楼草稿本机保存。

## 本地音乐

- 设备音频曲库，不属于插件与在线音源：`MusicSource.local` 不注册插件、不参与发现页来源筛选与聚合搜索；`Track(id: local:<id>, data.localPath)` 直接以 `file://` 交原生引擎播放，跳过取流、补源、缓存与后台升级，文件缺失停在错误态不自动换源。
- Android 只读 MediaStore（`READ_MEDIA_AUDIO`，≤32 `READ_EXTERNAL_STORAGE`，不申请 `MANAGE_EXTERNAL_STORAGE`），时长 ≥30 秒、最多 5000 首；iOS 扫描 `Documents/LocalMusic` 并合并系统音乐资料库已下载无 DRM 曲目（`ipod-library://`，只读）。
- 持久化：`kesong.localMusic.v1`（曲库元数据索引 + 封面缓存路径）、`kesong.localMusic.sort.v1`（本地歌曲排序偏好）、`kesong.localPlaylists.v1`（纯本机歌单，不同步云端）。索引恢复时若曲库为空不查平台通道；iOS 恢复后按当前 Documents 根重挂曲库、歌单、最近播放与会话。
- 写操作：改标签先备份并在写后回读校验 title/artist/album，不等即回滚报错；仅 mp3/flac/m4a/mp4/wav/ape 可编辑，其它格式在菜单隐藏并在仓库层拒绝。重命名/删除同步播放队列、当前曲目、最近播放与本地歌单。
- 分类浏览：本地音乐页分「歌曲 / 专辑 / 歌手 / 文件夹 / 歌单」五段；`local_library_models.dart` 负责聚合与排序（专辑按专辑名、未知专辑归未命名专辑；歌手按完整歌手字段、未知歌手最后；文件夹按 LocalMusic 相对目录/外部目录，根目录靠后、系统资料库只读最后；歌曲支持歌名/歌手/专辑/时长/最近添加/格式 + 正倒序，缺值垫底）。`local_library_providers.dart` 缓存分组结果，`local_library_views.dart` 提供三视图与排序弹层，`local_collection_pages.dart` 为 `/local-music/collection?type=&key=` 共用详情页；排序偏好落盘 `kesong.localMusic.sort.v1`。

## 离线缓存与下载

- `CacheController` 经 `com.yd.kesong.music/cache` 调原生下载到 `kesong-audio` / `kesong-cover`，索引 `kesong.cache.v1`，自动缓存默认上限 2GB（设置可选 1/2/4/8/16/32GB）、并发 2；条目用 `downloaded` 区分「已下载保留」与「自动缓存」。
- 已下载不占自动缓存上限、永不自动淘汰；自动缓存淘汰优先保留账号喜欢，冷启动先用喜欢缓存兜底。
- 起播先查缓存命中直接本地播放，在线播放成功后后台自动缓存；低档缓存命中后可按当前偏好在线升级，新文件没比原缓存大 3% 则保留原文件并记录跳过偏好。
- 批量离线下载：`DownloadQueueController` 支持账号歌单与公开歌单「下载全部 / 多选下载」，全分页进度、暂停/继续/重试/取消、仅 Wi-Fi、音质选择与空间估算，队列持久化。
- 导出：复用达标缓存或按所选音质重新获取，iOS 走系统分享面板，Android 10+ 经 MediaStore 写入 `Music/可颂音乐`。

## 应用内更新

- 编译期分正式/开发通道：正式包读 Gitee 发布仓 `update.json`（失败回退 GitHub），开发包只读开发仓的 `update-dev.json`；`KESONG_UPDATE_MANIFEST_URL` 可注入地址列表覆盖。
- 自动检查只做「自动检查 + 轻提醒 + 手动确认」：壳层冷启动与回前台按间隔补查（正式 12 小时 / 开发 30 分钟），失败静默；发现新版只在「我的」tab、我的页顶部可关闭更新条、设置按钮圆点与关于卡提示，不弹窗打断。
- 安装包按 `url` → `mirrors` 顺序下载并强校验 `sha256` / `size`；主面板只展示最新版本更新说明，旧版本收进「查看更新历史」。Android 经 FileProvider 调系统安装器并处理安装权限；iOS 分享 IPA 交给常用签名/侧载工具。

## 状态与导航

- Riverpod 3：全局设置放 `app/state/app_settings.dart`（启动前预读 `kesong.settings.v1` 注入，修改后异步落盘）。
- go_router：底部导航用 `StatefulShellRoute.indexedStack`；两个 Tab 各自保留滚动与输入状态，并支持整页跟手横滑切换（可在设置关闭，减弱动效时不跟手）；二级页普通 push 保留返回栈与转场。
- 主题：`KesongColors` 通过 `ThemeExtension` 挂在 `ThemeData` 上，按 `KesongThemeStyle`（奶油烘焙 / 琉璃果冻）× `Brightness` 取色板；页面用 `KesongColors.of(context)` 取色。
- 横屏与紧凑窗口：统一用 `kesong_responsive.dart` 判定；矮横屏主壳切为左侧常驻 Rail + 内容列底部停靠迷你播放条，播放页走横屏双态布局，底部弹层统一经 `showKesongSheet` 在横屏走右侧抽屉；热区不小于 44pt。

## 性能约定

- 播放进度与歌词位置不通过 Riverpod 每 tick 通知整棵 Widget 树，局部重绘 + 帧级插值。
- 列表用 `ListView.builder` / `Sliver` 懒构建；封面图统一走带尺寸与解码缓存的图片组件；动效尊重「减弱动效」开关。
- 诊断日志批量冲刷、脱敏写入，单文件上限滚动保留。

## 平台边界

- **iOS（Swift）**：`KesongPlayerCore.swift`（播放内核、Now Playing、远程控制、倍速、歌词时间轴、`prefs`）、`KesongAudioEffects.swift` / `KesongAudioTap.*`（音效）、`KesongAccount.swift`（Keychain 会话与人机验证弹层）、`KesongCache.swift`（缓存下载与原子替换）、`KesongShare.swift`（相册写入、系统分享、版本查询、分享安装包）、`KesongPluginRuntime.swift` / `KesongPluginHost.swift`（QuickJS 运行时、插件目录、选文件、打开链接、分享导入）、`KesongSecrets.swift`（Keychain 插件凭证）、`KesongPluginWebSession.swift`（非持久化数据存储的隔离网页弹层）、`KesongLocalMusic.swift`（`local_music` 通道：Documents/LocalMusic 扫描、系统文件导入、系统音乐资料库读取、封面缓存目录、标签/改名/删除写回、Documents 路径查询）。
- **Android（Kotlin + Media3）**：`MainActivity.kt`、`KesongPlayerCore.kt`、`KesongPlaybackService.kt`（前台媒体服务、音频焦点、通知与蓝牙歌词）、`KesongRenderersFactory.kt` / `KesongAudioProcessor.kt` / `KesongAudioEffects.kt` / `KsDspNative.kt`（音效接入）、`KesongAccount.kt`（Keystore AES-GCM 与人机验证 WebView）、`KesongCache.kt`、`KesongShare.kt`（MediaStore / FileProvider、安装 APK 与权限引导）、`KesongPrefs.kt`、`KesongAppState.kt`、`KesongPluginRuntime.kt` / `KesongPluginHost.kt` / `KesongPluginNative.kt`（QuickJS 运行时与插件导入）、`KesongSecrets.kt`（AndroidKeyStore AES-GCM）、`KesongPluginWebSession.kt`（隔离 WebView 登录弹窗）、`KesongLocalMusic.kt`（`local_music` 通道：MediaStore 只读扫描、文件导入、标签写回（非自有文件先复制到缓存再经 createWriteRequest 覆盖）、改名（createWriteRequest + DISPLAY_NAME）、删除（createDeleteRequest）、系统资料库读取）。
- **原生桥**：`com.yd.kesong.music/{player, player_events, account, cache, cache_events, share, prefs, plugin_runtime, plugin_host, secrets, web_session, local_music}`；两端同一套 Dart 契约。
- **网络**：第三方请求统一设超时、失败/风控/格式异常有确定中文报错；超时与失败按策略重试/换源/降级；不自动绕过人机验证；插件网络走宿主能力桥与域名白名单。

## 质量与发布

- 质量门禁：`scripts/check.sh`（Dart format、DSP 主机单测、`flutter analyze`、全部单测与界面流程测试）；插件仓单独运行 Node 协议测试。
- 文档：`docs/architecture.md`（架构说明）、`docs/OPEN_SOURCE_REFERENCES.md` 与 `docs/QQ_LOGIN_SOURCES.md`（参考来源与许可）、`plugin-dev/`（插件开发文档）。
- 签名与许可：Android 正式 keystore 不入库；iOS 使用系统签名或未签名 IPA 交签名工具；项目按 GPL-3.0 开源。
