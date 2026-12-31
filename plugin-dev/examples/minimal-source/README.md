# minimal-source：最小示例音源

演示一个第三方插件最少需要什么才能被可颂音乐加载、搜索并播放：

- `plugin.json`：声明来源 `acme-demo`，`requires` 只有 `search@1` 和 `playback.audio@1`
- `main.js`：同步调用 `host.sources.register(...)`，返回占位歌曲和占位音频地址
- `locales/`：可选的多语言字符串目录

## 运行

```bash
# 在 plugin-dev/cli 目录下
node kesong-plugin.mjs validate ../examples/minimal-source
node kesong-plugin.mjs pack ../examples/minimal-source -o /tmp/acme-minimal-source.mplugin
```

在 App 的插件页手动安装生成的 `.mplugin`，搜索任意关键词即可看到 50 首示例歌曲；点播放时宿主会探测 `https://example.com/audio/...`，因为这是占位地址所以会失败，这是预期行为。

## 改成真实插件

1. 把 `main.js` 里的 `searchSongs` 换成 `host.net.fetch(...)` 请求目标平台搜索接口，并映射为 `{ items, total, hasMore }`。
2. 在 `plugin.json` 的 `permissions` 加 `"net"`，在 `hosts` 里只写目标平台实际域名（例如 `["*.example.com"]`），不要用 `"*"`。
3. 把 `getAudioSource` 换成用 `song.id` / `song.data` 换取真实播放地址；如果需要自定义请求头，填在返回值的 `headers` 里。
4. 不要使用保留来源 id（`kugou`、`qq`、`netease` 等）；`id` 建议带作者前缀。
