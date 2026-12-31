# 本地 CLI：`kesong-plugin`

第三方插件作者的本地校验、打包、签名工具。纯 Node.js 内置模块实现（需要 Node 18+），不依赖 Dart/Flutter 仓库，也不需要联网。

## 命令

在 `plugin-dev/cli` 目录下运行（或给 `kesong-plugin.mjs` 建一个 `kesong-plugin` 软链接 / `npm link`）：

```bash
# 校验插件目录：清单、包体限制、入口与数据文件、音效数据、已有签名
node kesong-plugin.mjs validate ../examples/minimal-source

# 指定目标宿主版本校验 host 范围（默认 1.0.15）
node kesong-plugin.mjs validate ../examples/minimal-source --app-version 1.0.15

# 打包为 .mplugin（输出默认是当前目录的 <id>-<version>.mplugin）
node kesong-plugin.mjs pack ../examples/minimal-source -o /tmp/acme-minimal.mplugin

# 生成 Ed25519 私钥种子（32 字节；文件已存在时拒绝覆盖）
node kesong-plugin.mjs keygen --out ~/acme-plugin.seed --key-id acme-v1

# 给插件目录签名（生成/覆盖 kesong.sig.json）
node kesong-plugin.mjs sign ../examples/minimal-source --key ~/acme-plugin.seed --key-id acme-v1

# 一步签名并打包（不修改插件目录，签名只写入包内）
node kesong-plugin.mjs pack ../examples/minimal-source \
  -o /tmp/acme-minimal.mplugin \
  --sign-key ~/acme-plugin.seed --key-id acme-v1
```

`validate` 通过退出码 `0` 退出并打印 `contentDigest`；任何检查失败退出码 `1`，逐条列出问题。

## 校验内容

与宿主（可颂音乐 1.0.15）对齐：

- 包体：目录总大小 ≤64 MB、文件数 ≤1000、单文件 ≤16 MB、`plugin.json` ≤256 KB、忽略 `__MACOSX/` 与 `.DS_Store`、不允许符号链接/绝对路径/`..`
- 清单：`plugin: 1`、id/版本/名称长度、`host` 范围（仅空格分隔的简单条件，不支持 `&&`/`||`）、`https://` 链接、`permissions`/`hosts`/`secrets` 关联与上限、保留来源 id 拒绝
- 纯音效数据插件：顶层 `capabilities: ["playback.effects@1"]`、`effects.data` 存在且 JSON 结构合法、不能声明 `permissions`/`hosts`/`secrets`、可省略 `main`
- 入口：`main` 为相对 `.js` 路径且文件存在；`locales`/`effects.data` 为合法相对路径
- 签名：`kesong.sig.json` ≤4096 字节、Ed25519、32 字节公钥 / 64 字节签名、`signedDigest` 与内容摘要一致且验签通过

注意：
- `pack` 仅检查目录总大小；如果目录里已有 `kesong.sig.json` 但内容被改动，会按校验失败处理（`sign` 可覆盖重新签名）。
- 第三方插件不能使用保留来源 id（`kugou/qq/netease` 等），本 CLI 一律拒绝；官方插件请用仓库内 Dart 工具签名。
- `keygen` 生成的种子文件等同于私钥，不要提交到仓库或打进插件目录。
- 签名格式与宿主完全一致：内容摘要排除顶层 `kesong.sig.json`，按相对路径 UTF-8 字节序排序，拼接 `sha256hex(content) + "  " + relPath + "\n"` 后再取 sha256，签名内容是该 64 位十六进制字符串的 UTF-8 字节。
