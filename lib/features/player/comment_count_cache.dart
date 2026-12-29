import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 评论总数短期内存缓存：播放页角标与评论弹层共用。
///
/// 不落盘：切歌可取消请求，成功结果保留 [ttl]；弹层拿到最新 total 时回填。
class CommentCountCache extends ChangeNotifier {
  CommentCountCache({this.ttl = const Duration(minutes: 5)});

  final Duration ttl;
  final Map<String, _CommentCountEntry> _entries =
      <String, _CommentCountEntry>{};

  String _key(String sourceId, String songId) => '$sourceId:$songId';

  /// 读取未过期缓存；没有命中或已过期返回 null。
  int? read(String sourceId, String songId, {DateTime? now}) {
    final key = _key(sourceId, songId);
    final entry = _entries[key];
    if (entry == null) return null;
    final current = now ?? DateTime.now();
    if (current.difference(entry.recordedAt) > ttl) {
      _entries.remove(key);
      return null;
    }
    return entry.count;
  }

  /// 写入最新评论总数（0 也缓存，用于隐藏角标）；值未变化时不重复通知。
  void write(String sourceId, String songId, int? count, {DateTime? now}) {
    if (count == null || count < 0) return;
    final key = _key(sourceId, songId);
    final previous = _entries[key];
    if (previous != null && previous.count == count) {
      final current = now ?? DateTime.now();
      if (current.difference(previous.recordedAt) <= ttl) return;
    }
    _entries[key] = _CommentCountEntry(count, now ?? DateTime.now());
    notifyListeners();
  }

  void clear() {
    if (_entries.isEmpty) return;
    _entries.clear();
    notifyListeners();
  }
}

class _CommentCountEntry {
  const _CommentCountEntry(this.count, this.recordedAt);

  final int count;
  final DateTime recordedAt;
}

final commentCountCacheProvider = Provider<CommentCountCache>((ref) {
  return CommentCountCache();
});
