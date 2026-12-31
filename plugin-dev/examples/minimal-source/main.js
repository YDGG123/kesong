'use strict';

/**
 * 最小音源示例：search@1 + playback.audio@1。
 *
 * 这是可以直接装进可颂音乐、搜索和点击播放的模板；返回的是本地占位数据。
 * 接真实平台时，把 searchSongs 里的假数据换成 host.net.fetch 请求，
 * 并在 plugin.json 中按需补上 permissions: ["net"] 与 hosts 白名单。
 */
module.exports.activate = function (host) {
  const SOURCE_ID = 'acme-demo';

  function makeSong(index) {
    return {
      id: 'acme-track-' + index,
      title: '示例歌曲 ' + index,
      artists: [{ name: '示例歌手' }],
      album: { name: '示例专辑' },
      coverUrl: 'https://example.com/cover/' + index + '.jpg',
      durationMs: 210000,
      // data 是插件私有字段，UTF-8 不能超过 16 KB，必须可 JSON 序列化。
      data: { trackId: index },
    };
  }

  async function searchSongs(keyword, page, pageSize) {
    // 真实实现：调用 host.net.fetch 搜索平台接口，把返回映射成 SongPage。
    // 这里按关键字回显，保证在 App 里搜任何词都能看到结果。
    const size = Math.max(1, Math.min(Number(pageSize) || 20, 50));
    const current = Math.max(1, Number(page) || 1);
    const items = [];
    for (let i = 0; i < size; i++) {
      const index = (current - 1) * size + i + 1;
      const song = makeSong(index);
      song.title = keyword + ' - 示例歌曲 ' + index;
      items.push(song);
    }
    return { items: items, total: 50, hasMore: current * size < 50 };
  }

  async function getAudioSource(song, preference) {
    // 真实实现：用 song.id 或 song.data 里的平台曲目 id 换取播放地址。
    // 注意宿主会 Range 探测地址，探测失败或码率低于 16 kbps 会丢弃该结果。
    if (!song || !song.id) {
      throw host.sources.error('invalid-song', '缺少歌曲 id');
    }
    return {
      url: 'https://example.com/audio/' + encodeURIComponent(song.id) + '.mp3',
      format: 'mp3',
      bitrate: 320000,
      quality: preference === 'lossless' ? 'lossless' : 'high',
      headers: {},
      partial: false,
    };
  }

  // 必须在 activate 的第一个 await 之前同步注册。
  host.sources.register({
    id: SOURCE_ID,
    capabilities: {
      'search@1': {
        searchSongs: searchSongs,
      },
      'playback.audio@1': {
        // 注册时声明的常量，不是函数。
        qualities: ['standard', 'high', 'lossless'],
        timeoutMs: 30000,
        getAudioSource: getAudioSource,
      },
    },
  });

  host.log.info('acme-demo 已激活，宿主版本 ' + host.version);

  return function dispose() {
    // 清理定时器、取消进行中的请求等（如果有）。
  };
};
