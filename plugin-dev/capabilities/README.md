# 能力总览

来源能力写在 `plugin.json` 的 `sources[].requires` 中，并在 `host.sources.register` 的 `capabilities` 里注册同名能力对象。`playback.effects@1` 是宿主级数据能力，写在顶层 `capabilities`，不在 `sources[].requires`。

| 能力 | 作用 | 文档 |
| --- | --- | --- |
| `search@1` | 搜索歌曲/歌单、读取公开歌单曲目 | [搜索与歌单](./search.md) |
| `songs@1` | 按平台 id 批量补全歌曲信息 | [歌曲详情](./songs.md) |
| `playback.audio@1` | 取播放地址、声明音质和支持的偏好 | [播放取流](./playback.md) |
| `lyrics@1` | 获取 LRC / KRC 歌词 | [歌词](./lyrics.md) |
| `comments@1` | 评论区列表、楼中楼、点赞、发评、回复、删除 | [评论](./comments.md) |
| `auth@1` | 账号登录与恢复；配合云端资料库/推荐/写入 | [账号插件规范](./account.md) |
| `library@1` / `recommendations@1` / `mutations@1` | 账号歌单、喜欢、推荐、写入 | [账号插件规范 §4](./account.md#4-云端数据能力速查) |
| `playback.effects@1` | 只读音效预设包与耳机校正数据 | [音效数据插件](./effects.md) |

通用运行环境、清单、生命周期、错误码与打包签名见 [插件开发基础](../plugin-basics.md)；网络、存储、加密等接口见 [宿主 API](../host-api.md)。

```js
module.exports.activate = function (host) {
  host.sources.register({
    id: 'acme-example',
    capabilities: {
      'search@1': {
        searchSongs(keyword, page, pageSize) { /* Promise */ },
      },
      'playback.audio@1': {
        qualities: ['standard', 'high'],
        getAudioSource(song, preference) { /* Promise */ },
      },
      'lyrics@1': {
        getLyrics(song) { /* Promise */ },
      },
    },
  });
};
```

注意：

- 清单 `requires` 与运行时注册的能力 key 必须完全一致，不能少也不能多。
- 能力中的函数才是可调用方法；不支持的方法不要写占位函数，宿主会按方法是否存在决定是否显示入口。
- 能力调用超时默认 20 秒（取流 30 秒，评论部分方法 15 秒）；超时两次插件会进入错误态。
