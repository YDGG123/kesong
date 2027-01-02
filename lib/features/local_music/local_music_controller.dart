import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/state/app_settings.dart';
import '../../../core/diagnostics/kesong_log.dart';
import '../library/library_controller.dart';
import '../player/data/prefs.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import 'data/local_cover_fallback.dart';
import 'data/local_music_paths.dart';
import 'data/local_music_repository.dart';
import 'local_library_models.dart';
import 'local_music_models.dart';
import 'local_playlist_controller.dart';

const String kLocalMusicIndexKey = 'kesong.localMusic.v1';
const String kLocalMusicSortKey = 'kesong.localMusic.sort.v1';

final localMusicRepositoryProvider = Provider<LocalMusicRepository>((ref) {
  return NativeLocalMusicRepository();
});

final localMusicControllerProvider =
    NotifierProvider<LocalMusicController, LocalMusicState>(
      LocalMusicController.new,
    );

enum LocalMusicStatus {
  /// 尚未加载索引。
  idle,

  /// 首次扫描中且列表为空（显示骨架）。
  loading,

  /// 已就绪：可能为空列表，也可能有内容。
  ready,

  /// 没有读取本地音频的权限（Android）。
  permissionDenied,

  /// 当前平台不支持（例如桌面端 / 通道未接入）。
  unsupported,

  /// 扫描失败且没有可显示的缓存曲目。
  error,
}

class LocalMusicState {
  const LocalMusicState({
    this.status = LocalMusicStatus.idle,
    this.tracks = const <LocalMusicTrack>[],
    this.query = '',
    this.error,
    this.scanning = false,
    this.importing = false,
    this.loaded = false,
    this.scannedAt,
    this.libraryAuth = LocalLibraryAuthStatus.unsupported,
    this.connectingLibrary = false,
    this.sort = LocalTrackSort.defaults,
  });

  final LocalMusicStatus status;
  final List<LocalMusicTrack> tracks;
  final String query;
  final String? error;
  final bool scanning;
  final bool importing;
  final bool loaded;

  /// 上次扫描完成时间（毫秒时间戳）；为空表示还没扫描过。
  final int? scannedAt;

  /// iOS 系统音乐资料库授权状态；Android / 桌面恒为 unsupported。
  final LocalLibraryAuthStatus libraryAuth;

  /// 正在等待系统资料库授权结果。
  final bool connectingLibrary;

  /// 本地歌曲列表排序设置（落盘到 [kLocalMusicSortKey]）。
  final LocalTrackSort sort;

  /// 是否支持接入系统音乐资料库（iOS）。
  bool get supportsSystemLibrary =>
      libraryAuth != LocalLibraryAuthStatus.unsupported;

  bool get busy => scanning || importing;
  bool get hasTracks => tracks.isNotEmpty;

  List<LocalMusicTrack> get visibleTracks => filterLocalTracks(tracks, query);

  /// 实际展示与播放的本地歌曲列表：先按搜索词过滤，再按用户选择的排序展示。
  List<LocalMusicTrack> get displayTracks =>
      sortLocalTracks(visibleTracks, sort);

  static const Object _unset = Object();

  LocalMusicState copyWith({
    LocalMusicStatus? status,
    List<LocalMusicTrack>? tracks,
    String? query,
    Object? error = _unset,
    bool? scanning,
    bool? importing,
    bool? loaded,
    Object? scannedAt = _unset,
    LocalLibraryAuthStatus? libraryAuth,
    bool? connectingLibrary,
    LocalTrackSort? sort,
  }) {
    return LocalMusicState(
      status: status ?? this.status,
      tracks: tracks ?? this.tracks,
      query: query ?? this.query,
      error: identical(error, _unset) ? this.error : error as String?,
      scanning: scanning ?? this.scanning,
      importing: importing ?? this.importing,
      loaded: loaded ?? this.loaded,
      scannedAt: identical(scannedAt, _unset)
          ? this.scannedAt
          : scannedAt as int?,
      libraryAuth: libraryAuth ?? this.libraryAuth,
      connectingLibrary: connectingLibrary ?? this.connectingLibrary,
      sort: sort ?? this.sort,
    );
  }
}

class LocalMusicController extends Notifier<LocalMusicState> {
  late KeyValueStore _store;
  Future<void>? _restoreFuture;
  bool _entered = false;
  bool _coverMaintenanceRunning = false;
  bool _coverMaintenanceQueued = false;
  final Set<String> _coverRepairAttempted = <String>{};
  final Set<String> _knownGoodCoverPaths = <String>{};

  @override
  LocalMusicState build() {
    _store = ref.read(keyValueStoreProvider);
    _restoreFuture = _restore();
    // 在设置里重新打开「在线补封面」时，立即给当前缺封面的曲目补一轮。
    ref.listen<bool>(
      appSettingsProvider.select((s) => s.localOnlineCoverFallback),
      (previous, next) {
        if (next && previous == false) {
          unawaited(_maintainMissingCovers());
        }
      },
    );
    return const LocalMusicState();
  }

  /// 等待本机索引读取完成（不触发扫描）。
  Future<void> ensureLoaded() async {
    await _restoreFuture;
  }

  /// 页面进入时调用：首次没有索引时自动扫描一次；已有索引直接展示缓存再手动刷新。
  Future<void> enterPage() async {
    await ensureLoaded();
    if (!ref.mounted) return;
    // 旧索引里缺封面/封面缓存已失效的曲目后台静默补抽，不阻塞进入页面。
    unawaited(_maintainMissingCovers());
    // 每次进入只读查询一次 iOS 资料库授权状态，不自动弹系统授权框。
    await refreshLibraryAccess();
    if (!ref.mounted || _entered) return;
    _entered = true;
    // iOS 尚未连接资料库时不自动扫描（避免进页即触发系统授权），
    // 由页面上的「连接 Apple Music 资料库」显式触发。
    if (state.supportsSystemLibrary &&
        state.libraryAuth != LocalLibraryAuthStatus.authorized) {
      return;
    }
    if (state.scannedAt == null &&
        state.tracks.isEmpty &&
        state.status == LocalMusicStatus.ready) {
      await scan();
    }
  }

  /// 只读刷新系统资料库授权状态；从系统设置返回并已允许时自动补扫一次。
  Future<void> refreshLibraryAccess() async {
    final repo = ref.read(localMusicRepositoryProvider);
    if (!repo.supportsSystemLibrary) return;
    LocalLibraryAuthStatus next;
    try {
      next = await repo.libraryAuthStatus();
    } catch (_) {
      return;
    }
    if (!ref.mounted) return;
    final prev = state.libraryAuth;
    if (next == prev) return;
    state = state.copyWith(libraryAuth: next);
    if (prev != LocalLibraryAuthStatus.authorized &&
        next == LocalLibraryAuthStatus.authorized) {
      await scan();
    }
  }

  /// 用户点「连接 Apple Music 资料库」时显式请求系统授权（仅 iOS）。
  Future<void> connectSystemLibrary() async {
    final repo = ref.read(localMusicRepositoryProvider);
    if (!repo.supportsSystemLibrary || state.connectingLibrary) return;
    state = state.copyWith(connectingLibrary: true, error: null);
    try {
      final status = await repo.requestLibraryAuthorization();
      if (!ref.mounted) return;
      state = state.copyWith(libraryAuth: status, connectingLibrary: false);
      if (status == LocalLibraryAuthStatus.authorized) {
        await scan();
      }
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        connectingLibrary: false,
        error: '连接 Apple Music 资料库失败：$error',
      );
    }
  }

  Future<void> _restore() async {
    var tracks = <LocalMusicTrack>[];
    int? scannedAt;
    try {
      final raw = await _store.getString(kLocalMusicIndexKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final stamp = decoded['scannedAt'];
          if (stamp is num && stamp.isFinite) {
            scannedAt = stamp.toInt();
          }
          final items = decoded['items'];
          if (items is List) {
            for (final item in items) {
              final track = LocalMusicTrack.fromJson(item);
              if (track != null) tracks.add(track);
            }
          }
        }
      }
    } catch (_) {
      // 索引损坏按空库处理，用户重新扫描即可恢复；不阻断启动。
      tracks = <LocalMusicTrack>[];
    }
    // iOS 容器路径可能变化：按当前 Documents 根目录重建路径（Android 返回 null，不做处理）。
    final docsRoot = await readLocalMusicDocumentsRoot();
    if (docsRoot != null && docsRoot.isNotEmpty && tracks.isNotEmpty) {
      final coverDir = await readLocalMusicCoverCacheDir() ?? '';
      tracks = <LocalMusicTrack>[
        for (final track in tracks)
          rebaseLocalMusicTrack(track, docsRoot, coverDir),
      ];
    }
    var sort = LocalTrackSort.defaults;
    try {
      final rawSort = await _store.getString(kLocalMusicSortKey);
      if (rawSort != null && rawSort.isNotEmpty) {
        sort = LocalTrackSort.fromJson(jsonDecode(rawSort));
      }
    } catch (_) {
      // 排序偏好损坏时回到默认排序，不影响曲库恢复。
      sort = LocalTrackSort.defaults;
    }
    if (!ref.mounted) return;
    state = state.copyWith(
      tracks: List<LocalMusicTrack>.unmodifiable(tracks),
      scannedAt: scannedAt,
      loaded: true,
      status: LocalMusicStatus.ready,
      sort: sort,
    );
  }

  Future<void> _save(LocalMusicState snapshot) async {
    try {
      final payload = <String, Object?>{
        'version': 2,
        'scannedAt':
            snapshot.scannedAt ?? DateTime.now().millisecondsSinceEpoch,
        'items': snapshot.tracks.map((track) => track.toJson()).toList(),
      };
      await _store.setString(kLocalMusicIndexKey, jsonEncode(payload));
    } catch (_) {
      // 磁盘写入失败不影响本次浏览与播放。
    }
  }

  void setQuery(String value) {
    if (state.query == value) return;
    state = state.copyWith(query: value);
  }

  void clearQuery() {
    if (state.query.isEmpty) return;
    state = state.copyWith(query: '');
  }

  /// 更新本地歌曲列表排序并落盘；只影响展示，不改文件标签或队列规则。
  Future<void> setSort(LocalTrackSort sort) async {
    if (state.sort == sort) return;
    state = state.copyWith(sort: sort);
    try {
      await _store.setString(kLocalMusicSortKey, jsonEncode(sort.toJson()));
    } catch (_) {
      // 写入失败时本次会话仍按新排序展示，下次启动回退旧值即可。
    }
  }

  /// 申请权限并扫描本机音频；Android 首次会弹系统授权。
  Future<void> scan() async {
    if (state.scanning) return;
    final repo = ref.read(localMusicRepositoryProvider);
    state = state.copyWith(
      scanning: true,
      error: null,
      status: state.tracks.isEmpty ? LocalMusicStatus.loading : state.status,
    );
    try {
      final outcome = await repo.scan();
      if (!ref.mounted) return;
      if (repo.supportsSystemLibrary) {
        try {
          final auth = await repo.libraryAuthStatus();
          if (!ref.mounted) return;
          state = state.copyWith(libraryAuth: auth);
        } catch (_) {
          // 授权状态读取失败不阻断本次扫描结果。
        }
      }
      switch (outcome.status) {
        case LocalMusicScanStatus.permissionDenied:
          state = state.copyWith(
            scanning: false,
            status: state.tracks.isEmpty
                ? LocalMusicStatus.permissionDenied
                : LocalMusicStatus.ready,
            error: state.tracks.isEmpty ? null : '没有读取本地音乐的权限',
          );
          return;
        case LocalMusicScanStatus.unsupported:
          state = state.copyWith(
            scanning: false,
            status: state.tracks.isEmpty
                ? LocalMusicStatus.unsupported
                : LocalMusicStatus.ready,
            error: outcome.message ?? '当前平台暂不支持本地音乐',
          );
          return;
        case LocalMusicScanStatus.ok:
          final now = DateTime.now().millisecondsSinceEpoch;
          final next = state.copyWith(
            status: LocalMusicStatus.ready,
            tracks: List<LocalMusicTrack>.unmodifiable(outcome.tracks),
            scanning: false,
            error: null,
            scannedAt: now,
            loaded: true,
          );
          state = next;
          await _save(next);
          // 扫描已尝试内嵌与同目录封面，标记后跳过本地重抽，只补同专辑复用与在线封面。
          _coverRepairAttempted.addAll(<String>[
            for (final t in next.tracks)
              if (!t.isSystemLibrary) t.path,
          ]);
          unawaited(_maintainMissingCovers());
          return;
      }
    } on LocalMusicException catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        scanning: false,
        status: state.tracks.isEmpty
            ? LocalMusicStatus.error
            : LocalMusicStatus.ready,
        error: error.message,
      );
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(
        scanning: false,
        status: state.tracks.isEmpty
            ? LocalMusicStatus.error
            : LocalMusicStatus.ready,
        error: '扫描本地音乐失败：$error',
      );
    }
  }

  /// iOS 等支持导入的平台：打开文件选择器导入音频并刷新曲库。
  Future<void> importFiles() async {
    if (state.importing) return;
    final repo = ref.read(localMusicRepositoryProvider);
    state = state.copyWith(importing: true, error: null);
    try {
      final outcome = await repo.importFiles();
      if (!ref.mounted) return;
      if (outcome == null) {
        state = state.copyWith(importing: false);
        return;
      }
      if (outcome.status == LocalMusicScanStatus.permissionDenied) {
        state = state.copyWith(
          importing: false,
          status: state.tracks.isEmpty
              ? LocalMusicStatus.permissionDenied
              : LocalMusicStatus.ready,
          error: '没有读取本地音乐的权限',
        );
        return;
      }
      if (outcome.status == LocalMusicScanStatus.unsupported) {
        state = state.copyWith(
          importing: false,
          error: outcome.message ?? '当前平台暂不支持导入音频',
        );
        return;
      }
      final now = DateTime.now().millisecondsSinceEpoch;
      final next = state.copyWith(
        status: LocalMusicStatus.ready,
        tracks: List<LocalMusicTrack>.unmodifiable(outcome.tracks),
        importing: false,
        scanning: false,
        error: null,
        scannedAt: now,
        loaded: true,
      );
      state = next;
      await _save(next);
      _coverRepairAttempted.addAll(<String>[
        for (final t in next.tracks)
          if (!t.isSystemLibrary) t.path,
      ]);
      unawaited(_maintainMissingCovers());
    } on LocalMusicException catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(importing: false, error: error.message);
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(importing: false, error: '导入音频失败：$error');
    }
  }

  Future<void> openSystemSettings() async {
    try {
      await ref.read(localMusicRepositoryProvider).openSettings();
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(error: '$error');
    }
  }

  /// 修改歌名 / 歌手 / 专辑标签并写回文件；成功后更新索引并返回新曲目。
  Future<LocalMusicTrack?> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  }) async {
    try {
      final updated = await ref
          .read(localMusicRepositoryProvider)
          .updateTags(track, title: title, artist: artist, album: album);
      if (!ref.mounted) return null;
      final nextTracks = <LocalMusicTrack>[
        for (final item in state.tracks)
          item.path == track.path ? updated : item,
      ];
      final next = state.copyWith(
        tracks: List<LocalMusicTrack>.unmodifiable(nextTracks),
        error: null,
      );
      state = next;
      await _save(next);
      return updated;
    } on LocalMusicException catch (error) {
      if (!ref.mounted) return null;
      state = state.copyWith(error: error.message);
      return null;
    } catch (error) {
      if (!ref.mounted) return null;
      state = state.copyWith(error: '修改标签失败：$error');
      return null;
    }
  }

  /// 重命名本地文件；同步索引与本地歌单里的路径引用，并清理队列里的旧引用。
  Future<LocalMusicTrack?> renameTrack(
    LocalMusicTrack track,
    String newName,
  ) async {
    try {
      final updated = await ref
          .read(localMusicRepositoryProvider)
          .renameFile(track, newName);
      if (!ref.mounted) return null;
      final nextTracks = <LocalMusicTrack>[
        for (final item in state.tracks)
          item.path == track.path ? updated : item,
      ]..sort((a, b) => a.title.compareTo(b.title));
      final next = state.copyWith(
        tracks: List<LocalMusicTrack>.unmodifiable(nextTracks),
        error: null,
      );
      state = next;
      await _save(next);
      await ref
          .read(localPlaylistsControllerProvider.notifier)
          .handlePathsRenamed(<String, String>{track.path: updated.path});
      if (!ref.mounted) return updated;
      // 队列（含正在播放的曲目）与最近播放里的旧曲目替换成新路径 / 新 id 的 Track，保持可播。
      await _replaceTrackInQueue(track, updated);
      ref
          .read(libraryControllerProvider.notifier)
          .replaceTrack(track.toTrack().id, updated.toTrack());
      return updated;
    } on LocalMusicException catch (error) {
      if (!ref.mounted) return null;
      state = state.copyWith(error: error.message);
      return null;
    } catch (error) {
      if (!ref.mounted) return null;
      state = state.copyWith(error: '重命名失败：$error');
      return null;
    }
  }

  /// 批量删除本地文件：逐个删除，返回成功删除的路径集合，并同步索引、歌单与队列。
  Future<Set<String>> deleteTracks(List<LocalMusicTrack> targets) async {
    final deletedPaths = <String>{};
    final deletedItems = <LocalMusicTrack>[];
    String? errorText;
    for (final target in targets) {
      try {
        final ok = await ref
            .read(localMusicRepositoryProvider)
            .deleteFile(target);
        if (ok) {
          deletedPaths.add(target.path);
          deletedItems.add(target);
        } else if (targets.length == 1) {
          errorText = '已取消删除';
        }
      } on LocalMusicException catch (error) {
        errorText = error.message;
      } catch (error) {
        errorText = '删除失败：$error';
      }
    }
    if (!ref.mounted) return deletedPaths;
    if (deletedPaths.isNotEmpty) {
      final remaining = state.tracks
          .where((item) => !deletedPaths.contains(item.path))
          .toList(growable: false);
      final next = state.copyWith(
        tracks: List<LocalMusicTrack>.unmodifiable(remaining),
        error: null,
      );
      state = next;
      await _save(next);
      await _cleanupUnreferencedCovers(<String>{
        for (final item in deletedItems)
          if (item.coverPath.trim().isNotEmpty) item.coverPath.trim(),
      });
      await ref
          .read(localPlaylistsControllerProvider.notifier)
          .handlePathsDeleted(deletedPaths);
      if (!ref.mounted) return deletedPaths;
      for (final item in deletedItems) {
        await _removeFromQueue(item.toTrack());
      }
      ref.read(libraryControllerProvider.notifier).removeTracks(<String>{
        for (final item in deletedItems) item.toTrack().id,
      });
    }
    if (errorText != null && ref.mounted) {
      state = state.copyWith(error: errorText);
    }
    return deletedPaths;
  }

  Future<void> _removeFromQueue(Track track) async {
    final player = ref.read(playerControllerProvider.notifier);
    await player.dismissTrack(track);
  }

  /// 删歌后只清理已经没有任何曲目引用的封面缓存；同专辑/同歌名歌手共用的封面保留。
  Future<void> _cleanupUnreferencedCovers(Iterable<String> candidates) async {
    if (candidates.isEmpty) return;
    final referenced = <String>{
      for (final item in state.tracks)
        if (item.coverPath.trim().isNotEmpty) item.coverPath.trim(),
    };
    for (final raw in candidates) {
      final path = raw.trim();
      if (path.isEmpty || referenced.contains(path)) continue;
      _knownGoodCoverPaths.remove(path);
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // 封面缓存清理失败不影响删除主流程。
      }
    }
  }

  bool _hasUsableCover(LocalMusicTrack track) {
    final cover = track.coverPath.trim();
    if (cover.isEmpty) return false;
    if (_knownGoodCoverPaths.contains(cover)) return true;
    try {
      final ok = File(cover).existsSync();
      if (ok) _knownGoodCoverPaths.add(cover);
      return ok;
    } catch (_) {
      return false;
    }
  }

  /// 把 `音频路径 -> 封面路径` 合并进当前索引；可选顺便做同专辑封面复用。
  bool _applyCoverUpdates(
    Map<String, String> updates, {
    bool fillAlbum = true,
  }) {
    if (updates.isEmpty || !ref.mounted) return false;
    var changed = false;
    final nextTracks = <LocalMusicTrack>[
      for (final track in state.tracks)
        if ((updates[track.path] ?? '').isNotEmpty &&
            updates[track.path] != track.coverPath)
          (() {
            changed = true;
            _knownGoodCoverPaths.add(updates[track.path]!);
            return track.withCoverPath(updates[track.path]!);
          })()
        else
          track,
    ];
    if (!changed) return false;
    final finalTracks = fillAlbum
        ? fillLocalAlbumCovers(nextTracks)
        : nextTracks;
    state = state.copyWith(
      tracks: List<LocalMusicTrack>.unmodifiable(finalTracks),
    );
    return true;
  }

  /// 后台静默补齐本地音乐封面：
  Future<void> _maintainMissingCovers() async {
    if (_coverMaintenanceRunning) {
      _coverMaintenanceQueued = true;
      return;
    }
    _coverMaintenanceRunning = true;
    final log = KesongLog.instance;
    try {
      await ensureLoaded();
      if (!ref.mounted) return;
      final resolver = ref.read(localCoverResolverProvider);
      final needLocal = <LocalMusicTrack>[];
      for (final track in state.tracks) {
        if (track.isSystemLibrary) continue;
        if (_coverRepairAttempted.contains(track.path)) continue;
        if (_hasUsableCover(track)) continue;
        _coverRepairAttempted.add(track.path);
        needLocal.add(track);
      }
      if (needLocal.isNotEmpty) {
        Map<String, String> extracted;
        try {
          extracted = await resolver.extractLocalCovers(<String>[
            for (final t in needLocal) t.path,
          ]);
        } catch (_) {
          extracted = const <String, String>{};
        }
        if (!ref.mounted) return;
        var changed = false;
        if (extracted.isNotEmpty) {
          changed = _applyCoverUpdates(extracted);
        }
        final before = state.tracks;
        final albumFilled = fillLocalAlbumCovers(before);
        if (!_sameTrackCovers(before, albumFilled)) {
          state = state.copyWith(
            tracks: List<LocalMusicTrack>.unmodifiable(albumFilled),
          );
          changed = true;
        }
        if (changed) await _save(state);
        log.info(
          'local',
          'local.cover.repair.local',
          message: '旧索引缺封面曲目已静默重抽',
          fields: <String, Object?>{
            'checked': needLocal.length,
            'repaired': extracted.length,
            'stillMissing': state.tracks
                .where((t) => !_hasUsableCover(t))
                .length,
          },
        );
      } else {
        // 仅做一次同专辑封面复用（比如索引里部分曲目原本就有封面）。
        final before = state.tracks;
        final albumFilled = fillLocalAlbumCovers(before);
        if (!_sameTrackCovers(before, albumFilled)) {
          state = state.copyWith(
            tracks: List<LocalMusicTrack>.unmodifiable(albumFilled),
          );
          await _save(state);
        }
      }
      if (!ref.read(appSettingsProvider).localOnlineCoverFallback) return;
      await _fillOnlineCovers(resolver);
    } catch (error) {
      log.warn(
        'local',
        'local.cover.repair.failed',
        message: '本地封面后台补齐异常',
        fields: <String, Object?>{'error': '$error'},
      );
    } finally {
      _coverMaintenanceRunning = false;
      if (_coverMaintenanceQueued) {
        _coverMaintenanceQueued = false;
        unawaited(_maintainMissingCovers());
      }
    }
  }

  Future<void> _fillOnlineCovers(LocalCoverResolver resolver) async {
    final log = KesongLog.instance;
    final targets = <LocalMusicTrack>[
      for (final track in state.tracks)
        if (!_hasUsableCover(track)) track,
    ];
    if (targets.isEmpty) return;
    var attempted = 0;
    var applied = 0;
    for (final target in targets) {
      if (!ref.mounted ||
          !ref.read(appSettingsProvider).localOnlineCoverFallback) {
        break;
      }
      // 曲目可能在等待期间被删除或已由别处补上封面。
      final current = state.tracks
          .where((t) => t.path == target.path)
          .firstOrNull;
      if (current == null || _hasUsableCover(current)) continue;
      attempted++;
      String coverPath = '';
      try {
        coverPath = await resolver.fetchOnlineCover(
          title: current.title,
          artist: current.artist,
          duration: current.durationMs > 0
              ? Duration(milliseconds: current.durationMs)
              : null,
        );
      } catch (_) {
        coverPath = '';
      }
      if (!ref.mounted ||
          coverPath.isEmpty ||
          !_hasUsableCoverAfterWrite(coverPath)) {
        continue;
      }
      final changed = _applyCoverUpdates(<String, String>{
        current.path: coverPath,
      });
      if (changed) {
        applied++;
        await _save(state);
      }
    }
    if (attempted > 0) {
      log.info(
        'local',
        'local.cover.repair.online',
        message: '本地曲目在线补封面完成',
        fields: <String, Object?>{
          'attempted': attempted,
          'applied': applied,
          'remaining': state.tracks.where((t) => !_hasUsableCover(t)).length,
        },
      );
    }
  }

  bool _hasUsableCoverAfterWrite(String coverPath) {
    try {
      final ok = File(coverPath).existsSync();
      if (ok) _knownGoodCoverPaths.add(coverPath);
      return ok;
    } catch (_) {
      return false;
    }
  }

  bool _sameTrackCovers(List<LocalMusicTrack> a, List<LocalMusicTrack> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].path != b[i].path || a[i].coverPath != b[i].coverPath) {
        return false;
      }
    }
    return true;
  }

  Future<void> _replaceTrackInQueue(
    LocalMusicTrack oldItem,
    LocalMusicTrack updated,
  ) async {
    await ref
        .read(playerControllerProvider.notifier)
        .replaceLocalTrack(oldItem.toTrack(), updated.toTrack());
  }
}
