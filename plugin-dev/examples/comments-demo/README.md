# comments-demo：评论插件模板

一个可以离线体验完整评论功能的第三方来源示例：

- `search@1` / `playback.audio@1`：让示例歌曲能被搜索和打开，音频地址是占位地址
- `comments@1`：
  - `getComments` / `getReplies`（含游标分页）
  - `postComment` / `postReply`
  - `deleteComment`（只允许删除自己发的示例评论）
  - `likeComment`

评论数据存在插件内存里，重启/重新启用插件后恢复初始示例；这是为了演示 DTO 和宿主交互，接真实平台时换成 `host.net.fetch` 并在 `plugin.json` 增加 `net` 权限与 `hosts` 白名单。

## 在 App 里体验

1. 打包安装（在 `plugin-dev` 目录下）：`node cli/kesong-plugin.mjs pack examples/comments-demo -o /tmp/acme-comments-demo.mplugin`
2. 搜索任意关键词，选择「Acme 评论示例」来源的歌曲打开播放页。
3. 点右上角评论入口：切换最热/最新、展开回复、发评论、点赞、删除自己的评论。

## 接真实平台时注意

- 宿主传入的 `song.id` 是宿主 ref，平台数字 id 等请从 `song.data` 取（搜索时存进 `data`）。
- `cursor` 为空字符串表示首页；每页返回 `nextCursor` 或空字符串 + `hasMore`。
- `deleteComment` 必须返回 `{ deleted: true }`，否则宿主报删除结果异常。
- 未登录点赞/发评论要抛 `host.sources.error('auth-required', '请先登录...')`，不要静默成功。
