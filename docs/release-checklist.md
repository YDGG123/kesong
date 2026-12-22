# 发布前检查表

## 代码与版本

- [ ] 确认工作区干净，`bash scripts/check.sh` 全绿（format / analyze / tests）。
- [ ] 更新 `pubspec.yaml` 的 `version` 为本次版本名，并同步 `lib/core/app_info.dart` 的兜底版本常量。
- [ ] 确认 Android `applicationId`、iOS Bundle Identifier 与显示名称「可颂音乐」未变化。
- [ ] 确认内置官方插件包版本与 `assets/plugins/` 中文件一致。

## 构建安装包（macOS）

### Android 正式包

准备正式签名文件与 `android/key.properties`（不入库），然后执行：

```bash
bash scripts/build_release.sh
```

产物：

- `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`
- `build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk`

分架构包必须保持 `force-version-code-ignoring-abi=true`，确保各 ABI 包版本一致，App 内更新才能正确比较。

### iOS 未签名 IPA

```bash
flutter build ipa --release --no-codesign
```

将 `build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app` 放入 `Payload/` 后压缩为 `kesong-<版本>-unsigned.ipa`。

### 校验

- [ ] 用 `aapt dump badging` 检查 `package` 版本名与 `application-label` 为「可颂音乐」。
- [ ] 用 `apksigner verify --print-certs` 检查 APK 使用与上一正式版相同的签名证书。
- [ ] 用 `unzip -l` 检查两个 APK 只含各自 ABI 的 `lib/`，确认 APK/IPA 内含内置插件资源。
- [ ] 计算三个安装包的字节数与 SHA-256，用于更新清单与官网下载区。

## 更新清单与官网

- [ ] 用 `python3 scripts/gen_update_json.py` 生成新的 `update.json`，确认三平台大小与 SHA-256 和产物一致，并保留历史版本说明。
- [ ] 同步更新 `docs/index.html` 与线上官网：版本号、发布时间、下载链接、文件大小、SHA-256、更新日志；公开页面只展示版本名。
- [ ] 本地打开官网检查桌面端与移动端布局、主题切换与下载链接。

## 发布

- [ ] 确认提交范围，提交信息写清版本与要点。
- [ ] 推送公开仓库，打与 `pubspec.yaml` 版本一致的 tag（如 `v1.0.3`），在 Gitee 与 GitHub 创建 Release 并上传三个安装包。
- [ ] 上传 `update.json` 到正式仓库根目录，确认线上 URL 可访问且内容与本地一致。
- [ ] 部署官网静态文件到服务器并绑定 CDN，确认线上访问正常。
