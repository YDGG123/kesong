# App 内整包更新

可颂的更新方式是**整包覆盖安装**：App 内检查远端清单 → 下载完整安装包 → 校验大小与 SHA-256 → 交给系统覆盖安装。不做增量更新；覆盖安装不需要先卸载，本地数据（登录态、设置、缓存索引、歌单缓存等）保留。

## 配置托管地址

默认编译进包的清单地址有两个（`lib/features/update/update_config.dart`）：

1. 主清单（Gitee）：`https://gitee.com/DsgGyida/kesong/raw/main/update.json`
2. 回退清单（GitHub）：`https://raw.githubusercontent.com/YDGG123/kesong/main/update.json`

`MOE_UPDATE_MANIFEST_URL` 支持英文逗号分隔多个地址：第一个是主清单，其余是回退清单；主清单连不上、HTTP 非 200 或内容无法解析时自动试下一个。可以用 `--dart-define=MOE_UPDATE_MANIFEST_URL=https://.../update.json` 覆盖成单个地址（本地验收常用 `http://10.0.2.2:8765/update.json`），传空值可以关闭「检查更新」。地址必须是 `http://` 或 `https://`，非法项会被忽略。

正式包（只打 arm64-v8a + armeabi-v7a，不含模拟器用的 x86_64）：

```bash
bash scripts/build_release.sh
# 产物：build/app/outputs/flutter-apk/app-arm64-v8a-release.apk / app-armeabi-v7a-release.apk
```

清单由 `scripts/gen_update_json.py` 生成（自动算 size / sha256，并把上一版收进 history）：

```bash
python3 scripts/gen_update_json.py \
  --version 1.0.0 --build 2 --tag v1.0.0 \
  --notes "更新说明" \
  --android-arm64 dist/kesong-1.0.0-arm64-v8a.apk \
  --android-v7a dist/kesong-1.0.0-armeabi-v7a.apk \
  --ios dist/kesong-1.0.0-unsigned.ipa \
  --previous update.json --output update.json
```

生成的 `update.json` 放在仓库根目录并推到 `main`，客户端通过上面的 raw 地址读取。

## 清单格式

`update.json`，UTF-8：

```json
{
  "version": "1.0.0",
  "build": 2,
  "notes": "可颂 1.0.0 正式发布。第一次见面，请多指教！",
  "publishedAt": "2026-12-18T22:00:00+08:00",
  "ios": {
    "url": "https://gitee.com/DsgGyida/kesong/releases/download/v1.0.0/kesong-1.0.0-unsigned.ipa",
    "mirrors": [
      "https://github.com/YDGG123/kesong/releases/download/v1.0.0/kesong-1.0.0-unsigned.ipa"
    ],
    "sha256": "64位小写十六进制",
    "size": 12345678,
    "fileName": "kesong-1.0.0-unsigned.ipa"
  },
  "android": {
    "arm64-v8a": {
      "url": "https://gitee.com/DsgGyida/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk",
      "mirrors": [
        "https://github.com/YDGG123/kesong/releases/download/v1.0.0/kesong-1.0.0-arm64-v8a.apk"
      ],
      "sha256": "64位小写十六进制",
      "size": 21456789,
      "fileName": "kesong-1.0.0-arm64-v8a.apk"
    },
    "armeabi-v7a": {
      "url": "https://gitee.com/DsgGyida/kesong/releases/download/v1.0.0/kesong-1.0.0-armeabi-v7a.apk",
      "mirrors": [
        "https://github.com/YDGG123/kesong/releases/download/v1.0.0/kesong-1.0.0-armeabi-v7a.apk"
      ],
      "sha256": "64位小写十六进制",
      "size": 19876543,
      "fileName": "kesong-1.0.0-armeabi-v7a.apk"
    }
  },
  "history": [
    { "version": "0.9.0", "notes": "上一个版本的更新说明" }
  ]
}
```

字段说明：

- `version`（必填）：远端版本名，可带 `v` 前缀；版本比较按数字段逐段比较（`2.10.0 > 2.9.0`），缺失段按 0 处理。
- `build`（可选）：构建号，整数或数字字符串；**版本名相同时再比较 build**，build 更大才算新版。
- `ios` / `android`：至少提供一个平台包。`url` 必填且必须为 http/https；`mirrors`（可选，字符串数组）是同一个安装包的镜像地址（例如 GitHub Release），主地址下载失败（网络错误、HTTP 非 200、大小或 SHA-256 校验不过）时按顺序自动尝试下一个，非法或重复的镜像会被忽略；`sha256`（64 位十六进制，可带大写）与 `size`（字节数）填写后强校验，任一不匹配会删除下载文件并尝试下一个地址，全部失败才提示重新下载；`fileName` 可选，不填按 URL 末段或默认名生成安全文件名（去掉路径分隔符与非法字符）。
- `android` 支持两种写法：
  - **分 ABI 对象**（推荐）：键为 `arm64-v8a` / `armeabi-v7a`（也接受 `arm64`、`armv7` 等别名）以及可选的 `universal` 通用包。App 检查更新时通过原生 `getAbi` 读取**当前 App 进程实际使用的 ABI**（`Process.is64Bit()` 判断 64/32 位，再取 `Build.SUPPORTED_64_BIT_ABIS` 或 `SUPPORTED_32_BIT_ABIS` 的第一项；都为空再退回 `Build.SUPPORTED_ABIS`），优先选同一 ABI 的包；没有匹配 ABI 时回退到 `universal`。该读取是系统公开字段，**不需要任何权限**；例如 64 位手机装的是 v7a 包，会继续下载 v7a 包，不会误装 arm64。
  - **旧版扁平对象**：直接写 `{"url": ...}`，等价于只提供 `universal` 通用包，继续兼容。
- Android 正式包改成按 ABI 拆分：`arm64-v8a`（主流手机）与 `armeabi-v7a`（老 32 位机），**不再把模拟器用的 `x86_64` 打进正式包**；无匹配项又没有 `universal` 时，面板会提示当前架构暂无安装包，不会误下别的架构。分架构包必须带 `-Pforce-version-code-ignoring-abi=true`（已写入 `android/gradle.properties`），否则 Flutter 会自动给 versionCode 加 1000×ABI 偏移，导致 App 内更新读到 `2001` 之类的构建号而漏掉更新。
- `notes`：当前版本更新说明。**主更新面板只显示最新版本的 `notes`**，旧版本说明统一从「查看更新历史」读取 `history`（数组项 `{version, notes}`）。
- `publishedAt`：可选展示字段。
- `history`：可选，旧版本记录。

当前运行版本通过原生通道 `com.yd.kesong.music/share` 的 `getAppVersion` 读取（Android `versionName/versionCode`、iOS `CFBundleShortVersionString/CFBundleVersion`，失败回退 `lib/core/app_info.dart` 常量）。远端清单版本必须比当前更新才展示更新面板。

## 平台安装流程

### Android

1. 下载到 App 临时目录并校验，校验通过后提示「已下载 · 已校验」。
2. 调原生 `installApk`：原生把安装包复制到 `cacheDir/updates/`，通过 `FileProvider`（authority `${applicationId}.fileprovider`，`file_paths.xml` 的 `update_cache`）以 `ACTION_VIEW` + `application/vnd.android.package-archive` 唤起系统安装器。
3. 首次需要「安装未知应用」权限：原生返回 `NEED_INSTALL_PERMISSION`，面板显示「请先允许『可颂』安装应用，再回来重试安装」，可点「去开启安装权限」跳到系统授权页，返回后点「重试安装」。
4. 系统安装器弹出「是否更新此应用？」确认后覆盖安装，保留数据。

### iOS

1. 下载 IPA 并校验。
2. 调原生 `shareFile`，用 `UIActivityViewController` 弹出系统分享面板。
3. 在分享面板选择 **TrollStore**（或轻松签等签名工具）安装，覆盖安装保留数据。可颂本机没有签名身份时交付的是未签名 IPA，适用于 TrollStore / 自签工具。

## 发版注意事项

- 每次发版必须递增 `pubspec.yaml` 的版本与构建号（`version: X.Y.Z+N`），Android `versionCode`、iOS `CFBundleVersion` 随构建号一起增长，否则覆盖安装会报降级或安装失败。
- Android 发布包必须固定同一套签名 keystore（`android/app/key.properties`）；没有 `key.properties` 时 release 会回退 debug 签名，只适合本地验收，签名不一致的包无法覆盖安装。
- 清单里的安装包 `url` 需要 HTTPS 公网可访问；建议同时填写 `sha256` 与 `size`，防止下载被截断或替换。
- 更新检查只读清单，不上传设备信息；下载过程可取消，取消或校验失败会删除临时文件。
- 默认正式主清单与安装包主地址走 Gitee（国内访问稳定），GitHub 作为回退清单与下载镜像；客户端不写死版本号，全部以 `update.json` 为准。发布新版时先把安装包传到两个平台的 Release，再把新的 `update.json` 推到 `main`。
