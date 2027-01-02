import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../player/data/prefs.dart';
import 'data/local_music_paths.dart';
import 'local_music_models.dart';
import 'local_playlist_models.dart';

const String kLocalPlaylistsKey = 'kesong.localPlaylists.v1';

final localPlaylistsControllerProvider =
    NotifierProvider<LocalPlaylistsController, LocalPlaylistsState>(
      LocalPlaylistsController.new,
    );

class LocalPlaylistsState {
  const LocalPlaylistsState({
    this.playlists = const <LocalPlaylist>[],
    this.loaded = false,
  });

  final List<LocalPlaylist> playlists;
  final bool loaded;

  LocalPlaylist? byId(String id) {
    for (final playlist in playlists) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  LocalPlaylistsState copyWith({List<LocalPlaylist>? playlists, bool? loaded}) {
    return LocalPlaylistsState(
      playlists: playlists ?? this.playlists,
      loaded: loaded ?? this.loaded,
    );
  }
}

class LocalPlaylistsController extends Notifier<LocalPlaylistsState> {
  late KeyValueStore _store;
  Future<void>? _restoreFuture;
  int _seq = 0;

  @override
  LocalPlaylistsState build() {
    _store = ref.read(keyValueStoreProvider);
    _restoreFuture = _restore();
    return const LocalPlaylistsState();
  }

  Future<void> ensureLoaded() async {
    await _restoreFuture;
  }

  Future<void> _restore() async {
    final items = <LocalPlaylist>[];
    try {
      final raw = await _store.getString(kLocalPlaylistsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['items'] is List) {
          for (final item in decoded['items'] as List) {
            final playlist = LocalPlaylist.fromJson(item);
            if (playlist != null) items.add(playlist);
          }
        }
      }
    } catch (_) {
      items.clear();
    }
    final docsRoot = await readLocalMusicDocumentsRoot();
    if (docsRoot != null && docsRoot.isNotEmpty && items.isNotEmpty) {
      for (var i = 0; i < items.length; i++) {
        final playlist = items[i];
        final paths = <String>[
          for (final path in playlist.paths)
            rebaseDocumentsPath(path, docsRoot),
        ];
        items[i] = playlist.copyWith(paths: paths);
      }
    }
    if (!ref.mounted) return;
    state = LocalPlaylistsState(
      playlists: List<LocalPlaylist>.unmodifiable(items),
      loaded: true,
    );
  }

  Future<void> _save() async {
    final payload = <String, Object?>{
      'version': 1,
      'items': state.playlists.map((item) => item.toJson()).toList(),
    };
    try {
      await _store.setString(kLocalPlaylistsKey, jsonEncode(payload));
    } catch (_) {}
  }

  Future<LocalPlaylist?> createPlaylist(String name) async {
    await ensureLoaded();
    final clean = name.trim();
    if (clean.isEmpty) return null;
    _seq++;
    final now = DateTime.now().millisecondsSinceEpoch;
    final playlist = LocalPlaylist(
      id: 'lp_${now}_$_seq',
      name: clean,
      paths: const <String>[],
      createdAtMs: now,
      updatedAtMs: now,
    );
    state = state.copyWith(
      playlists: List<LocalPlaylist>.unmodifiable(<LocalPlaylist>[
        ...state.playlists,
        playlist,
      ]),
      loaded: true,
    );
    await _save();
    return playlist;
  }

  Future<bool> renamePlaylist(String id, String newName) async {
    await ensureLoaded();
    final clean = newName.trim();
    if (clean.isEmpty) return false;
    final target = state.byId(id);
    if (target == null) return false;
    final next = <LocalPlaylist>[
      for (final p in state.playlists)
        p.id == id
            ? p.copyWith(
                name: clean,
                updatedAtMs: DateTime.now().millisecondsSinceEpoch,
              )
            : p,
    ];
    state = state.copyWith(playlists: List<LocalPlaylist>.unmodifiable(next));
    await _save();
    return true;
  }

  Future<bool> deletePlaylist(String id) async {
    await ensureLoaded();
    if (state.byId(id) == null) return false;
    state = state.copyWith(
      playlists: List<LocalPlaylist>.unmodifiable(
        state.playlists.where((p) => p.id != id),
      ),
    );
    await _save();
    return true;
  }

  /// 把曲目加入歌单，自动去重；返回实际新增首数。
  Future<int> addTracks(String id, List<LocalMusicTrack> tracks) async {
    await ensureLoaded();
    final target = state.byId(id);
    if (target == null || tracks.isEmpty) return 0;
    final existing = target.paths.toSet();
    final added = <String>[];
    for (final track in tracks) {
      if (existing.add(track.path)) added.add(track.path);
    }
    if (added.isEmpty) return 0;
    final nextPaths = List<String>.unmodifiable(<String>[
      ...target.paths,
      ...added,
    ]);
    final next = <LocalPlaylist>[
      for (final p in state.playlists)
        p.id == id
            ? p.copyWith(
                paths: nextPaths,
                updatedAtMs: DateTime.now().millisecondsSinceEpoch,
              )
            : p,
    ];
    state = state.copyWith(playlists: List<LocalPlaylist>.unmodifiable(next));
    await _save();
    return added.length;
  }

  Future<void> removeTrack(String id, String path) async {
    await ensureLoaded();
    final target = state.byId(id);
    if (target == null || !target.paths.contains(path)) return;
    final nextPaths = target.paths
        .where((item) => item != path)
        .toList(growable: false);
    final next = <LocalPlaylist>[
      for (final p in state.playlists)
        p.id == id
            ? p.copyWith(
                paths: nextPaths,
                updatedAtMs: DateTime.now().millisecondsSinceEpoch,
              )
            : p,
    ];
    state = state.copyWith(playlists: List<LocalPlaylist>.unmodifiable(next));
    await _save();
  }

  /// 本地文件被删除后清理各歌单里的引用。
  Future<void> handlePathsDeleted(Set<String> deletedPaths) async {
    await ensureLoaded();
    if (deletedPaths.isEmpty || state.playlists.isEmpty) return;
    var changed = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = <LocalPlaylist>[
      for (final p in state.playlists)
        if (p.paths.any(deletedPaths.contains))
          () {
            changed = true;
            return p.copyWith(
              paths: p.paths
                  .where((path) => !deletedPaths.contains(path))
                  .toList(growable: false),
              updatedAtMs: now,
            );
          }()
        else
          p,
    ];
    if (!changed) return;
    state = state.copyWith(playlists: List<LocalPlaylist>.unmodifiable(next));
    await _save();
  }

  /// 本地文件重命名（路径变了）后同步歌单引用。
  Future<void> handlePathsRenamed(Map<String, String> mapping) async {
    await ensureLoaded();
    if (mapping.isEmpty || state.playlists.isEmpty) return;
    var changed = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = <LocalPlaylist>[
      for (final p in state.playlists)
        if (p.paths.any(mapping.containsKey))
          () {
            changed = true;
            final mapped = <String>[];
            final seen = <String>{};
            for (final path in p.paths) {
              final nextPath = mapping[path] ?? path;
              if (seen.add(nextPath)) mapped.add(nextPath);
            }
            return p.copyWith(
              paths: List<String>.unmodifiable(mapped),
              updatedAtMs: now,
            );
          }()
        else
          p,
    ];
    if (!changed) return;
    state = state.copyWith(playlists: List<LocalPlaylist>.unmodifiable(next));
    await _save();
  }
}
