import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/key_value_store.dart';

/// 主楼评论草稿本机存储：按「来源 id + 歌曲 id」各存一条，正文不上传、不写日志。
class CommentDraftStore {
  CommentDraftStore(this._store);

  static const String _prefix = 'kesong.comment_draft.v1.';

  final KeyValueStore _store;

  String keyFor(String sourceId, String songId) {
    return '$_prefix${Uri.encodeComponent(sourceId)}.'
        '${Uri.encodeComponent(songId)}';
  }

  Future<String?> load(String sourceId, String songId) async {
    final raw = await _store.getString(keyFor(sourceId, songId));
    if (raw == null) return null;
    final text = raw.trim();
    return text.isEmpty ? null : raw;
  }

  Future<void> save(String sourceId, String songId, String text) async {
    if (text.trim().isEmpty) {
      await clear(sourceId, songId);
      return;
    }
    await _store.setString(keyFor(sourceId, songId), text);
  }

  Future<void> clear(String sourceId, String songId) {
    return _store.remove(keyFor(sourceId, songId));
  }
}

final commentDraftStoreProvider = Provider<CommentDraftStore>((ref) {
  return CommentDraftStore(ref.watch(keyValueStoreProvider));
});
