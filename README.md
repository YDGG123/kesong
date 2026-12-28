<p align="center">
  <img src="assets/branding/app_icon.webp" width="112" alt="可颂音乐图标" />
</p>

<h1 align="center">可颂音乐 · Kesong Music</h1>

<p align="center">
  <strong>把歌，烤得刚刚好；再冒个泡。</strong><br />
  耳朵的小面包房 · Android / iOS 双端开源音乐播放器
</p>

<p align="center">
  <a href="https://ydgg123.cv/">官网</a> ·
  <a href="#界面">界面</a> ·
  <a href="#功能">功能</a> ·
  <a href="#酷狗概念版--每日-vip">酷狗概念版</a> ·
  <a href="#下载安装">下载安装</a> ·
  <a href="#本地构建">本地构建</a> ·
  <a href="#项目结构">项目结构</a> ·
  <a href="#文档">文档</a> ·
  <a href="#开源许可">开源许可</a>
</p>

<p align="center">
  一只爱听歌的酥酥，把多平台搜歌、逐字歌词、歌词海报和离线缓存，<br />
  装进一间暖乎乎的小面包房。没有冷冰冰的推荐，只有刚好对味的那首歌。
</p>

## 为什么是可颂

- **不打扰你听歌**：没有开屏广告、弹窗和多余推送。
- **安装即用，不部署云端**：设置与离线缓存留在本机；登录后歌单、喜欢与「不喜欢」按当前平台账号同步。
- **免费开源，不刷推荐流**：没有无限下滑的信息流，找到就听。
- **Android & iOS 双端**：同一套体验，安装包直接下载；代码全部开源。

## 界面

<p align="center">
  <img src="docs/assets/landscape-hero.webp" width="100%" alt="可颂音乐横屏：左沉浸歌词 · 右常驻控制台" />
</p>

<table>
  <tr align="center">
    <td width="25%"><img src="docs/assets/shot-discover.webp" alt="奶油烘焙主题发现页：问候式品牌头与想听点什么" /><br /><sub><b>发现</b> · 奶油烘焙</sub></td>
    <td width="25%"><img src="docs/assets/shot-discover-jelly.webp" alt="琉璃果冻主题发现页" /><br /><sub><b>发现</b> · 琉璃果冻</sub></td>
    <td width="25%"><img src="docs/assets/shot-player.webp" alt="奶油烘焙主题播放页：封面下显示两行歌词预览" /><br /><sub><b>播放</b> · 两行歌词预览</sub></td>
    <td width="25%"><img src="docs/assets/shot-lyrics.webp" alt="奶油烘焙主题歌词页：整宽居中" /><br /><sub><b>歌词</b> · 整宽居中，拖完再跳</sub></td>
  </tr>
</table>

<p align="center"><sub>奶油烘焙 · 琉璃果冻，两套主题四种心情。完整界面画廊见 <a href="https://ydgg123.cv/gallery.html">官网界面画廊</a>。</sub></p>

## 功能

不堆砌用不上的功能，只把听歌这件事做舒服：找得到、看得清、存得下，换主题的时候心情也跟着换。

### 多平台搜歌，想听的一次找齐

在同一个搜索框里检索酷狗、QQ 音乐与网易云音乐三个平台，歌曲和歌单都能搜，公开歌单可查看详情并一键播放；主源缺歌或受限时，跨平台取流、官方签名补源插件、社区补源与洛雪格式音源脚本会继续尝试补位，减少在几个 App 之间来回跳。

### 歌词不只是看，还能动手翻

播放页封面下直接露出两行歌词；歌词页整宽居中，上下拖动只预览，点「跳到 m:ss」才真正跳转，没滑动时轻点返回封面。支持 KRC / QRC / YRC 逐字高亮、歌词偏移校准和三风格歌词海报。

### 下载与缓存，没网也能听

喜欢的歌可以缓存或下载到本地，账号歌单支持多选或整单批量离线下载，无损 / 高品 / 标准三档可选并预估占用；下载队列可暂停、继续与恢复，失败任务能重试或移除。离线缓存优先本地起播，后台静默尝试升级更高音质；下载与缓存独立成页，已缓存 / 已下载区分清楚，单曲删除、批量清理和导出歌曲都在这里。

### 两套主题，四种心情

奶油烘焙与琉璃果冻，各有浅色和深色，也可跟随系统；圆润曲线、轻动效，拒绝高饱和贴纸感。吉祥物「酥酥」会在发现页、搜索、每日推荐和登录提示里探出头，安静陪着。

### 酷狗、QQ、网易云三账号，各管各的

账号按平台插件化接入，酷狗、QQ 音乐与网易云音乐可以同时登录、随时切换。歌单、「我喜欢」和「不喜欢的歌」只跟随当前平台账号同步，不会串到另一个平台；QQ 账号下有「猜你喜欢」，网易云支持扫码（网易云音乐 App / 微信）或手机号验证码登录，并有每日推荐与「私人漫游」，支持听歌模式与场景选择。

### 官方插件 + 洛雪脚本，音源可扩展

官方签名插件内置，一键检查更新；洛雪格式自定义音源脚本单独分组管理，未添加前不显示。社区补源与脚本按域名限流、风控冷却，作为官方源失效时的兜底。

### 横屏有专门设计，不是把竖屏拉宽

手机横屏有左侧常驻导航与底部停靠 Dock、Bento 横屏首页，设置、每日推荐、歌单详情、插件等二级页都有双栏布局；播放页左边沉浸歌词、右边常驻控制台，弹层改为右侧抽屉。

### 更新不打扰，新版轻轻提醒

启动和回到前台时静默检查更新，发现新版只在「我的」tab、更新条和关于行提示，不弹窗打断你听歌。Android 调起系统安装器，iOS 交给系统分享面板，覆盖安装保留本地数据。

### 原生音频内核

Android Kotlin + Media3，iOS Swift + AVPlayer；支持后台播放、锁屏控制、耳机线控与蓝牙实时歌词。

## 酷狗概念版 · 每日 VIP

可颂的酷狗账号走酷狗官方**概念版通道**，不是第三方音源。用酷狗来源听歌时，会员曲与稳定的高品 / 无损音质靠的是概念版官方会员权益；QQ 音乐等平台账号则走各自账号的官方权益，社区补源只是兜底。

- **官方概念版通道**：用同一个酷狗账号登录，歌单、我喜欢与收藏互通；概念版与标准版的登录凭证不通用，首次需要重新登录一次。
- **每日 VIP 官方福利**：登录后在 App「我的」页账号卡片点**「领取今日概念版 VIP」**即可；当天在官方酷狗概念版 App 领过也生效。建议登录酷狗后顺手把每日 VIP 领上。
- **也能给 QQ 等其他平台补源**：如果同时登录了 QQ 音乐或其他平台账号，酷狗概念版领到每日 VIP 后还能作为**备用音源**：主源拿不到会员曲或无损时，可颂会尝试用酷狗官方源补位，前提是酷狗概念版已登录且当日 VIP 有效。建议酷狗与 QQ 账号都登录：酷狗领每日 VIP，QQ 使用自己账号的官方权益。

> **官方权益优先，社区补源兜底。** 社区补源与洛雪脚本只是补充：当主源缺失、未启用或播放失败时尝试补位，可用性与音质取决于上游，可能降档或临时失效，不能替代酷狗概念版或 QQ 音乐的官方会员权益。

## 下载安装

安装包同时发布在 [GitHub Releases](https://github.com/YDGG123/kesong/releases) 与 [Gitee Releases](https://gitee.com/DsgGyida/kesong/releases)，国内优先走 Gitee。

| 平台（当前正式版 1.0.10） | 安装包 | 说明 |
| --- | --- | --- |
| Android | [`arm64-v8a` APK](https://gitee.com/DsgGyida/kesong/releases/download/v1.0.10/kesong-1.0.10-arm64-v8a.apk) | 大多数现代 64 位手机 · 13.6 MB |
| Android | [`armeabi-v7a` APK](https://gitee.com/DsgGyida/kesong/releases/download/v1.0.10/kesong-1.0.10-armeabi-v7a.apk) | 32 位老设备 · 13.4 MB |
| iOS | [未签名 IPA](https://gitee.com/DsgGyida/kesong/releases/download/v1.0.10/kesong-1.0.10-unsigned.ipa) | 14.1 MB · 需用 TrollStore、轻松签等自签工具安装 |

- Android 7.0 及以上（API 24+），iOS 15.0 及以上。
- iOS 没有上架 App Store，官网只提供未签名 IPA，不提供企业证书、不代签；请确认了解对应工具后再下载。
- 安装包校验值见 [update.json](update.json) 或各 Release 页面；App 内更新会自动校验大小与 SHA-256。

## 本地构建

### 环境要求

- Flutter 3.50 / Dart 3.14
- JDK 17
- Android SDK 36（minSdk 24）
- macOS + Xcode（构建 iOS）

### 检查与运行

```bash
flutter pub get
flutter run
bash scripts/check.sh
```

### 构建 Android 正式包

```bash
bash scripts/build_release.sh
```

输出：

- `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
- `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk`

App 内更新默认读取 Gitee 主清单并回退到 GitHub；需要临时指向别的清单时可用 `KESONG_UPDATE_MANIFEST_URL="http://..." bash scripts/build_release.sh` 覆盖。

Android 正式签名通过 `android/key.properties` 读取，该文件与 keystore 已被 `.gitignore` 忽略，请勿提交到仓库。

iOS 使用 Xcode 打开 `ios/Runner.xcworkspace` 配置签名后归档；自用未签名包可构建后打包为 IPA，交给 TrollStore 或签名工具安装。

## 项目结构

```text
lib/
  app/            应用入口、路由、主题令牌与全局设置
  core/            通用组件、触感反馈、本地存储与版本信息
  features/        功能模块：search / player / account / library / settings / update / design
android/           Kotlin 原生桥接、Media3 播放服务与系统集成
ios/               Swift 原生播放内核、缓存、分享与权限桥接
docs/              架构、设计系统与更新记录
scripts/           质量门禁与正式构建脚本
test/              单元测试与界面流程测试
```

### 技术栈

- Flutter 3.50 / Dart 3.14
- 状态管理：Riverpod 3
- 路由：go_router 18
- 音频内核：Android Kotlin + Media3 / iOS Swift + AVPlayer
- 本地存储与加密：`crypto`、`encrypt`、原生 Keychain / SharedPreferences

## 文档

- [官网 · ydgg123.cv](https://ydgg123.cv/)
- [架构说明](docs/architecture.md)
- [设计系统](docs/design-system.md)
- [更新记录](docs/roadmap.md)
- [QQ 音乐登录来源与许可说明](docs/QQ_LOGIN_SOURCES.md)
- [参考来源与许可说明总览](docs/OPEN_SOURCE_REFERENCES.md)

## 参与贡献

欢迎提交 Issue 和 Pull Request。提交代码前请先运行：

```bash
bash scripts/check.sh
```

请不要提交账号凭证、签名密钥、`android/key.properties` 或构建产物。反馈问题时尽量附上机型、系统版本、复现步骤与截图。

## 开源许可

本项目基于 **GNU General Public License v3.0（GPL-3.0）** 开源，详见 [LICENSE](LICENSE)。

可颂是非官方的第三方音乐客户端，与酷狗音乐、QQ 音乐等平台没有关联；软件内搜索、播放的歌曲版权归各音乐平台与权利人所有，请遵守平台服务条款与当地法律法规。

项目中参考的第三方开源协议、项目来源与许可证信息见 [参考来源与许可说明总览](docs/OPEN_SOURCE_REFERENCES.md)。