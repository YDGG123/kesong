/// 注入每个插件 runtime 的 JS 胶水层（ES2020，无 require/import）。
///
/// 职责：把 `host.*` API 转成对宿主的 JSON-RPC 请求、维护 Promise 挂起表、
/// 补足 QuickJS 缺少的 Web 内建（TextEncoder/TextDecoder、atob/btoa、URL、URLSearchParams），
/// 并把插件注册与能力调用封装成宿主可驱动的入口函数（`__ks_*`）。
///
/// 与原生侧约定（Plan B）：
/// - 原生注入全局函数 `__nativeSend(id, name, argsJson)`：把一次宿主调用放进待处理队列。
/// - 原生调用 `__resolveHost(id, ok, payloadJson)` 回传结果（ok=false 时 payload 是 `{code,message,stack?}`）。
/// - 插件代码在 `globalThis.module = { exports: {} }` 的 CJS 环境里执行。
const String kPluginGlueJs = r'''
(function () {
  'use strict';

  var __hasOwn = Object.prototype.hasOwnProperty;
  var __toStringTag = Object.prototype.toString;

  function __ksErr(code, message) {
    var e = new Error(message || code || '插件出错');
    e.code = code || 'script';
    return e;
  }

  // ---------- base64 / UTF-8（QuickJS 默认没有 atob/btoa/TextEncoder） ----------
  var __B64_STD = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  var __B64_URL = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';

  function __ksB64Encode(bytes, urlSafe, pad) {
    var alphabet = urlSafe ? __B64_URL : __B64_STD;
    var out = '';
    var len = bytes.length;
    for (var i = 0; i < len; i += 3) {
      var b0 = bytes[i];
      var b1 = i + 1 < len ? bytes[i + 1] : 0;
      var b2 = i + 2 < len ? bytes[i + 2] : 0;
      out += alphabet[b0 >> 2];
      out += alphabet[((b0 & 3) << 4) | (b1 >> 4)];
      out += i + 1 < len ? alphabet[((b1 & 15) << 2) | (b2 >> 6)] : (pad ? '=' : '');
      out += i + 2 < len ? alphabet[b2 & 63] : (pad ? '=' : '');
    }
    return out;
  }

  function __ksB64Decode(text) {
    var s = String(text == null ? '' : text).replace(/[\s\r\n]+/g, '').replace(/-/g, '+').replace(/_/g, '/');
    while (s.length % 4 !== 0) s += '=';
    var out = [];
    var buffer = 0, bits = 0;
    for (var i = 0; i < s.length; i++) {
      var ch = s.charAt(i);
      if (ch === '=') break;
      var idx = __B64_STD.indexOf(ch);
      if (idx < 0) throw __ksErr('invalid-argument', 'base64 内容不合法');
      buffer = (buffer << 6) | idx;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.push((buffer >> bits) & 0xff);
      }
    }
    return new Uint8Array(out);
  }

  function __ksUtf8Encode(str) {
    str = String(str);
    var out = [];
    for (var i = 0; i < str.length; i++) {
      var code = str.charCodeAt(i);
      if (code >= 0xd800 && code <= 0xdbff && i + 1 < str.length) {
        var next = str.charCodeAt(i + 1);
        if (next >= 0xdc00 && next <= 0xdfff) {
          code = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00);
          i++;
        }
      }
      if (code < 0x80) out.push(code);
      else if (code < 0x800) { out.push(0xc0 | (code >> 6), 0x80 | (code & 63)); }
      else if (code < 0x10000) { out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 63), 0x80 | (code & 63)); }
      else { out.push(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 63), 0x80 | ((code >> 6) & 63), 0x80 | (code & 63)); }
    }
    return new Uint8Array(out);
  }

  function __ksUtf8Decode(bytes) {
    var out = '';
    var i = 0, len = bytes.length;
    while (i < len) {
      var b0 = bytes[i++];
      if (b0 < 0x80) { out += String.fromCharCode(b0); continue; }
      if (b0 >= 0xc0 && b0 < 0xe0 && i < len) {
        var b1 = bytes[i++]; out += String.fromCharCode(((b0 & 31) << 6) | (b1 & 63)); continue;
      }
      if (b0 >= 0xe0 && b0 < 0xf0 && i + 1 < len) {
        var c1 = bytes[i++], c2 = bytes[i++];
        out += String.fromCharCode(((b0 & 15) << 12) | ((c1 & 63) << 6) | (c2 & 63)); continue;
      }
      if (b0 >= 0xf0 && i + 2 < len) {
        var d1 = bytes[i++], d2 = bytes[i++], d3 = bytes[i++];
        var cp = ((b0 & 7) << 18) | ((d1 & 63) << 12) | ((d2 & 63) << 6) | (d3 & 63);
        cp -= 0x10000;
        out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 1023)); continue;
      }
      out += '\ufffd';
    }
    return out;
  }

  if (typeof globalThis.TextEncoder === 'undefined') {
    globalThis.TextEncoder = function TextEncoder() {};
    globalThis.TextEncoder.prototype.encode = function (str) { return __ksUtf8Encode(str); };
    globalThis.TextEncoder.prototype.encodeInto = function (str, dest) {
      var src = __ksUtf8Encode(str);
      var n = Math.min(src.length, dest.length);
      for (var i = 0; i < n; i++) dest[i] = src[i];
      return { read: String(str).length, written: n };
    };
  }
  if (typeof globalThis.TextDecoder === 'undefined') {
    globalThis.TextDecoder = function TextDecoder() {};
    globalThis.TextDecoder.prototype.decode = function (bytes) {
      if (!bytes) return '';
      if (bytes instanceof ArrayBuffer) bytes = new Uint8Array(bytes);
      return __ksUtf8Decode(bytes);
    };
  }
  globalThis.btoa = function (input) {
    var s = String(input);
    var bytes = new Uint8Array(s.length);
    for (var i = 0; i < s.length; i++) {
      var c = s.charCodeAt(i);
      if (c > 255) throw __ksErr('invalid-argument', 'btoa 只能编码 Latin-1 字符串');
      bytes[i] = c;
    }
    return __ksB64Encode(bytes, false, true);
  };
  globalThis.atob = function (input) {
    var bytes = __ksB64Decode(input);
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return s;
  };

  // ---------- URLSearchParams / URL（最小可用实现） ----------
  function __ksEncodeComponent(s) {
    return encodeURIComponent(String(s))
      .replace(/[!'()*]/g, function (c) { return '%' + c.charCodeAt(0).toString(16).toUpperCase(); });
  }
  function __ksDecodeComponent(s) {
    try { return decodeURIComponent(String(s).replace(/\+/g, ' ')); } catch (e) { return String(s); }
  }
  function __ksParseQuery(query) {
    var list = [];
    var q = String(query || '');
    if (q.charAt(0) === '?') q = q.substring(1);
    if (!q) return list;
    var parts = q.split('&');
    for (var i = 0; i < parts.length; i++) {
      var part = parts[i];
      if (!part) continue;
      var eq = part.indexOf('=');
      if (eq < 0) list.push([__ksDecodeComponent(part), '']);
      else list.push([__ksDecodeComponent(part.substring(0, eq)), __ksDecodeComponent(part.substring(eq + 1))]);
    }
    return list;
  }
  function __ksToQuery(list) {
    var parts = [];
    for (var i = 0; i < list.length; i++) {
      parts.push(__ksEncodeComponent(list[i][0]) + '=' + __ksEncodeComponent(list[i][1]));
    }
    return parts.join('&');
  }
  if (typeof globalThis.URLSearchParams === 'undefined') {
    var URLSearchParamsImpl = function URLSearchParams(init) {
      this._list = [];
      if (init === undefined || init === null) return;
      if (typeof init === 'string') { this._list = __ksParseQuery(init); return; }
      if (Array.isArray(init)) {
        for (var i = 0; i < init.length; i++) this._list.push([String(init[i][0]), String(init[i][1])]);
        return;
      }
      if (typeof init === 'object') {
        var keys = Object.keys(init);
        for (var k = 0; k < keys.length; k++) this._list.push([keys[k], String(init[keys[k]])]);
      }
    };
    URLSearchParamsImpl.prototype.append = function (k, v) { this._list.push([String(k), String(v)]); };
    URLSearchParamsImpl.prototype.delete = function (k) {
      k = String(k);
      this._list = this._list.filter(function (pair) { return pair[0] !== k; });
    };
    URLSearchParamsImpl.prototype.get = function (k) {
      k = String(k);
      for (var i = 0; i < this._list.length; i++) if (this._list[i][0] === k) return this._list[i][1];
      return null;
    };
    URLSearchParamsImpl.prototype.getAll = function (k) {
      k = String(k);
      var out = [];
      for (var i = 0; i < this._list.length; i++) if (this._list[i][0] === k) out.push(this._list[i][1]);
      return out;
    };
    URLSearchParamsImpl.prototype.has = function (k) { return this.get(k) !== null; };
    URLSearchParamsImpl.prototype.set = function (k, v) {
      k = String(k); v = String(v);
      var found = false;
      var next = [];
      for (var i = 0; i < this._list.length; i++) {
        if (this._list[i][0] === k) {
          if (!found) { next.push([k, v]); found = true; }
        } else next.push(this._list[i]);
      }
      if (!found) next.push([k, v]);
      this._list = next;
    };
    URLSearchParamsImpl.prototype.forEach = function (cb, thisArg) {
      for (var i = 0; i < this._list.length; i++) cb.call(thisArg, this._list[i][1], this._list[i][0], this);
    };
    URLSearchParamsImpl.prototype.toString = function () { return __ksToQuery(this._list); };
    URLSearchParamsImpl.prototype.entries = function () { return this._list.map(function (p) { return [p[0], p[1]]; })[Symbol.iterator](); };
    URLSearchParamsImpl.prototype.keys = function () { return this._list.map(function (p) { return p[0]; })[Symbol.iterator](); };
    URLSearchParamsImpl.prototype.values = function () { return this._list.map(function (p) { return p[1]; })[Symbol.iterator](); };
    globalThis.URLSearchParams = URLSearchParamsImpl;
  }
  if (typeof globalThis.URL === 'undefined') {
    var URLImpl = function URL(input, base) {
      var text = String(input);
      if (base !== undefined && base !== null) {
        var baseText = String(base);
        var m0 = /^([a-zA-Z][a-zA-Z0-9+.-]*:)\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(text);
        if (!m0) {
          if (text.charAt(0) === '/') text = baseText.replace(/^([a-zA-Z][a-zA-Z0-9+.-]*:\/\/[^\/?#]*).*$/, '$1') + text;
          else if (text.charAt(0) === '?') text = baseText.replace(/[?#].*$/, '') + text;
          else text = baseText.replace(/[?#].*$/, '').replace(/\/[^\/]*$/, '/') + text;
        }
      }
      var m = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/([^\/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(text);
      if (!m) throw __ksErr('invalid-argument', 'URL 不合法：' + text);
      this.protocol = m[1].toLowerCase() + ':';
      var authority = m[2];
      var at = authority.lastIndexOf('@');
      this.username = '';
      this.password = '';
      if (at >= 0) {
        var userinfo = authority.substring(0, at);
        authority = authority.substring(at + 1);
        var colon = userinfo.indexOf(':');
        if (colon < 0) this.username = userinfo;
        else { this.username = userinfo.substring(0, colon); this.password = userinfo.substring(colon + 1); }
      }
      var hostPart = authority, portPart = '';
      var portMatch = /^(.*):(\d+)$/.exec(authority);
      if (portMatch) { hostPart = portMatch[1]; portPart = portMatch[2]; }
      this.hostname = hostPart.toLowerCase();
      this.port = portPart;
      this.host = this.port ? this.hostname + ':' + this.port : this.hostname;
      this.pathname = m[3] || '/';
      this.searchParams = new globalThis.URLSearchParams(m[4] || '');
      this.hash = m[5] || '';
    };
    Object.defineProperty(URLImpl.prototype, 'search', {
      get: function () { var s = this.searchParams.toString(); return s ? '?' + s : ''; },
      set: function (v) { this.searchParams = new globalThis.URLSearchParams(v); },
    });
    URLImpl.prototype.toString = function () {
      var auth = this.username ? this.username + (this.password ? ':' + this.password : '') + '@' : '';
      return this.protocol + '//' + auth + this.host + this.pathname + this.search + this.hash;
    };
    URLImpl.prototype.toJSON = function () { return this.toString(); };
    globalThis.URL = URLImpl;
  }

  // ---------- 宿主通讯 ----------
  var __hostSeq = 1;
  var __hostPending = Object.create(null);
  var __ks_sources = Object.create(null);
  var __ks_result = null;
  var __ks_activate_done = null;
  var __ks_dispose_done = null;
  var __ks_dispose_fn = null;

  function __ksToWire(value, seen) {
    if (value === null || value === undefined) return null;
    var t = typeof value;
    if (t === 'boolean' || t === 'string') return value;
    if (t === 'number') return isFinite(value) ? value : null;
    if (t === 'function' || t === 'symbol' || t === 'bigint') {
      throw __ksErr('invalid-argument', '参数里不能包含函数或不可序列化的值');
    }
    if (__toStringTag.call(value) === '[object ArrayBuffer]') {
      return { $bytes: __ksB64Encode(new Uint8Array(value), false, true) };
    }
    if (ArrayBuffer.isView(value)) {
      return { $bytes: __ksB64Encode(new Uint8Array(value.buffer, value.byteOffset, value.byteLength), false, true) };
    }
    if (seen.indexOf(value) >= 0) throw __ksErr('invalid-argument', '参数里存在循环引用');
    if (seen.length > 48) throw __ksErr('invalid-argument', '参数嵌套过深');
    seen.push(value);
    var out;
    if (Array.isArray(value)) {
      out = [];
      for (var i = 0; i < value.length; i++) out.push(__ksToWire(value[i], seen));
    } else {
      out = {};
      var keys = Object.keys(value);
      for (var k = 0; k < keys.length; k++) {
        var key = keys[k];
        var v = value[key];
        if (v === undefined) continue;
        out[key] = __ksToWire(v, seen);
      }
    }
    seen.pop();
    return out;
  }

  function __ksRevive(value) {
    if (value === null || typeof value !== 'object') return value;
    if (__toStringTag.call(value) === '[object Object]' && typeof value.$bytes === 'string' && Object.keys(value).length === 1) {
      return __ksB64Decode(value.$bytes);
    }
    if (Array.isArray(value)) {
      for (var i = 0; i < value.length; i++) value[i] = __ksRevive(value[i]);
      return value;
    }
    var keys = Object.keys(value);
    for (var k = 0; k < keys.length; k++) value[keys[k]] = __ksRevive(value[keys[k]]);
    return value;
  }

  function __hostCall(name, args) {
    return new Promise(function (resolve, reject) {
      var id = __hostSeq++;
      __hostPending[id] = { resolve: resolve, reject: reject };
      try {
        var payload = JSON.stringify(__ksToWire(args === undefined ? null : args, []));
        __nativeSend(id, name, payload);
      } catch (e) {
        delete __hostPending[id];
        reject(e);
      }
    });
  }

  function __hostNotify(name, args) {
    try {
      // 与 __hostCall 保持一致：通知类调用也统一包成参数数组，宿主侧按 args.first 读取。
      __nativeSend(__hostSeq++, name, JSON.stringify(__ksToWire(args === undefined ? [null] : [args], [])));
    } catch (e) {
      // 通知类调用失败不打断插件
    }
  }

  globalThis.__resolveHost = function (id, ok, payloadJson) {
    var pending = __hostPending[id];
    if (!pending) return;
    delete __hostPending[id];
    var data = null;
    if (payloadJson) {
      try { data = JSON.parse(payloadJson); } catch (e) { data = null; }
    }
    if (ok) {
      pending.resolve(__ksRevive(data));
    } else {
      var info = (data && typeof data === 'object') ? data : {};
      var err = new Error(info.message || '宿主调用失败');
      err.code = info.code || 'script';
      if (info.stack) err.stack = info.stack;
      pending.reject(err);
    }
  };

  // ---------- host.* ----------
  var __env = globalThis.__ks_env || {};
  var __storage = __env.storage && typeof __env.storage === 'object' ? __env.storage : {};
  var __storageLimit = 4 * 1024 * 1024;

  function __storageBytes() {
    try { return JSON.stringify(__storage).length; } catch (e) { return __storageLimit + 1; }
  }

  function __toBytes(value) {
    if (value === null || value === undefined) return new Uint8Array(0);
    if (typeof value === 'string') return __ksUtf8Encode(value);
    if (__toStringTag.call(value) === '[object ArrayBuffer]') return new Uint8Array(value);
    if (ArrayBuffer.isView(value)) return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
    if (typeof value === 'object') {
      if (typeof value.hex === 'string') {
        var hex = value.hex.replace(/\s+/g, '');
        var out = new Uint8Array(hex.length >> 1);
        for (var i = 0; i < out.length; i++) out[i] = parseInt(hex.substr(i * 2, 2), 16);
        return out;
      }
      if (typeof value.base64 === 'string') return __ksB64Decode(value.base64);
    }
    throw __ksErr('invalid-argument', '需要 Uint8Array、ArrayBuffer、字符串或 {hex}/{base64}');
  }

  function __textOf(value) {
    if (typeof value === 'string') return value;
    if (value && typeof value === 'object') {
      if (typeof value.base64 === 'string') return __ksUtf8Decode(__ksB64Decode(value.base64));
      if (typeof value.hex === 'string') return __ksUtf8Decode(__toBytes(value));
    }
    return String(value);
  }

  var host = {};

  host.sources = {
    register: function (def) {
      if (!def || typeof def !== 'object' || typeof def.id !== 'string' || !def.id) {
        throw __ksErr('invalid-argument', 'host.sources.register 需要一个带 id 的对象');
      }
      if (__ks_sources[def.id]) {
        throw __ksErr('invalid-argument', '来源重复注册：' + def.id);
      }
      __ks_sources[def.id] = def;
      return {
        id: def.id,
        changed: function () {
          __hostNotify('sources.changed', { id: def.id });
        },
      };
    },
    error: function (code, message) {
      var c = typeof code === 'string' && code ? code : 'script';
      var e = new Error(typeof message === 'string' && message ? message : c);
      e.code = c;
      e.__ksSemantic = true;
      return e;
    },
  };

  function __makeResponse(raw, finalUrl) {
    var bytes = raw.body instanceof Uint8Array ? raw.body : __toBytes(raw.body || null);
    var headerMap = raw.headers || {};
    return {
      ok: !!raw.ok,
      status: raw.status,
      url: raw.url || finalUrl || '',
      headers: {
        get: function (name) {
          var key = String(name).toLowerCase();
          return __hasOwn.call(headerMap, key) ? headerMap[key] : null;
        },
        has: function (name) {
          return __hasOwn.call(headerMap, String(name).toLowerCase());
        },
      },
      text: function () { return Promise.resolve(__ksUtf8Decode(bytes)); },
      json: function () {
        try { return Promise.resolve(JSON.parse(__ksUtf8Decode(bytes))); }
        catch (e) { return Promise.reject(__ksErr('script', '响应不是合法的 JSON')); }
      },
      bytes: function () { return Promise.resolve(bytes); },
    };
  }

  host.net = {
    fetch: function (url, opts) {
      return __hostCall('net.fetch', [url, opts === undefined ? null : opts]).then(function (raw) {
        return __makeResponse(raw || {}, String(url));
      });
    },
    cookies: {
      list: function () { return __hostCall('net.cookies.list', []); },
      get: function (name) { return __hostCall('net.cookies.get', [name]); },
      set: function (name, value, opts) { return __hostCall('net.cookies.set', [name, value, opts === undefined ? null : opts]); },
      remove: function (name) { return __hostCall('net.cookies.remove', [name]); },
      clear: function () { return __hostCall('net.cookies.clear', []); },
    },
    websocket: {
      open: function (url, opts) {
        return __hostCall('net.websocket.open', [String(url), opts === undefined ? null : opts]).then(function (raw) {
          return raw && raw.id ? String(raw.id) : '';
        });
      },
      send: function (id, data) {
        var payload = typeof data === 'string' ? data : __ksToWire(data, []);
        return __hostCall('net.websocket.send', [String(id), payload]);
      },
      receive: function (id, timeoutMs) {
        return __hostCall('net.websocket.receive', [String(id), timeoutMs === undefined ? 0 : timeoutMs]);
      },
      close: function (id) { return __hostCall('net.websocket.close', [String(id)]); },
    },
  };

  // 洛雪兼容脚本专用通道：仅 `kind: "lx-script"` 的插件可调用，宿主侧另有公网校验。
  host.lx = {
    fetch: function (url, opts) {
      return __hostCall('lx.fetch', [String(url), opts === undefined ? null : opts]);
    },
    checkUrl: function (url) {
      return __hostCall('lx.checkUrl', [String(url)]);
    },
    probeUrl: function (url, opts) {
      return __hostCall('lx.probeUrl', [String(url), opts === undefined ? null : opts]);
    },
  };

  function __binaryCall(name, args) {
    return __hostCall(name, args);
  }
  function __textCall(name, args) {
    return __hostCall(name, args);
  }

  host.crypto = {
    md5: function (data, output) { return __textCall('crypto.md5', [__ksToWire(data, []), output || 'hex']); },
    sha1: function (data, output) { return __textCall('crypto.sha1', [__ksToWire(data, []), output || 'hex']); },
    sha256: function (data, output) { return __textCall('crypto.sha256', [__ksToWire(data, []), output || 'hex']); },
    sha512: function (data, output) { return __textCall('crypto.sha512', [__ksToWire(data, []), output || 'hex']); },
    hmac: function (algo, key, data, output) {
      return __textCall('crypto.hmac', [algo, __ksToWire(key, []), __ksToWire(data, []), output || 'hex']);
    },
    aes: {
      encrypt: function (data, key, opts) {
        return __textCall('crypto.aes.encrypt', [__ksToWire(data, []), __ksToWire(key, []), opts || {}]);
      },
      decrypt: function (data, key, opts) {
        return __textCall('crypto.aes.decrypt', [__ksToWire(data, []), __ksToWire(key, []), opts || {}]);
      },
    },
    des: {
      encrypt: function (data, key, opts) {
        return __textCall('crypto.des.encrypt', [__ksToWire(data, []), __ksToWire(key, []), opts || {}]);
      },
      decrypt: function (data, key, opts) {
        return __textCall('crypto.des.decrypt', [__ksToWire(data, []), __ksToWire(key, []), opts || {}]);
      },
    },
    rsa: {
      encrypt: function (data, keyOrPem, opts) {
        return __textCall('crypto.rsa.encrypt', [__ksToWire(data, []), String(keyOrPem), opts || {}]);
      },
    },
    randomBytes: function (n) { return __binaryCall('crypto.randomBytes', [n]); },
    uuid: function () { return __textCall('crypto.uuid', []); },
  };

  host.codec = {
    base64: {
      encode: function (bytes, opts) {
        return __textCall('codec.base64.encode', [__ksToWire(bytes, []), opts || {}]);
      },
      decode: function (text) { return __binaryCall('codec.base64.decode', [String(text)]); },
    },
    hex: {
      encode: function (bytes) { return __textCall('codec.hex.encode', [__ksToWire(bytes, [])]); },
      decode: function (text) { return __binaryCall('codec.hex.decode', [String(text)]); },
    },
    utf8: {
      encode: function (text) { return __binaryCall('codec.utf8.encode', [String(text)]); },
      decode: function (bytes) { return __textCall('codec.utf8.decode', [__ksToWire(bytes, [])]); },
    },
    zlib: {
      deflate: function (bytes) { return __binaryCall('codec.zlib.deflate', [__ksToWire(bytes, [])]); },
      decompress: function (bytes) { return __binaryCall('codec.zlib.decompress', [__ksToWire(bytes, [])]); },
    },
    gzip: {
      compress: function (bytes) { return __binaryCall('codec.gzip.compress', [__ksToWire(bytes, [])]); },
      decompress: function (bytes) { return __binaryCall('codec.gzip.decompress', [__ksToWire(bytes, [])]); },
    },
  };

  host.storage = {
    get: function (key, defaultValue) {
      key = String(key);
      if (!__hasOwn.call(__storage, key)) return defaultValue;
      return JSON.parse(JSON.stringify(__storage[key]));
    },
    set: function (key, value) {
      key = String(key);
      if (!key) throw __ksErr('invalid-argument', 'storage 的 key 必须是非空字符串');
      var wire;
      try { wire = __ksToWire(value === undefined ? null : value, []); }
      catch (e) { throw e; }
      var had = __hasOwn.call(__storage, key);
      var previous = __storage[key];
      __storage[key] = wire;
      if (__storageBytes() > __storageLimit) {
        if (had) __storage[key] = previous; else delete __storage[key];
        throw __ksErr('storage-full', '本机插件存储已满（上限 4 MB）');
      }
      __hostNotify('storage.set', { key: key, value: wire });
    },
    remove: function (key) {
      key = String(key);
      if (__hasOwn.call(__storage, key)) {
        delete __storage[key];
        __hostNotify('storage.remove', { key: key });
      }
    },
    keys: function () { return Object.keys(__storage); },
  };

  function __ksFormatArg(value) {
    if (typeof value === 'string') return value;
    try { return JSON.stringify(value); } catch (e) { return String(value); }
  }
  function __ksLog(level) {
    var args = [];
    for (var i = 1; i < arguments.length; i++) args.push(__ksFormatArg(arguments[i]));
    __hostNotify('log.write', { level: level, message: args.join(' ') });
  }

  host.log = {
    debug: function () { __ksLog.apply(null, ['debug'].concat(Array.prototype.slice.call(arguments))); },
    info: function () { __ksLog.apply(null, ['info'].concat(Array.prototype.slice.call(arguments))); },
    warn: function () { __ksLog.apply(null, ['warn'].concat(Array.prototype.slice.call(arguments))); },
    error: function () { __ksLog.apply(null, ['error'].concat(Array.prototype.slice.call(arguments))); },
  };
  globalThis.console = {
    log: host.log.info,
    info: host.log.info,
    debug: host.log.debug,
    warn: host.log.warn,
    error: host.log.error,
  };

  host.device = __env.device || {};
  host.version = __env.appVersion || '';
  host.plugin = __env.plugin || { id: '', version: '' };
  host.secrets = {
    get: function (slot) { return __hostCall('secrets.get', [String(slot)]); },
    set: function (slot, value) {
      if (typeof value !== 'string') return Promise.reject(__ksErr('invalid-argument', 'secrets 的值必须是字符串'));
      return __hostCall('secrets.set', [String(slot), value]);
    },
    remove: function (slot) { return __hostCall('secrets.remove', [String(slot)]); },
  };
  host.ui = {
    toast: function (text) { __hostNotify('ui.toast', { text: String(text) }); },
    openWebSession: function (opts) {
      return __hostCall('ui.openWebSession', [opts === undefined ? {} : opts]);
    },
    riskVerify: function (txAppId) {
      return __hostCall('ui.riskVerify', [String(txAppId)]);
    },
  };
  host.i18n = {
    text: function (key, params) {
      var strings = __env.strings || {};
      var value = __hasOwn.call(strings, key) ? strings[key] : key;
      if (params && typeof params === 'object') {
        value = String(value).replace(/\{([a-zA-Z0-9_.-]+)\}/g, function (m, name) {
          return __hasOwn.call(params, name) ? String(params[name]) : m;
        });
      }
      return value;
    },
  };
  globalThis.host = host;

  // ---------- 定时器 / 微任务 ----------
  var __timers = Object.create(null);
  var __timerSeq = 1;
  function __armTimer(id, ms) {
    __hostCall('timer.set', { ms: Math.max(0, ms | 0) }).then(function () {
      var t = __timers[id];
      if (!t) return;
      if (t.repeat) __armTimer(id, t.ms);
      try { t.fn.apply(null, t.args); }
      catch (e) { host.log.error('timer 回调出错：' + (e && e.message ? e.message : e)); }
    }, function () {
      delete __timers[id];
    });
  }
  globalThis.setTimeout = function (fn, ms) {
    if (typeof fn !== 'function') throw __ksErr('invalid-argument', 'setTimeout 需要函数');
    var id = __timerSeq++;
    var extra = Array.prototype.slice.call(arguments, 2);
    __timers[id] = { fn: fn, args: extra, ms: ms || 0, repeat: false };
    __armTimer(id, ms || 0);
    return id;
  };
  globalThis.clearTimeout = function (id) { delete __timers[id]; };
  globalThis.setInterval = function (fn, ms) {
    if (typeof fn !== 'function') throw __ksErr('invalid-argument', 'setInterval 需要函数');
    var id = __timerSeq++;
    var extra = Array.prototype.slice.call(arguments, 2);
    __timers[id] = { fn: fn, args: extra, ms: ms || 0, repeat: true };
    __armTimer(id, ms || 0);
    return id;
  };
  globalThis.clearInterval = function (id) { delete __timers[id]; };
  globalThis.queueMicrotask = function (cb) { Promise.resolve().then(cb); };

  // ---------- 宿主驱动入口 ----------
  function __serializeError(e) {
    if (e && typeof e === 'object') {
      var code = typeof e.code === 'string' && e.code ? e.code : 'script';
      var out = { code: code, message: String(e.message || e) };
      if (typeof e.stack === 'string') out.stack = e.stack;
      return out;
    }
    return { code: 'script', message: String(e) };
  }

  globalThis.__ks_is_error = function (e) { return !!__serializeError(e); };

  globalThis.__ks_activate_start = function () {
    __ks_activate_done = null;
    __ks_dispose_fn = null;
    try {
      if (typeof globalThis.module !== 'object' || !globalThis.module.exports || typeof globalThis.module.exports.activate !== 'function') {
        throw __ksErr('script', '入口脚本必须导出 module.exports.activate 函数');
      }
      var ret = globalThis.module.exports.activate(host);
      if (typeof ret === 'function') __ks_dispose_fn = ret;
      Promise.resolve(ret).then(function (value) {
        if (typeof value === 'function') __ks_dispose_fn = value;
        __ks_activate_done = JSON.stringify({ ok: true });
      }, function (e) {
        __ks_activate_done = JSON.stringify({ ok: false, error: __serializeError(e) });
      });
    } catch (e) {
      __ks_activate_done = JSON.stringify({ ok: false, error: __serializeError(e) });
    }
  };

  globalThis.__ks_take_activate_result = function () {
    var r = __ks_activate_done;
    if (r === null || r === undefined) return '';
    __ks_activate_done = null;
    return r;
  };

  globalThis.__ks_dump_sources = function () {
    var out = [];
    var ids = Object.keys(__ks_sources);
    for (var i = 0; i < ids.length; i++) {
      var id = ids[i];
      var def = __ks_sources[id];
      var caps = def.capabilities && typeof def.capabilities === 'object' ? def.capabilities : {};
      var capInfo = {};
      var capKeys = Object.keys(caps);
      for (var c = 0; c < capKeys.length; c++) {
        var cap = capKeys[c];
        var obj = caps[cap];
        if (!obj || typeof obj !== 'object') continue;
        var methods = [];
        var constants = {};
        var members = Object.keys(obj);
        for (var m = 0; m < members.length; m++) {
          var name = members[m];
          if (typeof obj[name] === 'function') methods.push(name);
          else if (obj[name] !== undefined) {
            try { constants[name] = __ksToWire(obj[name], []); } catch (e) { constants[name] = null; }
          }
        }
        capInfo[cap] = { methods: methods, constants: constants };
      }
      out.push({ id: id, capabilities: capInfo });
    }
    return JSON.stringify(out);
  };

  var __ks_activeCallId = null;
  globalThis.__ks_invoke_start = function (sourceId, capability, method, argsJson, callId) {
    __ks_result = null;
    __ks_activeCallId = callId;
    function finish(obj) {
      // 旧调用被取消/被新调用覆盖后，迟到的结果不能污染当前调用的结果槽。
      if (callId !== __ks_activeCallId) return;
      try { __ks_result = JSON.stringify(obj); }
      catch (e) { __ks_result = JSON.stringify({ callId: callId, ok: false, error: { code: 'invalid-argument', message: '返回值无法序列化为 JSON' } }); }
    }
    try {
      var def = __ks_sources[sourceId];
      if (!def) throw __ksErr('invalid-argument', '来源未注册：' + sourceId);
      var caps = def.capabilities || {};
      if (!__hasOwn.call(caps, capability)) throw __ksErr('unsupported', '该来源未实现能力 ' + capability);
      var obj = caps[capability];
      if (!obj || typeof obj[method] !== 'function') throw __ksErr('unsupported', '该来源未实现 ' + capability + '.' + method);
      var args = argsJson ? __ksRevive(JSON.parse(argsJson)) : [];
      var out = obj[method].apply(obj, args);
      Promise.resolve(out).then(function (value) {
        finish({ callId: callId, ok: true, value: value === undefined ? null : value });
      }, function (e) {
        finish({ callId: callId, ok: false, error: __serializeError(e) });
      });
    } catch (e) {
      finish({ callId: callId, ok: false, error: __serializeError(e) });
    }
  };

  globalThis.__ks_take_result = function (callId) {
    if (callId !== undefined && callId !== null && callId !== __ks_activeCallId) return '';
    var r = __ks_result;
    if (r === null || r === undefined) return '';
    __ks_result = null;
    return r;
  };

  globalThis.__ks_dispose_start = function () {
    __ks_dispose_done = null;
    var fn = __ks_dispose_fn;
    __ks_dispose_fn = null;
    if (typeof fn !== 'function') {
      __ks_dispose_done = JSON.stringify({ ok: true });
      return;
    }
    try {
      Promise.resolve(fn()).then(function () {
        __ks_dispose_done = JSON.stringify({ ok: true });
      }, function (e) {
        __ks_dispose_done = JSON.stringify({ ok: false, error: __serializeError(e) });
      });
    } catch (e) {
      __ks_dispose_done = JSON.stringify({ ok: false, error: __serializeError(e) });
    }
  };

  globalThis.__ks_take_dispose_result = function () {
    var r = __ks_dispose_done;
    if (r === null || r === undefined) return '';
    __ks_dispose_done = null;
    return r;
  };

  globalThis.module = globalThis.module || { exports: {} };
  globalThis.exports = globalThis.module.exports;
})();
''';
