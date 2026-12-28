# QQ 音乐账号登录与推荐接口来源及许可说明

> 可颂 App 与官方插件的参考来源总览见 [OPEN_SOURCE_REFERENCES.md](OPEN_SOURCE_REFERENCES.md)。
最后更新：2026-12-21

本文档用于公开说明可颂音乐中 **QQ 音乐账号登录、每日推荐与私人电台**能力的参考来源、参考范围与许可证信息，适用于：

- 官方插件 `kesong-qq`（`plugins/qq/index.js`）中的微信扫码、手机 QQ 扫码、QQ 音乐 App 扫码、手机号验证码登录，以及每日推荐、猜你喜欢（听歌模式、音乐风格与场景）推荐实现（`kesong-qq` 1.4.0）；
- 可颂音乐宿主（App）中的通用短信登录弹层、应用内隔离网页弹层、腾讯安全验证页入口（`lib/features/plugins/auth/plugin_auth_models.dart`、`plugin_account_manager.dart`、`ui/plugin_login_sheet.dart`），以及 QQ 音乐 App 扫码使用的通用 WebSocket 桥（`lib/features/plugins/capabilities/plugin_websocket.dart`、`host_bridge.dart`、`runtime/plugin_js_glue.dart`）。

相关实现均为独立编写的 Dart / JavaScript 代码；下方开源项目用于确认公开协议流程、接口参数、返回结构与错误码语义，**没有直接复制或翻译其源码文件**。仅包含对第三方公开协议事实与错误码含义的参考。若后续需要直接复用其中代码，应同时遵守对应项目的许可证（尤其是 GPL-3.0 的署名与相同方式共享要求）。

## 参考的开源项目

### 1. 微信扫码 / 手机 QQ 扫码与账号接口

| 项目 | 地址 | 许可证 | 参考内容 |
| --- | --- | --- | --- |
| `yakult-green-tea/qq-music-api` | <https://github.com/yakult-green-tea/qq-music-api> | MIT | QQ 音乐 `musicu.fcg` 请求结构、微信扫码与手机 QQ 扫码登录流程、凭证字段、账号资料库 / 歌单 / 喜欢 / 会员与云端写入接口协议；每日推荐与猜你喜欢推荐接口与参数 |
| `Rain120/qq-music-api`（上游原作者） | <https://github.com/Rain120/qq-music-api> | MIT | 上述项目的上游协议整理与原始 MIT 许可证；`yakult-green-tea/qq-music-api` 的 `ATTRIBUTION.md` 记录了来源与贡献者 |

`kesong-qq` 的扫码登录与账号接口在早期版本（1.1.0）中即参考了该项目的协议实现并移植为插件内的独立 JavaScript 代码；MIT 许可证全文见本文档末尾。

### 2. QQ 音乐手机号验证码登录与 QQ 音乐 App 扫码登录

| 项目 | 地址 | 许可证 | 参考内容 |
| --- | --- | --- | --- |
| `L-1124/QQMusicApi` | <https://github.com/l-1124/QQMusicApi> | GPL-3.0 | **手机号登录**：`music.login.LoginServer` 的 `SendPhoneAuthCode` / `Login`、`tmeAppid` / `areaCode` / `phoneNo` / `code` / `loginMode` 参数、`tmeLoginMethod=3` 与 `tmeLoginType=0`、`20276` 安全验证与 `securityURL`、频率限制与验证码/绑定错误码；参考 `qqmusic_api/modules/login.py`、`examples/phone_login.py`、`docs/tutorial/login.md` 与 `qqmusic_api/models/request.py`。**QQ 音乐 App 扫码**：`music.login.LoginServer/CreateQRCode`（`tmeAppID=qqmusic`、Android profile `ct=11` / `cv=20090008`，`comm` 为 `ct=23` / `cv=0`）、`wss://mu.y.qq.com:443/ws/handshake` 的 MQTT 5 握手与 `Sec-WebSocket-Protocol: mqtt`、`management.qrcode_login/{qrcodeID}` 订阅、CONNACK `0x9C/0x9D` 与 `ServerReference` 重定向、用户属性 `hashTag/clientTag/userID` 与订阅属性 `authorization=tmelogin`、`pubsub=unicast`、下行 `User Property: type` 的 `scanned/canceled/timeout/loginFailed/cookies` 状态机、`cookies.qqmusic_uin/qqmusic_key` 换取凭证与 `Login`（`musicid` / `qrCodeID` / `token`、`tmeLoginType=6`）；参考 `qqmusic_api/modules/login.py`（`_get_mobile_qr`、`checking_mobile_qrcode`、`_connect_mobile_mqtt`、`_handle_mobile_message`）、`qqmusic_api/utils/mqtt.py` 与 `qqmusic_api/core/versioning.py` |
| `obsidianplusplus/SoundIsle` | <https://github.com/obsidianplusplus/SoundIsle> | GPL-3.0 | 原生客户端手机号登录交互与安全验证行为：`App/Core/QQMusicClient.swift` 中对 `SendPhoneAuthCode` 原始响应 `code` / `data.securityURL` 的处理、`Login` 内层业务码校验、`loginType` 缺失时按 `musickey` 的 `W_X` 前缀推断、错误文案语义；`App/Core/QQWebPolicy.swift`、`App/Views/AccountViews.swift`、`Docs/Wiki/Account.md` 中的官方安全验证页域名策略与用户手动完成验证流程 |

### 3. 每日推荐与猜你喜欢（听歌模式 / 音乐风格与场景）

| 来源 | 地址 | 许可证 | 参考内容 |
| --- | --- | --- | --- |
| `yakult-green-tea/qq-music-api` | <https://github.com/yakult-green-tea/qq-music-api> | MIT | 每日推荐 `music.srfDissInfo.aiDissInfo / uniform_get_Dissinfo`（`dirid=202`、`optype=3`、`tag=1`、`userinfo=0`、`pic_dpi=300`）、猜你喜欢 `music.radioProxy.MbTrackRadioSvr / get_radio_track`（`id=99`、`firstplay=1`、`num=15`，听歌模式/风格场景通过 `ext.scene_id=<poolId 字符串>` 生效），以及从 `GetRadioSceneConfigs` 目录取 `Ext.pool_id` 的写法；参考 `src/services/recommend/dailySongs.ts`、`guessYouLike.ts`、`guessYouLikeModes.ts`。其 `preferences.ts` 的 `ProfileScore` / `UserProfileSettingSvr/SetUserProfile` 仅作资料记录，「我的音乐偏好」本版本未接入 |
| `bileizhen/CurrentMusicX` | <https://github.com/bileizhen/CurrentMusicX>（PR #180，commit `1509968f5cb604e26a92d4f776f3f5059a71e405`） | GPL-3.0 | 猜你喜欢场景目录 `music.startup.RadioConfig / GetRadioSceneConfigs`（`TopConfigList` 听歌模式、`ConfigList` 音乐风格与场景、`SelectConfigList` 默认选中、`Ext.pool_id`）与 `get_radio_track` 场景池的协议事实；该项目的顶层 `pool_id` / `scene_id` 参数经真实账号实测不生效，插件按实测结果改用 `ext.scene_id`；仅作协议事实核对，未复制其源码 |
| 腾讯 QQ 音乐开放平台文档 | <https://developer.y.qq.com/docs/edge_harmony#/feature/openApi> | 官方公开文档 | 猜你喜欢为无限个性化推荐流、每次固定数量、请求间隔需不低于 500ms（过快可能返回与上次相同的结果）的行为约束；插件侧按 520ms 间隔节流 |

### 4. 平台公开文档

- 腾讯《QQ 音乐隐私保护指引》中关于手机号验证码登录及账号绑定的公开说明：<https://privacy.qq.com/document/priview/0b0dc16a0f004a35b77b7fd48a0b125b/?external=true>
- 手机号登录要求手机号已绑定 QQ / 微信账号；插件不绕过人机验证与风控，遇到 `20276` 时只把腾讯返回的官方 `securityURL` 交给用户手动完成验证。

## 我们的实现范围

- 插件侧（`kesong-qq` 1.4.0）：
  - 推荐能力注册 `recommendations@1`：`getDailySongs()` 调用每日推荐接口返回当天歌曲；`getRecommendationEntries()` 只返回「猜你喜欢」（`guess`，`personal: true`）一个入口，不再暴露雷达刷歌；`getFmChannels()` 复用该入口作为可直达频道；`getFmOptions(channelId)` 调用 `GetRadioSceneConfigs` 解析「听歌模式」（探索 / 默认 / 熟悉）与「音乐风格与场景」两组可选项，返回 `{groups, selectedId, subtitle}`，图标统一转 HTTPS 并过滤无效 `pool_id` / 空名称，优先按 `SelectConfigList` 选中，否则默认选中名称含「默认」或 `1000` 的模式；`getFmTracks(channelId, optionId)` 未传选项时按默认 `get_radio_track` 取一批，传入合法 `optionId` 时以 `ext.scene_id=<poolId 字符串>` 取对应池子（数字类型或非 `poolId` 的配置 Id 不生效，非法选项直接报错），按 520ms 节流且返回 `hasMore: true` 的无限流；`reportFmFeedback(song, report)` 沿用 `feedback.optionId` 领下一批，重复的 `play` / `garbage` 反馈不做远端「不喜欢」拉黑，仅用于续批（`AddDislike` 接口未接入）；推荐接口返回凭证失效（`1000` / `104400` / `104401`）时转为 `authRequired`；「我的音乐偏好」滑条暂未接入；
  - `getLoginMethods` 暴露 `微信扫码`、`手机 QQ 扫码`、`QQ 音乐 App 扫码`、`手机号验证码` 四种方式；
  - `sendSmsCode(phone)` 调用 `SendPhoneAuthCode`，处理成功、`20276` 安全验证地址、频率限制与参数错误；
  - `smsLogin(phone, code)` 调用 `Login`，校验内层业务码，归一化凭证并复用现有的会话刷新与账号资料 / 会员读取逻辑；
  - `trustedCaptchaUrl` 仅接受腾讯官方 HTTPS 域名（`qq.com`、`tencent.com` 及其子域，端口 443）；
  - `createQrLogin('qqmusic')` 调用 `CreateQRCode` 取得二维码图片与 `qrcodeID`，返回 `qrId` / `imageDataUrl` / `pollIntervalMs=1500`；首次轮询时以 `Sec-WebSocket-Protocol: mqtt` 连接 `wss://mu.y.qq.com:443/ws/handshake`，发送 MQTT 5 `CONNECT`（Authentication Method `pass`，用户属性 `tmeAppID=qqmusic`、`business=management`、`hashTag` / `userID` 为 `qrcodeID`、`clientTag=management.user`），收到 `0x9C/0x9D` 且带 `ServerReference` 时按参考实现重定向最多 3 次；成功后发送 `SUBSCRIBE management.qrcode_login/{qrcodeID}`（QoS 0，属性 `authorization=tmelogin`、`pubsub=unicast`）；
  - 轮询时读取下行 `PUBLISH` 的 MQTT 5 用户属性 `type`：`scanned` 返回待确认提示，`canceled` / `timeout` / `loginFailed` 分别收尾并关闭连接，`cookies` 取 `qqmusic_uin` / `qqmusic_key` 后调用 `Login`（`musicid` / `qrCodeID` / `token`，`tmeLoginType=6`）并复用凭证归一化、会员/资料读取与会话保存；长连接按服务端保活间隔发送 `PINGREQ`，切换方式或关闭弹层时 `cancelLogin` 关闭全部 App 扫码连接；旧宿主缺少 `host.net.websocket` 时返回可读升级提示。
- 宿主侧：
  - `PluginSmsCodeResult` 解析插件的 `{retryAfterMs, captchaUrl}` 返回，并对 `captchaUrl` 做同样的腾讯官方 HTTPS 域名白名单校验；
  - `PluginLoginSheet` 在 `sendSmsCode` 返回需要安全验证时自动弹出宿主应用内紧凑隔离网页卡片（`pluginWebSessionProvider` 的 `captchaMode`：iOS 临时 `WKWebsiteDataStore.nonPersistent()` / Android 独立 WebView，不拉系统浏览器，也无手动「已完成」按钮）；原生只读观察验证页顶层跳转到腾讯域名或出现可见的「验证成功 / 验证通过」等状态文案，并接收页面 `window.close()` 完成信号后自动关闭，随后自动重发一次短信验证码；用户取消、超时或打不开时保留「去安全验证」手动入口，仍只加载插件层校验过的腾讯官方 HTTPS `securityURL`，不自动绕过验证；
  - 宿主新增通用 `host.net.websocket.open/send/receive/close` 能力（`lib/features/plugins/capabilities/plugin_websocket.dart` 与 `host_bridge.dart`）：只允许 `wss://` 443 端口且域名必须在插件清单 `hosts` 白名单内，复用 `net` 权限；限制请求头数量与总字节、禁止保留头与 CR/LF；同时最多 8 条连接、同一连接不允许并发 `receive`，插件停用/卸载/重载或启动失败时 `HostBridge.dispose()` 会关闭全部连接；底层用 `HttpClient` 手动完成 HTTP Upgrade 握手以保留精确请求头，再交给 `WebSocket.fromUpgradedSocket`。
- 测试：
  - 插件：`tests/qq-login.test.js`（Node 内置测试运行器，覆盖发码、验证码登录、安全验证、错误码、`loginType` 推断、边界输入，以及 QQ 音乐 App 扫码的二维码创建、MQTT 重定向与订阅、二进制分包、扫码/成功/取消/过期/失败/凭据缺失事件、取消关闭连接、连接重试、重定向上限、非法重定向、订阅拒绝、旧宿主降级与保活 `PINGREQ`）；
  - 宿主：`test/plugin_auth_test.dart`、`test/plugin_login_ui_test.dart`（安全验证地址校验、验证入口、打开失败提示与验证后重试）、`test/plugin_websocket_test.dart`（WSS/端口/白名单/权限校验、请求头透传、文本与二进制收发、超时、关闭事件、`dispose` 与 8 条连接上限）；
  - 推荐能力：插件 `tests/qq-login.test.js`（共 21 项）覆盖入口声明、每日推荐解析 / 未登录 / 参数 / Cookie、猜你喜欢目录解析与去重 / 默认选中 / 空目录报错、选项校验与 `ext.scene_id` 取歌、选项反馈续批、凭证失效 `1000` 转登录；宿主 `test/plugin_cloud_test.dart`（`getRecommendationEntries`、`getFmOptions` 目录解析 / https 归一化 / 去重 / 默认选中 / 坏数据过滤、`getFmTracks` 选项透传与反馈 JSON `optionId`）、`test/app_flow_test.dart`（QQ 发现页单入口「猜你喜欢」替换私人 FM、点风格直接按选项开播、切回酷狗恢复）、`test/fm_plugin_mode_test.dart`（先展示目录不自动开播、点选开播、重复点不重开、反馈沿用选项、播放中换玩法重开、目录失败降级默认开播与重试、旧插件直接开播、来源透传、切账号停止与频道偏好隔离、未登录文案）。

## 许可证与更正

- 可颂音乐 App 采用 **GPL-3.0** 开源；官方插件源码与 App 保持同一开源许可体系。上述参考项目中的 MIT / GPL-3.0 许可证均与 GPL-3.0 兼容；但本项目对 `L-1124/QQMusicApi` 与 `SoundIsle` 仅作协议与行为参考（包括 QQ 音乐 App 扫码的 `CreateQRCode` 与 MQTT 5 协议流程），对 `yakult-green-tea/qq-music-api` 的每日推荐 / 猜你喜欢实现与 `bileizhen/CurrentMusicX` 的场景目录协议仅作协议与参数参考并独立重写，未复制其源码。
- 如果权利人认为本文档中的归属、参考范围或许可证描述存在遗漏或错误，请通过项目仓库 Issue 联系，我们会及时更正。

## 附录：`yakult-green-tea/qq-music-api` 保留的 MIT 许可证

```text
MIT License

Copyright (c) 2019

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
