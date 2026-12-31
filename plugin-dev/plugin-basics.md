# 插件开发基础

> 状态：公开草案 v1
> 当前宿主基线：可颂音乐 1.0.15
> 适用对象：所有第三方 `.mplugin` 插件作者

## 1. 插件是什么

可颂音乐插件是一个扩展名为 `.mplugin` 的压缩包，根目录必须包含 `plugin.json`。普通插件由清单声明来源和能力，再由入口 JS 在 `activate(host)` 中注册具体实现。宿主负责安装、权限确认、运行隔离、网络白名单、安全存储、账号/评论/播放等 UI；插件负责调用平台接口并返回宿主约定的 JSON 数据。

插件不能做的事：

- 不能自己画页面、弹窗或登录表单。
- 不能访问文件系统、进程、环境变量、`require`、全局 `fetch`、`localStorage` 或 DOM。
- 不能在后台常驻或监听播放器事件（当前没有 `events@1`、`settings@1` 能力）。
- 不能加载远程 JS 代码或动态执行宿主未提供的模块。

## 2. 目录结构

```text
acme-migu/
├── plugin.json          # 必填：清单
├── index.js             # 普通插件必填：入口脚本
├── effects.json         # 纯音效数据插件必填（由 effects.data 指定）
├── locales/             # 可选：文案表，由 locales 指定
│   ├── zh-Hans.json
│   └── en.json
└── assets/              # 可选：插件包内任意只读文件
```

打包时目录会被压成 `.mplugin`（zip）。以下文件会被忽略：`__MACOSX/`、`.DS_Store`。包内不能有符号链接、绝对路径、`..` 路径段或空路径段。

### 2.1 包体限制

| 项目 | 上限 |
| --- | --- |
| `.mplugin` 压缩包大小 | 32 MB |
| 解压后总大小 | 64 MB |
| 文件数 | 1000 个 |
| 单个文件 | 16 MB |
| `plugin.json` | 256 KB |

超过上限时安装会失败并提示 `too-large`。

## 3. 清单 `plugin.json`

完整字段见 [第三方账号插件开发规范 §2](./capabilities/account.md#2-清单pluginjson)，本节列出通用规则和账号文档没展开的字段。

```json
{
  "plugin": 1,
  "id": "acme-example",
  "name": "示例音乐插件",
  "version": "0.1.0",
  "host": ">=1.0.15 <2.0.0",
  "main": "index.js",
  "author": "Acme",
  "description": "示例插件",
  "homepage": "https://example.com",
  "repository": "https://example.com/repo",
  "bugs": "https://example.com/issues",
  "updateURL": "https://example.com/update.json",
  "locales": "locales",
  "permissions": ["net", "storage"],
  "hosts": ["api.example.com"],
  "secrets": [],
  "capabilities": [],
  "sources": [
    {
      "id": "acme-example",
      "name": "示例音乐",
      "shortName": "示例",
      "color": "#5C6BC0",
      "requires": ["search@1", "songs@1", "playback.audio@1", "lyrics@1"],
      "enableNotice": "第三方插件，使用你的示例音乐账号或公开接口。"
    }
  ]
}
```

### 3.1 通用字段补充

| 字段 | 说明 |
| --- | --- |
| `host` | 宿主版本范围，由空格分隔的多个条件组成（全部满足才通过）：`>=`、`<=`、`>`、`<`、`=` 加 `x.y.z`（或 `*`）；例如 `>=1.0.15 <2.0.0`。不支持 `\|\|` 或 `&&`。当前版本不满足时安装前拒绝 |
| `homepage` / `repository` / `bugs` / `updateURL` | 只能以 `https://` 开头 |
| `locales` | 相对插件根目录的语言包目录；宿主按系统语言、主语言、`zh-Hans`、`en` 顺序查找 `<lang>.json` |
| `capabilities` | 宿主级能力，目前只有 `playback.effects@1`（见 [音效数据插件](./capabilities/effects.md)）；来源能力写在 `sources[].requires` |
| `effects` | 仅声明 `playback.effects@1` 时填写：`{ "data": "effects.json" }`，路径必须以 `.json` 结尾 |
| `kind` | 省略或 `"plugin"` 为普通插件；`"lx-script"` 是洛雪兼容脚本专用，第三方普通插件不要填写 |
| `sources[].name` | 1–32 个字符 |
| `sources[].shortName` | 1–6 个字符；省略时取名称前 4 个字符 |
| `sources[].color` | `#RRGGBB`，用于来源徽标/卡片主色 |
| `sources[].enableNotice` | 启用前提示，≤200 字 |

### 3.2 能力与来源

- 每个 `sources[]` 对应一个独立来源：`id` 在已安装插件间唯一，且不能使用保留 id（`kugou`、`qq`、`kuwo`、`vkeys`、`qqbackup`、`haitang`、`jbsou`、`buguyy`、`mitu`、`netease`）。
- `sources[].requires` 非空，且必须与运行时注册的能力集合完全一致：少了、多了或声明了宿主不支持的能力都会导致启动失败。
- 当前可用能力：`search@1`、`songs@1`、`playback.audio@1`、`lyrics@1`、`comments@1`、`auth@1`、`library@1`、`recommendations@1`、`mutations@1`、`playback.effects@1`。详见 [能力索引](./capabilities/README.md)。
- 纯音效数据插件可以不写 `main` 和 `sources`，只能声明 `playback.effects@1`，且不能声明 `permissions`、`hosts`、`secrets`。

### 3.3 权限

| 权限 | 作用 | 备注 |
| --- | --- | --- |
| `net` | 使用 `host.net.fetch` / `host.net.cookies.*` / `host.net.websocket.*` | 必须同时声明非空 `hosts`；只允许 HTTPS/WSS |
| `storage` | 使用同步的 `host.storage` | 每插件上限 4 MB；卸载/清空数据时清除，更新保留 |
| `secrets` | 使用 `host.secrets` 保存敏感字符串 | 必须同时声明非空 `secrets` 槽位；每个槽位 ≤64 KB |
| `ui.web` | 使用 `host.ui.openWebSession` | 仅登录流程中可用；需要时与 `auth@1` 一起声明 |

权限在安装确认弹层中展示；更新时若新增权限、域名、secrets 或能力，需要用户重新完整确认，不会静默升级。

## 4. 入口脚本与运行环境

### 4.1 入口格式

入口必须是单个 CommonJS 风格脚本（`main` 指向 `.js` 文件），不能使用 `import` / `export`：

```js
module.exports.activate = function (host) {
  host.sources.register({
    id: 'acme-example',
    capabilities: { /* ... */ },
  });
  return function dispose() {
    // 可选：停用或重载时清理定时器、连接、内存状态
  };
};
```

如需 TypeScript，请在提交前打成 CJS：

```bash
npx esbuild src/index.ts --bundle --format=cjs --platform=neutral --target=es2020 --outfile=index.js
```

### 4.2 JS 环境

运行时是每插件独立的 QuickJS 上下文，不支持：

- `require`（入口自身的 `module.exports` 由宿主提供）、`process`、`fs`、`Buffer`
- 全局 `fetch`、`XMLHttpRequest`、`WebSocket`、`window`、`document`、`localStorage`、`navigator`
- `Intl`（不保证可用，不要依赖）

可用内建：

- ES2020 语法、`Promise`、`JSON`、`Math`、`Date`、`RegExp`
- `Map` / `Set` / `WeakMap`、`ArrayBuffer` / TypedArray / `DataView`
- `URL`、`URLSearchParams`、`TextEncoder` / `TextDecoder`（UTF-8）、`atob` / `btoa`
- `setTimeout` / `clearTimeout` / `setInterval` / `clearInterval`、`queueMicrotask`
- `console`（映射到 `host.log`）

网络、加密、编解码、存储等能力全部通过 `host.*` 调用，见 [宿主 API](./host-api.md)。

### 4.3 注册规则

- 必须在 `activate(host)` 的第一个 `await` 之前完成所有 `host.sources.register`；注册要同步完成，晚注册会被忽略或判启动失败。
- 每个来源只能注册一次，`id` 必须是清单 `sources[].id` 之一。
- 能力对象里**函数成员**是可调用方法，其他值（如 `qualities`、`timeoutMs`、`foreignSongs`、`foreignSources`）是注册时读取的常量。
- 不支持的方法不要放占位函数；宿主按方法是否存在决定是否显示入口或调用。登录前后能力发生变化时，可在修改对象后调用 `handle.changed()`。
- `activate` 必须同步返回或返回 Promise，但不能超过 5 秒；超时或抛错会让插件进入错误态。
- `activate` 返回的 dispose 函数（或 Promise 解析出的函数）会在停用、重载、卸载时调用；清理定时器、WebSocket、内存缓存在这里做。

### 4.4 数据类型

- 能力参数和返回值只接受 JSON 可序列化值：`null`、boolean、number、string、Array、普通对象；`undefined` 按 `null` 处理；函数、类实例、循环引用会被拒绝。
- `host.crypto`、`host.codec`、`host.net.fetch` 的 body 额外接受 `Uint8Array` / `ArrayBuffer` / `{hex}` / `{base64}`。
- 数字是 IEEE 754 double；时长统一用毫秒（如 `durationMs`、`createdAtMs`、`expireAtMs`）。
- 所有时间戳都是 Unix 毫秒时间戳（非秒）。

## 5. 生命周期与超时

```text
未安装 → 安装确认 → 已安装（禁用）→ 启动中 → 运行中
                                      └─ 失败 / 连续超时 → 错误态 → 手动重新加载
运行中 → 停用 / 卸载：调用 dispose 并关闭 runtime
```

- 安装：`.mplugin` 先校验包结构、清单、权限、来源冲突、摘要和签名，再由用户确认后落盘；**从不自动安装**。
- 启动：App 首帧后异步启动已启用的插件，每个插件 `activate` 限时 5 秒。
- 运行：同一插件的调用串行进入其 runtime；插件内的异步 `await` 可以交错，插件作者自行处理并发。
- 停用/重载：取消该插件在途请求，调用 dispose，关闭 runtime。
- 卸载：停用 → 删除插件目录、插件数据目录、插件 secrets、账号记录和日志。
- 清空数据（不卸载）：删除插件数据（`storage`、Cookie、日志）、secrets、账号记录；保留插件文件和启用状态，随后重新启动。
- 更新：保留数据、secrets 和账号；若清单权限/域名/secrets/能力扩大或摘要变化需要确认，则先重新确认再落地。

### 5.1 调用时限

| 调用 | 默认时限 |
| --- | --- |
| `activate` | 5 秒 |
| 一般能力调用（搜索、歌曲、歌词、评论等） | 20 秒；评论楼中楼/删除/点赞 15 秒 |
| `playback.audio@1.getAudioSource` | 30 秒；能力常量 `timeoutMs` 可调低，最大 60 秒 |
| `host.net.fetch` | 20 秒；`timeout` 可调，最大 120 秒 |
| `auth@1` 登录相关调用（`sendSmsCode`、`smsLogin`、`webLogin` 等） | 10 分钟；`webLogin` 放宽到 16 分钟 |
| `host.ui.openWebSession` | 默认 10 分钟；`timeoutMs` 最大 15 分钟 |

超时后宿主按 `timeout` 失败并丢弃迟到结果，但插件本次调用仍会运行到返回。连续两次超时插件会被标记错误态，不自动重启，需要用户在详情页重新加载或下次冷启动重试。

## 6. 错误处理

插件抛出的错误用宿主提供的语义错误构造：

```js
throw host.sources.error('auth-required', '登录已过期，请重新登录');
throw host.sources.error('no-stream', '这首歌没有可播放地址');
```

`message` 会直接展示给用户，要求：中文、简短、不含凭证、不含完整 URL 或堆栈。

| `code` | 何时使用 | 宿主处理 |
| --- | --- | --- |
| `auth-required` | 需要登录或登录过期 | 提示并引导登录对应来源 |
| `membership-required` | 需要会员 | 展示 message，不再降档重试 |
| `region-blocked` | 地区限制 | 展示 message，换源链继续 |
| `not-found` | 内容不存在 | 按找不到处理 |
| `no-stream` | 有歌无播放地址 | 记录无可用音源并尝试其他来源 |
| `unsupported` | 不支持的操作 | 提示该来源不支持 |
| `rate-limited` | 限流或风控 | 展示 message，稍后可重试 |
| `network` | 网络请求失败 | 展示 message |

宿主自身产生的错误码：`permission-denied`、`host-not-allowed`（非 HTTPS/WSS 或域名不在白名单）、`timeout`、`invalid-argument`、`storage-full`、`secrets-undeclared`、`cancelled`、`script`（未捕获 JS 异常）、`plugin-stopped`。插件不需要手动抛这些码。

未捕获的 JS 异常统一变成 `script` 错误；单次调用失败只影响该次调用，不会停用整个插件。

## 7. 文案、日志与调试

- **多语言**：在 `locales/` 放 `zh-Hans.json`、`en.json` 等 `key -> text` 映射，声明 `"locales": "locales"`；使用 `host.i18n.text('key', {name: '示例'})`，模板占位符写成 `{name}`。未找到时依次回退系统语言 → 主语言 → `zh-Hans` → `en` → 返回 key 本身。
- **日志**：`host.log.debug/info/warn/error(...args)` 或 `console.*`；参数会 JSON 化并单条截断 1 KB，内存保留 200 条、落盘 `logs.json` 保留 100 条。不要在日志里打印 token、Cookie、手机号或验证码。
- **提示**：`host.ui.toast('短提示')` 只适合短暂反馈，错误不要只靠 toast；能力错误请用语义错误抛出。
- **调试**：安装本地 `.mplugin` 或 HTTPS 网址安装后，在插件详情页查看状态、错误、签名状态、日志与数据清理入口；修改代码后重新打包安装即可。

## 8. 打包、签名与分发

### 8.1 打包与签名命令

如果本地有可颂音乐仓库和 Flutter 环境，可以直接用仓库内的 Dart 工具：

```bash
# 打包（同时校验清单和签名是否过期）
dart run tool/pack_plugin.dart <插件目录>

# 指定输出位置
dart run tool/pack_plugin.dart <插件目录> --out /tmp/acme-example.mplugin

# 生成 Ed25519 密钥（只生成一次；私钥种子不要提交仓库）
dart run tool/generate_plugin_signing_key.dart --out /path/to/acme.seed --key-id acme-v1

# 签名插件目录
dart run tool/sign_plugin.dart <插件目录> --key /path/to/acme.seed --key-id acme-v1

# 或一步签名并打包
dart run tool/pack_plugin.dart <插件目录> --out /tmp/acme-example.mplugin \
  --sign-key /path/to/acme.seed --key-id acme-v1
```

第三方作者如果不想安装 Flutter/Dart，可以用仓库里的纯 Node.js CLI（Node 18+，规则与宿主对齐，见 [cli/README.md](./cli/README.md)）：

```bash
cd plugin-dev
node cli/kesong-plugin.mjs validate <插件目录>
node cli/kesong-plugin.mjs keygen --out /path/to/acme.seed --key-id acme-v1
node cli/kesong-plugin.mjs pack <插件目录> -o /tmp/acme-example.mplugin \
  --sign-key /path/to/acme.seed --key-id acme-v1
```

签名文件为包顶层 `kesong.sig.json`（Ed25519，签名内容是内容摘要的 64 位十六进制字符串）。`contentDigest` 计算会排除 `kesong.sig.json` 本身。保留来源 id 只能由官方密钥签名，第三方不要使用。

### 8.2 签名信任规则

- 未签名插件允许手动安装，但安装弹层显示「未签名」；账号插件规范建议发布时使用作者自己的密钥签名。
- 已签名插件首次安装会固定签名者（`keyId + publicKey`，TOFU）；后续更新必须用同一密钥，否则拒绝更新。
- 已签名插件更新不能降级为未签名；官方来源 id 必须由官方公钥签名。
- 运行期启动、启用、重新确认都会重新校验签名和内容摘要；文件被改动会拒绝运行并要求重新确认。

### 8.3 `updateURL` 更新检查

清单里的 `updateURL` 必须是 HTTPS，返回 JSON：

```json
{
  "version": "0.2.0",
  "url": "https://example.com/acme-example-0.2.0.mplugin",
  "sha256": "<64 位十六进制，zip 文件的 SHA-256>",
  "mirrors": ["https://mirror.example.com/acme-example-0.2.0.mplugin"]
}
```

- 宿主只在进入插件页/列表或手动点「检查更新」时请求，每个插件每小时最多请求一次，不自动安装。
- 下载按 `url → mirrors` 回退，每个地址都校验 `sha256`；更新不触碰插件数据、secrets 和账号。
- 第三方插件源 JSON 也可用 `schema: 1` 的索引格式分发（最多 200 条，每条包含 `id`/`version`/`url`/`sha256`，可选 `mirrors` 最多 5 个），宿主不会自动下载或自动安装。

## 9. 安全与审核底线

1. 只声明真正用到的 `permissions`、`hosts`、`secrets`、`requires`；不要使用 `hosts: ["*"]`（账号插件禁止）。
2. 凭证只存 `host.secrets`，不要写入 `host.storage`、日志、URL 或源码；普通缓存不要放敏感信息。
3. 不绕过平台人机验证、风控或付费权益；`isMember` 等字段只做展示。
4. 不伪装成官方插件或使用保留来源 id；不冒充其他来源。
5. 所有用户可见错误文案中文简短、可理解、无凭证。
6. 清理逻辑完整：dispose、退出登录、切换账号、卸载/清空数据后不残留定时器和旧会话。
7. 发布包建议签名；对账号、播放、评论写入等敏感能力，审核会重点检查权限最小化和错误处理。
