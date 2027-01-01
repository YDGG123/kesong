import 'dart:convert';

/// 注入到洛雪兼容脚本前面的 `lx` 兼容层。
const String kLxShimJs = r'''
(function () {
  'use strict';
  var root = globalThis;
  var state = root.__ks_lx_state = {
    handlers: Object.create(null),
    inited: null,
    updateInfo: null,
    host: null,
    ready: [],
    waiters: []
  };

  function __ksLxErrText(err) {
    if (err === null || err === undefined) return '未知错误';
    if (typeof err === 'string') return err;
    if (err.message) return String(err.message);
    try { return String(err); } catch (e) { return '未知错误'; }
  }

  function __ksLxLog(level, message) {
    try {
      var h = state.host;
      if (h && h.log && typeof h.log[level] === 'function') h.log[level](String(message));
    } catch (e) {}
  }

  // ---------- 字节 / 编码 ----------
  function __ksLxBytesOf(value, enc) {
    if (value instanceof Uint8Array) return new Uint8Array(value);
    if (value instanceof ArrayBuffer) return new Uint8Array(value);
    if (ArrayBuffer.isView(value)) {
      return new Uint8Array(value.buffer, value.byteOffset, value.byteLength);
    }
    var text = value === null || value === undefined ? '' : String(value);
    var e = String(enc || 'utf8').toLowerCase();
    if (e === 'hex') {
      var hex = text.replace(/\s+/g, '');
      if (hex.length % 2 !== 0) hex = '0' + hex;
      var out = new Uint8Array(hex.length >> 1);
      for (var i = 0; i < out.length; i++) out[i] = parseInt(hex.substr(i * 2, 2), 16) || 0;
      return out;
    }
    if (e === 'base64') return __ksLxB64ToBytes(text);
    if (e === 'latin1' || e === 'binary') {
      var bin = new Uint8Array(text.length);
      for (var j = 0; j < text.length; j++) bin[j] = text.charCodeAt(j) & 0xff;
      return bin;
    }
    return new TextEncoder().encode(text);
  }

  function __ksLxBytesToB64(bytes) {
    var s = '';
    for (var i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
    return btoa(s);
  }

  function __ksLxB64ToBytes(text) {
    var bin = atob(String(text || '').replace(/\s+/g, ''));
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
    return out;
  }

  function __ksLxBytesToHex(bytes) {
    var out = '';
    for (var i = 0; i < bytes.length; i++) out += (bytes[i] < 16 ? '0' : '') + bytes[i].toString(16);
    return out;
  }

  function __ksLxBufToString(bytes, enc) {
    var e = String(enc || 'utf8').toLowerCase();
    if (e === 'hex') return __ksLxBytesToHex(bytes);
    if (e === 'base64') return __ksLxBytesToB64(bytes);
    return new TextDecoder().decode(bytes);
  }

  function __ksLxMakeBuffer(value) {
    var buf = value instanceof Uint8Array ? value : __ksLxBytesOf(value || '', 'utf8');
    try {
      buf.toString = function (enc) { return __ksLxBufToString(buf, enc || 'utf8'); };
    } catch (e) {}
    return buf;
  }

  // ---------- 纯 JS MD5（utils.crypto.md5 需要同步返回） ----------
  var __ksLxMd5Shift = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
  ];
  var __ksLxMd5K = (function () {
    var table = new Uint32Array(64);
    for (var i = 0; i < 64; i++) table[i] = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296);
    return table;
  })();

  function __ksLxMd5Bytes(input) {
    var bytes = input instanceof Uint8Array ? input : __ksLxBytesOf(input, 'utf8');
    var len = bytes.length;
    var padLen = (((len + 8) >> 6) + 1) << 6;
    var pad = new Uint8Array(padLen);
    pad.set(bytes);
    pad[len] = 0x80;
    var bits = len * 8;
    for (var b = 0; b < 8; b++) pad[padLen - 8 + b] = Math.floor(bits / Math.pow(256, b)) & 0xff;
    var a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;
    var M = new Uint32Array(16);
    for (var offset = 0; offset < padLen; offset += 64) {
      for (var k = 0; k < 16; k++) {
        var j = offset + k * 4;
        M[k] = (pad[j] | (pad[j + 1] << 8) | (pad[j + 2] << 16) | (pad[j + 3] << 24)) >>> 0;
      }
      var A = a0, B = b0, C = c0, D = d0;
      for (var i = 0; i < 64; i++) {
        var F, g;
        if (i < 16) { F = (B & C) | (~B & D); g = i; }
        else if (i < 32) { F = (D & B) | (~D & C); g = (5 * i + 1) % 16; }
        else if (i < 48) { F = B ^ C ^ D; g = (3 * i + 5) % 16; }
        else { F = C ^ (B | ~D); g = (7 * i) % 16; }
        F = (F + A + __ksLxMd5K[i] + M[g]) >>> 0;
        A = D; D = C; C = B;
        var shift = __ksLxMd5Shift[i];
        B = (B + ((F << shift) | (F >>> (32 - shift)))) >>> 0;
      }
      a0 = (a0 + A) >>> 0;
      b0 = (b0 + B) >>> 0;
      c0 = (c0 + C) >>> 0;
      d0 = (d0 + D) >>> 0;
    }
    function wordHex(x) {
      var out = '';
      for (var n = 0; n < 4; n++) {
        var v = (x >>> (n * 8)) & 0xff;
        out += (v < 16 ? '0' : '') + v.toString(16);
      }
      return out;
    }
    return wordHex(a0) + wordHex(b0) + wordHex(c0) + wordHex(d0);
  }

  var __ksLxRngState = (Date.now() ^ Math.floor(Math.random() * 0xffffffff)) >>> 0;
  function __ksLxRandomByte() {
    var x = __ksLxRngState;
    x ^= x << 13; x >>>= 0;
    x ^= x >>> 17;
    x ^= x << 5; x >>>= 0;
    __ksLxRngState = x;
    return x & 0xff;
  }

  var __ksLxCrypto = {
    md5: function (input) { return __ksLxMd5Bytes(typeof input === 'string' ? input : __ksLxBytesOf(input, 'utf8')); },
    randomBytes: function (n) {
      var size = Math.max(0, Number(n) | 0);
      var out = new Uint8Array(size);
      for (var i = 0; i < size; i++) out[i] = __ksLxRandomByte();
      return __ksLxMakeBuffer(out);
    },
    rndStr: function (len) {
      var size = Math.max(0, Number(len) | 0);
      var chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
      var out = '';
      for (var i = 0; i < size; i++) out += chars.charAt(__ksLxRandomByte() % chars.length);
      return out;
    },
    base64Encode: function (data) { return __ksLxBytesToB64(__ksLxBytesOf(data, 'utf8')); },
    base64Decode: function (text) { return __ksLxMakeBuffer(__ksLxB64ToBytes(String(text || ''))); },
    aesEncrypt: function () { throw new Error('洛雪兼容层暂不支持 utils.crypto.aesEncrypt'); },
    aesDecrypt: function () { throw new Error('洛雪兼容层暂不支持 utils.crypto.aesDecrypt'); },
    rsaEncrypt: function () { throw new Error('洛雪兼容层暂不支持 utils.crypto.rsaEncrypt'); }
  };

  // ---------- lx.request ----------
  function __ksLxRequest(url, options, callback) {
    if (typeof options === 'function') { callback = options; options = {}; }
    options = options && typeof options === 'object' ? options : {};
    if (typeof callback !== 'function') callback = function () {};
    var cancelled = false;
    var called = false;
    function done(err, response, body) {
      if (cancelled || called) return;
      called = true;
      try { callback(err, response, body); } catch (e) {
        __ksLxLog('error', 'lx.request 回调出错：' + __ksLxErrText(e));
      }
    }
    function run() {
      if (cancelled) return;
      var host = state.host;
      if (!host || !host.lx) { done(new Error('洛雪脚本尚未完成初始化')); return; }
      var opts = {};
      if (options.method) opts.method = String(options.method).toUpperCase();
      if (options.headers && typeof options.headers === 'object') opts.headers = options.headers;
      if (options.body !== undefined && options.body !== null) opts.body = options.body;
      if (options.form && typeof options.form === 'object') opts.form = options.form;
      if (options.json !== undefined && options.json !== null) opts.json = options.json;
      if (typeof options.timeout === 'number' && options.timeout > 0) opts.timeout = options.timeout;
      if (options.redirect) opts.redirect = String(options.redirect);
      host.lx.fetch(String(url), opts).then(function (raw) {
        if (cancelled) return;
        var bytes = raw && raw.body instanceof Uint8Array ? raw.body : new Uint8Array(0);
        var headers = raw && raw.headers && typeof raw.headers === 'object' ? raw.headers : {};
        var wantBuffer = String(options.responseType || '').toLowerCase() === 'arraybuffer';
        var body = wantBuffer ? bytes : new TextDecoder().decode(bytes);
        var status = raw ? raw.status : 0;
        var response = {
          statusCode: status,
          status: status,
          headers: headers,
          body: body,
          bytes: bytes,
          url: raw && raw.url ? raw.url : String(url)
        };
        done(null, response, body);
      }, function (err) {
        if (cancelled) return;
        var e = err instanceof Error ? err : new Error(__ksLxErrText(err));
        try { if (err && err.code) e.code = err.code; } catch (_) {}
        done(e, null, null);
      });
    }
    if (state.host) run(); else state.ready.push(run);
    return function cancel() { cancelled = true; };
  }

  // ---------- 全局 lx 对象 ----------
  root.lx = {
    EVENT_NAMES: { request: 'request', inited: 'inited', updateInfo: 'updateInfo' },
    on: function (event, handler) {
      if (typeof event === 'string' && typeof handler === 'function') state.handlers[event] = handler;
    },
    send: function (event, data) {
      if (event === 'inited') {
        state.inited = data || null;
        var waiters = state.waiters.splice(0);
        for (var i = 0; i < waiters.length; i++) { try { waiters[i](); } catch (e) {} }
      } else if (event === 'updateInfo') {
        state.updateInfo = data || null;
      }
    },
    request: __ksLxRequest,
    utils: {
      crypto: __ksLxCrypto,
      buffer: {
        from: function (data, enc) { return __ksLxMakeBuffer(__ksLxBytesOf(data, enc)); },
        bufToString: function (buf, enc) { return __ksLxBufToString(__ksLxBytesOf(buf, 'utf8'), enc); }
      },
      zlib: {
        inflate: function () { throw new Error('洛雪兼容层暂不支持 utils.zlib.inflate'); },
        deflate: function () { throw new Error('洛雪兼容层暂不支持 utils.zlib.deflate'); }
      }
    }
  };

  // ---------- 宿主绑定 / 播放桥接 ----------
  function __ksLxBind(host) {
    state.host = host;
    var pending = state.ready.splice(0);
    for (var i = 0; i < pending.length; i++) {
      try { pending[i](); } catch (e) {}
    }
  }

  function __ksLxWaitInited(ms) {
    if (state.inited) return Promise.resolve();
    return new Promise(function (resolve) {
      var done = false;
      function finish() {
        if (done) return;
        done = true;
        resolve();
      }
      state.waiters.push(finish);
      setTimeout(finish, ms);
    });
  }

  function __ksLxFormatOf(url, raw) {
    var fmt = String(raw || '').trim().toLowerCase().replace(/^\./, '');
    if (/^[a-z0-9]{2,8}$/.test(fmt)) return fmt;
    var clean = String(url || '').split('#')[0].split('?')[0];
    var m = clean.match(/\.([a-z0-9]{2,5})$/i);
    return m ? m[1].toLowerCase() : 'mp3';
  }

  function __ksLxIsEncryptedFormatName(fmt) {
    if (!fmt) return false;
    if (fmt.indexOf('mgg') === 0 || fmt.indexOf('mflac') === 0 || fmt.indexOf('qmc') === 0) return true;
    return ['ncm', 'kgm', 'kgma', 'vpr', 'kwm', 'xm', 'mg3d', 'mmp3', 'bkcmp3', 'bkcflac', 'tm0', 'tm2', 'tm3', 'tm6', 'ofl_en'].indexOf(fmt) >= 0;
  }

  // 返回命中的加密格式名；空串表示不是已知加密格式。与宿主 audio_format_guard.dart 保持一致。
  function __ksLxEncryptedFormat(url, raw) {
    var fmt = String(raw || '').trim().toLowerCase().replace(/^\./, '');
    if (__ksLxIsEncryptedFormatName(fmt)) return fmt;
    var clean = String(url || '').split('#')[0].split('?')[0].toLowerCase();
    var seg = clean.substring(clean.lastIndexOf('/') + 1);
    var dot = seg.lastIndexOf('.');
    var ext = dot >= 0 ? seg.substring(dot + 1) : '';
    return __ksLxIsEncryptedFormatName(ext) ? ext : '';
  }

  function __ksLxMusicInfo(song, item) {
    song = song && typeof song === 'object' ? song : {};
    item = item && typeof item === 'object' ? item : {};
    var artists = Array.isArray(song.artists)
      ? song.artists.map(function (a) { return a && a.name ? String(a.name) : (a ? String(a) : ''); }).filter(Boolean)
      : [];
    var singer = song.artist ? String(song.artist) : artists.join('、');
    var album = song.album && typeof song.album === 'object' && song.album.name ? String(song.album.name) : (typeof song.album === 'string' ? song.album : '');
    var ms = Number(song.durationMs) || 0;
    var seconds = Math.max(0, Math.round(ms / 1000));
    var mm = Math.floor(seconds / 60);
    var ss = seconds % 60;
    var interval = mm + ':' + (ss < 10 ? '0' : '') + ss;
    var id = song.id === null || song.id === undefined ? '' : String(song.id);
    var platform = item.platform ? String(item.platform) : '';
    // 表驱动：宿主平台适配器在 item 里给出该平台 musicInfo 的标识字段与 _types 规则，
    // 不再在这里写死 tx/kg/kw；未提供配置的旧配置按 source 为空兼容。
    var idFields = Array.isArray(item.musicInfoIdFields)
      ? item.musicInfoIdFields.map(function (f) { return String(f || ''); }).filter(Boolean)
      : [];
    var typesHash = item.musicInfoTypesHash === true;

    // 字段语义对齐洛雪规范：
    // - 每个平台只填写适配表声明的标识字段（如酷狗 hash、QQ songmid/strMediaMid、酷我 rid/musicrid，
    //   网易云 songmid/mid/songId），其它平台字段保持空串，避免跨平台匹配因字段串台失败；
    // - source 填洛雪平台号（tx/kg/kw/wy）而非可颂源 id；
    // - types 给出声明音质列表；_types 只在适配表标记 typesHash 的平台（酷狗）128K 填 hash。
    var declared = [];
    var rawQualities = Array.isArray(item.sourceQualities) && item.sourceQualities.length
      ? item.sourceQualities : item.qualities;
    if (Array.isArray(rawQualities)) {
      for (var i = 0; i < rawQualities.length; i++) {
        var q = String(rawQualities[i] || '').trim();
        if (!q) continue;
        var mapped = q === 'standard' ? '128k' : (q === 'high' ? '320k' : (q === 'lossless' ? 'flac' : q));
        if (declared.indexOf(mapped) < 0) declared.push(mapped);
      }
    }
    if (!declared.length) declared = ['128k', '320k'];
    var types = [];
    var typesMap = {};
    for (var k = 0; k < declared.length; k++) {
      types.push({ type: declared[k], size: '' });
      typesMap[declared[k]] = { size: '' };
    }
    if (typesHash && id) {
      if (!typesMap['128k']) {
        types.push({ type: '128k', size: '' });
        typesMap['128k'] = { hash: id, size: '' };
      } else {
        typesMap['128k'].hash = id;
      }
    }

    var info = {
      name: String(song.title || song.name || ''),
      singer: String(singer || ''),
      artist: String(singer || ''),
      album: album,
      albumName: album,
      interval: interval,
      songmid: '',
      songId: id,
      id: id,
      mid: '',
      hash: '',
      rid: '',
      musicrid: '',
      strMediaMid: '',
      trackId: id,
      albumId: String(song.albumId || ''),
      types: types,
      _types: typesMap,
      source: platform || (song.source ? String(song.source) : '')
    };
    for (var fi = 0; fi < idFields.length; fi++) {
      var field = idFields[fi];
      var value = song[field] === null || song[field] === undefined
        ? ''
        : String(song[field]);
      info[field] = value || id;
    }
    return info;
  }

  function __ksLxTargetRank(pref) {
    if (pref === 'lossless') return 3;
    if (pref === 'standard') return 1;
    return 2;
  }

  function __ksLxWithTimeout(promise, ms, label) {
    if (!(ms > 0)) return promise;
    return new Promise(function (resolve, reject) {
      var timer = setTimeout(function () { reject(new Error(label || '操作超时')); }, ms);
      Promise.resolve(promise).then(
        function (v) { clearTimeout(timer); resolve(v); },
        function (e) { clearTimeout(timer); reject(e); }
      );
    });
  }

  // 取链策略（M73）：不再「见到第一个合法 URL 就收工」。
  // 按候选顺序逐个请脚本取链 → lx.probeUrl 实测真实码率与格式魔数：
  // - 实测达到当前偏好目标立即返回（附 bitrateVerified，宿主不重复探测）；
  // - 没达到偏好先留作最佳兜底，继续试队列下一档（解决 high 先试 128K、或接口把 128K 冒充 320K 就停的问题）；
  // - 队列耗尽或总预算用尽仍未达标，返回已验证的最好候选。
  // 取链策略（M73 + M77 错峰并发）：
  // - 按偏好候选顺序取链 → lx.probeUrl 实测真实码率与魔数，达到偏好立即返回；
  // - 首选档慢未出结果时按缩放错峰间隔并发补下一档（最多同时 2 档），避免 flac 卡满超时饿死 320k/128k 预算；
  // - 前档快速失败且手里无可播候选时立即补下一档；已有 best 后只向上补更高档，并给有限宽限等高分，到点先交付。
  async function __ksLxResolve(item, song, preference) {
    item = item || {};
    var handler = state.handlers['request'];
    if (typeof handler !== 'function') throw new Error('洛雪脚本没有注册取流处理器');
    var host = state.host;
    var pref = preference === 'high' || preference === 'standard' || preference === 'lossless'
      ? preference : 'high';
    var candidatesMap = item.candidates || {};
    var queue = candidatesMap[pref] || candidatesMap.high || candidatesMap.standard || [];
    if (!Array.isArray(queue) || !queue.length) throw new Error('洛雪脚本没有可用音质');

    var startedAt = Date.now();
    var totalBudgetMs = Math.max(1500, Number(item.deadlineMs) || 15000);
    var deadlineAt = startedAt + totalBudgetMs;
    var musicInfo = __ksLxMusicInfo(song, item);
    var seconds = Math.max(0, (Number(song && song.durationMs) || 0) / 1000);
    var targetRank = __ksLxTargetRank(pref);
    var canProbe = !!(host && host.lx && typeof host.lx.probeUrl === 'function');
    var errors = [];
    var pool = [];
    var targetHit = null;
    var cancelErr = null;
    var closed = false;

    var staggerMs = Math.min(3500, Math.max(1000, Math.floor(totalBudgetMs * 0.35)));
    var bestCapMs = Math.min(4500, Math.max(1200, Math.floor(totalBudgetMs * 0.32)));
    var bestTailMs = Math.min(2000, bestCapMs);
    var maxConcurrent = 2;

    var startedFlags = [];
    var runningFlags = [];
    for (var fi = 0; fi < queue.length; fi++) { startedFlags.push(false); runningFlags.push(false); }
    var activeTasks = 0;
    var launchedCount = 0;
    var lastLaunchAt = 0;
    var lastBestScore = -1;
    var bestFirstAt = 0;
    var bestImproveAt = 0;
    var wakeFn = null;

    function pack(candidate) {
      var out = {
        url: candidate.url,
        format: candidate.format,
        quality: candidate.quality,
        partial: candidate.partial === true
      };
      if (candidate.bitrate !== null && candidate.bitrate !== undefined && candidate.bitrate > 0) {
        out.bitrate = candidate.bitrate;
      }
      if (candidate.verifiedBitrate === true) out.bitrateVerified = true;
      return out;
    }
    function summaryError() {
      if (!errors.length) return new Error('洛雪脚本未返回可用播放地址');
      var uniqErrors = [];
      for (var ei = 0; ei < errors.length; ei++) {
        if (uniqErrors.indexOf(errors[ei]) < 0) uniqErrors.push(errors[ei]);
        if (uniqErrors.length >= 4) break;
      }
      var summary = uniqErrors.join('；');
      if (summary.length > 300) summary = summary.slice(0, 298) + '…';
      return new Error(summary);
    }
    function currentBest() {
      var best = null;
      for (var i = 0; i < pool.length; i++) {
        if (!best || pool[i].score > best.score) best = pool[i];
      }
      return best;
    }
    function firstUnstarted() {
      for (var i = 0; i < queue.length; i++) if (!startedFlags[i]) return i;
      return -1;
    }
    function sleepWake(ms) {
      return new Promise(function (r) {
        var done = false;
        var t = setTimeout(function () {
          if (done) return;
          done = true;
          if (wakeFn === wake) wakeFn = null;
          r();
        }, Math.max(20, ms));
        function wake() {
          if (done) return;
          done = true;
          clearTimeout(t);
          r();
        }
        wakeFn = wake;
      });
    }
    function notify() {
      if (wakeFn) {
        var w = wakeFn;
        wakeFn = null;
        w();
      }
    }

    async function runQuality(q) {
      var remaining = deadlineAt - Date.now();
      if (remaining < 400) return;
      var sliceMs = Math.max(800, Math.min(9000, remaining - 250));
      var raw;
      try {
        raw = await __ksLxWithTimeout(Promise.resolve().then(function () {
          return handler({
            source: item.platform,
            action: 'musicUrl',
            info: { type: q, musicInfo: musicInfo }
          });
        }), sliceMs, '洛雪音质 ' + q + ' 取流超时');
      } catch (handlerErr) {
        if (closed) return;
        var hMsg = __ksLxErrText(handlerErr);
        if (hMsg.indexOf('请求已取消') >= 0) { cancelErr = handlerErr; return; }
        errors.push(hMsg.indexOf(q) >= 0 ? hMsg : '音质 ' + q + '：' + hMsg);
        __ksLxLog('warn', '洛雪音质 ' + q + ' 取流失败：' + hMsg.slice(0, 200));
        return;
      }
      if (closed) return;

      var picked = typeof raw === 'string' ? raw : (raw && typeof raw.url === 'string' ? raw.url : '');
      picked = String(picked || '').trim();
      var ekey = raw && typeof raw === 'object' && typeof raw.ekey === 'string' ? raw.ekey.trim() : '';
      var rawFormat = raw && typeof raw === 'object' && typeof raw.format === 'string' ? raw.format : '';
      if (ekey || !/^https?:\/\//i.test(picked)) {
        errors.push('音质 ' + q + ' 返回链接无效或需要加密参数');
        return;
      }
      if (!host || !host.lx || typeof host.lx.checkUrl !== 'function') {
        cancelErr = new Error('洛雪兼容网络通道不可用');
        return;
      }
      var allowed = false;
      try { allowed = await host.lx.checkUrl(picked); } catch (_) { allowed = false; }
      if (closed) return;
      if (!allowed) {
        errors.push('音质 ' + q + ' 链接未通过公网校验');
        return;
      }

      var urlFormat = __ksLxFormatOf(picked, rawFormat);
      var encryptedFmt = __ksLxEncryptedFormat(picked, rawFormat || urlFormat);
      if (encryptedFmt) {
        errors.push('音质 ' + q + ' 返回加密格式 ' + encryptedFmt + '，无法直接播放');
        __ksLxLog('warn', '洛雪音质 ' + q + ' 返回加密格式 ' + encryptedFmt + '，无法直接播放，已跳过');
        return;
      }
      var tier = (item.tierOfQuality && item.tierOfQuality[q]) || 'high';
      if (!canProbe) {
        var unprobed = { url: picked, format: urlFormat, quality: tier, partial: false };
        if (closed) return;
        targetHit = unprobed;
        return;
      }

      var probeTimeoutMs = Math.max(800, Math.min(3000, deadlineAt - Date.now()));
      var probe = null;
      try {
        probe = await host.lx.probeUrl(picked, {
          seconds: seconds,
          timeoutMs: probeTimeoutMs,
          format: urlFormat
        });
      } catch (probeErr) {
        if (closed) return;
        var pMsg = __ksLxErrText(probeErr);
        if (pMsg.indexOf('请求已取消') >= 0) { cancelErr = probeErr; return; }
        errors.push('音质 ' + q + ' 探测受限：' + pMsg.slice(0, 160));
        return;
      }
      if (closed) return;
      if (!probe || typeof probe !== 'object') {
        errors.push('音质 ' + q + ' 探测无返回');
        return;
      }

      var fmt = probe.format && typeof probe.format === 'string' && probe.format ? probe.format : urlFormat;
      var isFlac = probe.isFlac === true || fmt === 'flac';
      if (probe.encrypted === true) {
        errors.push('音质 ' + q + ' 返回加密格式，无法直接播放');
        __ksLxLog('warn', '洛雪音质 ' + q + ' 返回加密格式，无法直接播放，已跳过');
        return;
      }
      if (probe.playable !== true) {
        if (probe.reachable === false) {
          pool.push({
            url: picked, format: fmt, quality: tier, score: 5,
            partial: false, bitrate: null, verifiedBitrate: false
          });
        } else {
          errors.push('音质 ' + q + ' 链接探测不可播（HTTP ' + probe.status + '）');
        }
        return;
      }

      var bitrate = typeof probe.bitrate === 'number' && probe.bitrate > 0 ? probe.bitrate : null;
      var partial = probe.partial === true;
      var score;
      if (partial) {
        score = 1;
      } else if (isFlac || (bitrate !== null && bitrate >= 700000)) {
        score = 30 + (bitrate || 700000) / 10000000;
      } else if (bitrate !== null && bitrate >= 192000) {
        score = 20 + bitrate / 10000000;
      } else if (bitrate !== null) {
        score = 10 + bitrate / 1000000;
      } else {
        score = 15;
      }
      var actualTier = (isFlac || (bitrate !== null && bitrate >= 700000))
        ? 'lossless' : (bitrate !== null && bitrate >= 192000 ? 'high' : 'standard');
      var metTarget = false;
      if (!partial) {
        if (targetRank === 3) {
          metTarget = isFlac || (bitrate !== null && bitrate >= 700000);
        } else if (targetRank === 2) {
          metTarget = isFlac || (bitrate !== null && bitrate >= 192000);
        } else {
          metTarget = bitrate !== null && bitrate >= 96000;
        }
      }
      var candidate = {
        url: picked,
        format: fmt,
        quality: actualTier,
        bitrate: bitrate,
        partial: partial,
        score: score,
        verifiedBitrate: bitrate !== null
      };
      if (metTarget) targetHit = candidate;
      else pool.push(candidate);
    }

    function startOne(qi) {
      startedFlags[qi] = true;
      runningFlags[qi] = true;
      launchedCount++;
      activeTasks++;
      lastLaunchAt = Date.now();
      runQuality(queue[qi]).then(function () {
        runningFlags[qi] = false;
        activeTasks--;
        notify();
      }, function (err) {
        runningFlags[qi] = false;
        activeTasks--;
        if (!cancelErr) cancelErr = err || new Error('洛雪取流异常');
        notify();
      });
    }

    while (true) {
      if (cancelErr) { closed = true; throw cancelErr; }
      if (targetHit) { closed = true; return pack(targetHit); }
      var now = Date.now();
      if (now >= deadlineAt) {
        closed = true;
        var expiredBest = currentBest();
        if (expiredBest) return pack(expiredBest);
        throw summaryError();
      }

      var best = currentBest();
      if (best) {
        if (bestFirstAt === 0) { bestFirstAt = now; bestImproveAt = now; }
        if (best.score > lastBestScore) { lastBestScore = best.score; bestImproveAt = now; }
      } else {
        lastBestScore = -1;
      }

      // 启动下一轮档位：首档立即；无候选前档全败立即补；慢档并发按错峰间隔补；有 best 只向上补更高档。
      while (activeTasks < maxConcurrent) {
        var nextIdx = firstUnstarted();
        if (nextIdx < 0) break;
        var canStart = launchedCount === 0 ||
          activeTasks === 0 ||
          (now - lastLaunchAt >= staggerMs);
        if (!canStart) break;
        startOne(nextIdx);
        best = currentBest();
      }

      // 收尾/提前交付判断：所有档位都已跑完时立即交当前最好结果或汇总错误。
      var unstarted = firstUnstarted();
      if (unstarted < 0 && activeTasks === 0) {
        closed = true;
        if (best) return pack(best);
        throw summaryError();
      }

      // 已有 best 时：若没有更高分候选可能再回来，立刻交付不空等；否则受宽限截止约束。
      var bestDeadline = 0;
      if (best) {
        bestDeadline = Math.min(bestFirstAt + bestCapMs, bestImproveAt + bestTailMs);
        if (now >= bestDeadline) {
          closed = true;
          return pack(best);
        }
      }

      var sleepMs = Math.min(300, Math.max(30, deadlineAt - now));
      if (bestDeadline > 0) sleepMs = Math.min(sleepMs, Math.max(30, bestDeadline - now));
      await sleepWake(sleepMs);
    }
  }

  function __ksLxStartPlugin(host) {
    if (state.inited && state.inited.status === false) {
      throw new Error(state.inited.message ? String(state.inited.message) : '洛雪脚本初始化失败');
    }
    __ksLxBind(host);
    var cfg = root.__KS_LX_CONFIG || { sources: [] };
    var sources = Array.isArray(cfg.sources) ? cfg.sources : [];
    if (!sources.length) return;
    // 一个洛雪脚本只注册一个来源/解析器，内部按歌曲平台分发到对应的平台配置；
    // 对齐洛雪官方「一个脚本声明多个平台源、由 request 的 source 分发」的模型。
    var first = sources[0] || {};
    var foreignSources = [];
    var qualities = [];
    var totalTimeout = 0;
    function pushUnique(list, value) {
      if (value === null || value === undefined) return;
      var text = String(value || '').trim();
      if (text && list.indexOf(text) < 0) list.push(text);
    }
    for (var i = 0; i < sources.length; i++) {
      var item = sources[i] || {};
      if (Array.isArray(item.foreignSources)) {
        for (var fi = 0; fi < item.foreignSources.length; fi++) pushUnique(foreignSources, item.foreignSources[fi]);
      }
      if (Array.isArray(item.qualities)) {
        for (var qi = 0; qi < item.qualities.length; qi++) pushUnique(qualities, item.qualities[qi]);
      }
      var itemTimeout = Number(item.timeoutMs) || 16000;
      if (itemTimeout > totalTimeout) totalTimeout = itemTimeout;
    }
    function findPlatformItem(song) {
      var source = song && song.source !== null && song.source !== undefined ? String(song.source) : '';
      for (var i = 0; i < sources.length; i++) {
        var item = sources[i] || {};
        if (Array.isArray(item.foreignSources) && item.foreignSources.indexOf(source) >= 0) return item;
      }
      for (var j = 0; j < sources.length; j++) {
        var byPlatform = sources[j] || {};
        if (String(byPlatform.platform || '') === source) return byPlatform;
      }
      if (sources.length === 1) return sources[0];
      return null;
    }
    var cap = {
      qualities: qualities.length ? qualities : ['standard', 'high'],
      foreignSongs: true,
      dynamicQuality: true,
      timeoutMs: totalTimeout || 16000,
      getAudioSource: function (song, preference) {
        var item = findPlatformItem(song);
        if (!item) {
          var source = song && song.source !== null && song.source !== undefined ? String(song.source) : '未知';
          return Promise.reject(new Error('当前洛雪脚本不支持该平台来源：' + source));
        }
        return __ksLxResolve(item, song, preference);
      }
    };
    if (foreignSources.length) cap.foreignSources = foreignSources;
    host.sources.register({ id: first.id, capabilities: { 'playback.audio@1': cap } });
  }

  function __ksLxStartProbe(host) {
    __ksLxBind(host);
    return __ksLxWaitInited(2500).then(function () {
      host.sources.register({
        id: 'lx-probe',
        capabilities: {
          'playback.audio@1': {
            probe: JSON.stringify({ inited: state.inited || null })
          }
        }
      });
    });
  }

  root.__ks_lx_start_plugin = __ksLxStartPlugin;
  root.__ks_lx_start_probe = __ksLxStartProbe;
})();
''';

/// 洛雪插件入口里配置行、原脚本与激活入口的稳定边界，供升级后重建运行时配置。
const String kLxRuntimeConfigPrefix = 'globalThis.__KS_LX_CONFIG = ';
const String kLxRuntimeModuleStart =
    ';globalThis.module = globalThis.module || { exports: {} };\n';
const String kLxRuntimeActivateSuffix =
    '\n;globalThis.module.exports.activate = function (host) {\n'
    '  globalThis.__ks_lx_start_plugin(host);\n'
    '};\n';

/// 生成可直接写入 `index.js` 的洛雪兼容插件入口。
String buildLxRuntimeCode({
  required String scriptCode,
  required List<Map<String, Object?>> configSources,
}) {
  final configJson = jsonEncode(<String, Object?>{'sources': configSources});
  final buffer = StringBuffer()
    ..writeln('$kLxRuntimeConfigPrefix$configJson;')
    ..writeln(kLxShimJs)
    ..write(kLxRuntimeModuleStart)
    ..write(scriptCode)
    ..write(kLxRuntimeActivateSuffix);
  return buffer.toString();
}

/// 生成无网络探测用的入口脚本：执行脚本并等待 `send(inited, ...)`，把结果放进
String buildLxProbeCode(String scriptCode) {
  final buffer = StringBuffer()
    ..writeln('globalThis.__KS_LX_PROBE = true;')
    ..writeln(kLxShimJs)
    ..writeln(';globalThis.module = globalThis.module || { exports: {} };')
    ..writeln(scriptCode)
    ..writeln('\n;globalThis.module.exports.activate = function (host) {')
    ..writeln('  return globalThis.__ks_lx_start_probe(host);')
    ..writeln('};');
  return buffer.toString();
}
