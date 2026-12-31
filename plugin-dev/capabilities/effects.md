# 音效数据插件（`playback.effects@1`）

用于向可颂音乐音效页提供**只读**的预设包和耳机 AutoEq 校正数据。音效 DSP（均衡器、声场、限幅等）全部内置于宿主，本能力不执行 JS、不参与实时音频处理，只加载插件包里的 `effects.json`。

## 1. 清单声明

纯音效数据插件不需要入口脚本和来源，清单示例：

```json
{
  "plugin": 1,
  "id": "acme-effects-pack",
  "name": "Acme 音效数据包",
  "version": "1.0.0",
  "author": "Acme",
  "description": "补充预设包与耳机校正数据。",
  "capabilities": ["playback.effects@1"],
  "effects": { "data": "effects.json" }
}
```

规则：

- `playback.effects@1` 只能写在顶层 `capabilities`，不能写进 `sources[].requires`。
- 声明 `playback.effects@1` 时必须同时声明 `effects: { "data": "相对路径.json" }`。
- 纯音效数据插件（只有这一项顶层能力且没有 `sources`）可以省略 `main` 和 `sources`；但不能声明 `permissions`、`hosts`、`secrets`，且 `kind` 只能省略或为 `plugin`。
- 普通可执行插件也可以同时声明 `playback.effects@1` 和 `main`/`sources`，此时 `effects.data` 会随插件一起启用/停用。
- 数据文件在插件启动/重新加载时读取并严格校验；没有入口脚本的纯数据插件不启动 QuickJS。

## 2. `effects.json` 格式

顶层必须是对象：

```json
{
  "format": "kesong.audioEffects.data",
  "version": 1,
  "presets": [
    {
      "pack": "音乐工作室包",
      "items": [
        {
          "name": "深夜人声",
          "curve": {
            "preampDb": 0,
            "autoPreamp": true,
            "bands": [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
            "bassDb": 0,
            "trebleDb": 0,
            "stereoWidth": 1.0,
            "limiter": true
          }
        }
      ]
    }
  ],
  "headphoneCorrections": [
    {
      "id": "acme-headphone-1",
      "name": "Acme Studio 1",
      "brand": "Acme",
      "type": "over-ear",
      "preampDb": -6.7,
      "filters": [
        { "type": "LSC", "fcHz": 105, "gainDb": 4, "q": 0.71 },
        { "type": "PK", "fcHz": 1800, "gainDb": -2, "q": 1.4 },
        { "type": "HSC", "fcHz": 10000, "gainDb": -1, "q": 0.71 }
      ]
    }
  ]
}
```

### 2.1 顶层限制

| 项目 | 规则 |
| --- | --- |
| 文件大小 | UTF-8 纯文本 ≤256 KB，不能为空，BOM 会自动去除 |
| JSON | 必须是合法 JSON 对象 |
| `format` | 必须严格等于 `kesong.audioEffects.data` |
| `version` | 必须严格等于数字 `1` |
| `presets` | 可选，必须是数组；最多 16 个预设包 |
| `headphoneCorrections` | 可选，必须是数组；最多 200 条 |
| 空数据 | `presets` 和 `headphoneCorrections` 不能同时为空/省略 |

### 2.2 预设与曲线

- 每个预设包对象包含 `pack`（包名，1–32 字符，去除首尾空白后不能重复，忽略大小写）和 `items`（非空数组）。
- 每个预设对象包含 `name`（1–12 个字符，同一包内不能重名，忽略大小写）和 `curve`。
- 所有预设包总预设数最多 64 个。
- `curve` 必须是包含以下字段的对象：

| 字段 | 类型 | 范围/说明 |
| --- | --- | --- |
| `preampDb` | number | -12 到 6 dB |
| `autoPreamp` | boolean | 是否自动前级 |
| `bands` | number[10] | 必须刚好 10 段；每段 -12 到 12 dB |
| `bassDb` | number | -12 到 12 dB |
| `trebleDb` | number | -12 到 12 dB |
| `stereoWidth` | number | 0 到 1.5 |
| `limiter` | boolean | 是否启用限幅 |

10 段频点固定为：31、62、125、250、500、1000、2000、4000、8000、16000 Hz。数值必须是有限数字，NaN/Infinity/字符串一律不合法。

### 2.3 耳机校正

每条校正对象字段：

| 字段 | 必填 | 规则 |
| --- | --- | --- |
| `id` | 否 | 最多 64 字符；不能包含 `/`、`\`、`:`；同文件内忽略大小写唯一；省略时用 `item-序号` |
| `name` | 是 | 1–32 字符 |
| `brand` | 否 | 最多 32 字符 |
| `type` | 否 | `over-ear` / `in-ear`（也接受 `overear`、`in-ear` 等写法）；省略按 `over-ear` |
| `preampDb` | 是 | -24 到 0 dB |
| `filters` | 是 | 1–10 段滤波器数组 |

每种滤波器字段：

| 字段 | 规则 |
| --- | --- |
| `type` | 仅支持 `PK`（峰值）、`LSC`（低架）、`HSC`（高架） |
| `fcHz` | 20–20000 Hz |
| `gainDb` | -18 到 18 dB |
| `q` | 0.1–20 |

- 至少 1 段滤波器，最多 10 段；缺少任意字段或超出范围整条校正会被判定无效。
- 插件提供的校正会以「插件」来源展示在音效页，数据随插件启用/卸载变化；宿主内置的 AutoEq 数据不会受影响。

## 3. 展示与数据读取

- 宿主在音效页读取所有已启用插件提供的预设包和耳机校正；预设包以只读形式展示，不可在宿主内编辑覆盖（用户自定义预设仍由宿主管理）。
- 纯数据插件没有 `host` 对象，不能执行 JS、不能联网、不能保存状态。
- 音效数据文件解析失败时，插件进入错误态并在插件详情页显示中文错误原因；修复后重新加载即可。
- 插件更新不会删除用户自己在宿主创建的自定义预设；卸载插件只移除该插件提供的数据。

## 4. 校验与排错

- 文件超过 256 KB、预设包超过 16 个、预设超过 64 个、校正超过 200 条都会直接拒绝加载。
- 预设包名、包内预设名重复（忽略大小写）会被拒绝。
- 曲线 `bands` 不是 10 个、数值超出范围、缺少布尔字段会被拒绝。
- 耳机校正 `id` 重复或包含路径符号、滤波器类型不是 PK/LSC/HSC 会被拒绝。
- 建议先在本地用 JSON Schema/脚本检查字段，再打包安装验证；宿主详情页会显示解析失败的具体中文原因。
