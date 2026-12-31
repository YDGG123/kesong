# effects-demo：纯音效数据插件模板

演示 `playback.effects@1` 纯数据插件：没有 `main`、没有 `sources`、没有运行时代码，只提供一个 `effects.json`。

- `presets`：1 个预设包，包含「暖声」「清澈」两个 10 段 EQ 预设
- `headphoneCorrections`：1 条示例耳机校正（PK + LSC 两段滤波器）

清单规则：顶层 `capabilities: ["playback.effects@1"]`，`effects.data` 指向数据文件；纯音效数据插件不能声明 `permissions`、`hosts`、`secrets`，也不需要 `main`。

## 体验

```bash
# 在 plugin-dev 目录下
node cli/kesong-plugin.mjs validate examples/effects-demo
node cli/kesong-plugin.mjs pack examples/effects-demo -o /tmp/acme-effects-demo.mplugin
```

在 App 里手动安装 `.mplugin` 后，进入音效页应能看到「Acme 示例预设」包以及耳机校正列表里的示例条目。

更完整的字段说明和限制（包数量、命名长度、频点/增益范围）见 [`../../capabilities/effects.md`](../../capabilities/effects.md)。
