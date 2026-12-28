/// 改名前的旧持久化键 → 当前键。升级覆盖安装后首次读取新键时若新键为空，
/// [KeyValueStore] 会从旧键读出、写到新键并删掉旧键，保证设置、登录态、缓存索引等不丢。
const Map<String, String> kLegacyKeyByNewKey = <String, String>{
  'kesong.settings.v1': 'moe.settings.v1',
  'kesong.cloud.lists.v1': 'mo.cloud.lists.v1',
  'kesong.cloud.liked.v1': 'mo.cloud.liked.v1',
  'kesong.fm.daily.v1': 'mo.fm.daily.v1',
  'kesong.login.meta.v1': 'moe.login.meta.v1',
  'kesong.login.identity.v1': 'moe.login.identity.v1',
  'kesong.account.fallback.v1': 'moe.account.fallback.v1',
  'kesong.fm.seen.v1': 'mo.fm.seen.v1',
  'kesong.fm.mode.v1': 'mo.fm.mode.v1',
  'kesong.cache.v1': 'moe.cache.v1',
  'kesong.library.v1': 'moe.library.v1',
  'kesong.device.v1': 'moe.device.v1',
  'kesong.fm.catalog.v2': 'moe.fm.catalog.v2',
  'kesong.playauth.v1': 'moe.playauth.v1',
  'kesong.dislike.v1': 'mo.dislike.v1',
  'kesong.player.session.v1': 'moe.player.session.v1',
  'kesong.lyric.offsets.v1': 'moe.lyric.offsets.v1',
  'kesong.lyric.share.v1': 'moe.lyric.share.v1',
  'kesong.search.history.v1': 'moe.search.history.v1',
  'kesong.update.meta.v1': 'moe.update.meta.v1',
};
