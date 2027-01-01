# 第三方账号插件开发规范（`auth@1`）

> 状态：公开草案 v1
> 适用对象：为可颂音乐开发第三方平台账号插件的作者
> 当前宿主基线：可颂音乐 1.0.15
> 契约原则：现有 `auth@1` 契约已冻结，只做向后兼容扩展，不做破坏性变更
>
> 相关文档：[插件开发基础](../plugin-basics.md) · [宿主 API](../host-api.md) · [能力总览](./README.md)

## 1. 账号插件是什么

账号插件是一个普通 `.mplugin` 插件：它在 `plugin.json` 里声明一个或多个来源，并在入口 JS 的 `host.sources.register(...)` 中注册 `auth@1`，让用户能在可颂音乐里登录自己的平台账号。

账号插件和宿主的分工：

- **宿主负责**：显示登录面板、二维码轮询、短信倒计时、隔离网页登录窗口、账号资料卡、凭证安全存储、启动恢复、续期、退出登录、卸载清理。
- **插件负责**：调用平台接口、返回二维码/短信/网页登录结果、返回账号会话、提供登录后的云端数据能力、自己清理会话副本。
- **插件不画登录界面**：不能自定义账号密码表单，也不能在宿主里挂自己的 UI；宿主只提供 `qr`、`sms`、`web` 三种登录呈现方式。

> 只有 `auth@1` 而没有搜索、播放或云端数据能力的「仅登录来源」可以注册，但不会出现在搜索/播放链路里，只适合测试或预留，不建议作为正式的对外账号插件。

当前 v1 的账号规则：

- 每个来源同时只保留一个账号，不做多账号切换、跨设备同步。
- 不支持密码表单登录、验证码图片识别、自定义原生 SDK 登录。
- 登录方式只有三种：`qr`（二维码）、`sms`（短信验证码）、`web`（宿主隔离网页）。

## 2. 清单：`plugin.json`

一个账号插件的最小清单示例如下（示例平台名和接口地址请按实际平台替换）：

```json
{
  "plugin": 1,
  "id": "acme-migu",
  "name": "咪咕音乐（第三方）",
  "version": "0.1.0",
  "host": ">=1.0.15 <2.0.0",
  "main": "index.js",
  "author": "Acme",
  "description": "第三方咪咕音乐账号与云端歌单插件示例。",
  "homepage": "https://example.com/acme-migu",
  "permissions": ["net", "storage", "secrets", "ui.web"],
  "hosts": ["*.migu.cn"],
  "secrets": ["session"],
  "sources": [
    {
      "id": "acme-migu",
      "name": "咪咕音乐",
      "shortName": "咪咕",
      "color": "#1E88E5",
      "requires": [
        "auth@1",
        "library@1",
        "recommendations@1",
        "mutations@1"
      ],
      "enableNotice": "第三方账号插件，请使用咪咕音乐官方账号登录。"
    }
  ]
}
```

### 2.1 字段规则

| 字段 | 必填 | 规则 |
| --- | --- | --- |
| `plugin` | 是 | 固定为 `1` |
| `id` | 是 | `^[a-z0-9][a-z0-9-]{0,31}$`，全局唯一；建议使用作者或组织前缀，例如 `acme-migu` |
| `name` | 是 | 1–64 个字符，展示在插件列表与安装确认页 |
| `version` | 是 | 严格 `x.y.z`，升级必须大于旧版本 |
| `host` | 否 | 宿主版本范围，例如 `>=1.0.15 <2.0.0`；省略表示不限制 |
| `main` | 是 | 相对插件根目录的 `.js` 入口路径，不能以 `/` 开头，不能包含 `..` |
| `author` / `description` / `homepage` / `repository` / `bugs` | 否 | 仅展示；链接只接受 `https://`；`description` 不超过 500 字符 |
| `permissions` | 否 | `net`、`storage`、`secrets`、`ui.web` 的子集；按需声明，不要照抄示例 |
| `hosts` | 条件 | 声明 `net` 时必须非空；最多 64 项；只允许精确域名、`*.example.com` 或 `*` |
| `secrets` | 条件 | 声明 `secrets` 时必须非空；最多 16 个槽位；槽位名 `^[a-z][a-z0-9_-]{0,31}$`；每槽最大 64 KB |
| `sources` | 是 | 1–8 项；来源 id 在包内和已安装插件间唯一；`requires` 非空 |

`auth@1` 账号来源至少要声明：

- `requires` 包含 `auth@1`
- `permissions` 包含 `secrets`（保存宿主账号凭证）和 `ui.web`（网页登录能力）
- `secrets` 至少声明一个插件自有槽位（例如 `session`）；宿主自己的账号凭证会另存在 `account.<sourceId>/credentials`，不需要把 `credentials` 写进 `secrets`
- 实际调用平台接口时再加 `net` 和对应的 `hosts`；需要本地缓存时再加 `storage`

### 2.2 来源 id

以下来源 id 为宿主保留，只允许内置官方签名插件使用：

```text
kugou, qq, kuwo, vkeys, qqbackup, haitang, jbsou, buguyy, mitu, netease
```

第三方插件请使用带前缀或后缀的自有 id，例如 `acme-migu`、`migu-alt`。显示名称可以写「咪咕音乐」，但不要使用保留来源 id。

### 2.3 权限与域名

- `permissions` 是能力开关，不是沙箱边界；未声明就调用对应 `host.*` 会失败。
- `net` 的请求只允许访问 `hosts` 里列出的域名，且必须是 HTTPS；重定向的每一跳也会重新校验域名。
- `openWebSession` 打开的登录页不受 `hosts` 限制，但只能由进行中的登录流程调用，并且始终是用户可见的隔离窗口。
- **账号插件规范要求不要使用 `hosts: ["*"]`**。虽然当前清单校验允许 `*`，但会把所有凭证请求暴露给任意域名，后续校验和审核会按账号插件规则拦截；只声明实际需要的平台域名或其子域通配。

## 3. 注册账号能力

入口 JS 是 CommonJS 风格的单文件脚本，不需要 `import` / `export`。在 `activate(host)` 中把 `auth@1` 能力注册到 `host.sources.register`：

```js
'use strict';

module.exports.activate = function (host) {
  const SOURCE_ID = 'acme-migu';

  // 省略平台接口实现，实际插件在这里调用 host.net.fetch / host.ui.openWebSession 等。
  async function createPlatformQr() { /* 返回 { id, imageUrl } */ }
  async function pollPlatformQr(qrId) { /* 返回 { status, token, message } */ }
  async function fetchProfileAndBuildSession(token) {
    return {
      userId: '123456',
      nickname: '示例用户',
      avatarUrl: 'https://example.com/avatar.png',
      isMember: true,
      membershipLabel: 'VIP',
      expireAtMs: Date.now() + 7 * 24 * 3600 * 1000,
      credentials: { token: token },
    };
  }
  function isAuthExpired(error) { return false; }

  async function saveSession(session) {
    // 插件自己后续调用云端接口时需要会话副本，只能放 host.secrets 声明的槽位。
    await host.secrets.set('session', JSON.stringify(session));
    return session;
  }

  function getLoginMethods() {
    return [{ id: 'qr', kind: 'qr', label: '扫码登录' }];
  }

  async function createQrLogin() {
    const ticket = await createPlatformQr();
    return {
      qrId: ticket.id,
      imageUrl: ticket.imageUrl,
      pollIntervalMs: 2000,
      expiresInMs: 180000,
    };
  }

  async function pollQrLogin(methodId, qrId) {
    const result = await pollPlatformQr(qrId);
    if (result.status === 'confirmed') {
      const session = await fetchProfileAndBuildSession(result.token);
      await saveSession(session);
      return { status: 'confirmed', session: session };
    }
    return { status: result.status, message: result.message };
  }

  async function restoreSession(credentials) {
    if (!credentials || !credentials.token) return null;
    try {
      return await saveSession(await fetchProfileAndBuildSession(credentials.token));
    } catch (error) {
      if (isAuthExpired(error)) return null;
      throw error;
    }
  }

  async function refreshSession(credentials) {
    return restoreSession(credentials);
  }

  async function logout() {
    try { await host.secrets.remove('session'); } catch (_) {}
  }

  host.sources.register({
    id: SOURCE_ID,
    capabilities: {
      'auth@1': {
        getLoginMethods: getLoginMethods,
        createQrLogin: createQrLogin,
        pollQrLogin: pollQrLogin,
        restoreSession: restoreSession,
        refreshSession: refreshSession,
        logout: logout,
      },
    },
  });

  return function dispose() {};
};
```

### 3.1 登录方法一览

| 方法 | 参数 | 返回 | 说明 |
| --- | --- | --- | --- |
| `getLoginMethods()`（可选） | 无 | `[{ id, kind, label? }]` | `kind` 只能是 `qr` / `sms` / `web`；省略或返回空数组时，宿主按已实现的方法推断 |
| `createQrLogin(methodId)` | 登录方式 id | 二维码票据（见 3.2） | 二维码方式必需 |
| `pollQrLogin(methodId, qrId)` | 登录方式 id、票据 id | 轮询结果（见 3.2） | 二维码方式必需 |
| `sendSmsCode(phone, methodId?)` | 手机号（去空白，≤32） | `{ retryAfterMs?, captchaUrl? }` 或毫秒数 | 短信方式必需；`retryAfterMs` 夹取 1000–300000，默认 60000 |
| `smsLogin(phone, code, selectedUserId?)` | 手机号、验证码（trim，1–16）、账号选择 id（可选） | 账号会话 | 短信方式必需；同一手机号绑定多个账号时，宿主选中账号后会把该账号 `userId` 作为第三个参数再次调用 |
| `webLogin(methodId?)` | 登录方式 id | 账号会话 | 网页方式必需；内部应调用 `host.ui.openWebSession`；宿主对这次调用放宽超时到 16 分钟 |
| `restoreSession(credentials)`（可选） | 宿主保存的原样 `credentials` | 账号会话或 `null` | 启动恢复；`null` 表示登录失效 |
| `refreshSession(credentials)`（可选） | 原样 `credentials` | 账号会话或 `null` | 优先于 `restoreSession`；`null` 表示登录失效 |
| `logout(credentials)`（可选） | 原样 `credentials` | 任意 | 尽力调用；插件抛错宿主仍会清理本地账号 |
| `cancelLogin(methodId?)`（可选） | 登录方式 id | 任意 | 关闭登录弹层、切换方式或用户取消时调用；尽力调用并吞错 |

同一来源至少要实现一种登录方式。`getLoginMethods` 返回的 `id` 由插件自定义（如 `qr`、`sms`、`web`、`migu_qr`），宿主只认 `kind`。

### 3.2 二维码登录

`createQrLogin` 返回：

```js
{
  qrId: 'ticket-id',                      // 必填，非空，≤256 字符
  imageUrl: 'https://...',               // 可选，仅 https
  imageDataUrl: 'data:image/png;base64,...', // 可选，data URL ≤512 KB，解码后 ≤384 KB
  qrText: '...',                         // 可选，文本二维码回退（qrPayload 同义）
  message: '请使用 App 扫码',             // 可选，≤120 字符
  pollIntervalMs: 3000,                  // 可选，夹取 1000–10000，默认 3000
  expiresInMs: 180000,                   // 可选，夹取 5000–600000，默认 180000
}
```

`imageUrl`、`imageDataUrl`、`qrText` 三选一即可展示；都没有会报参数错误。

`pollQrLogin` 返回：

```js
{
  status: 'pending', // pending | scanned | confirmed | expired | cancelled
  message: '等待扫码',
}
```

当 `status === 'confirmed'` 时必须带账号会话（放在 `session` 字段，或直接放在顶层会话字段里）：

```js
{
  status: 'confirmed',
  session: {
    userId: '123456',
    nickname: '示例用户',
    avatarUrl: 'https://example.com/avatar.png',
    vipType: 'vip',
    membershipLabel: 'VIP',
    isMember: true,
    expireAtMs: 1767225600000,
    credentials: { token: '...' },
  },
}
```

宿主行为：

- 按 `pollIntervalMs` 轮询；`expired` 会自动刷新二维码，`cancelled` 停止并允许重新获取。
- 连续调用异常最多累计 15 次后停止轮询并提示错误。
- 用户关闭弹层或取消时调用 `cancelLogin`。

### 3.3 短信登录

`sendSmsCode(phone, methodId?)` 返回：

```js
{ retryAfterMs: 60000 }
```

也可以直接返回毫秒数。`retryAfterMs` 会被限制在 1 秒到 5 分钟之间，默认 60 秒。

`smsLogin(phone, code, selectedUserId?)` 返回完整的账号会话对象。没有多账号选择时第三个参数为空；用户选择了账号时，宿主会把选中的 `userId` 作为第三个参数重新调用。

如果平台要求先完成官方人机验证，可以返回：

```js
{ captchaUrl: 'https://...', message: '请先完成安全验证' }
```

当前宿主只信任以下域名的 HTTPS 安全验证页（含子域）：`qq.com`、`tencent.com`、`163.com`、`163yun.com`。其他平台的人机验证页目前会被拒绝；可以改用 `webLogin` 网页登录兜底，或等后续兼容扩展。

如果登录阶段平台风控要求网页登录，可以返回：

```js
{ webLoginRequired: true, message: '请在官方网页完成登录' }
```

如果同一手机号命中多个账号，可以返回：

```js
{
  selectionRequired: true,
  accounts: [
    { userId: '10001', nickname: '账号 A', avatarUrl: 'https://...', level: 3 }
  ]
}
```

宿主会展示账号选择列表，用户选定后会带该账号的 `userId` 作为第三个参数再次调用 `smsLogin`；`accounts` 最多取前 20 个，缺失昵称显示「未命名用户」。

### 3.4 网页登录

`webLogin(methodId?)` 内部调用：

```js
const { url, cookies } = await host.ui.openWebSession({
  url: 'https://login.example.com/auth',       // 必须 https，不能带 userInfo 或 #fragment
  title: '登录示例平台',                       // 默认「登录」，≤80 字符
  userAgent: 'Mozilla/5.0 (Linux; Android 14) ...', // 可选，≤512 字符
  finish: {                                    // 以下条件任一满足即结束
    cookie: 'session_id',                      // 可选，≤256 字符
    urlPrefix: 'https://login.example.com/done', // 可选，https:// 开头，≤2048 字符
    button: '完成',                            // 可选，≤20 字符
  },
  timeoutMs: 600000,                           // 夹取 1000–900000，默认 600000
});
```

- 只能在该插件有进行中的登录流程时调用；清单必须声明 `ui.web`。
- 网页窗口是宿主控制的隔离 WebView：Android 使用独立 WebView 并在前后清理 Cookie；iOS 使用 `WKWebsiteDataStore.nonPersistent()`；插件不能注入脚本或读取页面 DOM。
- 返回的 `cookies` 是 `{ [cookieName]: cookieValue }` 对象；插件自行提取会话凭证并校验账号。
- 当前 `openWebSession` 只返回最终 URL 和 cookies，**不返回 `localStorage`、`sessionStorage` 或页面内容**。如果平台把 token 放在这些位置，当前 `auth@1` 无法通过网页登录获取，见第 7 节。

### 3.5 会话对象与 `credentials`

宿主期望插件返回：

```js
{
  userId: '123456',          // 必填，非空，≤128 字符
  nickname: '示例用户',       // 可选，≤80 字符
  avatarUrl: 'https://...',  // 可选，仅 http/https，≤2048 字符
  vipType: 'vip',            // 可选，≤32 字符，仅展示
  membershipLabel: 'VIP',    // 可选，≤40 字符，仅展示
  isMember: true,            // 可选，布尔值，仅展示
  expireAtMs: 1767225600000, // 可选，Unix 毫秒时间戳
  credentials: { ... }       // 可选，任意 JSON 值，宿主原样保存
}
```

`credentials` 是宿主之后调用 `restoreSession` / `refreshSession` / `logout` 时传回给你的内容，必须可以 JSON 序列化。`userId` 缺失或格式错误会让登录失败。

- 宿主把账号展示资料存在 KV `kesong.plugins.accounts.v1`，**不存凭证**。
- 宿主把 `credentials` 存在原生安全存储的 `account.<sourceId>/credentials` 槽位。
- 插件自己调用平台云端接口时没有凭证参数，因此插件必须在登录/恢复/续期成功后，把会话副本保存到自己在清单里声明的 `host.secrets` 槽位（例如 `session`）。不要写进 `host.storage`、本地文件、日志或 URL。
- 退出登录时插件应删除自己的会话副本和本地缓存；宿主随后也会清理自己的账号记录和安全存储。
- 宿主恢复账号时只把 `credentials` 传给 `restoreSession`；插件需要自行根据凭证重新获取或校验用户资料。只有确定登录失效时才返回 `null`，网络异常应抛出错误，避免宿主误删账号。

### 3.6 账号生命周期

1. 用户在插件详情页点击「登录」→ 宿主弹出登录面板并调用插件的登录方法。
2. 登录成功 → 插件返回会话，保存自己的 `host.secrets` 会话副本；宿主保存账号资料与 `credentials`。
3. App 重启 → 宿主在插件启动后调用 `restoreSession(credentials)`；返回 `null` 时清理本地账号，抛错时保留账号并显示错误。
4. 用户点击「续期」或调用刷新 → 宿主单飞调用 `refreshSession`；没有实现时退回 `restoreSession`。
5. 用户退出 → 宿主尽力调用 `logout(credentials)`，然后清理宿主账号资料、凭证和插件状态；插件自己也要清理 `host.secrets` 会话副本。
6. 插件停用：宿主不删除账号记录；插件重新启用后可以继续恢复。
7. 卸载或清空数据：宿主清理插件数据、插件 secrets 命名空间和账号记录。

## 4. 云端数据能力速查

账号登录后，通常配合以下能力使用。只有插件在 `sources[].requires` 里声明的能力，宿主才会调用。

### 4.1 通用数据结构

```ts
type Song = {
  id: string;                 // 必填，同时映射为 Track.ref
  title: string;              // 必填
  artists?: { name: string }[] | string[];
  album?: { name: string } | string;
  durationMs?: number;
  coverUrl?: string;
  quality?: string;
  data?: Record<string, unknown>;
};

type Playlist = {
  id: string;
  name: string;
  coverUrl?: string;
  trackCount?: number;
  isOwn?: boolean;            // 缺省 true
  isLiked?: boolean;          // 缺省 false；「我喜欢」歌单必须为 true
  data?: Record<string, unknown>;
};

type SongPage = {
  items: Song[];
  total?: number;
  hasMore?: boolean;
};

type MutationResult = { added?: boolean; changed?: boolean; song?: Song } | void;
```

### 4.2 `library@1` 云端资料库

| 方法 | 说明 |
| --- | --- |
| `getUserPlaylists()` | 返回当前账号的歌单列表 `Playlist[]` |
| `getPlaylistTracks(playlistId, page, pageSize)` | 返回歌单曲目 `SongPage` |
| `getLikedSongs?(page, pageSize)` | 契约中可选；但宿主加载「我喜欢」会调用它，要做「我喜欢」同步就必须实现 |

### 4.3 `recommendations@1` 推荐

| 方法 | 说明 |
| --- | --- |
| `getDailySongs()` | 每日推荐 `Song[]` |
| `getFmChannels()` | 返回 `{ id, name, hint?, personal? }[]`；商品化频道需覆盖 `normal`（私人漫游）与 `small`（私人电台） |
| `getFmTracks(channelId, optionId?)` | 返回对应频道曲目 `SongPage` |
| `getRecommendationEntries?()` | 可选；发现页动态入口卡片列表 |
| `getRecommendedPlaylists?()` | 可选；当前账号的个性化推荐歌单 `Playlist[]`，发现页在「账号歌单」下方显示横向区块 |
| `getFmOptions?(channelId)` | 可选；频道下的听歌模式/风格目录 |
| `reportFmFeedback?(song, report)` | 可选；个人 FM 播放反馈与续批 |

**`getRecommendedPlaylists?()` 的返回与约定**

- 返回当前 active 账号的个性化推荐歌单数组，使用公开歌单字段：`id`（必填）、`name`（必填）、`coverUrl`、`creator`、`trackCount`、`playCount`、`description`、`data`。`data` 是插件私有参数（UTF-8 不超过 16 KB），宿主不解释，只在打开歌单时原样回传。
- 宿主发现页点卡片会复用公开歌单详情，并调用本来源的 `search@1.getPlaylistTracks(playlist, page, pageSize)`；`playlist` 会带 `id / name / coverUrl / creator / trackCount / playCount / description / data`。因此返回的推荐歌单 `id` 必须能被自己的 `getPlaylistTracks` 打开；如果推荐歌单接口和普通歌单读取使用的 id 不同，把平台需要的标识放进 `data`，由 `getPlaylistTracks` 读取。
- 只返回当前登录账号所属平台的推荐歌单，不要把其他平台或其他账号的结果混进来；未登录时抛出 `host.sources.error('auth-required', '请先登录...')`。
- 未实现该方法、返回空列表或当前未登录时，宿主隐藏「推荐歌单」区块；返回非数组或格式错误会被当作加载失败，不会显示半截区块。
- 该方法是 `recommendations@1` 的可选扩展，不替代 `getDailySongs` / `getFmChannels` / `getFmTracks`。

### 4.4 `mutations@1` 写入

可选实现：

- `likeSong(song, liked)`：喜欢/取消喜欢
- `addSongToPlaylist(playlistId, song)`：加入歌单
- `removeSongFromPlaylist(playlistId, song)`：移出歌单
- `createPlaylist(name)`：新建歌单
- `deletePlaylist(playlistId)`：删除歌单

注意：

- 宿主传给 `mutations@1` 的 `song` 会带 `source` 字段（例如 `qq`、`kugou`、`acme-migu`）；如果歌曲来自其他来源，插件需要自行匹配本平台歌曲，返回本平台歌曲对象。
- `likeSong` / `addSongToPlaylist` 返回 `{ added: false }` 时宿主不会重复加计数；缺省按成功处理。
- 未登录时云端方法应抛出 `host.sources.error('auth-required', '请先登录...')`，宿主会引导用户登录。
- 插件不要在宿主传入的 `Song` 上保存自己的私有状态，私有字段放 `data`，返回值保持可 JSON 序列化。

### 4.5 多平台账号数据隔离与歌单 /「我喜欢」同步

这一节是账号插件最容易做错的部分：**每个 `sourceId` 就是一个独立的平台账号边界**，不是按插件 id 共用一套数据。一个插件即使声明了多个 `sources`，每个来源也要分别登录、分别保存会话、分别读写自己的歌单和喜欢列表。

**宿主负责的隔离**

- 用户在「我的」页切换账号来源时，宿主只展示和加载当前选中来源的账号资料、歌单、我喜欢、每日推荐、FM 与不喜欢；切换来源会清空当前页的内存状态并按新来源重新拉取。
- 账号缓存按 `sourceId`（以及登录用户）分开保存，旧来源的缓存不会显示在新来源下；旧来源在途请求晚返回时会被宿主丢弃，不覆盖新来源。
- 退出登录、插件停用、卸载或清空数据只影响对应来源/插件；退出后宿主清除该来源的账号资料、凭证和缓存。
- 宿主调用 `library@1` / `recommendations@1` / `mutations@1` 时会自动路由到当前账号来源对应的插件，不需要插件自己传 `userId`；插件内部也不要切到其他来源或其他账号的会话。

**插件负责的隔离**

- 插件声明多个来源时，不能共用一个会话变量或一个缓存键；每个来源的 `host.secrets` 槽位、内存状态、缓存数据必须按来源分开，或者由插件根据当前注册的来源显式区分。
- 插件返回的歌单和歌曲必须属于当前来源的平台账号；不要把另一个平台或其他账号的歌曲混进 `getUserPlaylists` / `getLikedSongs` / `getPlaylistTracks` 的结果里。
- 用户切换账号或退出登录后，插件要清掉旧账号的内存状态和定时器，不能继续用旧会话发请求或把旧结果写回缓存。

**歌单同步规则**

- `getUserPlaylists()` 返回当前登录账号的平台歌单列表。`isOwn` 缺省为 `true`；`isLiked: true` 用来标记「我喜欢」歌单（宿主按这个标记识别，最多应返回一个；平台没有独立的「我喜欢」歌单时，可以用固定 id 合成一个并返回 `isLiked: true`）。
- `trackCount`、`coverUrl` 尽量返回真实值；封面缺失时宿主有兜底，但数量和名称会直接影响卡片展示。
- `getPlaylistTracks(playlistId, page, pageSize)` 按页返回 `SongPage`；宿主通常从 `page = 1`、`pageSize = 300` 开始请求，至少返回 `{ items }`，能给出 `total` / `hasMore` 更好。
- 歌单的新增、删除、改名、数量变化以平台接口返回为准：用户进入或刷新时宿主会重新拉取；插件本地缓存只能在接口失败时作为兜底，不能把旧数据当成真实结果长期返回。
- `addSongToPlaylist`、`removeSongFromPlaylist`、`createPlaylist`、`deletePlaylist` 成功后返回最新歌单或操作结果；`added: false` / `changed: false` 表示没有实际变化（例如歌单里已有这首歌），宿主不会重复加计数；失败要抛错，宿主会提示并回滚界面状态。

**「我喜欢」同步规则**

- 宿主加载「我喜欢」调用 `getLikedSongs(page, pageSize)`；接口返回 `SongPage`，分页规则与歌单一致。虽然契约里它标为可选，但插件要实现「我喜欢」同步就必须提供这个方法，否则宿主拿不到喜欢列表。
- 宿主切换红心调用 `likeSong(song, liked)`：`liked: true` 表示加入喜欢，`liked: false` 表示取消。建议返回 `{ song: 平台真实歌曲对象 }`，宿主会用返回的 `song` 更新本地列表；成功后再刷新页面时以平台返回列表为准。
- 宿主用歌曲信息匹配当前来源的红心状态，插件返回的 `Song` 请尽量带完整且稳定的 `title`、`artists`（至少名称和结构稳定），不要只返回空歌手或临时拼出来的标题，否则跨平台歌曲可能匹配不到本平台条目。
- 从其他平台歌单或搜索结果点红心时，宿主传给 `likeSong` 的 `song.source` 可能是别的来源。插件要先用歌名 + 歌手在自己的平台搜索匹配真实歌曲，再调用本平台接口写入；匹配不到就抛出明确错误，**不要把其他平台的 id 当作本平台 id 写入**。
- 未登录或登录已过期时，上述方法应抛出 `host.sources.error('auth-required', '请先登录...')`；宿主会提示当前来源账号登录，不会拿另一个平台的账号顶替。

**切换来源时的自测场景**

- 咪咕账号登录后切到 QQ 音乐：我的页只显示 QQ 的账号资料、歌单和喜欢；切回咪咕仍只显示咪咕的数据。
- 咪咕退出登录后：咪咕红心和歌单不再展示；重新登录另一个咪咕账号时不能看到上一个账号的缓存。
- 同一插件同时提供两个来源时：两个来源的会话、喜欢列表和歌单互不串数据。
- 旧来源的接口请求很慢、切换来源后才返回时：结果必须被丢弃，不能出现在新来源页面上。

## 5. 安全与审核要求

以下要求是账号插件上线或对外分发前必须满足的底线：

1. **凭证只进安全存储**：宿主凭证由宿主保存；插件会话副本只能放 `host.secrets` 声明的槽位；禁止写入 `host.storage`、插件日志、错误 message、URL query、源码常量或本地文件。
2. **日志脱敏**：不要在 `host.log` / `console` 输出 token、cookie、手机号、验证码、密码或完整请求头；错误 message 直接给用户看，必须中文、简短、不含凭证和完整 URL。
3. **最小权限**：只声明实际用到的 `permissions`、`hosts`、`secrets`、`requires`；不使用 `hosts: ["*"]`。
4. **不绕过验证**：不得自动绕过人机验证、风控或平台登录确认；需要验证时引导用户手动完成。
5. **会员字段只做展示**：`isMember` / `vipType` / `membershipLabel` 只用于宿主显示，不得当作权限凭证或用于绕过平台付费权益。
6. **不冒充官方**：第三方插件名称、作者、简介应明确自己是第三方；不得使用保留来源 id，也不得宣称为官方插件。
7. **签名与分发**：第三方发布包建议使用作者自己的 Ed25519 密钥签名；官方保留来源 id 只能由官方公钥签名。首次安装带签名插件会固定签名者，更新必须使用同一密钥；未签名插件允许手动安装但会显示「未签名」，进入推荐列表前会按审核规则要求签名。
8. **清理彻底**：`logout`、卸载、清空数据会清理宿主账号与插件 secrets；插件自己的缓存（`host.storage`、内存状态、定时器）也要一并清理，不能在退出后继续用旧会话发请求。
9. **异常可预期**：网络超时、平台错误、登录过期、风控限流都要给出确定的错误码或中文提示；不要只处理成功路径。

## 6. 本地开发、打包与自测

### 6.1 打包与签名工具

仓库内提供了两套等价工具：Dart 工具（在可颂音乐仓库内运行）和纯 Node.js 的第三方 CLI（见 [`../cli/README.md`](../cli/README.md)）。下面先列 Dart 工具：

```bash
# 校验清单并打包为 .mplugin
dart run tool/pack_plugin.dart samples/hello-music

# 指定输出位置
dart run tool/pack_plugin.dart samples/hello-music --out /tmp/acme-migu.mplugin

# 生成签名密钥（只生成一次，私钥文件不要提交到仓库）
dart run tool/generate_plugin_signing_key.dart /path/to/acme-plugin.seed

# 一步签名并打包
dart run tool/pack_plugin.dart samples/hello-music \
  --out /tmp/acme-migu.mplugin \
  --sign-key /path/to/acme-plugin.seed \
  --key-id acme-v1
```

第三方作者在仓库外开发时，可以直接用 `plugin-dev/cli` 的 Node CLI（Node 18+，不依赖 Dart）：

```bash
cd plugin-dev
node cli/kesong-plugin.mjs validate examples/account-demo
node cli/kesong-plugin.mjs keygen --out /path/to/acme-plugin.seed --key-id acme-v1
node cli/kesong-plugin.mjs pack examples/account-demo \
  -o /tmp/acme-migu.mplugin \
  --sign-key /path/to/acme-plugin.seed --key-id acme-v1
```

`examples/account-demo` 是可直接离线体验的账号模板；TypeScript 类型见 [`../sdk/index.d.ts`](../sdk/index.d.ts)。

打包会校验清单、文件数量、包大小、入口路径与摘要；安装时宿主会再次校验。签名文件为包顶层 `kesong.sig.json`。

### 6.2 自测清单

至少覆盖以下场景：

- 清单：缺字段、非法 id、重复来源 id、保留来源 id、未知能力、未知权限、`secrets` 与权限不匹配、`net` 没有 `hosts`。
- 登录方式：`getLoginMethods` 缺省、多个方式、非法 `kind`、声明的方式缺少必需方法。
- 二维码：`pending` → `scanned` → `confirmed`；`expired` 自动刷新；`cancelled` 停止；轮询连续异常；二维码图片三种展示形式。
- 短信：发送验证码倒计时、验证码错误、登录成功、频繁重发限制、账号选择、`captchaUrl` 不在信任域名时被拒绝。
- 网页：登录成功拿到 cookies、用户取消、超时、非 HTTPS 地址、非登录流程调用被拒绝、返回的 cookies 中缺少关键凭证时给出清晰错误。
- 会话：`restoreSession` 返回有效会话、返回 `null` 清理账号、网络错误保留账号并提示续期失败；`refreshSession` 与 `restoreSession` 的优先级；并发续期只发一次。
- 生命周期：杀进程重启恢复、退出登录清理宿主凭证和插件 `host.secrets`、插件停用后保留账号、卸载/清空数据彻底清理。
- 云端能力：未登录调用抛出 `auth-required`；分页、`total`/`hasMore` 正确；`isLiked` 标记「我喜欢」；跨来源歌曲写入匹配本平台歌曲。
- 安全：日志、错误 message、`host.storage` 里不出现 token/cookie/手机号/验证码；`hosts` 外请求被拒绝；账号数据按来源隔离。

## 7. 当前限制与预留兼容扩展

以下内容是已经确认的后续方向，**当前版本尚未实现**，不要在第 3 节现有方法里假设它们可用：

- **网页登录凭证位置扩展**：当前 `host.ui.openWebSession` 只返回 `{ url, cookies }`。如果平台登录完成后把 token 存在 `localStorage`、`sessionStorage`、URL fragment 或页面 DOM 里，插件读不到，现有契约无法完成网页登录。后续会对 `auth@1` 做兼容扩展，覆盖这类网页登录场景。
- **自定义登录流程扩展**：如果平台必须走密码表单、原生 SDK、设备绑定签名或当前信任域名之外的验证码页，后续会以兼容扩展方式提供相应的登录钩子或新的可选方法。
- **扩展原则**：现有 `auth@1` 的字段、方法和行为保持不变；新增能力通过可选方法或新能力版本追加，旧宿主忽略未知可选能力，新宿主兼容旧插件。具体版本号、方法名和返回结构在实现前再单独定稿并更新本文档。

在兼容扩展落地前，第三方账号插件应优先使用平台开放的二维码或短信登录接口；只有具备「登录成功后有会话 Cookie」的平台才适合使用当前的 `webLogin`。
