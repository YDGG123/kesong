'use strict';

/**
 * 评论插件模板：comments@1（读写全量演示）+ 最小 search / playback 入口。
 *
 * 评论数据是本地内存演示，方便不接网络也能在 App 里点开评论弹层体验：
 *   最热/最新切换、展开回复、发表评论、回复某条评论、点赞、删除。
 * 接真实平台时，把各方法改成 host.net.fetch 请求平台接口，并按平台结果映射 DTO；
 * 记得在 plugin.json 里加 "net" 权限和实际 hosts 白名单。
 */
module.exports.activate = function (host) {
  const SOURCE_ID = 'acme-comments';
  const startAt = Date.now() - 3600 * 1000;
  let sequence = 100;

  const songs = [
    makeSong(1),
    makeSong(2),
    makeSong(3),
  ];

  function makeSong(index) {
    return {
      id: 'acme-cmt-song-' + index,
      title: '评论示例歌曲 ' + index,
      artists: [{ name: '示例歌手' }],
      album: { name: '示例专辑' },
      durationMs: 200000,
      coverUrl: 'https://example.com/acme/comments-cover-' + index + '.jpg',
    };
  }

  function cloneJson(value) {
    return JSON.parse(JSON.stringify(value));
  }

  // key 为歌曲 id；真实实现应改为按平台歌曲 id 拉取并分页，不要用无限内存数组。
  const store = Object.create(null);

  function getStore(song) {
    const key = String((song && song.id) || 'unknown');
    if (!store[key]) {
      store[key] = {
        comments: [
          {
            id: 'c-1',
            content: '示例评论：这首歌的副歌真好听。',
            user: { id: 'u-1', nickname: '示例听众', avatarUrl: 'https://example.com/acme/user-1.png' },
            createdAtMs: startAt,
            likedCount: 12,
            liked: false,
            replyCount: 2,
            canDelete: false,
          },
          {
            id: 'c-2',
            content: '示例评论：适合晚上戴上耳机听。',
            user: { id: 'u-2', nickname: '夜猫子' },
            createdAtMs: startAt + 60 * 1000,
            likedCount: 5,
            liked: false,
            replyCount: 0,
            canDelete: false,
          },
        ],
        replies: {
          'c-1': [
            {
              id: 'r-1',
              content: '回复：同感，尤其是第二段。',
              user: { id: 'u-1', nickname: '示例听众' },
              createdAtMs: startAt + 30 * 1000,
              likedCount: 3,
              liked: false,
              canDelete: false,
            },
            {
              id: 'r-2',
              content: '回复：已加入歌单。',
              user: { id: 'u-3', nickname: '路人甲' },
              createdAtMs: startAt + 45 * 1000,
              likedCount: 1,
              liked: false,
              replyTo: { commentId: 'r-1', nickname: '示例听众', content: '同感，尤其是第二段。' },
              canDelete: false,
            },
          ],
        },
      };
      // 同步 replyCount，避免示例数据里手写数量和实际回复数不一致。
      store[key].comments.forEach(function (c) {
        c.replyCount = (store[key].replies[c.id] || []).length;
      });
    }
    return store[key];
  }

  function parseCursor(cursor) {
    const n = parseInt(String(cursor || '0'), 10);
    return Number.isFinite(n) && n > 0 ? n : 0;
  }

  function paginate(items, cursor, limit) {
    const offset = parseCursor(cursor);
    const size = Math.max(1, Math.min(Number(limit) || 20, 50));
    const slice = items.slice(offset, offset + size).map(cloneJson);
    const next = offset + size < items.length ? String(offset + size) : '';
    return { items: slice, nextCursor: next, hasMore: !!next, total: items.length };
  }

  function findComment(album, commentId) {
    const id = String(commentId);
    const main = album.comments.find(function (c) { return c.id === id; });
    if (main) return { list: album.comments, item: main };
    const keys = Object.keys(album.replies);
    for (let i = 0; i < keys.length; i++) {
      const list = album.replies[keys[i]];
      const item = list.find(function (r) { return r.id === id; });
      if (item) return { list: list, item: item };
    }
    return null;
  }

  function normalizeContent(content) {
    const text = String(content == null ? '' : content).trim();
    if (!text) throw host.sources.error('invalid-argument', '评论内容不能为空');
    if (text.length > 140) throw host.sources.error('invalid-argument', '评论最多 140 个字');
    return text;
  }

  // ---------- search@1 / playback.audio@1（为了让示例歌曲能被搜到和打开） ----------

  async function searchSongs(keyword, page, pageSize) {
    const current = Math.max(1, Number(page) || 1);
    const size = Math.max(1, Math.min(Number(pageSize) || 20, 50));
    const offset = (current - 1) * size;
    const items = songs.slice(offset, offset + size).map(function (song) {
      const item = cloneJson(song);
      item.title = keyword + ' - ' + item.title;
      return item;
    });
    return { items: items, total: songs.length, hasMore: offset + size < songs.length };
  }

  async function getAudioSource(song, preference) {
    if (!song || !song.id) throw host.sources.error('invalid-song', '缺少歌曲 id');
    return {
      url: 'https://example.com/acme/audio/' + encodeURIComponent(song.id) + '.mp3',
      format: 'mp3',
      bitrate: 320000,
      quality: preference === 'lossless' ? 'lossless' : 'high',
      headers: {},
    };
  }

  // ---------- comments@1 ----------

  async function getComments(song, sort, cursor, limit) {
    const album = getStore(song);
    const list = sort === 'latest'
      ? album.comments.slice().sort(function (a, b) { return b.createdAtMs - a.createdAtMs; })
      : album.comments.slice().sort(function (a, b) { return (b.likedCount || 0) - (a.likedCount || 0); });
    return paginate(list, cursor, limit);
  }

  async function getReplies(song, commentId, cursor, limit) {
    const album = getStore(song);
    const list = album.replies[String(commentId)] || [];
    return paginate(list, cursor, limit);
  }

  async function postComment(song, content) {
    const album = getStore(song);
    const text = normalizeContent(content);
    sequence += 1;
    const comment = {
      id: 'c-' + sequence,
      content: text,
      user: { id: 'u-me', nickname: '我' },
      createdAtMs: Date.now(),
      likedCount: 0,
      liked: false,
      replyCount: 0,
      canDelete: true,
    };
    album.comments.push(comment);
    return { comment: cloneJson(comment) };
  }

  async function postReply(song, commentId, content) {
    const album = getStore(song);
    const text = normalizeContent(content);
    const parentId = String(commentId);
    const parent = album.comments.find(function (c) { return c.id === parentId; });
    if (!parent) throw host.sources.error('not-found', '评论不存在或已删除');
    sequence += 1;
    const reply = {
      id: 'r-' + sequence,
      content: text,
      user: { id: 'u-me', nickname: '我' },
      createdAtMs: Date.now(),
      likedCount: 0,
      liked: false,
      canDelete: true,
    };
    if (!album.replies[parentId]) album.replies[parentId] = [];
    album.replies[parentId].push(reply);
    parent.replyCount = album.replies[parentId].length;
    return { comment: cloneJson(reply) };
  }

  async function deleteComment(song, commentId) {
    const album = getStore(song);
    const found = findComment(album, commentId);
    if (!found) throw host.sources.error('not-found', '评论不存在或已删除');
    if (!found.item.canDelete) {
      throw host.sources.error('unsupported', '只能删除自己发布的评论');
    }
    const index = found.list.indexOf(found.item);
    if (index >= 0) found.list.splice(index, 1);
    const parent = album.comments.find(function (c) { return c.id === String(commentId); });
    if (parent && album.replies[parent.id]) delete album.replies[parent.id];
    // 删除楼中楼回复后同步主楼 replyCount。
    album.comments.forEach(function (c) {
      c.replyCount = (album.replies[c.id] || []).length;
    });
    return { deleted: true };
  }

  async function likeComment(song, commentId, liked) {
    const album = getStore(song);
    const found = findComment(album, commentId);
    if (!found) throw host.sources.error('not-found', '评论不存在或已删除');
    const next = !!liked;
    if (!!found.item.liked !== next) {
      found.item.liked = next;
      found.item.likedCount = Math.max(0, (found.item.likedCount || 0) + (next ? 1 : -1));
    }
    return { liked: found.item.liked, likedCount: found.item.likedCount };
  }

  // 必须先同步注册来源。
  host.sources.register({
    id: SOURCE_ID,
    capabilities: {
      'search@1': {
        searchSongs: searchSongs,
      },
      'playback.audio@1': {
        qualities: ['standard', 'high', 'lossless'],
        timeoutMs: 30000,
        getAudioSource: getAudioSource,
      },
      'comments@1': {
        getComments: getComments,
        getReplies: getReplies,
        postComment: postComment,
        postReply: postReply,
        deleteComment: deleteComment,
        likeComment: likeComment,
      },
    },
  });

  return function dispose() {};
};
