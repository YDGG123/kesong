'use strict';

/**
 * 第三方账号插件模板：auth@1 + library@1 + mutations@1。
 *
 * 为了在 App 里离线跑通完整流程，这个示例用「模拟二维码」登录：
 * 二维码弹出后宿主第一次轮询返回 scanned，第二次返回 confirmed，
 * 随后「我的」页会出现示例账号、示例歌单、我喜欢，以及可点击的红心。
 *
 * 接真实平台时请替换为：
 *   - createQrLogin / pollQrLogin：调用平台二维码接口（需要 net 权限 + hosts 白名单）
 *   - webLogin：调用 host.ui.openWebSession（需要 ui.web 权限，登录成功只拿到 { url, cookies }）
 *   - library@1 / mutations@1：调用平台云端接口，并把 token 保存到 host.secrets 的声明槽位
 */
module.exports.activate = function (host) {
  const SOURCE_ID = 'acme-account';
  const SECRET_SLOT = 'session';
  const LIKED_STORAGE_KEY = 'acme-demo.liked-ids';
  const DEFAULT_LIKED_IDS = ['acme-demo-song-1', 'acme-demo-song-3'];

  const DEMO_SONGS = [
    {
      id: 'acme-demo-song-1',
      title: '示例歌曲一',
      artists: [{ name: '示例歌手' }],
      album: { name: '示例专辑' },
      durationMs: 205000,
      coverUrl: 'https://example.com/acme/cover-1.jpg',
    },
    {
      id: 'acme-demo-song-2',
      title: '示例歌曲二',
      artists: [{ name: '示例歌手' }],
      album: { name: '示例专辑' },
      durationMs: 188000,
      coverUrl: 'https://example.com/acme/cover-2.jpg',
    },
    {
      id: 'acme-demo-song-3',
      title: '示例歌曲三',
      artists: [{ name: '示例歌手' }],
      album: { name: '示例专辑' },
      durationMs: 236000,
      coverUrl: 'https://example.com/acme/cover-3.jpg',
    },
  ];

  const pendingQr = Object.create(null);

  function cloneJson(value) {
    return JSON.parse(JSON.stringify(value));
  }

  function findSong(song) {
    if (!song || typeof song !== 'object') return null;
    const byId = DEMO_SONGS.find(function (item) { return item.id === song.id; });
    if (byId) return byId;
    const title = String(song.title || '').trim();
    if (!title) return null;
    return DEMO_SONGS.find(function (item) { return item.title === title; }) || null;
  }

  function readLikedIds() {
    const raw = host.storage.get(LIKED_STORAGE_KEY, null);
    if (!Array.isArray(raw)) return DEFAULT_LIKED_IDS.slice();
    return raw.filter(function (id) { return typeof id === 'string'; });
  }

  function writeLikedIds(ids) {
    host.storage.set(LIKED_STORAGE_KEY, ids);
  }

  function likedSongs() {
    const ids = readLikedIds();
    return DEMO_SONGS
      .filter(function (song) { return ids.indexOf(song.id) >= 0; })
      .map(cloneJson);
  }

  async function requireSession() {
    const raw = await host.secrets.get(SECRET_SLOT);
    if (!raw) {
      throw host.sources.error('auth-required', '请先登录示例账号');
    }
    let session;
    try {
      session = JSON.parse(raw);
    } catch (_) {
      throw host.sources.error('auth-required', '登录状态已损坏，请重新登录');
    }
    if (!session || !session.userId) {
      throw host.sources.error('auth-required', '请先登录示例账号');
    }
    return session;
  }

  async function saveSession(session) {
    // 宿主负责保存 session.credentials；插件自己调用云端接口用的会话副本存 host.secrets。
    await host.secrets.set(SECRET_SLOT, JSON.stringify(session));
    return session;
  }

  function buildSession() {
    return {
      userId: 'acme-demo-user',
      nickname: '示例用户',
      avatarUrl: 'https://example.com/acme/avatar.png',
      vipType: 'vip',
      membershipLabel: '示例会员',
      isMember: true,
      expireAtMs: Date.now() + 7 * 24 * 3600 * 1000,
      credentials: { token: 'demo-token-acme' },
    };
  }

  // ---------- auth@1 ----------

  function getLoginMethods() {
    return [{ id: 'demo-qr', kind: 'qr', label: '示例扫码登录' }];
  }

  async function createQrLogin(methodId) {
    const qrId = 'acme-demo-qr-' + Date.now() + '-' + Math.floor(Math.random() * 1000);
    pendingQr[qrId] = { polls: 0 };
    return {
      qrId: qrId,
      qrText: 'acme-demo://login/' + qrId,
      message: '示例二维码：无需扫码，约 4 秒后自动确认',
      pollIntervalMs: 2000,
      expiresInMs: 60000,
    };
  }

  async function pollQrLogin(methodId, qrId) {
    const state = pendingQr[qrId];
    if (!state) return { status: 'expired', message: '二维码已失效，请刷新' };
    state.polls += 1;
    if (state.polls === 1) {
      return { status: 'scanned', message: '已扫码，等待确认' };
    }
    delete pendingQr[qrId];
    const session = await saveSession(buildSession());
    return { status: 'confirmed', session: session };
  }

  async function restoreSession(credentials) {
    if (!credentials || credentials.token !== 'demo-token-acme') return null;
    const session = await saveSession(buildSession());
    return session;
  }

  async function refreshSession(credentials) {
    return restoreSession(credentials);
  }

  async function logout() {
    Object.keys(pendingQr).forEach(function (key) { delete pendingQr[key]; });
    try { await host.secrets.remove(SECRET_SLOT); } catch (_) {}
    // 退出后清掉本插件的本地缓存，避免下个账号看到旧数据。
    host.storage.remove(LIKED_STORAGE_KEY);
  }

  async function cancelLogin() {
    Object.keys(pendingQr).forEach(function (key) { delete pendingQr[key]; });
  }

  // ---------- library@1 ----------

  async function getUserPlaylists() {
    await requireSession();
    const liked = likedSongs();
    return [
      {
        id: 'acme-demo-liked',
        name: '我喜欢',
        coverUrl: 'https://example.com/acme/liked.jpg',
        creator: '示例用户',
        trackCount: liked.length,
        isOwn: true,
        isLiked: true,
      },
      {
        id: 'acme-demo-playlist',
        name: '示例歌单',
        coverUrl: 'https://example.com/acme/playlist.jpg',
        creator: '示例用户',
        trackCount: DEMO_SONGS.length,
        isOwn: true,
        isLiked: false,
      },
    ];
  }

  async function getPlaylistTracks(playlistId, page, pageSize) {
    await requireSession();
    const all = playlistId === 'acme-demo-liked' ? likedSongs() : DEMO_SONGS.map(cloneJson);
    const current = Math.max(1, Number(page) || 1);
    const size = Math.max(1, Math.min(Number(pageSize) || 300, 500));
    const start = (current - 1) * size;
    return {
      items: all.slice(start, start + size),
      total: all.length,
      hasMore: start + size < all.length,
    };
  }

  async function getLikedSongs(page, pageSize) {
    // 「我喜欢」同步的关键方法：没有它宿主拿不到喜欢列表。
    await requireSession();
    const all = likedSongs();
    const current = Math.max(1, Number(page) || 1);
    const size = Math.max(1, Math.min(Number(pageSize) || 300, 500));
    const start = (current - 1) * size;
    return {
      items: all.slice(start, start + size),
      total: all.length,
      hasMore: start + size < all.length,
    };
  }

  // ---------- mutations@1 ----------

  async function likeSong(song, liked) {
    await requireSession();
    const matched = findSong(song);
    if (!matched) {
      // 跨来源歌曲必须按歌名 + 歌手匹配本平台真实歌曲后再写入，不能直接写别的平台 id。
      throw host.sources.error('song-not-found', '未在示例账号中找到这首歌');
    }
    const ids = readLikedIds();
    const has = ids.indexOf(matched.id) >= 0;
    const next = ids.filter(function (id) { return id !== matched.id; });
    if (liked) next.push(matched.id);
    writeLikedIds(next);
    return { changed: has !== !!liked, song: cloneJson(matched) };
  }

  // 必须先同步注册来源，再执行任何异步操作。
  host.sources.register({
    id: SOURCE_ID,
    capabilities: {
      'auth@1': {
        getLoginMethods: getLoginMethods,
        createQrLogin: createQrLogin,
        pollQrLogin: pollQrLogin,
        restoreSession: restoreSession,
        refreshSession: refreshSession,
        logout: logout,
        cancelLogin: cancelLogin,
      },
      'library@1': {
        getUserPlaylists: getUserPlaylists,
        getPlaylistTracks: getPlaylistTracks,
        getLikedSongs: getLikedSongs,
      },
      'mutations@1': {
        likeSong: likeSong,
      },
    },
  });

  return function dispose() {
    Object.keys(pendingQr).forEach(function (key) { delete pendingQr[key]; });
  };
};
