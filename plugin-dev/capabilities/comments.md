# 评论（`comments@1`）

用于为歌曲提供评论区数据。评论弹层、排序切换、楼层/回复展开、输入框、删除确认、点赞动画全部由宿主负责；插件只负责调用平台接口、把结果转成标准 DTO，并明确实现自己支持的读写方法。

## 1. 注册与入口显隐

清单 `sources[].requires` 加入 `comments@1`：

```js
'comments@1': {
  getComments(song, sort, cursor, limit) { /* Promise */ },
  getReplies(song, commentId, cursor, limit) { /* Promise */ }, // 可选：楼中楼
  postComment(song, content) { /* Promise */ },  // 可选：发主楼评论
  postReply(song, commentId, content) { /* Promise */ }, // 可选：回复楼中楼
  deleteComment(song, commentId) { /* Promise */ }, // 可选：删除自己的评论
  likeComment(song, commentId, liked) { /* Promise */ }, // 可选：点赞/取消
}
```

宿主按方法是否存在决定 UI：

| 插件实现的方法 | 宿主开放的能力 |
| --- | --- |
| `getComments` | 播放页评论入口、评论列表 |
| `getComments` + `getReplies` | 楼中楼「N 条回复」展开与翻页 |
| `getComments` + `postComment` | 主楼评论输入栏与发送 |
| `getComments` + `postReply` | 楼中楼回复入口与发送 |
| `getComments` + `deleteComment` | 删除自己的评论入口（`canDelete` 为 true 时展示） |
| `getComments` + `likeComment` | 评论和楼中楼的点赞/取消点赞 |

没有 `getComments` 时整个评论入口不会显示；不支持的方法不要写占位函数。入口和弹层是否展示还取决于歌曲来源当前是否有运行中的插件。

## 2. 通用参数与 DTO

### 2.1 传入的 `song`

宿主传给所有方法的第一个参数 `song` 是带 `source` 字段的歌曲 DTO（字段见 [搜索与公开歌单 §2.1](./search.md#21-song歌曲)）：

```js
{
  id: 'ref-id',
  title: '歌名',
  artists: [{ name: '歌手' }],
  album: { name: '专辑' },
  durationMs: 240000,
  coverUrl: 'https://...',
  source: 'acme-example', // 当前歌曲来源 id
  data: { /* 搜索/歌曲详情时插件保存的私有数据，如平台数字 id */ }
}
```

- 平台需要的数字歌曲 id、歌曲类型等从 `song.data` 取；`song.id` 是宿主保存的 ref，不一定是平台接口参数。
- 不同来源的歌曲评论互不混用；插件只处理 `song.source === 当前来源` 的请求。
- 未登录可读时正常返回；需要登录时按错误处理（见第 5 节）。

### 2.2 `CommentPage`

```ts
type CommentPage = {
  items: Comment[];
  nextCursor?: string; // 下一页游标，空字符串表示没有更多
  hasMore?: boolean;   // 只有 nextCursor 非空时才可能为 true
  total?: number;      // 可选，总评论数；非负数字
};
```

- `items` 必须是数组，否则宿主报「评论数据异常」。
- `nextCursor` 最长 256 字符；`hasMore` 仅当 `nextCursor` 非空时有效；没有下一页时返回 `nextCursor: ''`、`hasMore: false`。
- `total` 只是可选展示，不影响分页逻辑。

### 2.3 `Comment`

```ts
type Comment = {
  id: string | number;        // 必填，字符串或有限数字；空值丢弃该条
  content: string;            // 必填，非空；超过 2000 字符会被截断
  user?: {
    id?: string | number;
    nickname?: string;        // 缺省显示「音乐用户」，最多 80 字符
    avatarUrl?: string;       // https 或 http；http 会被转成 https
  };
  createdAtMs?: number;       // Unix 毫秒时间戳；负数按 0
  likedCount?: number;        // 非负整数，可选
  liked?: boolean;            // 当前账号是否已点赞；仅登录态返回
  replyCount?: number;        // 非负整数，楼中楼回复总数；不返回时入口显示「回复」
  replyTo?: {                 // 楼中楼里引用的上一条评论
    commentId?: string | number;
    nickname?: string;
    content?: string;         // 最多 500 字符
  };
  canDelete?: boolean;        // 当前登录账号是否为作者且支持删除
};
```

解析规则：

- 缺少 `id` 或 `content` 的条目会被静默丢弃，不让整页失败。
- `id` 是数字时会转成字符串；`user.id` 同理。
- `avatarUrl` 仅接受 `http` / `https`，其他协议直接忽略。
- `replyTo` 三个字段全空时按没有引用处理；部分有值时原样展示。
- `replyCount` 不返回（或不是非负数字）为 `null`，此时楼中楼入口显示「回复」而不是「N 条回复」。
- `liked` / `likedCount` 不返回时 UI 不显示已点赞状态/数量，但点赞按钮仍可按能力开放。
- `canDelete` 只在插件支持 `deleteComment` 且当前登录用户是作者时为 `true`；未登录或拿不到用户身份时返回 `false` 或不返回。
- `replyTo` 是回复引用；真正的楼中楼列表通过 `getReplies` 单独返回。

## 3. 方法

### 3.1 `getComments(song, sort, cursor, limit)`

- `sort`：`'hot'`（最热）或 `'latest'`（最新）。
- `cursor`：首页传空字符串 `''`；翻页时传上一页返回的 `nextCursor`。
- `limit`：宿主已夹取在 1–50 之间（默认 20）。
- 返回 `CommentPage`；超时 20 秒。

### 3.2 `getReplies(song, commentId, cursor, limit)`（可选）

- `commentId`：主楼评论的 `id`。
- `cursor`：首页 `''`，后续传上一页 `nextCursor`。
- `limit`：宿主已夹取在 1–50 之间（默认 10）。
- 返回 `CommentPage`；超时 15 秒。
- 楼中楼回复同样使用 `Comment` DTO；`replyTo` 用于展示「回复 @某人」的引用关系。

### 3.3 `postComment(song, content)`（可选）

- `content`：用户输入文本，宿主输入框已限制 140 字；插件仍需按平台限制校验并根据实际长度/敏感词结果抛 `invalid-argument` 或 `rate-limited`。
- 返回：`{ comment: Comment }` 或 `{ comment: null }`（无法立即返回新评论时也可以返回 `{}`/`null`，宿主视为成功后会刷新列表）。
- 超时 20 秒。
- 失败示例：未登录 `auth-required`；评论受限/审核失败 `invalid-argument` 或 `rate-limited`；网络失败 `network`。

### 3.4 `postReply(song, commentId, content)`（可选）

- `content`：同 `postComment`，宿主同样限制 140 字。
- 返回 `{ comment: Comment }` 或 `{}` / `null`；成功但拿不到新评论时宿主会刷新楼中楼。
- `commentId` 是楼中楼所属主楼评论的 id（回复楼中楼里的某条回复时宿主也传所属主楼 id）；平台需要的具体目标用户/回复对象信息请按平台协议从主楼或回复接口处理。
- 超时 20 秒。

### 3.5 `deleteComment(song, commentId)`（可选）

- 只能是当前登录用户有权限删除的评论/回复；平台无权限时抛 `permission-denied` 以外的语义错误（例如 `unsupported` 或 `invalid-argument`，message 直接给用户）。
- 必须返回 `{ deleted: true }`；返回其他结构会报「删除结果异常，请刷新评论后再试」。
- 超时 15 秒。

### 3.6 `likeComment(song, commentId, liked)`（可选）

- `liked: true` 点赞，`liked: false` 取消点赞；`commentId` 可以是主楼评论或楼中楼回复的 id。
- 返回 `{ liked?: boolean, likedCount?: number }`；`liked` 缺省时按请求的 `liked` 回填，`likedCount` 缺省时不改计数。
- 返回不是对象会报「点赞结果异常」。
- 超时 15 秒。
- 未登录点赞应抛 `auth-required`，不要静默成功。

## 4. 示例

```js
'comments@1': {
  async getComments(song, sort, cursor, limit) {
    const res = await host.net.fetch('https://api.example.com/comments', {
      query: {
        songId: song.data && song.data.songId,
        sort: sort,
        cursor: cursor || '0',
        limit: limit,
      },
    });
    if (!res.ok) throw host.sources.error('network', '评论加载失败，请稍后重试');
    const json = await res.json();
    return {
      items: (json.items || []).map((item) => ({
        id: String(item.id),
        content: item.content,
        user: {
          id: String(item.user.id),
          nickname: item.user.nickname,
          avatarUrl: item.user.avatar,
        },
        createdAtMs: item.createdAt * 1000,
        likedCount: item.likeCount || 0,
        liked: item.liked === true,
        replyCount: item.replyCount || 0,
        replyTo: item.replyTo ? {
          commentId: String(item.replyTo.commentId),
          nickname: item.replyTo.nickname,
          content: item.replyTo.content,
        } : undefined,
        canDelete: item.canDelete === true,
      })),
      nextCursor: json.nextCursor || '',
      hasMore: !!json.nextCursor,
      total: json.total,
    };
  },

  async likeComment(song, commentId, liked) {
    const res = await host.net.fetch('https://api.example.com/comment/like', {
      json: { commentId, liked },
    });
    if (res.status === 401) throw host.sources.error('auth-required', '请先登录示例音乐');
    if (!res.ok) throw host.sources.error('network', '操作失败，请稍后再试');
    const json = await res.json();
    return { liked: json.liked, likedCount: json.likedCount };
  },
}
```

## 5. 错误映射

宿主会把插件错误转换成评论弹层提示，常用约定：

| 场景 | 抛出错误码 | 用户看到 |
| --- | --- | --- |
| 未登录/登录过期 | `auth-required` | 提示登录当前来源 |
| 平台限流、频繁操作 | `rate-limited` | 显示 message，可稍后重试 |
| 内容为空/超长/审核不通过 | `invalid-argument` | 优先显示插件 message |
| 评论不存在 | `not-found` | 提示不存在/已删除 |
| 网络异常、超时 | `network` / `timeout` | 提示加载或操作失败 |
| 不支持的操作 | `unsupported` | 提示当前版本插件暂不支持 |

message 必须是中文、简短、可直接展示，不能包含 token、Cookie、完整 URL 或堆栈。

## 6. 账号与界面配合

- 评论账号隔离按当前歌曲的来源走：网易云歌曲只调用网易云插件，第三方来源只调用其自己的插件；不要在插件里拿其他平台账号发评论。
- 评论入口、输入栏、删除二次确认、点赞状态同步和「我的评论」判断都由宿主 UI 处理；插件只提供方法和 `canDelete` / `liked` 等字段。
- `postComment` / `postReply` 成功后宿主会根据返回的 `comment` 或重新拉取列表更新界面；如果平台评论需要审核后可见，返回新评论时请把 `content` 等字段填完整，或返回 `null` 让宿主刷新。
- 修改/删除后建议插件不要缓存旧列表；下一次 `getComments` / `getReplies` 按平台最新结果返回。
- 当前评论首版只实现了读取、点赞和宿主 UI 的输入/回复/删除入口；插件只需按上面契约实现自己平台支持的方法，不需要实现 UI 交互。
