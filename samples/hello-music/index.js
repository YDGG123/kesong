'use strict';

// 可颂示例插件：iTunes Search 公开接口（搜索 + 30 秒试听）。
// 入口是单个普通脚本（CJS），不要写 import/export。
module.exports.activate = function (host) {
  var API = 'https://itunes.apple.com/search';
  var SOURCE_ID = 'hello-music';

  function toSong(item) {
    if (!item || !item.trackId) return null;
    var artists = item.artistName ? [{ name: String(item.artistName) }] : [];
    var song = {
      id: String(item.trackId),
      title: String(item.trackName || '未知歌曲'),
      artists: artists,
      vip: false,
      quality: '试听',
      data: {
        previewUrl: item.previewUrl || null,
        trackViewUrl: item.trackViewUrl || null,
      },
    };
    if (item.collectionName) song.album = { name: String(item.collectionName) };
    if (typeof item.trackTimeMillis === 'number') song.durationMs = item.trackTimeMillis;
    if (item.artworkUrl100) song.coverUrl = String(item.artworkUrl100);
    return song;
  }

  async function searchSongs(keyword, page, pageSize) {
    var offset = (page - 1) * pageSize;
    var res = await host.net.fetch(API, {
      query: {
        term: keyword,
        media: 'music',
        entity: 'song',
        limit: pageSize,
        offset: offset,
        country: 'US',
      },
      timeout: 15000,
    });
    if (!res.ok) {
      throw host.sources.error('network', 'iTunes 搜索失败（HTTP ' + res.status + '）');
    }
    var body = await res.json();
    var results = body && Array.isArray(body.results) ? body.results : [];
    var items = [];
    for (var i = 0; i < results.length; i++) {
      var song = toSong(results[i]);
      if (song) items.push(song);
    }
    var total = body && typeof body.resultCount === 'number' ? body.resultCount : items.length;
    return { items: items, total: total, hasMore: items.length >= pageSize };
  }

  async function getAudioSource(song, preference) {
    var data = (song && song.data) || {};
    var url = data.previewUrl;
    if (!url) {
      // 兜底：按标题 + 歌手再搜一次，拿第一首的试听地址
      var artist = song && song.artists && song.artists[0] ? song.artists[0].name : '';
      var res = await host.net.fetch(API, {
        query: {
          term: String((song && song.title) || '') + ' ' + artist,
          media: 'music',
          entity: 'song',
          limit: 1,
          country: 'US',
        },
        timeout: 15000,
      });
      if (!res.ok) {
        throw host.sources.error('network', 'iTunes 取流失败（HTTP ' + res.status + '）');
      }
      var body = await res.json();
      var first = body && body.results && body.results[0];
      if (!first || !first.previewUrl) {
        throw host.sources.error('no-stream', '这首歌没有可用的试听片段');
      }
      url = first.previewUrl;
    }
    // 示例插件只给 30 秒试听；如实报告 actualQuality 用 quality 字段
    return { url: String(url), format: 'm4a', quality: '试听', partial: true };
  }

  function getLyrics() {
    // 示例插件不提供歌词：返回 null，宿主不报错
    return null;
  }

  host.sources.register({
    id: SOURCE_ID,
    capabilities: {
      'search@1': { searchSongs: searchSongs },
      'playback.audio@1': {
        qualities: ['standard'],
        foreignSongs: false,
        timeoutMs: 30000,
        getAudioSource: getAudioSource,
      },
      'lyrics@1': { getLyrics: getLyrics },
    },
  });

  host.log.info('hello-music 已就绪，宿主版本 ' + host.version);

  return function dispose() {
    host.log.info('hello-music 已停用');
  };
};