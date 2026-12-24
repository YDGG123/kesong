import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/prefs.dart';
import '../player/models/track.dart';
import 'models/library_models.dart';

const String kLibraryStorageKey = 'kesong.library.v1';
const int kRecentLimit = 60;

final libraryControllerProvider =
    NotifierProvider<LibraryController, LibraryState>(LibraryController.new);

/// 本机只保留最近播放；收藏和歌单统一以酷狗账号云端为准。
class LibraryController extends Notifier<LibraryState> {
  late KeyValueStore _store;
  Completer<void>? _readyCompleter;

  @override
  LibraryState build() {
    _store = ref.read(keyValueStoreProvider);
    final ready = Completer<void>();
    _readyCompleter = ready;
    unawaited(
      _restore().whenComplete(() {
        if (!ready.isCompleted) ready.complete();
      }),
    );
    return const LibraryState();
  }

  /// 等待最近播放从磁盘恢复完成。
  Future<void> ensureReady() => _readyCompleter?.future ?? Future<void>.value();

  Future<void> _restore() async {
    var recents = <Track>[];
    try {
      final raw = await _store.getString(kLibraryStorageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final rawRecents = decoded['recents'];
          if (rawRecents is List) {
            for (final item in rawRecents) {
              final track = Track.fromJson(item);
              if (track != null) recents.add(track);
            }
          }
        }
      }
    } catch (_) {
      recents = <Track>[];
    }
    if (!ref.mounted) return;
    // 恢复期间用户可能已经点播过歌：内存里的最新记录排前面，再补磁盘里没有的，
    // 不能拿旧磁盘快照直接覆盖刚写入的最近播放。
    final current = state.recents;
    final currentIds = current.map((track) => track.id).toSet();
    final merged = <Track>[
      ...current,
      ...recents.where((track) => !currentIds.contains(track.id)),
    ];
    state = LibraryState(
      recents: List<Track>.unmodifiable(merged.take(kRecentLimit)),
      ready: true,
    );
  }

  Future<void> _save() async {
    try {
      final payload = <String, Object?>{
        'recents': state.recents.map((track) => track.toJson()).toList(),
      };
      await _store.setString(kLibraryStorageKey, jsonEncode(payload));
    } catch (_) {
      // 存不下不影响当前使用，不弹错误打断听歌。
    }
  }

  void touchRecent(Track track) {
    if (track.id.isEmpty) return;
    final next = <Track>[
      track,
      ...state.recents.where((item) => item.id != track.id),
    ];
    if (next.length > kRecentLimit) next.removeRange(kRecentLimit, next.length);
    state = state.copyWith(recents: List<Track>.unmodifiable(next));
    unawaited(_save());
  }

  void clearRecents() {
    if (state.recents.isEmpty) return;
    state = state.copyWith(recents: const <Track>[]);
    unawaited(_save());
  }
}
