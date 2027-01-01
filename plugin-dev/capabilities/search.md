# 搜索与公开歌单（`search@1`）

用于在搜索页按平台搜索歌曲和歌单，以及打开搜索结果中的公开歌单，不要求登录。

## 1. 注册

清单 `sources[].requires` 加入 `search@1`，并注册对应对象：

```js
'search@1': {
  searchSongs(keyword, page, pageSize) { /* Promise */ },
  searchPlaylists(keyword, page, pageSize) { /* Promise */ }, // 可选
  getPlaylistTracks(playlist, page, pageSize) { /* Promise */ }, // 可选
}
```

`searchSongs` 必需；`searchPlaylists` 和 `getPlaylistTracks` 按需实现。缺少 `searchSongs` 时该来源不支持搜索；缺少 `searchPlaylists` 时搜索页不提供歌单搜索；缺少 `getPlaylistTracks` 时公开歌单无法打开。

## 2. 通用 DTO

### 2.1 Song（歌曲）

```ts
type Song = {
  id: string;                 // 必填：平台内歌曲 id/ref，非空
  title: string;              // 必填：歌名，非空
  artists?: { name: string }[] | string[];
  artist?: string;            // 兼容：没有 artists 时使用单个歌手名
  album?: { name: string } | string;
  durationMs?: number;        // 毫秒；>0 时宿主换算为秒
  coverUrl?: string;          // 封面地址
  quality?: string;           // 标称音质，仅展示
  vip?: boolean;              // 是否 VIP 曲目（展示/限制用）
  data?: Record<string, unknown>; // 插件私有附加数据，宿主动原样保存并回传
};
```

字段规则（由宿主严格解析）：

- `id` 可以是字符串或有限数字，最终都会转成 non-empty string；缺失则丢弃该歌曲。
- `title` 必须非空字符串，否则丢弃。
- `artists` 支持字符串数组或 `{name}` 对象数组；没有有效值时尝试 `artist`；都没有时展示「未知歌手」。
- `album` 支持对象 `{name}` 或字符串。
- `durationMs` 必须为有限正数；否则忽略。
- `coverUrl` 只取非空字符串，不做额外校验。
- `vip` 只接受布尔 `true`。
- `data` 必须是可 JSON 序列化对象，UTF-8 编码后 **≤16 KB**；超过或不合法会丢弃整首歌曲并记录拒绝原因。不要把大字段、函数或循环引用放入 `data`。

### 2.2 SongPage（歌曲分页）

```ts
type SongPage = {
  items: Song[];
  total?: number;            // 未返回时默认取 items.length
  hasMore?: boolean;         // 未返回时由宿主判断
};
```

返回不是对象或 `items` 不是数组时，宿主按「格式不对」报错。

### 2.3 Playlist（公开歌单）

```ts
type Playlist = {
  id: string;
  name: string;
  coverUrl?: string;         // 也接受 cover
  creator?: string;
  trackCount?: number;
  playCount?: number;
  description?: string;
  data?: Record<string, unknown>;
};
```

- `id` 必填（字符串或数字）；`name` 必填。
- `trackCount` / `playCount` 支持数字或数字字符串，无法解析按 0。
- `coverUrl` 也接受 `cover` 字段。
- `data` 规则同 Song，UTF-8 ≤16 KB，否则整个歌单丢弃。

## 3. 方法

### 3.1 `searchSongs(keyword, page, pageSize)`

- `keyword`：用户输入的关键词（已去除首尾空白）。
- `page`：页码，从 1 开始。
- `pageSize`：期望每页数量，常见为 20，按平台上限处理。
- 返回 `SongPage`；失败抛语义错误（`network`、`rate-limited`、`auth-required` 等）。
- 超时 20 秒。

```js
async searchSongs(keyword, page, pageSize) {
  const res = await host.net.fetch('https://api.example.com/search', {
    query: { q: keyword, page: page, size: pageSize },
  });
  if (!res.ok) throw host.sources.error('network', '搜索失败，请稍后重试');
  const json = await res.json();
  return {
    items: (json.data?.list || []).map((item) => ({
      id: String(item.id),
      title: item.name,
      artists: (item.singers || []).map((s) => ({ name: s.name })),
      album: item.album ? { name: item.album.name } : undefined,
      durationMs: item.duration || 0,
      coverUrl: item.picUrl || '',
      vip: item.isVip === true,
      data: { hash: item.hash || '' },
    })),
    total: json.data?.total || 0,
    hasMore: (json.data?.list || []).length >= pageSize,
  };
}
```

### 3.2 `searchPlaylists(keyword, page, pageSize)`（可选）

- 参数同 `searchSongs`。
- 返回 `{ items: Playlist[], total?: number, hasMore?: boolean }`。
- 超时 20 秒。

### 3.3 `getPlaylistTracks(playlist, page, pageSize)`（可选）

- `playlist`：宿主回传的公开歌单 DTO（`searchPlaylists` 的搜索结果，或 `recommendations@1.getRecommendedPlaylists` 返回的推荐歌单，均原样传入），结构为：

```js
{
  id: '123',
  name: '歌单名',
  coverUrl: 'https://...',
  creator: '创建者',
  trackCount: 100,
  playCount: 1000,
  description: '简介',
  data: { /* searchPlaylists 返回的 data 原样回传 */ }
}
```

- `page` 从 1 开始；`pageSize` 宿主默认 200，可自行限制并返回实际分页。
- 返回 `SongPage`。
- 只能打开当前来源返回的歌单，跨来源会被宿主拒绝；如果实现了 `recommendations@1.getRecommendedPlaylists`，推荐歌单也走这里打开。
- 超时 25 秒（比其他能力略长）。

## 4. 错误与限制

- `host.net.fetch` 只允许 HTTPS 且域名必须在清单 `hosts` 中；平台是 HTTP 时需确认是否有 HTTPS 入口，否则该插件无法联网。
- 搜索是公开接口时不需要登录；需要登录的接口实现 `auth@1`，未登录抛 `auth-required` 让宿主提示登录。
- 搜索接口部分字段缺失很常见，解析时做好默认值；不要把整批结果因单条字段异常全部抛错，单条无效宿主会自动丢弃并记录原因。
- `data` 字段只用于插件自己后续取流/歌词/收藏使用，宿主不做解释，也不要在其中放凭证。
- 分页接口不稳定时不要伪造 `hasMore: true` 却没有新数据；否则搜索页会无限加载。
