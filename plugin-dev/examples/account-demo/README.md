# account-demo：第三方账号插件模板

演示账号插件的最小闭环：

- `auth@1`：模拟二维码登录（约 4 秒后自动确认），返回账号会话
- `library@1`：返回「我喜欢」歌单、示例歌单与分页曲目
- `mutations@1`：红心 `likeSong(song, liked)`，会持久化到 `host.storage`
- `secrets: ["session"]`：插件会话副本只放 `host.secrets`，不写日志、不写 storage

这是纯本地演示，不需要网络，也没有 `net` / `ui.web` 权限。在 App 里手动安装 `.mplugin` 后进入插件详情点登录，等待示例二维码自动确认即可在「我的」页看到示例账号与歌单。

## 接真实平台时要改什么

1. **登录**：
   - 用二维码：把 `createQrLogin` / `pollQrLogin` 换成平台接口，并加 `"net"` 权限和实际 `hosts` 白名单。
   - 用网页登录：在 `auth@1` 增加 `webLogin`，内部调用 `host.ui.openWebSession(...)`，并加 `"ui.web"` 权限。当前宿主只返回 `{ url, cookies }`，token 在 localStorage 的平台还需要等 `auth@1` 兼容扩展。
2. **会话**：`restoreSession` 只在确定登录失效时返回 `null`；网络错误要抛出，宿主会保留账号。
3. **云端数据**：`library@1` / `mutations@1` 通过 `host.net.fetch` 调平台接口；未登录时抛 `host.sources.error('auth-required', '请先登录...')`。
4. **多来源**：如果一个插件声明多个 `sources`，每个来源要各自保存 `secrets` 槽位与缓存，不能共用一个会话变量。

## 自测

```bash
# 在 plugin-dev 目录下
node cli/kesong-plugin.mjs validate examples/account-demo
node cli/kesong-plugin.mjs pack examples/account-demo -o /tmp/acme-account-demo.mplugin
```

重点走一遍：登录 → 我的页歌单与「我喜欢」→ 红心/取消红心 → 杀进程重开恢复登录 → 退出登录后缓存清空且再次进入要求重新登录。
