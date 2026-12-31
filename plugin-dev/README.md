# 可颂音乐插件开发文档

面向第三方的插件开发规范与接入说明，只包含可以直接照着实现和审核的内容。

## 快速开始（SDK 与工具链）

- [TypeScript 类型声明](./sdk/README.md)：`@kesong/plugin-sdk`，覆盖清单、宿主 API、各能力与音效数据文件
- [JSON Schema](./schema/README.md)：[`plugin.schema.json`](./schema/plugin.schema.json) 与 [`effects.schema.json`](./schema/effects.schema.json)
- [本地 CLI（`kesong-plugin`）](./cli/README.md)：纯 Node.js 的校验、打包、签名、密钥生成
- [示例插件](./examples/README.md)：最小音源、账号、评论、音效数据四个可直接运行的模板

```bash
cd plugin-dev
node cli/kesong-plugin.mjs validate examples/minimal-source
node cli/kesong-plugin.mjs pack examples/minimal-source -o /tmp/acme-minimal-source.mplugin
```

## 通用文档

- [插件开发基础](./plugin-basics.md)：运行环境、清单、注册、生命周期、错误码、打包签名与分发
- [宿主 API](./host-api.md)：`host.net`、`host.crypto`、`host.codec`、`host.storage`、`host.secrets`、`host.ui`、日志、设备信息等
- [第三方账号插件开发规范（`auth@1`）](./capabilities/account.md)：登录、云端资料库、多平台数据隔离

## 能力规范

- [能力总览](./capabilities/README.md)
- [搜索与公开歌单（`search@1`）](./capabilities/search.md)
- [歌曲详情（`songs@1`）](./capabilities/songs.md)
- [播放取流（`playback.audio@1`）](./capabilities/playback.md)
- [歌词（`lyrics@1`）](./capabilities/lyrics.md)
- [评论（`comments@1`）](./capabilities/comments.md)
- [音效数据插件（`playback.effects@1`）](./capabilities/effects.md)

## 目录结构

```text
plugin-dev/
├── README.md
├── plugin-basics.md
├── host-api.md
├── capabilities/        # 各能力规范
├── sdk/                 # TypeScript 类型声明（开发时使用，不进入插件包）
├── schema/              # JSON Schema（plugin.json / effects.json）
├── cli/                 # kesong-plugin 本地校验/打包/签名 CLI（Node 18+）
└── examples/            # 四个示例插件模板
```

说明：

- 当前规范基于可颂音乐 1.0.15 已冻结的宿主 API 与各能力契约编写。
- 现有字段和方法的语义不会在 1.x 内做破坏性修改；后续新增能力以兼容扩展的方式追加。
- 规范中标注「预留兼容扩展」的内容是已经确认的方向，具体接口在实现前再定稿，不代表当前版本已经可用。
- SDK 与 CLI 是开发期辅助工具，不会被打进 `.mplugin`，也不改变宿主运行时契约。
