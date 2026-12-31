# `@kesong/plugin-sdk`（类型声明）

给第三方插件作者用的 TypeScript 类型声明，只覆盖**开发时类型提示**，不包含运行时代码，也不会被打进 `.mplugin`。

- `index.d.ts`：`PluginManifest`、`PluginHost`、各能力（`search@1` / `songs@1` / `playback.audio@1` / `lyrics@1` / `comments@1` / `auth@1` / `library@1` / `recommendations@1` / `mutations@1`）以及 `playback.effects@1` 音效数据文件的类型
- `package.json`：声明包名 `@kesong/plugin-sdk`、版本 `0.1.0` 与 `types` 入口

> 当前未发布到 npm，直接从仓库引用：把 `plugin-dev/sdk` 复制到你的项目里，或使用相对路径 `import type { ... } from '../plugin-dev/sdk'`。

## 怎么用

插件入口最终必须是**单文件 CommonJS**（`module.exports.activate`），QuickJS 运行环境没有 `require`。推荐用 TypeScript 写源码，再用 esbuild / tsup 等打包为单文件 CJS：

```ts
// src/index.ts
import type { PluginHost, SongPage } from '@kesong/plugin-sdk';

export function activate(host: PluginHost): void {
  host.sources.register({
    id: 'acme-demo',
    capabilities: {
      'search@1': {
        async searchSongs(keyword, page, pageSize): Promise<SongPage> {
          return { items: [], hasMore: false };
        },
      },
    },
  });
}
```

打包示例（`--format=cjs`、`--bundle`，并把导出的函数适配成 `module.exports.activate`）：

```bash
esbuild src/index.ts --bundle --format=cjs --platform=neutral --outfile=main.js
```

如果你的源码写法是 `export function activate(host) {}`，esbuild 会输出 `exports.activate = activate`，这与宿主读取的 `module.exports.activate` 等价。

## 类型覆盖范围

- `PluginManifest`：`plugin.json` 字段；实际校验以 [`../schema/plugin.schema.json`](../schema/plugin.schema.json) 和 `kesong-plugin validate` 为准
- `PluginHost`：`sources` / `net`（含 `cookies` 与 `websocket`）/ `crypto` / `codec` / `storage` / `secrets` / `ui` / `log` / `device` / `version` / `plugin` / `i18n`
- 能力接口：每个能力的入参、返回 Promise 的 DTO
- `EffectsDataFile`：`playback.effects@1` 数据文件结构

## 注意

- 声明里的 `async`/`Promise` 与宿主实际调用一致；`host.storage` 是同步的，`host.secrets` 是异步的。
- 能力对象里的**函数**是方法；`qualities`、`timeoutMs`、`foreignSongs` 等是注册时读取的常量，不要写成 `get` 访问器或运行时变化的字段。
- 必须在 `activate` 的第一个 `await` 之前同步调用 `host.sources.register(...)`；每个来源只能注册一次；`requires` 必须与实际注册能力完全一致。
- 类型声明不是运行时校验器；提交或分发前请运行 `kesong-plugin validate` / `pack`。
