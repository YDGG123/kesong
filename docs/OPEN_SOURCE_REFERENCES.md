# 可颂音乐参考来源与许可说明

可颂音乐 App 与官方插件以 **GPL-3.0** 开源。本文档汇总开发过程中参考过的开源项目、公开协议与第三方服务，说明每项能力对应的来源、仓库地址与许可证，方便核对与致谢。

说明：

- 除明确标注“源码内置”的组件外，本项目对下列开源项目的参考均为**协议流程、接口参数、返回结构、错误码语义或交互/布局思路的调研**，实现代码由可颂独立编写，未直接复制或翻译原项目源码。
- QQ 音乐登录、推荐与「不喜欢」的逐项对应文件和许可证全文见 [QQ_LOGIN_SOURCES.md](QQ_LOGIN_SOURCES.md)。
- 通用依赖（Flutter、Riverpod、go_router、crypto、AndroidX Media3 等）不在本文逐条展开，可在 App 内「设置 › 关于 › 第三方组件许可」查看完整列表。

## 一、酷狗音乐与早期产品参考

| 参考项目 | 仓库地址 | 许可证 | 对应能力 |
| --- | --- | --- | --- |
| MoeKoeMusic | <https://github.com/MoeKoeMusic/MoeKoeMusic>（原 `iAJue/MoeKoeMusic`） | GPL-2.0 | 早期产品形态，以及酷狗概念版账号、云歌单、歌单增删、每日 VIP 等接口方案调研；最终 Flutter 与插件实现独立重写，未复用源码 |
| KuGouMusicApi | <https://github.com/MakcRe/KuGouMusicApi> | MIT | 酷狗搜索、歌词、取流、账号歌单、喜欢、私人 FM、每日推荐、概念版身份与设备注册等接口协议与参数结构；歌单搜索（`/v1/search/special`）、公开歌单曲目（`/pubsongs/v2/get_other_list_file_nofilt`）与歌曲评论读写（`rank/newest`、`rank/topliked`、`hot_replylist`、`commentsv3/add`、`commentsv2/reply`、`commentsv2/delcomment`）的协议字段参考 |

## 二、QQ 音乐能力

详细对应关系与 `yakult-green-tea/qq-music-api` 的 MIT 许可证全文见 [QQ_LOGIN_SOURCES.md](QQ_LOGIN_SOURCES.md)。

| 参考项目 | 仓库地址 | 许可证 | 对应能力 |
| --- | --- | --- | --- |
| qq-music-api（`yakult-green-tea`） | <https://github.com/yakult-green-tea/qq-music-api> | MIT | 微信扫码、手机 QQ 扫码、凭证字段、账号资料、歌单、喜欢、会员、云端写入、每日推荐、猜你喜欢；不喜欢列表与增删接口协议 |
| qq-music-api（`Rain120`，上游原作者） | <https://github.com/Rain120/qq-music-api> | MIT | 上述项目的上游协议整理与原始 MIT 许可证 |
| QQMusicApi（`L-1124`） | <https://github.com/l-1124/QQMusicApi> | GPL-3.0 | 手机号验证码登录、安全验证流程、QQ 音乐 App 扫码（`CreateQRCode` + MQTT 5）、不喜欢接口参数与字段语义、歌曲评论读写（`GetHotCommentList` / `GetNewCommentList` / `GetCmCount` / `AddComment` / `DelComment`）协议与参数参考 |
| SoundIsle | <https://github.com/obsidianplusplus/SoundIsle> | GPL-3.0 | 手机号登录交互、官方安全验证页域名策略、登录态字段推断与错误文案语义 |
| CurrentMusicX | <https://github.com/bileizhen/CurrentMusicX> | GPL-3.0 | 猜你喜欢场景目录 `GetRadioSceneConfigs` 与场景池协议事实（仅核对协议，未复制源码） |
| lyren | <https://github.com/huxint/lyren> | MIT | 账号偏好类接口走签名路 `musics.fcg?sign=<zzc>` 的客户端路由调研；其 `ct=20` 档案实测被拒，未采用 |
| QQMusicApi_HelperNext | <https://github.com/LeeDespo/QQMusicApi_HelperNext> | GPL-3.0 | 「不喜欢」当前采用的 Web 账号档案与 `zzc` 签名协议（经真机验证） |
| 腾讯 QQ 音乐开放平台文档 | <https://developer.y.qq.com/docs/edge_harmony#/feature/openApi> | 官方公开文档 | 猜你喜欢为个性化推荐流、请求间隔不低于 500ms 的行为约束 |
| musicdl（`CharlesPikachu`） | <https://github.com/CharlesPikachu/musicdl> | PolyForm Noncommercial 1.0.0 | QQ 音乐歌单搜索（`music.search.SearchCgiService` / `DoSearchForQQMusicMobile`，`search_type:3`，`item_songlist` 字段）与公开歌单详情（`fcg_ucc_getcdinfo_byids_cp.fcg`）协议字段调研；仅核对协议，未复用源码 |
| uta QQ 协议笔记 | <https://docs.rs/crate/uta/0.1.1/source/docs/qq-protocol.md> | 文档参考（Rust crate 源码文档） | QQ 音乐歌单搜索与公开歌单详情接口路径、参数与返回结构交叉核对 |

## 三、网易云音乐能力

| 参考项目 | 仓库地址 | 许可证 | 对应能力 |
| --- | --- | --- | --- |
| NeteaseCloudMusicApi（`MFC-Creations` 社区维护分支） | <https://github.com/MFC-Creations/NeteaseCloudMusicApi> | MIT | 私人漫游 `module/radio_fm_personal_mode.js` 的协议参数：`/api/v1/radio/get` 通过 `mode`（`DEFAULT` / `FAMILIAR` / `EXPLORE` / `SCENE_RCMD`）与 `subMode`（`EXERCISE` / `FOCUS` / `NIGHT_EMO`）切换听歌模式与场景；歌曲与歌单搜索对应 `cloudsearch` 的 `type:1000`（返回 `result.playlists[]` 与 `playlistCount`），公开歌单详情走 `/api/v6/playlist/detail`；歌曲评论读取/写入/点赞（`comments@1`）：`module/comment_add.js` / `comment_reply.js` / `comment_delete.js` / `comment_like.js` 的评论增删与 weapi 点赞协议字段，`weapi` `/api/v1/comment/like` 与 `/unlike` 参数经核对后独立实现，未复制源码 |

## 四、第三方补源与洛雪（LX Music）脚本兼容

| 参考项目 / 服务 | 地址 | 许可证 / 类型 | 对应能力 |
| --- | --- | --- | --- |
| LX Music 桌面版 | <https://github.com/lyswhut/lx-music-desktop> | Apache-2.0 | 洛雪自定义音源 `.js` 脚本接口规范（`lx.on/send`、`inited`、`request`、`musicUrl` 等）；可颂兼容层 `lx_js_shim` 按规范独立实现，未复用源码 |
| LX Music 移动版 | <https://github.com/lyswhut/lx-music-mobile> | Apache-2.0 | 移动端洛雪脚本行为与平台语义对照 |
| musicdl | <https://github.com/CharlesPikachu/musicdl> | PolyForm Noncommercial 1.0.0 | 多平台聚合搜索架构调研与第三方解析源清单实测（煎饼搜、布谷、米兔、cyapi、巡回寺 API）；QQ 备源的 cyapi 公共 apikey 与请求参数沿用该公开源码，仅作协议对接与实测筛选，未复制解析逻辑 |
| cyapi | <https://cyapi.top/> | 非开源第三方服务 | QQ 音乐社区备用音源接口（`/API/qq_music.php`，320K MP3） |
| 巡回寺 API | <https://api.xunhuisi.store/> | 非开源第三方服务 | QQ 音乐社区备用音源接口（`/API/QQMusic/Song.php`，M4A AAC） |
| vkeys | <https://api.vkeys.cn/> | 非开源第三方服务 | 旧 QQ 补源接口；上游长期异常，已于 2026-12-29 从内置插件下线 |
| 煎饼搜 | <https://www.jbsou.cn/> | 非开源第三方服务 | QQ / 酷狗 / 酷我 / 网易云社区备用音源解析 |
| 布谷音乐 | <https://buguyy.top/> | 非开源第三方服务 | QQ / 酷狗 / 酷我 / 网易云社区备用音源解析 |
| 米兔音乐 | <https://www.qqmp3.vip/> | 非开源第三方服务 | QQ / 酷狗 / 酷我 / 网易云社区备用音源解析 |

## 五、界面与布局参考

| 参考项目 | 仓库地址 | 许可证 | 对应能力 |
| --- | --- | --- | --- |
| Harmony-Music | <https://github.com/anandnet/Harmony-Music> | GPL-3.0 | 手机横屏播放页双栏与响应式布局思路；后续横屏界面已按可颂自己的设计稿重做 |

## 六、源码内置组件

| 组件 | 仓库地址 | 许可证 | 用途 |
| --- | --- | --- | --- |
| quickjs-ng（0.18.0） | <https://github.com/quickjs-ng/quickjs> | MIT | Android / iOS 内置的 JavaScript 引擎，用于插件与洛雪脚本的沙箱运行时（源码位于 `android/app/src/main/cpp/quickjs/` 与 `ios/QuickJSKit/`） |
| audio_metadata_reader（1.8.1，Dart pub 依赖） | <https://github.com/ClementBeal/audio_metadata_reader> | MIT | 读取音频内嵌标签、封面与歌词（mp3/flac/m4a/wav/ogg/opus 等），并负责 mp3/flac/m4a/mp4/wav/ape 的标签写回（`LocalMusicTagService` 调用；ogg/opus/raw aac 等无写回能力的格式在宿主侧直接拒绝编辑） |
| AutoEq | <https://github.com/jaakkopasanen/AutoEq> | MIT | 内置 24 款耳机 AutoEq 校正数据（`oratory1990` / `crinacle` 的 ParametricEQ 结果，随 App 打包为 `assets/audio_effects/autoeq_builtin.json`，保留原始预衰减与 PK / LSC / HSC 参数，数据文件内标注来源与 MIT 许可；未复制项目源码） |

## 插件实现说明

可颂的插件机制（`.mplugin` 清单、官方签名校验、能力声明 `search@1 / songs@1 / playback.audio@1 / lyrics@1 / auth@1 / library@1 / recommendations@1 / mutations@1 / comments@1 / playback.effects@1`、`host.*` 宿主 API、QuickJS 沙箱与权限控制）由可颂自研，无外部参考实现；插件中涉及的平台协议、脚本接口规范与第三方服务来源见上表。

## 许可与更正

- 本文档列出的 MIT、Apache-2.0、GPL-3.0 许可证均与可颂的 GPL-3.0 兼容。
- **MoeKoeMusic（GPL-2.0）与 musicdl（PolyForm Noncommercial 1.0.0）仅作产品形态、接口协议与架构调研，未复用其源代码**；如后续需要直接复用其代码，需先重新评估许可证兼容性并补充署名与许可说明。
- 第三方补源服务（cyapi、巡回寺 API、煎饼搜、布谷、米兔；已下线的 vkeys）为非开源第三方服务，可颂仅通过其公开接口获取解析结果，未使用其代码或项目仓库。
- 如权利人认为本文档的归属、参考范围或许可证描述存在遗漏或错误，请通过项目仓库 Issue 联系，我们会及时更正。
