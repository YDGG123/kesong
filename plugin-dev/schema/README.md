# JSON Schema

给编辑器和第三方校验工具用的 JSON Schema（draft-07）：

- [`plugin.schema.json`](./plugin.schema.json)：`plugin.json` 清单
- [`effects.schema.json`](./effects.schema.json)：`playback.effects@1` 音效数据文件（`effects.json`）

## 使用

在 `plugin.json` 顶部加 `$schema` 即可在 VS Code 等编辑器中获得补全和即时校验：

```json
{
  "$schema": "../schema/plugin.schema.json",
  "plugin": 1,
  "id": "acme-demo"
}
```

同类插件项目一般直接引用相对路径或仓库地址即可；不需要把 `$schema` 写进最终分发包（写了也能通过宿主校验，因为宿主只读取已知字段）。

## 与宿主校验的关系

- Schema 覆盖字段类型、必填项、正则、长度/数量上限、`net ↔ hosts` 与 `secrets ↔ permissions` 的互相关联等结构规则。
- 部分运行时规则只能由 CLI 校验，例如：入口文件/音效数据文件必须存在、目录总大小、符号链接、`host` 版本范围对当前宿主版本是否满足、音效预设/耳机校正的具体数值范围、Ed25519 签名校验。
- 因此**最终以 [`../cli/kesong-plugin.mjs`](../cli/kesong-plugin.mjs) 的 `validate` 结果为准**；Schema 主要用于编辑体验和接入通用 JSON Schema 工具。
