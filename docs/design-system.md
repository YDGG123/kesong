# 设计系统

可颂音乐的颜色、字号、间距、圆角、动效全部收在 `lib/app/theme/tokens.dart`，两套主题风格「奶油烘焙 / 琉璃果冻」各配浅色与深色，全站结构一致。

## 主题风格（`KesongThemeStyle`）

- **奶油烘焙（`cream`，默认）**：奶油底 + 珊瑚粉，暖乎乎；浅色「奶油烘焙」深色是暖褐夜。
- **琉璃果冻（`jelly`）**：青提汽水 + 柔光玻璃，浅色主色 `#087868`、深色「午夜青提」主色 `#5BDCC4`；不要引入紫色。
- 两套风格 × 明暗模式（浅色 / 深色 / 跟随系统）在设置页即时切换并落盘 `kesong.settings.v1`。

## 颜色（`KesongColors`）

| 令牌 | 奶油浅色 | 奶油深色 | 琉璃浅色 | 琉璃深色 | 用途 |
| --- | --- | --- | --- | --- | --- |
| `bg` | `#FAF6F2` | `#17120F` | `#F4FBF8` | `#0D2226` | 页面底色（不用纯黑） |
| `bgGlow` | `#FDEBE3` | 15% `#EF9C82` | `#C9F1E2` | 34% `#5BDCC4` | 顶部背景光晕 |
| `surface` | `#FFFFFF` | `#221B17` | 82% 白 | 7% 白 | 卡片、输入框（琉璃为半透明玻璃） |
| `surfaceSoft` | `#F5EEE8` | `#2B231E` | `#E2F2EC` | 6% 白 | 次级底、图标底 |
| `ink` | `#3B2F28` | `#F3E9E3` | `#16302B` | `#EDF9F5` | 主正文 |
| `inkSoft` | `#6F6057` | `#C6B6AB` | `#3F5B54` | `#C3DBD4` | 次级正文 |
| `muted` | `#796D65` | `#A2958C` | `#54706A` | `#93B3AB` | 辅助说明（AA ≥ 4.5） |
| `accent` | `#E5896F` | `#EF9C82` | `#087868` | `#5BDCC4` | 品牌强调色（大色块、进度、装饰） |
| `accent2` | `#E5896F` | `#EF9C82` | `#0C8577` | `#7FEAD6` | 与 `accent` 组成果冻渐变 |
| `accentDeep` | `#D1715A` | `#F6B7A2` | `#0A6558` | `#7FEAD6` | 大字号强调 |
| `accentInk` | `#A84831` | `#F6B7A2` | `#0A6558` | `#86E9D6` | 交互/正文强调色、主按钮底（AA） |
| `accentSoft` | `#FBECE6` | `#2E221D` | `#D5F3E9` | `#123B36` | 选中胶囊、主题色浅底 |
| `sage` | `#A8C3B4` | `#9CBBA9` | `#4FD3AE` | `#58D6B4` | 辅助绿 |
| `glassStrong` | 95% `#FFFCF9` | 94% `#261E1A` | 94% `#F4FBF8` | 82% `#0D2224` | 底部导航、设置页毛玻璃底（配 `BackdropFilter`） |
| `danger` | `#C75450` | `#FF8A80` | `#B92E47` | `#FF8FA3` | 删除、错误 |

- 另有 `line` / `lineSoft` 分隔线、`glass` / `glassLine` / `glassShine` 玻璃描边与高光、`warm*` / `cool*` / `sage*` 渐变卡片、`meshA/B/C` 琉璃背景柔光色团、`shadowSoft` / `shadowCard` 阴影、`onAccent` 主色上的文字。
- 琉璃果冻下需要半透明表面时用 `surfaceAt()` / `surfaceOver()`，不要直接改 `surface` 的透明度（深色会混出灰白）。
- 正文/辅助/强调文字全部通过单测校验 WCAG AA；不新增未登记的色值，需要新颜色先在 `tokens.dart` 定义并补对比度测试。

## 圆角、间距、动效、触控

- 圆角（`KesongRadius`）：`xs 8 / sm 12 / md 16 / lg 22 / xl 28 / xxl 34 / pill 999`。
- 间距（`KesongSpace`）：4pt 阶梯 `4 / 8 / 12 / 16 / 20 / 24 / 32 / 40`；页面横向边距 `KesongGutter.page = 20`，列表底部为悬浮导航留 132。
- 动效（`KesongMotion`）：`instant 90ms / fast 140ms / normal 220ms / slow 360ms / page 380ms`；标准曲线 `Cubic(0.2,0,0,1)`、强调曲线 `Cubic(0.2,0.8,0.2,1)`、弹性曲线 `Cubic(0.34,1.15,0.64,1)`、退场曲线 `Cubic(0.4,0,1,1)`。
- 触控（`KesongTouch`）：最小触控 `44pt`，舒适 `48pt`。
- 按压反馈统一 `KesongPressable`（缩放 0.96–0.99 + 轻触感）；「减弱动效」开关会关闭缩放与部分转场。
- 页面转场：iOS 全站二级页与播放页用原生 `CupertinoPageTransitionsBuilder` / `CupertinoPage`，支持左缘右滑返回；其它平台用 `KesongPageTransitionsBuilder`（淡入 + 3.5% 上移）。

## 文字

- 中文回退：`PingFang SC` → `Hiragino Sans GB` → `Noto Sans SC` → `Microsoft YaHei`。
- 层级（`buildKesongTextTheme`）：`displaySmall 30/700`、`headlineMedium 26/700`、`headlineSmall 22/700`、`titleLarge 20/600`、`titleMedium 16/600`、`titleSmall 14/600`、`bodyLarge 16/400`、`bodyMedium 14/400`、`bodySmall 12/400`、`labelLarge 15/600`、`labelMedium 13/600`、`labelSmall 11/500`。
- 正文行高 1.45–1.55，数字与文字统一 `TextLeadingDistribution.even`。
- 歌词海报页脚固定「可颂 · 耳朵的小面包房」；设置页底部「第三方组件许可」为 11sp 灰字、触控 ≥44pt。

## 品牌与吉祥物

- **图标「可颂唱片」**：`KesongLogoMark` 渲染 `assets/branding/app_icon.webp`（奶油）/ `app_icon_jelly.webp`（青提），1024 母版在 `docs/branding/kesong-icon.png`。
- **吉祥物「酥酥」**：奶油 / 琉璃各 7 种姿态透明无损 WebP（`assets/mascot/{cream,jelly}/{hero,sleep,search,sun,radio,heart,sad}.webp`），统一由 `KesongMascot` / `KesongMascotTip` / `KesongStateView(mascot:)` 使用；新增姿态两套都要补齐。`KesongMascot` 常驻上下轻弹 + 左右轻摆 + 呼吸缩放，按姿态区分幅度与节奏，只在 Widget 测试绑定（`KesongMascotMotion.isTestBinding`）和「减弱动效」时停住。

## 通用组件（`lib/core/widgets`）

- `KesongLogoMark`：可颂唱片应用图标（随皮肤切奶油 / 青提）。
- `KesongMascot` / `KesongMascotTip`：酥酥姿态与提示。
- `KesongBackground`：页面底色 + 光晕 / 琉璃柔光背景。
- `KesongPressable`：统一按压缩放与触感，尊重设置。
- `KesongCard`：卡片（22 圆角、细描边、柔和阴影；琉璃为玻璃质感）。
- `KesongIconButton`：44pt 圆形图标按钮。
- `KesongPillChip`：筛选胶囊（选中态用 `accentSoft` + `accentInk`）。
- `KesongPrimaryButton` / `KesongGhostButton`：主/次按钮（主按钮底用 `accentInk` 或果冻渐变，保证文字对比度）。
- `KesongSearchField`：52 高圆角搜索框，聚焦描边、清空按钮与 Tooltip。
- `KesongBottomNav`：悬浮毛玻璃胶囊，选中项带渐变底、图标切换与文字加粗。
- `KesongStateView`：空/错误/离线状态，可带 `KesongMascotPose` 酥酥姿态与下一步动作。
- `KesongSkeleton`：扫光骨架屏。
- `KesongPageHeader`：二级页返回 + 标题。
- `KesongSectionHeader`：分区标题。
- `KesongPlaylistCover`：歌单封面兜底（按歌单名生成渐变唱片封面）。
- Snackbar：全局 `SnackBarThemeData` 采用 floating + 20 圆角 + 左右 20 边距 + 底部安全留白，避免贴底压住 Home Indicator 与迷你播放器。

## 页面状态规范

| 状态 | 规范 |
| --- | --- |
| 加载 | 骨架屏保持最终布局轮廓，不用裸转圈；超过 300ms 才显示，避免闪烁 |
| 空 | `KesongStateView` 说明「为什么空 + 下一步能做什么」，不用只写「暂无数据」 |
| 错误 | 说人话 + 重试按钮；搜索页单源失败只做局部提示，换源失败展示中文原因与步骤 trace |
| 离线 | 能展示缓存内容就展示并标注离线；不能则给网络恢复后的自动重试提示 |
| 未登录 | 引导登录（弹层含扫码 / 手机号两种方式，腾讯人机验证由用户手动完成） |
| 按压 | 可点区域统一 `KesongPressable`，有语义标签，触控 ≥ 44pt |

## 当前页面

- **发现（`/search`）**：品牌 / 问候头、Bento 入口（含探头酥酥）、每日推荐 / 私人 FM / 账号歌单、真实封面的「接着听」卡片、酥酥提示；**点击搜索框才进入聚焦搜索态**，聚焦前不显示音源筛选 / 最近搜索 / 试试搜。
- **搜索**：三源聚合结果（酷狗 / QQ / 酷我）交错混排，同名合并 `+N 源`，音质 / VIP 标签，分页加载与加载中 / 空 / 错误状态齐全。
- **迷你播放器**：底部导航上方悬浮毛玻璃条，封面 + 标题/歌手 + 右侧「上一首 / 播放暂停 / 下一首」三个 44×44 按钮 + 细进度条，点按信息区进入播放页；360dp 窄屏不溢出。
- **播放页（`/player`）**：左上角返回箭头（`arrow_back_ios_new_rounded`，tooltip「返回」）、沉浸背景光晕、封面（圆角/阴影/歌词切换角标）、歌名/歌手/专辑、两行歌词预览（当前句 + 下一句）、操作药丸行（喜欢 / 加入歌单 / 离线状态等）、可拖动进度条、上一首 / 76×76 圆形主播放键 / 下一首、模式 / 队列 / 定时 / 倍速四个工具入口；错误态用统一状态面板展示重试与返回。
- **歌词页**：`LyricStage` 自绘歌词（KRC 逐字优先、LRC 兜底），当前句放大高亮，按舞台整宽居中；上下拖拽进入预览，底部「跳到 m:ss →」点按才 seek，未滑动轻点返回封面；支持偏移校准与歌词共享开关；星光按钮打开歌词海报面板（奶油手账 / 夜色黑胶 / 封面氛围三风格，1080×1440 PNG）。
- **我的（`/library`）**：账号卡（未登录引导 / 已登录头像昵称会员标签与到期时间）、「我喜欢」Hero（左侧显示第一首喜欢歌曲封面，失败回退心形）、账号歌单卡片用 `KesongPlaylistCover` 兜底、最近播放、离线缓存、设置入口只在右上角。**本地库只保留最近播放**，不存在本地收藏页 / 本地歌单页。
- **每日推荐（`/daily`）**：今日推荐数量、播放全部、加载 / 错误重试 / 空态，曲目行复用账号曲目卡片。
- **私人 FM（`/fm`）**：频道选择与开播分离，当前曲目 Hero 卡、频道胶囊、登录引导与错误态；只使用酷狗官方 `personal_recommend`。
- **云端歌单详情（`/playlist`）**：封面 / 歌单名 / 归属与曲数、排序药丸（收藏顺序 / 歌名 / 歌手 / 时长）、播放全部与曲目列表。
- **最近播放（`/recents`）/ 离线缓存（`/cache`）**：缓存页含容量环、收藏优先保留 / 换源自动升级说明、已缓存歌曲与删除。
- **不喜欢的歌（`/dislikes`）**：从设置页「播放」分组进入，支持恢复推荐与清空二次确认。
- **登录弹层**：底部弹层含扫码登录 / 手机号登录两个 tab；统一按酷狗概念版身份，无「官方网页登录」入口；风控时拉起原生人机验证弹层。
- **设置（`/settings`）**：固定毛玻璃页头（`BackdropFilter` + 背景色 86% + `colors.line` 底部分隔线）；四个分组「外观 / 播放 / 体验 / 关于」；主题风格双预览（88dp 迷你场景 + 酥酥图片）、明暗模式、歌词字号、音质偏好与「不喜欢的歌」；体验卡保留触感反馈 / 减弱动效；关于卡展示「可颂音乐」「Kesong Music」、版本号（不展示构建号）与检查更新；页脚为酥酥提示 + 「第三方组件许可」。
- **设计系统（`/design`）**：色板、文字、按钮、胶囊、圆角、骨架屏、空状态总览（验收页）。