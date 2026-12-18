# 发布前检查表（M6）

正式发版（提交推送、打 tag、建 Release、上传安装包）之前必须逐项确认，并经用户明确同意。

## 1. 版本与门禁

- [x] 开源许可已定为 GPL-3.0，仓库根目录已放 `LICENSE` 并在 README 说明。
- [x] 确定版本号并同步修改 `pubspec.yaml` 的 `version`（当前 `1.0.0+2`，Android versionCode / iOS build number 跟随后缀 `+N`）。
- [x] `./scripts/check.sh` 全绿（format、analyze 0 问题、全部测试通过）。
- [ ] `flutter build ios --simulator --debug` 与 `flutter build apk --debug` 均通过。
- [ ] README / `docs/roadmap.md` / `docs/architecture.md` / `docs/performance.md` 已更新到本次版本。

## 2. Android 正式包

当前 `android/app/build.gradle.kts` 在存在 `android/key.properties` 时自动使用正式签名，否则回退调试签名（仅本地验收用，不能外发）。正式密钥已生成并放在仓库外：

- keystore：`~/Desktop/KesongSigning/kesong-release.jks`（别名 `kesong`，RSA 4096，有效期 10000 天）
- 签名配置：`android/key.properties`（已被 `.gitignore` 忽略，禁止入库）；同一份配置也备份在 `~/Desktop/KesongSigning/key.properties`

> 务必将 keystore 与密码一起离线备份；丢失后无法覆盖升级，只能换包名重新发布。

如需重建密钥：

```bash
keytool -genkeypair -v -storetype PKCS12 -keystore ~/Desktop/KesongSigning/kesong-release.jks -keyalg RSA -keysize 4096 -validity 10000 -alias kesong
```

`android/key.properties` 内容格式：

```properties
storePassword=***
keyPassword=***
keyAlias=kesong
storeFile=/Users/<you>/Desktop/KesongSigning/kesong-release.jks
```

3. 构建（正式包只打 arm64-v8a 与 armeabi-v7a 分架构包，不含模拟器用的 x86_64）：

```bash
bash scripts/build_release.sh
# 产物：build/app/outputs/flutter-apk/app-arm64-v8a-release.apk / app-armeabi-v7a-release.apk
# 更新清单地址已默认内置（Gitee 主清单 + GitHub 回退），临时覆盖可用 MOE_UPDATE_MANIFEST_URL=...
```

> `android/gradle.properties` 已开启 `force-version-code-ignoring-abi=true`，确保分架构包的 versionCode 仍是 pubspec 的 build 号（否则会被加上 1000×ABI 偏移，App 内更新会漏更新）。

4. 校验签名、版本与 ABI：

```bash
$ANDROID_HOME/build-tools/<版本>/apksigner verify --print-certs build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
$ANDROID_HOME/build-tools/<版本>/aapt2 dump badging build/app/outputs/flutter-apk/app-arm64-v8a-release.apk | head -3
unzip -l build/app/outputs/flutter-apk/app-arm64-v8a-release.apk | grep lib/   # 只应出现 lib/arm64-v8a
```

5. 在 Android 真机安装 release 包做一次完整回归（包括验证 Impeller 正常渲染，不再使用模拟器上的 `enable-impeller false`）。

## 3. iOS 正式包

1. 用 Xcode 打开 `ios/Runner.xcworkspace`，在 Runner target 的 Signing & Capabilities 选择自己的 Team，确认 Bundle ID `com.yd.kesong.music` 唯一，必要时改 Bundle ID。
2. 确认 `Info.plist` 中 `UIBackgroundModes: audio`、ATS 放行保留；启动页背景与 AppIcon 为当前品牌资源。
3. 归档导出：

```bash
flutter build ipa --release
```

或 Xcode Product → Archive → 分发 Ad Hoc / Development（自用设备直接装）。自用不必上架 App Store；如需上架再补隐私清单与审核资料。

## 4. 真机回归清单

### iOS 16.4 真机（基准机）

- [ ] 冷启动到搜索页可交互，启动页奶油底 + 品牌音符正常，无白屏/闪退。
- [ ] 桌面图标为新品牌图标，圆角与边缘正常。
- [ ] 三源搜索「稻香」：结果、封面（含无专辑封面的歌手头像兜底）、VIP/无损标记、筛选、加载更多正常。
- [ ] 播放免费曲与 VIP 曲（vkeys / 海棠解析），进度实时推进，副标题来源正确。
- [ ] 歌词页：逐字高亮当前字清晰可见（重点回归 iOS 16.4 当前字不可见问题）、歌词与歌曲同步不慢半拍、点句跳转、上下拖预览、左右滑切歌、校准偏移。
- [ ] 点击封面来回切换封面/歌词页，转场流畅无闪烁。
- [ ] 退后台/锁屏：通知中心与锁屏显示歌名、歌手、当前歌词句、封面，线控与耳机按键可暂停/切歌。
- [ ] 蓝牙设备（智能手表/车机）连接后设备端播放器能读到歌词与正确的歌手/歌名行。
- [ ] 自动缓存落盘；断网后可离线起播（本地音频 + 本地封面 + 内置歌词）；恢复网络正常。
- [ ] 杀进程重开：登录态、收藏、歌单、最近播放、搜索历史、缓存索引、断点续播恢复，状态为暂停。
- [ ] 账号：扫码登录、手机号登录、腾讯人机验证手动完成、退出登录、token 过期自动续期/失效提示。
- [ ] 我的页、每日推荐、私人 FM（选频道不自动开播）、云端歌单、离线缓存页（删除/清空确认）。
- [ ] 浅色/深色主题、系统大字体、减弱动效开关；VoiceOver 在歌词页只播报当前句。
- [ ] 弱网/断网/单源失败/接口超时不崩溃，错误提示可重试。

### 安卓低端真机

- [ ] 安装 release 包（正式签名），冷启动、桌面图标、启动页正常（Android 12+ 系统启动页图标正常）。
- [ ] 首次启动通知权限引导合理，拒绝后播放不崩溃且能再次开启。
- [ ] 搜索/播放/歌词/换源/自动缓存/离线播放/杀进程恢复与 iOS 行为一致。
- [ ] 后台播放：通知栏封面背景、当前歌词句、歌手、上一首/暂停/下一首、系统进度条正常；通知按钮切歌正常。
- [ ] 锁屏与蓝牙耳机/手表/车机：媒体键切歌、蓝牙设备歌词正常（重点回归歌名字段不混入歌手、歌词不慢半拍）。
- [ ] 返回手势、小屏布局（720×1600 级别）无遮挡、无溢出。
- [ ] 低端机滑动搜索页、歌词逐字滚动帧率达标；连续播放 + 下载 30 分钟内存稳定。
- [ ] 扫码登录与官方 H5 登录在真机走通（用户本人操作，不污染账号）。

## 5. 发布收口

- [ ] 真机回归全部通过，并把截图与性能数据归档到 `docs/screenshots/` 与本目录文档。
- [ ] 确认提交范围，提交信息清楚；推送发布仓库，打 tag、建 Release 并上传安装包。
- [ ] 安装包按 `kesong-<版本>-arm64-v8a.apk` / `kesong-<版本>-armeabi-v7a.apk` / `kesong-<版本>-unsigned.ipa` 上传到 **两边的 Release**（先 Gitee 后 GitHub）。
- [ ] 运行 `python3 scripts/gen_update_json.py ... --previous update.json --output update.json` 生成新清单，提交并推送 `main`（客户端主清单读 Gitee raw、回退读 GitHub raw）。
- [ ] 用旧版包在真机点「检查更新」走通：下载、校验、调起安装器覆盖安装并保留数据。
- [ ] Release 说明按「只展示最新版本」写，旧版本记录收进更新历史。
- [ ] 保留上一版安装包与签名密钥备份，便于回滚。