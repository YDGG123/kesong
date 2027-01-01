/// 发现页「推荐歌单」按来源保存的本机缓存键。
String recommendedPlaylistsCacheKeyFor(String sourceId) =>
    'kesong.recommendedPlaylists.v5.$sourceId';
