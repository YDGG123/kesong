# 歌词（`lyrics@1`）

用于为歌曲获取歌词文本。宿主负责歌词解析、时间轴、逐字动画和界面展示；插件只返回原始歌词文本。

## 1. 注册

清单 `sources[].requires` 加入 `lyrics@1`：

```js
'lyrics@1': {
  async getLyrics(song) { /* 返回歌词或 null */ },
}
```

## 2. `getLyrics(song)`

- 参数 `song`：宿主构建的歌曲 DTO，字段见 [搜索与公开歌单 §2.1](./search.md#21-song歌曲)，普通来源不带 `source`；`song.data` 是搜索/歌曲详情时插件自己保存的私有数据。
- 超时 20 秒。
- 返回以下任意一种：
  - `null`：没有歌词（不是错误，宿主显示无歌词并可能尝试其他来源）
  - `string`：原始 LRC 文本
  - 对象：
    ```ts
    {
      raw?: string;   // 原始歌词文本；也可以放在 lyric 或 lrc 字段
      lyric?: string;
      lrc?: string;
      format?: string; // 'lrc' | 'krc'（也支持其他平台格式名）
      isKrc?: boolean; // 兼容旧字段；format 未给时 isKrc:true 视为 krc
    }
    ```
- 文本为空字符串或全空白视为没有歌词。
- 返回不是字符串也不是对象，或对象里没有非空文本，会报「歌词格式不对」。

## 3. 支持格式

- **LRC**：标准 `[mm:ss.xx]歌词` 行时间轴；宿主解析逐行歌词。
- **KRC**：酷狗等平台的逐字歌词格式，需返回 `format: 'krc'` 或 `isKrc: true`；完整密文/压缩格式请先在插件内解码成标准 KRC 文本再返回，宿主不会替插件请求解密密钥。
- 当前宿主对缺少逐字歌词的平台使用逐行歌词回退，不会在宿主侧跨平台补逐字歌词；需要逐字效果就返回对应格式的逐字歌词。
- 歌词内容长度很大时请只返回必要的歌词部分，不要把整个响应 HTML 或调试信息塞进 `raw`。

## 4. 示例

```js
'lyrics@1': {
  async getLyrics(song) {
    const res = await host.net.fetch('https://api.example.com/lyric', {
      query: { id: song.id },
    });
    if (!res.ok) return null;
    const json = await res.json();
    if (!json.lyric) return null;
    return {
      raw: json.lyric,
      format: 'lrc',
    };
  },
}
```

## 5. 错误处理

- 没歌词返回 `null`，不要抛错；这样宿主可以走正常「暂无歌词」状态。
- 网络失败可以抛 `network`，被平台限流抛 `rate-limited`；需要登录才能取歌词时抛 `auth-required`。
- 不要返回空对象、只有空白的文本或伪造时间轴，宿主会显示无歌词或解析失败。
- 插件不要修改旋律/歌词版权信息，不要试图隐藏平台提供的版权署名（如果有）。
