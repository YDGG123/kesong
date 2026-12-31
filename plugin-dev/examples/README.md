# 示例插件

四个可以直接校验、打包、装进 App 的第三方插件模板：

| 目录 | 能力 | 说明 |
| --- | --- | --- |
| [`minimal-source`](./minimal-source/) | `search@1` + `playback.audio@1` | 最小的音源插件：搜索占位歌曲 + 返回占位音频 URL；带 `locales/` 目录示例 |
| [`account-demo`](./account-demo/) | `auth@1` + `library@1` + `mutations@1` | 本地模拟扫码登录、歌单、「我喜欢」与红心写入；会话副本存 `host.secrets` |
| [`comments-demo`](./comments-demo/) | `search@1` + `playback.audio@1` + `comments@1` | 本地评论读写全流程：最热/最新、楼中楼、发评、回复、删除、点赞 |
| [`effects-demo`](./effects-demo/) | `playback.effects@1` | 纯音效数据插件：一个预设包（2 个预设）+ 1 条耳机校正，无 `main.js` |

## 快速校验与打包

```bash
cd ../cli
for dir in ../examples/*/; do node kesong-plugin.mjs validate "$dir"; done

node kesong-plugin.mjs pack ../examples/minimal-source -o /tmp/acme-minimal-source.mplugin
node kesong-plugin.mjs pack ../examples/effects-demo -o /tmp/acme-effects-demo.mplugin

# 带自己的签名
node kesong-plugin.mjs keygen --out /tmp/acme.seed --key-id acme-v1
node kesong-plugin.mjs pack ../examples/account-demo -o /tmp/acme-account-demo.mplugin \
  --sign-key /tmp/acme.seed --key-id acme-v1
```

生成的 `.mplugin` 可以在 App「插件」页手动安装。`minimal-source` 与 `comments-demo` 的音频 URL 是占位地址（`example.com`），搜索和评论界面能正常打开，但点播放会因探测失败而报错，这是预期的。

## 示例的边界

- 这些示例都不访问真实平台接口，因此没有声明 `net` / `hosts`；接真实平台时请按各目录 README 的说明补充。
- `account-demo` 使用模拟二维码（约 4 秒后自动确认）和本地 `host.storage`，方便离线体验登录态与云端数据流程；不是真实平台的登录实现。
- `comments-demo` 的评论保存在内存中，重新启用插件会恢复初始数据。
- `effects-demo` 的耳机校正数据只是示例，不代表任何真实耳机的测量结果。

每个目录下都有独立 README，写明了在 App 里怎么体验以及改造成真实插件时的注意点。
