<p align="center">
  <img src="assets/branding/app_icon.webp" width="112" alt="可颂图标" />
</p>

<h1 align="center">可颂音乐 · Kesong Music</h1>

<p align="center">
  <strong>耳朵的小面包房。</strong><br />
  Android / iOS 双端开源音乐播放器
</p>

<p align="center">
  <a href="README.md">简体中文</a> · <a href="README.en.md">English</a>
</p>

<p align="center">
  <a href="https://ydgg123.cv/">官网</a> ·
  <a href="https://ydgg123.cv/gallery.html">界面画廊</a> ·
  <a href="#界面">界面</a> ·
  <a href="#功能亮点">功能亮点</a> ·
  <a href="#下载安装">下载安装</a> ·
  <a href="#本地构建">本地构建</a> ·
  <a href="#项目结构">项目结构</a> ·
  <a href="#文档">文档</a> ·
  <a href="#插件开发">插件开发</a> ·
  <a href="#开源许可">开源许可</a>
</p>

<p align="center">
  <img src="docs/assets/kesong-demo.gif" width="100%" alt="可颂音乐演示：发现、播放、逐字歌词、实时音效、歌词海报、三平台评论与离线下载" />
</p>

## 界面

<p align="center">
  <img src="docs/screenshots/m13.2-cream-discover-covers.png" width="22%" alt="奶油烘焙 · 发现" />
  &nbsp;
  <img src="docs/screenshots/m13.2-cream-player.png" width="22%" alt="奶油烘焙 · 播放" />
  &nbsp;
  <img src="docs/screenshots/m13-jelly-discover.png" width="22%" alt="琉璃果冻 · 发现" />
  &nbsp;
  <img src="docs/screenshots/m13.2-jelly-player.png" width="22%" alt="琉璃果冻 · 播放" />
</p>

<p align="center"><sub>奶油烘焙 · 琉璃果冻，两套主题四种心情。更多实机界面见 <a href="https://ydgg123.cv/gallery.html">官网界面画廊</a>。</sub></p>

## 功能亮点

- **多平台搜索与补源换源**：聚合酷狗、QQ 音乐、网易云音乐搜索歌曲与歌单，支持公开歌单详情、社区补源解析、同名歌曲合并与跨源匹配。搜索结果可按「搜索音质」临时切换标准 / 高品 / 无损试听，也能给单曲单独指定音质，播放、下载与导出统一按生效档位，不改全局设置。
- **账号与云端歌单**：支持酷狗、QQ 音乐、网易云音乐账号，同步云端歌单、收藏与账号数据；发现页会按当前账号口味推荐歌单，每天更新，QQ 音乐可刷新换一批。
- **歌曲评论**：网易云音乐、QQ 音乐与酷狗音乐支持查看最热 / 最新评论与楼中楼，登录后可发评论、删除自己的评论，网易云音乐与酷狗音乐支持回复楼中楼，网易云音乐支持点赞与主楼草稿自动保存。
- **私人 FM 与每日推荐**：独立选台与开播，推荐内容持续更新。
- **逐字歌词与海报**：KRC 逐字高亮、点句跳转、滑动切歌、歌词偏移校准与三风格歌词海报。
- **实时音效与耳机校正**：内置 10 段均衡器、低/高频搁架、声场宽度、前级与限幅，12 个预设与自定义预设导入导出；支持 24 款耳机 AutoEq 校正。
- **离线播放**：音频、封面与歌词自动缓存，断网也能继续听；账号歌单支持多选或整单批量离线下载，队列可暂停、恢复与重试，已下载歌曲长期保留、不参与自动淘汰。
- **本地音乐**：Android 可直接扫描本机音频，iOS 可从「文件」导入音频，并只读连接 Apple Music 资料库中已下载的无 DRM 歌曲；支持封面、内嵌歌词与同名 `.lrc`、在线补齐开关、标签编辑、重命名、删除、纯本机歌单，以及歌曲 / 专辑 / 歌手 / 文件夹 / 歌单五段浏览与排序。
- **迷你播放条收起态**：播放条可收起到右下角，只留一张会随播放进度旋转的唱片；暂停与缓冲时静止，外圈显示进度，轻点唱片即可展开，状态全局记忆。
- **原生音频内核**：Android Kotlin + Media3，iOS Swift + AVPlayer；支持后台播放、锁屏控制、耳机线控与蓝牙歌词。
- **双主题与酥酥**：奶油烘焙 / 琉璃果冻两套皮肤，支持浅色、深色与跟随系统，吉祥物「酥酥」贯穿全站。
- **App 内更新**：检查新版、下载并校验安装包，覆盖安装保留本地数据；Android 调起系统安装器，iOS 交给系统分享面板。
- **更稳的起播与取流**：起播迟迟没有声音会自动重试并尝试备用直链，缓存失败会显示原因并可一键重试；第三方音源返回加密音频格式时自动跳过并继续尝试其他音源，播放失败重试会避开刚失败的解析器；多洛雪脚本并发取流更稳定，减少被本地并发上限误拦。
- **插件扩展**：通过 `.mplugin` 插件接入音源、账号、歌词、评论与音效数据等内容，第三方可基于 [`plugin-dev/`](plugin-dev/README.md) 中的规范与工具链开发，详见[插件开发](#插件开发)。

## 下载安装

安装包同时发布在 [GitHub Releases](https://github.com/YDGG123/kesong/releases) 与 [Gitee Releases](https://gitee.com/DsgGyida/kesong/releases)，国内优先走 Gitee。

| 平台（当前正式版 1.0.17） | 安装包 | 说明 |
| --- | --- | --- |
| Android | [`arm64-v8a` APK](https://gitee.com/DsgGyida/kesong/releases/download/v1.0.17/kesong-1.0.17-arm64-v8a.apk) | 大多数现代 64 位手机 · 14.3 MB |
| Android | [`armeabi-v7a` APK](https://gitee.com/DsgGyida/kesong/releases/download/v1.0.17/kesong-1.0.17-armeabi-v7a.apk) | 32 位老设备 · 14.1 MB |
| iOS | [未签名 IPA](https://gitee.com/DsgGyida/kesong/releases/download/v1.0.17/kesong-1.0.17-unsigned.ipa) | 14.9 MB · 通过信任的签名安装工具或侧载工具安装 |

- Android 7.0 及以上（API 24+），iOS 15.0 及以上。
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

iOS 使用 Xcode 打开 `ios/Runner.xcworkspace` 配置签名后归档；自用未签名包可构建后打包为 IPA，用常用的签名安装工具或侧载工具安装。

## 插件开发

可颂音乐支持通过 `.mplugin` 插件扩展能力，音源、账号、歌词、评论、音效数据等都可以由插件提供。面向第三方开发者的规范、SDK 与工具链放在 [`plugin-dev/`](plugin-dev/README.md)：

- [插件开发文档总览](plugin-dev/README.md)：插件基础、宿主 API 与各能力规范
- [第三方账号插件规范](plugin-dev/capabilities/account.md)：登录、云端歌单、「我喜欢」与多平台数据隔离
- [TypeScript 类型声明](plugin-dev/sdk/README.md)：`@kesong/plugin-sdk`（开发期类型，不进入插件包）
- [JSON Schema](plugin-dev/schema/README.md)：`plugin.json` 与 `effects.json` 结构校验
- [本地 CLI（`kesong-plugin`）](plugin-dev/cli/README.md)：纯 Node.js 校验、打包、签名与密钥生成
- [示例插件](plugin-dev/examples/README.md)：最小音源、账号、评论、音效数据四个模板

```bash
cd plugin-dev
node cli/kesong-plugin.mjs validate examples/minimal-source
node cli/kesong-plugin.mjs pack examples/minimal-source -o /tmp/acme-minimal-source.mplugin
```

生成的 `.mplugin` 可在 App 的插件页手动安装。第三方插件请使用自己的签名密钥和保留来源 id 之外的来源 id；`kugou`、`qq`、`netease` 等保留来源 id 仅限内置官方插件使用。

## 项目结构

```text
lib/
  app/            应用入口、路由、主题令牌与全局设置
  core/            通用组件、触感反馈、本地存储与版本信息
  features/        功能模块：search / player / account / local_music / library / plugins / audio_effects / settings / update / design
android/           Kotlin 原生桥接、Media3 播放服务与系统集成
ios/               Swift 原生播放内核、缓存、分享与权限桥接
docs/              架构说明、更新记录与开源许可说明
plugin-dev/        第三方插件开发规范、SDK 类型、Schema、CLI 与示例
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
- [插件开发文档](plugin-dev/README.md)
- [架构说明](docs/architecture.md)
- [更新记录](docs/roadmap.md)
- [参考来源与许可说明](docs/OPEN_SOURCE_REFERENCES.md)
- [QQ 音乐登录来源与许可说明](docs/QQ_LOGIN_SOURCES.md)

## 参与贡献

欢迎提交 Issue 和 Pull Request。提交代码前请先运行：

```bash
bash scripts/check.sh
```

请不要提交账号凭证、签名密钥、`android/key.properties` 或构建产物。反馈问题时尽量附上机型、系统版本、复现步骤与截图。

## 开源许可

本项目基于 **GNU General Public License v3.0（GPL-3.0）** 开源，详见 [LICENSE](LICENSE)。

可颂是非官方的第三方音乐客户端，与酷狗音乐、QQ 音乐等平台没有关联；软件内搜索、播放的歌曲版权归各音乐平台与权利人所有，请遵守平台服务条款与当地法律法规。

项目中参考的第三方开源协议、项目来源与许可证信息见 [QQ 音乐登录来源与许可说明](docs/QQ_LOGIN_SOURCES.md)。