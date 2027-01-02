import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../local_music/data/local_music_paths.dart';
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
    // iOS 容器路径变化后重挂本地曲目的路径与封面（Android / 测试返回 null 时不动）。
    final docsRoot = await readLocalMusicDocumentsRoot();
    if (docsRoot != null && docsRoot.isNotEmpty && recents.isNotEmpty) {
      final coverDir = await readLocalMusicCoverCacheDir() ?? '';
      recents = <Track>[
        for (final track in recents)
          rebaseLocalTrackData(track, docsRoot, coverDir),
      ];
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

  /// 本地文件重命名后，把最近播放里的旧条目原位替换成新曲目（保持顺序）。
  void replaceTrack(String oldId, Track updated) {
    var changed = false;
    final next = <Track>[];
    for (final item in state.recents) {
      if (item.id == oldId) {
        next.add(updated);
        changed = true;
      } else {
        next.add(item);
      }
    }
    if (!changed) return;
    state = state.copyWith(recents: List<Track>.unmodifiable(next));
    unawaited(_save());
  }

  /// 本地文件删除后移除最近播放里的对应条目。
  void removeTracks(Set<String> ids) {
    if (ids.isEmpty) return;
    final next = state.recents
        .where((item) => !ids.contains(item.id))
        .toList(growable: false);
    if (next.length == state.recents.length) return;
    state = state.copyWith(recents: List<Track>.unmodifiable(next));
    unawaited(_save());
  }

  void clearRecents() {
    if (state.recents.isEmpty) return;
    state = state.copyWith(recents: const <Track>[]);
    unawaited(_save());
  }
}
