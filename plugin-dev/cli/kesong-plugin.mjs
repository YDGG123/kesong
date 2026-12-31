#!/usr/bin/env node
/**
 * 可颂音乐插件本地工具（第三方 SDK CLI，草案 v1）
 *
 * 仅依赖 Node.js 内置模块（建议 Node 18+），不修改 App 代码：
 *   kesong-plugin validate <插件目录> [--app-version 1.0.15]
 *   kesong-plugin pack <插件目录> [-o 输出.mplugin] [--app-version 1.0.15] [--sign-key 种子] [--key-id id]
 *   kesong-plugin sign <插件目录> --key <32字节种子> [--key-id id]
 *   kesong-plugin keygen --out <种子文件> [--key-id id]
 *
 * 校验规则对齐当前宿主（可颂音乐 1.0.15）的清单、包体、音效数据与 Ed25519 签名格式。
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import zlib from 'node:zlib';

const DEFAULT_APP_VERSION = '1.0.15';
const LIMITS = {
  maxPackageBytes: 32 * 1024 * 1024,
  maxUnpackedBytes: 64 * 1024 * 1024,
  maxFiles: 1000,
  maxFileBytes: 16 * 1024 * 1024,
  maxManifestBytes: 256 * 1024,
  maxEffectsBytes: 256 * 1024,
};
const RESERVED_SOURCE_IDS = new Set([
  'kugou', 'qq', 'kuwo', 'vkeys', 'qqbackup', 'haitang', 'jbsou', 'buguyy', 'mitu', 'netease',
]);
const SOURCE_CAPABILITIES = [
  'search@1', 'songs@1', 'playback.audio@1', 'lyrics@1', 'comments@1',
  'auth@1', 'library@1', 'recommendations@1', 'mutations@1',
];
const TOP_CAPABILITIES = ['playback.effects@1'];
const PERMISSIONS = ['net', 'storage', 'secrets', 'ui.web'];
const ID_RE = /^[a-z0-9][a-z0-9-]{0,31}$/;
const VERSION_RE = /^\d+\.\d+\.\d+$/;
const HOST_RE = /^(\*|(\*\.)?[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*)$/;
const SECRET_RE = /^[a-z][a-z0-9_-]{0,31}$/;
const COLOR_RE = /^#[0-9a-fA-F]{6}$/;
const KEY_ID_RE = /^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/;
const OFFICIAL_KEY_ID = 'kesong-official-v1';

class CliError extends Error {}

function readText(file) {
  return fs.readFileSync(file, 'utf8').replace(/^\uFEFF/, '');
}

function validateRelativePath(value, field, errors) {
  if (typeof value !== 'string' || !value.trim()) {
    errors.push(`${field} 必须是非空字符串`);
    return;
  }
  if (value.startsWith('/') || value.includes('\\') || value.includes('\0')) {
    errors.push(`${field} 必须是相对路径，不能以 / 开头或包含反斜杠`);
    return;
  }
  const parts = value.split('/');
  if (parts.some((p) => !p || p === '.' || p === '..')) {
    errors.push(`${field} 包含非法路径段：${value}`);
  }
}

function compareUtf8Bytes(a, b) {
  return Buffer.compare(Buffer.from(a, 'utf8'), Buffer.from(b, 'utf8'));
}

function sha256Hex(data) {
  return crypto.createHash('sha256').update(data).digest('hex');
}

function contentDigestFromFiles(files) {
  const keys = [...files.keys()].filter((p) => p !== 'kesong.sig.json').sort(compareUtf8Bytes);
  const chunks = [];
  for (const key of keys) {
    chunks.push(`${sha256Hex(files.get(key))}  ${key}\n`);
  }
  return sha256Hex(Buffer.from(chunks.join(''), 'utf8'));
}

function collectFiles(rootDir, errors) {
  const files = new Map();
  let totalBytes = 0;
  const root = path.resolve(rootDir);

  function walk(dir, prefix) {
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch (e) {
      errors.push(`无法读取目录 ${dir}：${e.message}`);
      return;
    }
    for (const entry of entries) {
      const full = path.join(dir, entry.name);
      const rel = prefix ? `${prefix}/${entry.name}` : entry.name;
      if (entry.name === '__MACOSX' || entry.name === '.DS_Store' || entry.name.endsWith('.DS_Store')) {
        continue;
      }
      if (entry.isSymbolicLink()) {
        errors.push(`插件目录不能包含符号链接：${rel}`);
        continue;
      }
      if (entry.isDirectory()) {
        walk(full, rel);
        continue;
      }
      if (!entry.isFile()) continue;
      if (files.size >= LIMITS.maxFiles) {
        errors.push(`插件文件数超过 ${LIMITS.maxFiles} 个上限`);
        return;
      }
      if (rel.startsWith('/') || rel.split('/').some((p) => !p || p === '.' || p === '..')) {
        errors.push(`文件路径不合法：${rel}`);
        continue;
      }
      let buf;
      try {
        buf = fs.readFileSync(full);
      } catch (e) {
        errors.push(`无法读取文件 ${rel}：${e.message}`);
        continue;
      }
      if (buf.length > LIMITS.maxFileBytes) {
        errors.push(`单个文件超过 16 MB：${rel}`);
      }
      if (rel === 'plugin.json' && buf.length > LIMITS.maxManifestBytes) {
        errors.push('plugin.json 超过 256 KB 上限');
      }
      totalBytes += buf.length;
      if (totalBytes > LIMITS.maxUnpackedBytes) {
        errors.push('插件目录总大小超过 64 MB 上限');
      }
      files.set(rel, buf);
    }
  }
  walk(root, '');
  return files;
}

function compareVersions(a, b) {
  const pa = a.split('.').map(Number);
  const pb = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) {
    if (pa[i] !== pb[i]) return pa[i] > pb[i] ? 1 : -1;
  }
  return 0;
}

function checkHostRange(range, appVersion, errors) {
  if (typeof range !== 'string' || !range.trim()) return;
  const tokens = range.trim().split(/\s+/).filter(Boolean);
  for (const token of tokens) {
    const m = /^(>=|<=|>|<|=)?\s*(\d+\.\d+\.\d+|\*)$/.exec(token);
    if (!m) {
      errors.push(`host 版本范围不合法：${token}（只支持空格分隔的简单比较条件）`);
      continue;
    }
    const op = m[1] || '=';
    if (m[2] === '*') continue;
    const cmp = compareVersions(appVersion, m[2]);
    const ok = op === '>=' ? cmp >= 0 : op === '>' ? cmp > 0 : op === '<=' ? cmp <= 0
      : op === '<' ? cmp < 0 : cmp === 0;
    if (!ok) errors.push(`当前宿主版本 ${appVersion} 不满足 host 条件：${token}`);
  }
}

function validateEffectsData(text, fileLabel, errors) {
  if (Buffer.byteLength(text, 'utf8') > LIMITS.maxEffectsBytes) {
    errors.push(`${fileLabel} 超过 256 KB 上限`);
    return;
  }
  let data;
  try {
    data = JSON.parse(text);
  } catch (e) {
    errors.push(`${fileLabel} 不是合法 JSON：${e.message}`);
    return;
  }
  if (!data || typeof data !== 'object' || Array.isArray(data)) {
    errors.push(`${fileLabel} 顶层必须是对象`);
    return;
  }
  if (data.format !== 'kesong.audioEffects.data') {
    errors.push(`${fileLabel} 的 format 必须是 kesong.audioEffects.data`);
  }
  if (data.version !== 1) {
    errors.push(`${fileLabel} 的 version 必须是 1`);
  }
  const presets = data.presets;
  const corrections = data.headphoneCorrections;
  if (presets !== undefined && !Array.isArray(presets)) errors.push(`${fileLabel} 的 presets 必须是数组`);
  if (corrections !== undefined && !Array.isArray(corrections)) errors.push(`${fileLabel} 的 headphoneCorrections 必须是数组`);
  const presetList = Array.isArray(presets) ? presets : [];
  const correctionList = Array.isArray(corrections) ? corrections : [];
  if (presetList.length === 0 && correctionList.length === 0) {
    errors.push(`${fileLabel} 没有任何音效数据（presets 与 headphoneCorrections 不能同时为空）`);
  }
  if (presetList.length > 16) errors.push(`${fileLabel} 预设包最多 16 个`);
  const packNames = new Set();
  let totalPresets = 0;
  presetList.forEach((pack, idx) => {
    const scope = `${fileLabel} 第 ${idx + 1} 个预设包`;
    if (!pack || typeof pack !== 'object' || Array.isArray(pack)) {
      errors.push(`${scope}格式不正确`);
      return;
    }
    const name = typeof pack.pack === 'string' ? pack.pack.trim() : '';
    if (!name) errors.push(`${scope}缺少 pack 名称`);
    else if ([...name].length > 32) errors.push(`${scope}名称最多 32 个字符`);
    else if (packNames.has(name.toLowerCase())) errors.push(`${fileLabel} 预设包名称重复：${name}`);
    else packNames.add(name.toLowerCase());
    if (!Array.isArray(pack.items) || pack.items.length === 0) {
      errors.push(`${scope}「${name || '?'}」缺少 items`);
      return;
    }
    const itemNames = new Set();
    pack.items.forEach((item, j) => {
      const s = `${scope}第 ${j + 1} 个预设`;
      if (!item || typeof item !== 'object' || Array.isArray(item)) {
        errors.push(`${s}格式不正确`);
        return;
      }
      const n = typeof item.name === 'string' ? item.name.trim() : '';
      if (!n) errors.push(`${s}缺少名称`);
      else if ([...n].length > 12) errors.push(`${s}名称「${n}」最多 12 个字符`);
      else if (itemNames.has(n.toLowerCase())) errors.push(`${scope}里有同名预设：${n}`);
      else itemNames.add(n.toLowerCase());
      totalPresets += 1;
      if (totalPresets > 64) errors.push(`${fileLabel} 预设总数最多 64 个`);
      const c = item.curve;
      if (!c || typeof c !== 'object' || Array.isArray(c)) {
        errors.push(`${s}缺少 curve`);
        return;
      }
      const num = (v) => typeof v === 'number' && Number.isFinite(v);
      if (!num(c.preampDb) || c.preampDb < -12 || c.preampDb > 6) errors.push(`${s} preampDb 需在 -12 到 6 之间`);
      if (!num(c.bassDb) || c.bassDb < -12 || c.bassDb > 12) errors.push(`${s} bassDb 需在 -12 到 12 之间`);
      if (!num(c.trebleDb) || c.trebleDb < -12 || c.trebleDb > 12) errors.push(`${s} trebleDb 需在 -12 到 12 之间`);
      if (!num(c.stereoWidth) || c.stereoWidth < 0 || c.stereoWidth > 1.5) errors.push(`${s} stereoWidth 需在 0 到 1.5 之间`);
      if (typeof c.autoPreamp !== 'boolean') errors.push(`${s} autoPreamp 必须是布尔值`);
      if (typeof c.limiter !== 'boolean') errors.push(`${s} limiter 必须是布尔值`);
      if (!Array.isArray(c.bands) || c.bands.length !== 10) {
        errors.push(`${s} bands 必须刚好 10 段`);
      } else {
        c.bands.forEach((v, k) => {
          if (!num(v) || v < -12 || v > 12) errors.push(`${s} bands[${k}] 需在 -12 到 12 之间`);
        });
      }
    });
  });
  if (correctionList.length > 200) errors.push(`${fileLabel} 耳机校正最多 200 条`);
  const corrIds = new Set();
  correctionList.forEach((item, idx) => {
    const s = `${fileLabel} 第 ${idx + 1} 条耳机校正`;
    if (!item || typeof item !== 'object' || Array.isArray(item)) {
      errors.push(`${s}格式不正确`);
      return;
    }
    let localId = `item-${idx + 1}`;
    if (item.id !== undefined) {
      if (typeof item.id !== 'string' || !item.id.trim()) {
        errors.push(`${s}的 id 不正确`);
      } else {
        localId = item.id.trim();
        if (localId.length > 64) errors.push(`${s}的 id 最多 64 个字符`);
        if (/[/\\:]/.test(localId)) errors.push(`${s}的 id 不能包含 /、\\ 或 :`);
      }
    }
    if (corrIds.has(localId.toLowerCase())) errors.push(`${fileLabel} 耳机校正 id 重复：${localId}`);
    else corrIds.add(localId.toLowerCase());
    const n = typeof item.name === 'string' ? item.name.trim() : '';
    if (!n) errors.push(`${s}缺少 name`);
    else if ([...n].length > 32) errors.push(`${s}name 最多 32 个字符`);
    if (item.brand !== undefined) {
      if (typeof item.brand !== 'string') errors.push(`${s}brand 必须是字符串`);
      else if ([...item.brand.trim()].length > 32) errors.push(`${s}brand 最多 32 个字符`);
    }
    if (item.type !== undefined) {
      if (typeof item.type !== 'string' || !/^(over-ear|overear|over_ear|in-ear|inear|in_ear)$/i.test(item.type.trim())) {
        errors.push(`${s}type 仅支持 over-ear / in-ear`);
      }
    }
    const num = (v) => typeof v === 'number' && Number.isFinite(v);
    if (!num(item.preampDb) || item.preampDb < -24 || item.preampDb > 0) {
      errors.push(`${s} preampDb 需在 -24 到 0 之间`);
    }
    if (!Array.isArray(item.filters) || item.filters.length === 0) {
      errors.push(`${s}至少需要 1 段滤波器`);
      return;
    }
    if (item.filters.length > 10) errors.push(`${s}最多支持 10 段滤波器`);
    item.filters.forEach((f, k) => {
      const fsName = `${s}第 ${k + 1} 段滤波器`;
      if (!f || typeof f !== 'object' || Array.isArray(f)) {
        errors.push(`${fsName}格式不正确`);
        return;
      }
      if (!['PK', 'LSC', 'HSC'].includes(f.type)) errors.push(`${fsName}type 仅支持 PK / LSC / HSC`);
      if (!num(f.fcHz) || f.fcHz < 20 || f.fcHz > 20000) errors.push(`${fsName}fcHz 需在 20–20000 之间`);
      if (!num(f.gainDb) || f.gainDb < -18 || f.gainDb > 18) errors.push(`${fsName}gainDb 需在 -18 到 18 之间`);
      if (!num(f.q) || f.q < 0.1 || f.q > 20) errors.push(`${fsName}q 需在 0.1–20 之间`);
    });
  });
}

function validateManifest(manifest, files, appVersion, errors) {
  if (!manifest || typeof manifest !== 'object' || Array.isArray(manifest)) {
    errors.push('plugin.json 顶层必须是对象');
    return { pureEffects: false };
  }
  if (manifest.plugin !== 1) errors.push('plugin 必须为 1');
  const id = typeof manifest.id === 'string' ? manifest.id.trim() : '';
  if (!ID_RE.test(id)) errors.push('id 不合法：需为 1–32 位小写字母、数字或连字符，且以字母或数字开头');
  const name = typeof manifest.name === 'string' ? manifest.name.trim() : '';
  if (!name || [...name].length > 64) errors.push('name 长度需为 1–64 个字符');
  const version = typeof manifest.version === 'string' ? manifest.version.trim() : '';
  if (!VERSION_RE.test(version)) errors.push('version 必须为严格 x.y.z 语义化版本');

  if (manifest.kind !== undefined && manifest.kind !== 'plugin') {
    errors.push('第三方普通插件 kind 只能是 plugin 或省略（lx-script 仅用于洛雪兼容脚本）');
  }
  checkHostRange(manifest.host, appVersion, errors);
  if (manifest.description !== undefined && (typeof manifest.description !== 'string' || [...manifest.description].length > 500)) {
    errors.push('description 必须是不超过 500 字符的字符串');
  }
  for (const key of ['homepage', 'repository', 'bugs', 'updateURL']) {
    if (manifest[key] !== undefined && (typeof manifest[key] !== 'string' || !manifest[key].startsWith('https://'))) {
      errors.push(`${key} 仅支持 https:// 链接`);
    }
  }

  const capabilities = manifest.capabilities === undefined ? [] : manifest.capabilities;
  if (!Array.isArray(capabilities)) errors.push('capabilities 必须是数组');
  else {
    if (new Set(capabilities).size !== capabilities.length) errors.push('capabilities 里有重复项');
    if (capabilities.length > 8) errors.push('capabilities 最多声明 8 项');
    for (const c of capabilities) {
      if (!TOP_CAPABILITIES.includes(c)) {
        errors.push(`顶层 capabilities 不支持：${c}（来源能力请写在 sources[].requires；顶层仅支持 playback.effects@1）`);
      }
    }
  }
  const hasEffects = capabilities.includes('playback.effects@1');

  const permissions = manifest.permissions === undefined ? [] : manifest.permissions;
  if (!Array.isArray(permissions)) errors.push('permissions 必须是数组');
  else {
    if (new Set(permissions).size !== permissions.length) errors.push('permissions 里有重复项');
    for (const p of permissions) {
      if (!PERMISSIONS.includes(p)) errors.push(`声明了未知权限：${p}`);
    }
  }
  const hosts = manifest.hosts === undefined ? [] : manifest.hosts;
  if (!Array.isArray(hosts)) errors.push('hosts 必须是数组');
  else {
    if (hosts.length > 64) errors.push('hosts 最多声明 64 项');
    const seenHosts = new Set();
    for (const h of hosts) {
      if (typeof h !== 'string' || !HOST_RE.test(h.trim().toLowerCase())) {
        errors.push(`hosts 里有不合法的域名：${h}`);
      } else if (seenHosts.has(h.trim().toLowerCase())) {
        errors.push(`hosts 里有重复项：${h}`);
      } else seenHosts.add(h.trim().toLowerCase());
    }
  }
  if (Array.isArray(permissions) && permissions.includes('net') && (!Array.isArray(hosts) || hosts.length === 0)) {
    errors.push('声明了 net 权限时必须同时声明 hosts 白名单');
  }

  const secrets = manifest.secrets === undefined ? [] : manifest.secrets;
  if (!Array.isArray(secrets)) errors.push('secrets 必须是数组');
  else {
    if (secrets.length > 16) errors.push('secrets 槽位最多 16 个');
    if (new Set(secrets).size !== secrets.length) errors.push('secrets 里有重复槽位');
    for (const slot of secrets) {
      if (typeof slot !== 'string' || !SECRET_RE.test(slot)) errors.push(`secrets 槽位名不合法：${slot}`);
    }
  }
  if (Array.isArray(permissions) && Array.isArray(secrets)) {
    if (permissions.includes('secrets') && secrets.length === 0) errors.push('声明了 secrets 权限时必须同时声明 secrets 槽位');
    if (secrets.length > 0 && !permissions.includes('secrets')) errors.push('声明了 secrets 槽位时必须同时声明 secrets 权限');
  }

  const rawSources = manifest.sources;
  const hasSources = Array.isArray(rawSources) && rawSources.length > 0;
  const pureEffects = hasEffects && capabilities.length === 1 && !hasSources;
  if (pureEffects) {
    if (permissions.length) errors.push('纯音效数据插件不能声明 permissions');
    if (hosts.length) errors.push('纯音效数据插件不能声明 hosts');
    if (secrets.length) errors.push('纯音效数据插件不能声明 secrets');
    if (manifest.kind !== undefined && manifest.kind !== 'plugin') errors.push('纯音效数据插件只支持普通插件类型 plugin');
  } else {
    if (!Array.isArray(rawSources) || rawSources.length === 0) errors.push('sources 必须是非空数组');
    else if (rawSources.length > 8) errors.push('sources 最多声明 8 个来源');
  }

  if (manifest.main === undefined) {
    if (!pureEffects) errors.push('缺少必填字段：main');
  } else {
    if (typeof manifest.main !== 'string') errors.push('main 必须是字符串');
    else {
      validateRelativePath(manifest.main, 'main', errors);
      if (!manifest.main.endsWith('.js')) errors.push('main 必须是以 .js 结尾的相对路径');
      else if (!files.has(manifest.main)) errors.push(`入口脚本不存在：${manifest.main}`);
    }
  }

  if (manifest.locales !== undefined) {
    if (typeof manifest.locales !== 'string') errors.push('locales 必须是字符串');
    else validateRelativePath(manifest.locales, 'locales', errors);
  }

  if (manifest.effects !== undefined) {
    if (!hasEffects) errors.push('声明 effects 前需在 capabilities 里加入 playback.effects@1');
    if (!manifest.effects || typeof manifest.effects !== 'object' || Array.isArray(manifest.effects)) {
      errors.push('effects 必须是对象');
    } else if (typeof manifest.effects.data !== 'string') {
      errors.push('effects.data 必须是字符串');
    } else {
      validateRelativePath(manifest.effects.data, 'effects.data', errors);
      if (!manifest.effects.data.endsWith('.json')) errors.push('effects.data 必须是以 .json 结尾的相对路径');
      else if (!files.has(manifest.effects.data)) errors.push(`音效数据文件不存在：${manifest.effects.data}`);
      else {
        try {
          validateEffectsData(files.get(manifest.effects.data).toString('utf8'), manifest.effects.data, errors);
        } catch (e) {
          errors.push(`读取音效数据失败：${e.message}`);
        }
      }
    }
  }
  if (hasEffects && manifest.effects === undefined) errors.push('声明 playback.effects@1 时必须声明 effects.data');

  if (!pureEffects && Array.isArray(rawSources)) {
    const seenIds = new Set();
    rawSources.forEach((s, idx) => {
      const scope = `sources[${idx}]`;
      if (!s || typeof s !== 'object' || Array.isArray(s)) {
        errors.push(`${scope} 必须是对象`);
        return;
      }
      const sid = typeof s.id === 'string' ? s.id.trim() : '';
      if (!ID_RE.test(sid)) errors.push(`${scope}.id 不合法`);
      if (RESERVED_SOURCE_IDS.has(sid)) {
        errors.push(`${scope}.id「${sid}」是保留来源 id，第三方插件不能使用`);
      }
      if (seenIds.has(sid)) errors.push(`sources 里有重复的来源 id：${sid}`);
      seenIds.add(sid);
      const sname = typeof s.name === 'string' ? s.name.trim() : '';
      if (!sname || [...sname].length > 32) errors.push(`${scope}.name 长度需为 1–32 个字符`);
      if (s.shortName !== undefined && (typeof s.shortName !== 'string' || !s.shortName.trim() || [...s.shortName.trim()].length > 6)) {
        errors.push(`${scope}.shortName 长度需为 1–6 个字符`);
      }
      if (s.color !== undefined && (typeof s.color !== 'string' || !COLOR_RE.test(s.color))) {
        errors.push(`${scope}.color 需为 #RRGGBB`);
      }
      if (s.enableNotice !== undefined && (typeof s.enableNotice !== 'string' || [...s.enableNotice].length > 200)) {
        errors.push(`${scope}.enableNotice 不能超过 200 个字符`);
      }
      if (!Array.isArray(s.requires) || s.requires.length === 0) {
        errors.push(`${scope}.requires 不能为空`);
      } else {
        if (new Set(s.requires).size !== s.requires.length) errors.push(`${scope}.requires 有重复项`);
        for (const c of s.requires) {
          if (c === 'playback.effects@1') errors.push(`${scope}.requires 不能声明 playback.effects@1，它只能写在顶层 capabilities`);
          else if (!SOURCE_CAPABILITIES.includes(c)) errors.push(`${scope}.requires 声明了未知能力：${c}`);
        }
      }
    });
  }
  return { pureEffects, id, name, version, hasEffects };
}

function decodeBase64Strict(text) {
  if (typeof text !== 'string') return null;
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(text) || text.length % 4 !== 0) return null;
  try {
    return Buffer.from(text, 'base64');
  } catch {
    return null;
  }
}

function validateSignature(files, errors) {
  const sigBuf = files.get('kesong.sig.json');
  if (!sigBuf) return;
  if (sigBuf.length > 4096) {
    errors.push('kesong.sig.json 超过 4096 字节上限');
    return;
  }
  let sig;
  try {
    sig = JSON.parse(sigBuf.toString('utf8'));
  } catch (e) {
    errors.push(`kesong.sig.json 不是合法 JSON：${e.message}`);
    return;
  }
  if (!sig || typeof sig !== 'object' || Array.isArray(sig)) {
    errors.push('kesong.sig.json 顶层必须是对象');
    return;
  }
  if (sig.algorithm !== 'ed25519') errors.push('签名文件 algorithm 必须是 ed25519');
  if (typeof sig.keyId !== 'string' || !KEY_ID_RE.test(sig.keyId)) errors.push('签名文件 keyId 不合法');
  const pub = decodeBase64Strict(sig.publicKey);
  const signature = decodeBase64Strict(sig.signature);
  if (!pub || pub.length !== 32) errors.push('签名文件 publicKey 必须是 32 字节 Base64');
  if (!signature || signature.length !== 64) errors.push('签名文件 signature 必须是 64 字节 Base64');
  if (typeof sig.signedDigest !== 'string' || !/^[0-9a-f]{64}$/.test(sig.signedDigest)) {
    errors.push('签名文件 signedDigest 必须是 64 位小写十六进制');
  }
  const digest = contentDigestFromFiles(files);
  if (sig.signedDigest !== digest) errors.push(`签名摘要不匹配：signedDigest=${sig.signedDigest}，实际=${digest}`);
  if (pub && pub.length === 32 && signature && signature.length === 64) {
    try {
      const spki = Buffer.concat([Buffer.from('302a300506032b6570032100', 'hex'), pub]);
      const publicKey = crypto.createPublicKey({ key: spki, format: 'der', type: 'spki' });
      const ok = crypto.verify(null, Buffer.from(sig.signedDigest, 'utf8'), publicKey, signature);
      if (!ok) errors.push('签名校验失败（signature-invalid）');
    } catch (e) {
      errors.push(`签名校验异常：${e.message}`);
    }
  }
}

function loadPluginDir(dir, appVersion) {
  const errors = [];
  const files = collectFiles(dir, errors);
  const manifestBytes = files.get('plugin.json');
  if (!manifestBytes) {
    errors.push('插件目录根缺少 plugin.json');
    return { errors, files, manifest: null, info: null };
  }
  let manifest;
  try {
    manifest = JSON.parse(manifestBytes.toString('utf8').replace(/^\uFEFF/, ''));
  } catch (e) {
    errors.push(`plugin.json 不是合法 JSON：${e.message}`);
    return { errors, files, manifest: null, info: null };
  }
  const info = validateManifest(manifest, files, appVersion, errors) || {};
  validateSignature(files, errors);
  return { errors, files, manifest, info };
}

// ---------------------------------------------------------------------------
// 签名
// ---------------------------------------------------------------------------

function keyPairFromSeed(seed) {
  if (!Buffer.isBuffer(seed) || seed.length !== 32) throw new CliError('Ed25519 私钥种子必须是 32 字节文件');
  const pkcs8 = Buffer.concat([Buffer.from('302e020100300506032b657004220420', 'hex'), seed]);
  const privateKey = crypto.createPrivateKey({ key: pkcs8, format: 'der', type: 'pkcs8' });
  const spki = crypto.createPublicKey(privateKey).export({ type: 'spki', format: 'der' });
  const publicKey = spki.subarray(spki.length - 32);
  return { privateKey, publicKey };
}

function buildSignature(files, seed, keyId) {
  if (!KEY_ID_RE.test(keyId)) throw new CliError('keyId 只能包含字母、数字、点、下划线和连字符，长度 1..64');
  const { privateKey, publicKey } = keyPairFromSeed(seed);
  const signedDigest = contentDigestFromFiles(files);
  const signature = crypto.sign(null, Buffer.from(signedDigest, 'utf8'), privateKey);
  return {
    algorithm: 'ed25519',
    keyId,
    publicKey: publicKey.toString('base64'),
    signedDigest,
    signature: signature.toString('base64'),
  };
}

// ---------------------------------------------------------------------------
// 最小 ZIP 写入器（deflate，UTF-8 文件名）
// ---------------------------------------------------------------------------

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(buf) {
  let c = 0xffffffff;
  for (let i = 0; i < buf.length; i++) c = CRC_TABLE[(c ^ buf[i]) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}

function createZip(files) {
  const names = [...files.keys()].sort(compareUtf8Bytes);
  const localParts = [];
  const centralParts = [];
  let offset = 0;
  const dosTime = 0;
  const dosDate = (1 << 5) | 1; // 1980-01-01
  for (const name of names) {
    const nameBuf = Buffer.from(name, 'utf8');
    const raw = files.get(name);
    const compressed = zlib.deflateRawSync(raw, { level: 9 });
    const crc = crc32(raw);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(0x04034b50, 0);
    local.writeUInt16LE(20, 4);
    local.writeUInt16LE(0x0800, 6); // UTF-8 names
    local.writeUInt16LE(8, 8); // deflate
    local.writeUInt16LE(dosTime, 10);
    local.writeUInt16LE(dosDate, 12);
    local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(compressed.length, 18);
    local.writeUInt32LE(raw.length, 22);
    local.writeUInt16LE(nameBuf.length, 26);
    local.writeUInt16LE(0, 28);
    localParts.push(local, nameBuf, compressed);

    const central = Buffer.alloc(46);
    central.writeUInt32LE(0x02014b50, 0);
    central.writeUInt16LE(20, 4);
    central.writeUInt16LE(20, 6);
    central.writeUInt16LE(0x0800, 8);
    central.writeUInt16LE(8, 10);
    central.writeUInt16LE(dosTime, 12);
    central.writeUInt16LE(dosDate, 14);
    central.writeUInt32LE(crc, 16);
    central.writeUInt32LE(compressed.length, 20);
    central.writeUInt32LE(raw.length, 24);
    central.writeUInt16LE(nameBuf.length, 28);
    central.writeUInt16LE(0, 30);
    central.writeUInt16LE(0, 32);
    central.writeUInt16LE(0, 34);
    central.writeUInt16LE(0, 36);
    central.writeUInt32LE(0, 38);
    central.writeUInt32LE(offset, 42);
    centralParts.push(central, nameBuf);
    offset += local.length + nameBuf.length + compressed.length;
  }
  const central = Buffer.concat(centralParts);
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(0, 4);
  eocd.writeUInt16LE(0, 6);
  eocd.writeUInt16LE(names.length, 8);
  eocd.writeUInt16LE(names.length, 10);
  eocd.writeUInt32LE(central.length, 12);
  eocd.writeUInt32LE(offset, 16);
  eocd.writeUInt16LE(0, 20);
  return Buffer.concat([...localParts, central, eocd]);
}

// ---------------------------------------------------------------------------
// CLI
// ---------------------------------------------------------------------------

function parseArgs(argv) {
  const positional = [];
  const flags = {};
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === '--help' || arg === '-h') flags.help = true;
    else if (arg === '--out' || arg === '-o') flags.out = argv[++i];
    else if (arg === '--key' || arg === '-k') flags.key = argv[++i];
    else if (arg === '--key-id') flags.keyId = argv[++i];
    else if (arg === '--app-version') flags.appVersion = argv[++i];
    else if (arg === '--sign-key') flags.signKey = argv[++i];
    else if (arg.startsWith('-')) throw new CliError(`未知参数：${arg}`);
    else positional.push(arg);
  }
  return { positional, flags };
}

function printHelp() {
  console.log(`可颂音乐插件本地工具（@kesong/plugin-sdk CLI）

用法：
  kesong-plugin validate <插件目录> [--app-version 1.0.15]
  kesong-plugin pack <插件目录> [-o 输出.mplugin] [--app-version 1.0.15] [--sign-key 种子] [--key-id id]
  kesong-plugin sign <插件目录> --key <32字节种子> [--key-id id]
  kesong-plugin keygen --out <种子文件> [--key-id id]

说明：
  - validate 校验清单、目录包体、音效数据、已有签名；不会修改文件。
  - pack 打包为 .mplugin 并输出 sha256；传 --sign-key 时把签名写入包内（不修改插件目录）。
  - sign 生成/覆盖插件目录下的 kesong.sig.json（签名内容为内容摘要）。
  - keygen 生成 Ed25519 32 字节私钥种子；文件已存在时拒绝覆盖。
  - 保留来源 id（kugou/qq/netease 等）只能使用官方工具签名，本 CLI 按第三方规则拒绝。`);
}

function isSignatureError(message) {
  return message.startsWith('签名') || message.startsWith('kesong.sig.json');
}

function cmdValidate(positional, flags) {
  const dir = positional[0];
  if (!dir) throw new CliError('validate 需要插件目录');
  const appVersion = flags.appVersion || DEFAULT_APP_VERSION;
  const result = loadPluginDir(dir, appVersion);
  if (result.errors.length) {
    console.error(`校验失败（${result.errors.length} 个问题）：`);
    for (const e of result.errors) console.error(`  - ${e}`);
    process.exitCode = 1;
    return;
  }
  const { manifest, files, info } = result;
  const sha = manifest.effects ? manifest.effects.data : null;
  console.log(`校验通过：${manifest.id}@${manifest.version}`);
  console.log(`  文件数：${files.size}，目录大小：${[...files.values()].reduce((n, b) => n + b.length, 0)} 字节`);
  console.log(`  内容摘要（contentDigest）：${contentDigestFromFiles(files)}`);
  console.log(`  身份：${manifest.name}${info.pureEffects ? '（纯音效数据插件）' : `（来源：${manifest.sources.map((s) => s.id).join('、')}）`}`);
  if (sha) console.log(`  音效数据：${sha}`);
}

function cmdPack(positional, flags) {
  const dir = positional[0];
  if (!dir) throw new CliError('pack 需要插件目录');
  const appVersion = flags.appVersion || DEFAULT_APP_VERSION;
  const result = loadPluginDir(dir, appVersion);
  // 带 --sign-key 时会重新生成签名，忽略目录里已有签名文件的错误，避免改完代码后必须先手动删旧签名。
  const errors = flags.signKey
    ? result.errors.filter((e) => !isSignatureError(e))
    : result.errors;
  if (errors.length) {
    console.error(`打包失败（${errors.length} 个问题）：`);
    for (const e of errors) console.error(`  - ${e}`);
    process.exitCode = 1;
    return;
  }
  const { manifest, files } = result;
  const packedFiles = new Map(files);
  if (flags.signKey) {
    const seed = fs.readFileSync(flags.signKey);
    const keyId = flags.keyId || 'third-party-v1';
    const sig = buildSignature(packedFiles, seed, keyId);
    packedFiles.set('kesong.sig.json', Buffer.from(`${JSON.stringify(sig, null, 2)}\n`, 'utf8'));
  }
  const zip = createZip(packedFiles);
  if (zip.length > LIMITS.maxPackageBytes) {
    console.error(`打包失败：插件包超过 32 MB 上限（${zip.length} 字节）`);
    process.exitCode = 1;
    return;
  }
  const out = path.resolve(flags.out || `${manifest.id}-${manifest.version}.mplugin`);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, zip);
  console.log(`打包完成：${out}`);
  console.log(`  大小：${zip.length} 字节`);
  console.log(`  sha256：${sha256Hex(zip)}`);
  console.log(`  签名：${flags.signKey ? `已签名（${flags.keyId || 'third-party-v1'}）` : '未签名'}`);
}

function cmdSign(positional, flags) {
  const dir = positional[0];
  if (!dir) throw new CliError('sign 需要插件目录');
  if (!flags.key) throw new CliError('sign 需要 --key <32 字节种子文件>');
  const appVersion = flags.appVersion || DEFAULT_APP_VERSION;
  const result = loadPluginDir(dir, appVersion);
  // sign 时忽略已有签名带来的错误（重新签名会覆盖），但其它清单/结构错误必须没有
  const otherErrors = result.errors.filter((e) => !isSignatureError(e));
  if (otherErrors.length) {
    console.error(`签名失败（${otherErrors.length} 个问题）：`);
    for (const e of otherErrors) console.error(`  - ${e}`);
    process.exitCode = 1;
    return;
  }
  const seed = fs.readFileSync(flags.key);
  const keyId = flags.keyId || 'third-party-v1';
  const files = new Map(result.files);
  files.delete('kesong.sig.json');
  const sig = buildSignature(files, seed, keyId);
  const out = path.join(dir, 'kesong.sig.json');
  fs.writeFileSync(out, `${JSON.stringify(sig, null, 2)}\n`, 'utf8');
  console.log(`已签名：${out}`);
  console.log(`  keyId：${sig.keyId}`);
  console.log(`  publicKey：${sig.publicKey}`);
  console.log(`  signedDigest：${sig.signedDigest}`);
  console.log(`  下一步：kesong-plugin pack ${dir}`);
}

function cmdKeygen(positional, flags) {
  if (!flags.out) throw new CliError('keygen 需要 --out <种子文件路径>');
  const keyId = flags.keyId || 'third-party-v1';
  if (!KEY_ID_RE.test(keyId)) throw new CliError('keyId 只能包含字母、数字、点、下划线和连字符，长度 1..64');
  const out = path.resolve(flags.out);
  if (fs.existsSync(out)) throw new CliError(`文件已存在，拒绝覆盖：${out}`);
  const seed = crypto.randomBytes(32);
  const { publicKey } = keyPairFromSeed(seed);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, seed, { mode: 0o600 });
  console.log(`已生成签名私钥种子：${out}`);
  console.log('请妥善离线备份，不要提交到任何仓库。');
  console.log(`keyId：${keyId}`);
  console.log(`publicKey：${publicKey.toString('base64')}`);
}

function main() {
  const { positional, flags } = parseArgs(process.argv.slice(2));
  if (flags.help || positional.length === 0) {
    printHelp();
    return;
  }
  const [command, ...rest] = positional;
  if (command === 'validate') return cmdValidate(rest, flags);
  if (command === 'pack') return cmdPack(rest, flags);
  if (command === 'sign') return cmdSign(rest, flags);
  if (command === 'keygen') return cmdKeygen(rest, flags);
  throw new CliError(`未知命令：${command}`);
}

try {
  main();
} catch (e) {
  if (e instanceof CliError) {
    console.error(`错误：${e.message}`);
    process.exit(1);
  }
  console.error(e && e.stack ? e.stack : String(e));
  process.exit(1);
}
