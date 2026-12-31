# 歌曲详情（`songs@1`）

用于按平台歌曲 id 批量补全歌曲信息，比如收藏列表、外部链接或缺少完整资料的 `Track` 需要重新获取标题、歌手、专辑、封面、时长时。

## 1. 注册

清单 `sources[].requires` 加入 `songs@1`：

```js
'songs@1': {
  async getSongs(ids) { /* 返回 Song[] */ },
}
```

## 2. `getSongs(ids)`

- `ids`：字符串数组，宿主最多传 20 个（超过会截断到前 20 个）；为空时不调用。
- 返回：`Song[]`，Song DTO 字段规则见 [搜索与公开歌单 §2.1](./search.md#21-song歌曲)。
- 返回不是数组时宿主按空结果处理；数组里无效的歌曲（缺少 `id` 或 `title`）会被逐条丢弃。
- 超时 20 秒。
- 结果按 id 对应即可，顺序不强制，但建议保持与入参相近的顺序。
- 不需要返回的结果不要放占位对象，直接省略；全部查不到返回 `[]`。
- 需要登录的平台未登录时抛 `auth-required`；单曲不存在可以省略，不要在批量接口里因为单曲 not-found 让整批失败。

## 3. 示例

```js
'songs@1': {
  async getSongs(ids) {
    const res = await host.net.fetch('https://api.example.com/song/detail', {
      query: { ids: ids.join(',') },
    });
    if (!res.ok) throw host.sources.error('network', '获取歌曲信息失败');
    const json = await res.json();
    return (json.songs || []).map((item) => ({
      id: String(item.id),
      title: item.title,
      artists: (item.singers || []).map((s) => ({ name: s.name })),
      album: item.album ? { name: item.album.name } : undefined,
      durationMs: item.durationMs || 0,
      coverUrl: item.coverUrl || '',
      data: { mid: item.mid || '' },
    }));
  },
}
```

## 4. 注意

- `getSongs` 只返回歌曲元数据，不返回播放地址；播放需要另外实现 [`playback.audio@1`](./playback.md)。
- 不要为了补齐一首歌而请求超大详情接口/整张歌单；批量接口请按实际 `ids` 查询。
- 返回的 `data` 同样限制 UTF-8 ≤16 KB 且必须可 JSON 序列化。
