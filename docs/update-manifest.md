# App 内更新清单格式

可颂音乐通过远端 JSON 清单检查新版本。正式版读取 Gitee 正式发布仓库的 `update.json`（失败时回退 GitHub 同名清单），开发版读取开发仓库的 `update-dev.json`。

## 清单示例

```json
{
  "version": "1.0.3",
  "notes": "可颂音乐 1.0.3：账号与音源全面插件化，支持酷狗、QQ 音乐双账号与云端歌单同步。",
  "publishedAt": "2026-12-22T10:33:11+08:00",
  "ios": {
    "url": "https://gitee.com/DsgGyida/kesong/releases/download/v1.0.3/kesong-1.0.3-unsigned.ipa",
    "sha256": "…",
    "size": 15172207,
    "fileName": "kesong-1.0.3-unsigned.ipa",
    "mirrors": [
      "https://github.com/YDGG123/kesong/releases/download/v1.0.3/kesong-1.0.3-unsigned.ipa"
    ]
  },
  "android": {
    "arm64-v8a": {
      "url": "https://gitee.com/DsgGyida/kesong/releases/download/v1.0.3/kesong-1.0.3-arm64-v8a.apk",
      "sha256": "…",
      "size": 26663453,
      "fileName": "kesong-1.0.3-arm64-v8a.apk",
      "mirrors": []
    },
    "armeabi-v7a": {
      "url": "https://gitee.com/DsgGyida/kesong/releases/download/v1.0.3/kesong-1.0.3-armeabi-v7a.apk",
      "sha256": "…",
      "size": 24515495,
      "fileName": "kesong-1.0.3-armeabi-v7a.apk",
      "mirrors": []
    }
  }
}
```

## 字段说明

- `version`（必填）：版本名，如 `1.0.3`；远端版本名比当前版本新时才提示更新。
- `notes`（必填）：当前版本更新说明，显示在更新面板。
- `publishedAt`（可选）：发布时间，ISO 8601 字符串。
- `ios` / `android`（至少填一个平台）：平台包信息。
  - `url`（必填）：主下载地址，只接受 HTTPS。
  - `sha256`（必填）：64 位十六进制 SHA-256 校验值，下载后校验不一致会拒绝安装。
  - `size`（必填）：文件字节数。
  - `fileName`（必填）：展示与保存用的文件名，会做非法字符清理。
  - `mirrors`（可选）：最多 5 个 HTTPS 镜像，主地址失败时依次尝试。
- `android` 按 ABI 分键：`arm64-v8a`、`armeabi-v7a`，同时兼容 `universal`；不再提供 `x86_64` 模拟器包。
- `history`（可选）：旧版本记录（`version` + `notes`），最多保留最近 5 条，供更新面板「查看更新历史」展示。

## 生成清单

```bash
python3 scripts/gen_update_json.py \
  --version 1.0.3 --tag v1.0.3 \
  --notes "本次更新说明" \
  --android-arm64 build/kesong-1.0.3-arm64-v8a.apk \
  --android-v7a build/kesong-1.0.3-armeabi-v7a.apk \
  --ios build/kesong-1.0.3-unsigned.ipa \
  --previous update.json --output update.json
```

生成脚本会读取安装包大小、计算 SHA-256，把旧清单中的当前版本归档进 `history`，并输出新的 `update.json`。

## 更新行为

- 冷启动后延迟 1.5 秒自动检查；正式通道 12 小时检查一次，开发通道 30 分钟检查一次，回到前台按间隔补查。
- 检查到新版只在「我的」页、底部导航提示点和设置页关于卡显示轻提醒，不弹窗打断播放；可关闭更新条忽略当前版本。
- 下载前校验 SHA-256 与文件大小；失败可重试，已下载安装包失效会提示重新下载。
- 打开更新面板时始终展示最新版本的更新说明，旧版本记录收进「查看更新历史」。
- 正式版只读取正式清单，开发版只读取开发清单；安装包按 ABI 选择对应下载项，缺少当前架构时给出提示。

## 发布约定

- 发布前确认 `pubspec.yaml` 的版本名、安装包 `versionName` 与清单 `version` 一致，并确保安装包签名与上一正式版一致以支持覆盖安装。
- 正式公开清单、官网与发布说明只展示版本名，不写入内部构建信息。
- 安装包按 ABI 拆分后需确保每个 APK 只包含各自 ABI；Gradle 已开启 `force-version-code-ignoring-abi=true`，避免分架构包版本号偏移导致更新异常。
