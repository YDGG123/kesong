# 宿主 API（`host.*`）

> 状态：公开草案 v1
> 当前宿主基线：可颂音乐 1.0.15

插件入口 `activate(host)` 收到唯一的宿主对象 `host`。所有能力调用、网络、存储、加密等都必须通过它完成；没有全局 `fetch`、`require` 或文件访问。通用运行规则见 [插件开发基础](./plugin-basics.md)。

## 1. 约定

- 除 `host.storage`、`host.log`、`host.ui.toast`、`host.device`、`host.version`、`host.plugin`、`host.i18n.text`、`host.sources.register/error` 等同步接口外，其他接口返回 Promise，需要 `await`。
- 能力参数和返回值必须是 JSON 可序列化值；`Uint8Array` / `ArrayBuffer` 只在文档写明的位置可用。
- 未声明对应权限、域名不在白名单、参数不合法时，调用会抛出带 `code` 和中文 `message` 的错误；可用 `try/catch` 捕获 `error.code` / `error.message`。
- 不要依赖任何未在本文列出的 `host.*` 成员；洛雪兼容通道 `host.lx` 仅 `kind: "lx-script"` 脚本可用，普通 `.mplugin` 不要调用。

## 2. `host.sources`

### 2.1 `host.sources.register(def)`

```js
const handle = host.sources.register({
  id: 'acme-example',                 // 必须是清单 sources[].id
  capabilities: {
    'search@1': {
      searchSongs(keyword, page, pageSize) { /* Promise */ },
    },
  },
});
```

规则：

- 必须在 `activate` 的第一个 `await` 之前同步完成注册；每个来源一次，不能重复。
- `capabilities` 里的 key 必须和清单该来源的 `requires` 完全一致。
- 能力对象中的函数才是方法；其他字段是注册时读取的常量。
- 返回的 `handle` 有 `id` 和 `changed()`；登录状态变化导致能力开放/关闭后，修改能力对象并调用 `handle.changed()`。
- 未在清单声明的能力、没有方法的能力、注册了清单未声明的来源都会导致启动失败。

### 2.2 `host.sources.error(code, message)`

构造一个带语义错误码的 `Error`，供插件 `throw`：

```js
throw host.sources.error('auth-required', '请先登录示例音乐');
```

错误码见 [插件开发基础 §6](./plugin-basics.md#6-错误处理)。

## 3. `host.net`

需要权限 `net` 和非空 `hosts` 白名单。

### 3.1 `host.net.fetch(url, opts?)`

```js
const res = await host.net.fetch('https://api.example.com/search', {
  method: 'GET',                       // 有 json/form/body 时默认 POST，否则 GET
  query: { q: '晴天', page: 1 },       // 自动拼接并编码；也可直接写在 url 里
  headers: { Referer: 'https://example.com/' },
  // json: { ids: [1, 2] },            // JSON 请求体，自动设置 Content-Type
  // form: { a: '1' },                 // application/x-www-form-urlencoded
  // body: 'raw' | Uint8Array,         // 原始请求体
  timeout: 15000,                      // 毫秒；默认 20000，上限 120000
  userAgent: 'Mozilla/5.0 ...',        // 可选；默认宿主 UA
  redirect: 'follow',                  // 'follow' | 'manual' | 'error'
  cookies: true,                       // 默认 true：自动带 Cookie 并回写插件 Cookie 罐
});

res.ok;                                // boolean
res.status;                            // HTTP 状态码
res.url;                               // 最终 URL
res.headers.get('content-type');       // 小写查询，不存在返回 null
res.headers.has('content-type');
await res.text();                      // UTF-8 文本
await res.json();                      // 解析 JSON，失败抛 script
await res.bytes();                     // Uint8Array
```

限制与行为：

- 只允许 `https://`；`http://` 或其他 scheme 抛 `host-not-allowed`。
- 每次请求和每一跳重定向都会校验 `protocol` 与 `hosts` 白名单；不在白名单抛 `host-not-allowed`。
- HTTP 非 2xx 不会自动抛错，需要自行检查 `res.ok` / `res.status`；连接失败、DNS、TLS、超时抛 `network`。
- 响应体上限 8 MB，超过抛 `network`；V1 不提供表单上传/分片上传辅助。
- 同一上游并发过高时宿主会在本地排队等待，超过等待上限抛 `network`（文案「同一上游并发已达上限（本地限流），请稍后再试」）；请减少对同一域名的并发请求，不要把它当上游故障立即重试。
- 文本按 UTF-8 解码；当前没有内置 GBK 解码，如需处理 GBK 页面请自行在插件内按字节处理或避免依赖。
- 请求头会自动带默认 `User-Agent`（可用 `userAgent` 覆盖）；`Content-Length`、`Connection`、`Transfer-Encoding`、`Upgrade` 等保留头会被忽略。
- Cookie 罐按插件隔离并持久化，跨启动保留；默认为每个请求附带匹配域名/路径的 Cookie，并吸收响应的 `Set-Cookie`。传 `cookies: false` 可跳过读写。

### 3.2 `host.net.cookies`

```js
await host.net.cookies.list();                  // [{ name, value, domain, path, expiresAt?, secure, httpOnly }]
await host.net.cookies.get('session_id');       // string | null
await host.net.cookies.set('session_id', 'abc'); // 已存在同名 Cookie 时可直接更新
await host.net.cookies.set('session_id', 'abc', { domain: '.example.com', path: '/' });
await host.net.cookies.remove('session_id');    // boolean，是否删除
await host.net.cookies.clear();
```

注意：

- `set(name, value, opts)` 若没有传 `domain`，只能在同名 Cookie 已存在时更新；否则抛 `invalid-argument`，需要显式提供 `domain`。
- Cookie 罐按插件隔离，不会与其他插件或网页登录窗口共享。
- 不要把 Cookie 写入日志或 `host.storage`；需要长期保存时放 `host.secrets`。

### 3.3 `host.net.websocket`

```js
const wsId = await host.net.websocket.open('wss://api.example.com/ws', {
  headers: { 'X-Token': '...' },     // 可选，不能覆盖 WebSocket 保留头
  protocols: ['proto1'],             // 可选，最多 8 个
});
await host.net.websocket.send(wsId, 'hello');           // 字符串或 Uint8Array（≤1 MB）
const event = await host.net.websocket.receive(wsId, 30000); // timeoutMs 可选，默认 30000
await host.net.websocket.close(wsId);                   // boolean，是否存在并关闭
```

- 只允许 `wss://`、443 端口，且域名必须在 `hosts` 白名单中；不能带 userInfo。
- 每个插件最多同时 8 个连接；单条消息最大 1 MB；同一个连接同时只能有一个等待中的 `receive`。
- 接收事件结构：
  - `{ type: 'message', binary: false, data: '...' }`
  - `{ type: 'message', binary: true, data: Uint8Array }`
  - `{ type: 'error', message: '...' }`
  - `{ type: 'closed', code, reason }`
- 内部最多缓存 128 条未读消息（超出丢弃最旧）；插件停用/卸载时会关闭所有连接。记得在 dispose 中主动 `close`。

## 4. `host.crypto`

全部返回 Promise（同步计算在宿主侧执行）。字节输入支持 `Uint8Array` / `ArrayBuffer` / 字符串（UTF-8）/ `{hex}` / `{base64}`。

### 4.1 哈希与 HMAC

```js
await host.crypto.md5(data, 'hex');            // 默认 hex；可传 'base64' | 'bytes'
await host.crypto.sha1(data, 'hex');
await host.crypto.sha256(data, 'hex');
await host.crypto.sha512(data, 'hex');
await host.crypto.hmac('sha256', key, data, 'hex'); // 第四参可 'base64' | 'bytes'
```

支持的算法名：`md5`、`sha1`/`sha-1`、`sha256`/`sha-256`、`sha512`/`sha-512`。

### 4.2 对称加密

```js
await host.crypto.aes.encrypt(data, key, { mode: 'cbc', iv, padding: true, output: 'base64' });
await host.crypto.aes.decrypt({ base64: text }, key, { mode: 'cbc', iv, output: 'utf8' });
await host.crypto.aes.encrypt(data, key, { mode: 'gcm', iv: nonce12, output: 'bytes' });
await host.crypto.des.encrypt(data, key, { mode: 'ecb', output: 'base64' });
```

- AES 密钥长度必须是 16 / 24 / 32 字节；支持 `cbc`（默认）、`ecb`、`ctr`、`gcm`。
- DES 支持 `cbc`、`ecb`。
- 默认做 PKCS#7 填充，`padding: false` 可关闭；不传 `iv` 按全零（GCM 必须显式传 12 字节 `iv`）。
- AES-GCM 使用标准格式：`密文 || 16 字节认证 tag`；解密时 tag 校验失败抛 `invalid-argument`。
- 加密默认 `output: 'base64'`；解密默认按 UTF-8 文本返回（`output: 'utf8'`），二进制解密请显式传 `output: 'bytes'` / `'hex'` / `'base64'`。哈希类默认 `hex`，加密结果的 `output` 可选 `hex`、`base64`、`bytes`。

### 4.3 RSA 与 X25519

```js
await host.crypto.rsa.encrypt(data, publicKeyPem, { padding: 'pkcs1', output: 'hex' });
await host.crypto.rsa.encrypt(data, modulusHex, { padding: 'none', output: 'hex' }); // e=65537 无填充模幂
await host.crypto.x25519.publicKey(privateKey);      // 32 字节私钥 → Uint8Array(32)
await host.crypto.x25519.sharedSecret(privateKey, peerPublicKey); // → Uint8Array(32)
```

### 4.4 随机数

```js
await host.crypto.randomBytes(16);  // Uint8Array
await host.crypto.uuid();           // 字符串 v4 UUID
```

## 5. `host.codec`

```js
await host.codec.base64.encode(bytes, { url: true }); // 默认标准表；url:true 为 URL-safe 无 padding
await host.codec.base64.decode(text);                 // 自动兼容 URL-safe 与缺失 padding
await host.codec.hex.encode(bytes);                   // 小写十六进制
await host.codec.hex.decode('0aff');                  // Uint8Array
await host.codec.utf8.encode('中文');                 // Uint8Array
await host.codec.utf8.decode(bytes);                  // 宽松解码，坏字节替换 U+FFFD
await host.codec.zlib.deflate(bytes);
await host.codec.zlib.decompress(bytes);
await host.codec.gzip.compress(bytes);
await host.codec.gzip.decompress(bytes);
```

## 6. `host.storage`

需要权限 `storage`。同步 API，返回/保存的都是 JSON 深拷贝；不存在时 `get` 返回默认值。

```js
host.storage.set('token', { value: 'abc', at: 1700000000 }); // 同步生效，异步落盘（防抖 500ms）
host.storage.get('token');            // 不存在返回 undefined
host.storage.get('pageSize', 20);     // 不存在返回默认值
host.storage.remove('token');
host.storage.keys();                  // string[]
```

- 整个插件序列化后的存储上限 4 MB，超限抛 `storage-full` 并回滚本次写入。
- 数据落盘为插件数据目录的 `storage.json`，更新插件保留，清空数据/卸载删除。
- **不要存储 token、Cookie、密码、手机号等凭证**；凭证使用 `host.secrets`。

## 7. `host.secrets`

需要权限 `secrets`，且槽位必须出现在清单 `secrets` 数组中。全部返回 Promise。

```js
await host.secrets.set('session', JSON.stringify({ token: '...' })); // 值必须是 string，UTF-8 ≤64 KB
const value = await host.secrets.get('session'); // string | null
await host.secrets.remove('session');
```

- 未声明的槽位抛 `secrets-undeclared`；值不是字符串或超过 64 KB 抛 `invalid-argument`。
- 存储在原生安全存储的 `plugin.<pluginId>` 命名空间；清空数据、卸载、退出登录（由插件调用 remove）时清理。
- 不要把 secret 参数写入日志、`host.storage` 或错误 message；宿主日志本身也不打印 secrets 参数，但插件自己的日志要同样脱敏。

## 8. `host.ui`

### 8.1 `host.ui.toast(text)`（同步）

显示一条带插件名前缀的短提示；仅用于轻量反馈，错误请用语义错误或页面内状态。

### 8.2 `host.ui.openWebSession(opts)`（需要 `ui.web`）

仅在登录流程中可用；用于打开宿主隔离的网页登录窗口，详见 [账号插件规范 §3.4](./capabilities/account.md#34-网页登录)。

```js
const { url, cookies } = await host.ui.openWebSession({
  url: 'https://login.example.com/auth', // 必须 https、无 userInfo、无 #fragment
  title: '登录示例平台',                  // 默认「登录」，≤80 字符
  userAgent: 'Mozilla/5.0 ...',          // 可选，≤512 字符
  finish: {                              // 任一条件满足即结束
    cookie: 'session_id',                // ≤256 字符
    urlPrefix: 'https://login.example.com/done', // https:// 开头，≤2048 字符
    button: '完成',                      // ≤20 字符
  },
  timeoutMs: 600000,                     // 夹取 1000–900000，默认 600000
});
```

- 只能在账号插件进行中的登录流程里调用，否则抛 `permission-denied`；非 HTTPS 抛 `invalid-argument`。
- 插件不能注入脚本、读取 DOM 或页面存储；只返回最终 URL 和 `{ [cookieName]: cookieValue }`。
- Android 使用隔离 WebView 并在开启/结束后清理 Cookie；iOS 使用 `WKWebsiteDataStore.nonPersistent()`。

### 8.3 `host.ui.riskVerify(txAppId)`

仅账号插件在登录流程中可用；调用宿主提供的人机验证能力。`txAppId` 必须是 1–64 位字母、数字、下划线或连字符；成功返回 `{ ticket, randstr }` 或 `null`（用户取消/无结果），失败抛 `unavailable`。非账号插件或非登录流程调用会抛 `permission-denied`。

> 当前人机验证实现面向腾讯验证码参数；其他平台验证码请优先使用官方网页登录，或参考规范中的后续兼容扩展。

## 9. 基础信息与日志

### 9.1 `host.device`

```js
host.device.platform;    // 'ios' | 'android'
host.device.osVersion;   // 系统版本字符串
host.device.appVersion;  // 同 host.version
host.device.language;    // 例如 'zh-Hans'
host.device.deviceId;    // 每个插件每设备稳定随机值，不与其他插件/宿主共享
```

`deviceId` 适合作为设备级匿名标识，不要尝试将其当作账号凭证或用来跨插件追踪用户。

### 9.2 `host.version` / `host.plugin`

```js
host.version;                 // App 版本名，例如 '1.0.15'，不含构建号
host.plugin.id;               // 当前插件 id
host.plugin.version;          // 当前插件版本
```

### 9.3 `host.i18n`

```js
host.i18n.text('search.failed', { name: '示例' });
```

文案来自插件包 `locales/<lang>.json`；回退顺序：系统语言全标签 → 主语言 → `zh-Hans` → `en` → key 本身。`params` 中的值替换模板里的 `{name}` 占位符。

### 9.4 `host.log`

```js
host.log.debug(...);
host.log.info(...);
host.log.warn(...);
host.log.error(...);
```

`console.log/info/debug/warn/error` 映射到对应宿主日志。参数会 JSON 化，单条截断 1 KB；内存保留 200 条、落盘 `logs.json` 保留 100 条。`warn` / `error` 同时进入应用运行日志的插件分类。日志内容用户可见，禁止输出凭证。

## 10. 定时器与异步

```js
const timer = setTimeout(() => { /* ... */ }, 1000);
clearTimeout(timer);
const interval = setInterval(() => { /* ... */ }, 5000);
clearInterval(interval);
queueMicrotask(() => { /* ... */ });
```

- 定时器回调里抛出的错误只会写日志，不会自动停用插件；请在回调内部 `try/catch` 并做错误提示。
- 停用/卸载时宿主会清理定时器；如果插件有未完成的请求，记得在 dispose 中设置取消标记或关闭 WebSocket。
- 不要把需要用户等待的逻辑写成同步死循环；宿主按调用超时和两次超时熔断处理。

## 11. 权限对照表

| 接口 | 需要的权限 | 额外要求 |
| --- | --- | --- |
| `host.net.*` | `net` | 非空 `hosts` 白名单；请求域名必须命中 |
| `host.storage.*` | `storage` | 无 |
| `host.secrets.*` | `secrets` | 槽位在清单 `secrets` 中声明 |
| `host.ui.openWebSession` | `ui.web` | 账号插件登录流程中 |
| `host.ui.riskVerify` | 无独立权限 | 清单包含 `auth@1` 来源且处于登录流程中 |
| `host.crypto.*` / `host.codec.*` / `host.log.*` / `host.i18n.*` / `host.device` / `host.version` / `host.plugin` | 无 | 无 |
