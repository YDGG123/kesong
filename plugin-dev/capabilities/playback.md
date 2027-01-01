# 播放取流（`playback.audio@1`）

用于为某首歌曲获取实际可播放的音频地址。宿主负责音频播放、探测、缓存和失败换源；插件只负责调用平台接口并返回音频流信息。

## 1. 注册

清单 `sources[].requires` 加入 `playback.audio@1`：

```js
'playback.audio@1': {
  qualities: ['standard', 'high', 'lossless'], // 可选常量：支持的最高音质档位
  timeoutMs: 30000,                             // 可选常量：默认 30000，最大 60000
  async getAudioSource(song, preference) { /* 返回 AudioSourceDto */ },
}
```

`qualities` 可包含 `standard`（128k 档）、`high`（320k 档）、`lossless`（无损档）；不声明时宿主按未知音质处理，仍可播放但降级提示会以实测码率为准。

## 2. `getAudioSource(song, preference)`

- `song`：宿主构建的歌曲 DTO，字段见 [搜索与公开歌单 §2.1](./search.md#21-song歌曲)；包含 `id`、`title`、`artists`、`album`、`durationMs`、`coverUrl`、`quality`、`vip`、`data`。普通来源的 `song` 不带 `source` 字段。
- `preference`：用户当前音质偏好，取值为：
  - `'lossless'`：优先无损，没有则依次降 320k、128k
  - `'high'`：优先 320k，没有则用较低码率
  - `'standard'`：标准省流，优先 128k
- 插件应尽量按 `preference` 选取平台对应档位；平台没有该档位时允许降级，但请在 `quality` 中返回实际音质，方便宿主提示。
- 超时：默认 30 秒，可用能力常量 `timeoutMs` 调低，最大 60 秒。

返回 `AudioSourceDto`：

```ts
type AudioSourceDto = {
  url: string;               // 必填：http 或 https 音频直链；其他 scheme 报错
  format?: string;           // 默认 'mp3'，可返回 'flac'、'm4a'、'aac' 等
  bitrate?: number;          // 实际/标称码率，单位 bps（如 320000）
  headers?: Record<string, string>; // 播放时必须带的请求头，如 Referer、Cookie、User-Agent
  quality?: string;          // 实际音质标签，如 '无损'、'320K'，会展示给用户
  partial?: boolean;         // 是否为试听片段/不完整流
  backupUrls?: string[];     // 可选：同一结果的备用音频直链（如平台 backupUrl）；主地址探测失败时宿主优先尝试前两个
  bitrateVerified?: boolean; // true 表示插件已实测过码率，宿主不再探测
};
```

## 3. 宿主如何处理返回值

- `url` 必须能解析为 `http` 或 `https` 地址，否则抛「无效播放地址」。
- 插件没有返回 `headers` 时宿主不附加平台头；有些平台直链必须带 `Referer` / `User-Agent` / `Cookie`，请通过 `headers` 返回（`headers` 只用于这次播放，不要写入日志）。
- 当歌曲有时长且 `bitrateVerified !== true` 时，宿主会向音频地址发 Range 探测，反推实际码率和是否为试听片段：
  - 实测码率结果可能覆盖 `bitrate` 字段；
  - `partial` 会与探测结果取 OR；
  - 主地址探测失败且返回了 `backupUrls` 时，宿主会依次探测最多 2 个备用地址，成功的那个作为实际播放地址；
  - 全部探测失败不会直接判死，保留主地址与备用地址，交给起播看门狗重试。
- 宿主起播后若长时间没有真实播放进度（默认 10 秒），会判为音频流加载失败，重试当前曲时会避开刚失败的直链（按 host+path 判断），优先改用 `backupUrls` 里的地址。
- 如果实测码率低于 16 kbps，会被判定为语音播报/版权提示/损坏片段并丢弃。
- `partial: true` 的流会被当作试听片段处理，宿主会继续尝试其他来源补全完整播放。
- 取流失败时抛语义错误，例如：
  - `no-stream`：有歌但拿不到地址
  - `membership-required`：需要会员
  - `region-blocked`：地区限制
  - `rate-limited`：被平台限流
  - `network`：网络异常
  - `auth-required`：需要登录或登录过期

## 4. 示例

```js
'playback.audio@1': {
  qualities: ['standard', 'high'],
  timeoutMs: 30000,

  async getAudioSource(song, preference) {
    const quality = preference === 'lossless'
      ? 'flac'
      : preference === 'high' ? '320' : '128';
    const res = await host.net.fetch('https://api.example.com/song/url', {
      query: { id: song.id, quality },
    });
    if (!res.ok) throw host.sources.error('network', '获取播放地址失败');
    const json = await res.json();
    if (!json.url) throw host.sources.error('no-stream', '这首歌没有可播放地址');
    return {
      url: json.url,
      format: json.format || 'mp3',
      bitrate: json.bitrate || 128000,
      quality: json.qualityLabel || '标准',
      headers: { Referer: 'https://music.example.com/' },
      partial: json.isTrial === true,
    };
  },
}
```

## 5. 纯音源解析器（给跨平台补源用）

如果插件不是自建来源，而是作为「纯音源」给其他平台的歌曲补流，可以在 `playback.audio@1` 上声明：

```js
'playback.audio@1': {
  foreignSongs: true,
  foreignSources: ['qq', 'netease'], // 只接收这些来源；省略表示总是尝试
  dynamicQuality: true,               // 实际音质随歌而变
  selfCrossSearch: true,              // 插件自己按歌名搜索跨平台匹配
  async getAudioSource(song, preference) { /* 返回 AudioSourceDto */ },
}
```

- `foreignSongs: true` 表示这是纯音源解析器，`song` 会额外带 `source` 字段，不带原曲的私有 `data`。
- `foreignSources` 声明只接受哪些来源的歌曲；不声明表示所有来源都尝试。
- `selfCrossSearch: true` 时宿主可能额外附带最多 3 条公开候选 `song.candidates`；没有声明时只传原曲 DTO。
- 这类插件是否出现在补源列表由宿主调度决定，仍需要在清单声明保留 id 之外的来源 id 和 `playback.audio@1`。

普通账号/内容插件不要设置 `foreignSongs`，只实现 `getAudioSource(song, preference)` 即可。
