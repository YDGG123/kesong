import 'dart:io';
import 'dart:math' as math;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;

import '../../../core/diagnostics/kesong_log.dart';
import '../local_music_models.dart';
import 'local_music_native.dart';
import 'local_music_tags.dart';

enum LocalMusicScanStatus { ok, permissionDenied, unsupported }

/// iOS 系统音乐资料库（Apple Music）授权状态。
enum LocalLibraryAuthStatus {
  /// 当前平台不提供系统资料库接入（Android / 桌面）。
  unsupported,

  /// 还没连接，等待用户在本地音乐页点「连接 Apple Music 资料库」。
  notDetermined,

  /// 已拒绝或被系统限制，需要去系统设置里重新允许。
  denied,

  /// 已连接，可只读读取资料库曲目。
  authorized,
}

class LocalMusicScanOutcome {
  const LocalMusicScanOutcome({
    required this.status,
    this.tracks = const <LocalMusicTrack>[],
    this.message,
  });

  final LocalMusicScanStatus status;
  final List<LocalMusicTrack> tracks;
  final String? message;
}

/// 本地音乐数据源抽象：生产走原生通道，测试用内存假实现。
abstract interface class LocalMusicRepository {
  /// 是否支持用户主动导入文件（目前仅 iOS）。
  bool get supportsImport;

  /// 是否支持重命名 / 删除本地文件（系统资料库曲目除外）。
  bool get supportsFileManagement;

  /// 是否支持接入系统音乐资料库（目前仅 iOS 的 Apple Music 资料库）。
  bool get supportsSystemLibrary;

  /// 查询系统音乐资料库授权状态，不会触发系统授权弹窗。
  Future<LocalLibraryAuthStatus> libraryAuthStatus();

  /// 显式请求系统音乐资料库授权（仅用户点「连接 Apple Music 资料库」时调用）。
  Future<LocalLibraryAuthStatus> requestLibraryAuthorization();

  /// 申请权限并扫描本机音频；未授权返回 [LocalMusicScanStatus.permissionDenied]。
  Future<LocalMusicScanOutcome> scan();

  /// 调用系统文件选择器导入音频；用户取消或未导入返回 null。
  Future<LocalMusicScanOutcome?> importFiles();

  Future<void> openSettings();

  /// 写回歌名/歌手/专辑标签，返回更新后的曲目（失败抛 [LocalMusicException]）。
  Future<LocalMusicTrack> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  });

  /// 重命名本地文件（只改文件名主体，保留扩展名），返回新路径与新 id。
  Future<LocalMusicTrack> renameFile(LocalMusicTrack track, String newFileName);

  /// 删除本地文件；返回 false 表示用户取消或未能删除。
  Future<bool> deleteFile(LocalMusicTrack track);
}

class NativeLocalMusicRepository implements LocalMusicRepository {
  NativeLocalMusicRepository({
    LocalMusicNative? native,
    LocalMusicTagService? tagService,
  }) : _native = native ?? LocalMusicNative() {
    _tagService = tagService;
  }

  final LocalMusicNative _native;
  LocalMusicTagService? _tagService;
  String? _coverDir;

  LocalMusicTagService get _tags {
    final cached = _tagService;
    if (cached != null) return cached;
    final created = LocalMusicTagService(coverDirLoader: _coverCacheDir);
    _tagService = created;
    return created;
  }

  Future<String> _coverCacheDir() async {
    final cached = _coverDir;
    if (cached != null && cached.isNotEmpty) return cached;
    final nativeDir = await _native.coverCacheDir();
    if (nativeDir != null && nativeDir.isNotEmpty) {
      _coverDir = nativeDir;
      return nativeDir;
    }
    final fallback = await LocalMusicTagService.defaultCoverCacheDir();
    _coverDir = fallback;
    return fallback;
  }

  @override
  bool get supportsImport =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  @override
  bool get supportsFileManagement =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  @override
  bool get supportsSystemLibrary =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

  static LocalLibraryAuthStatus _parseLibraryAuth(String? raw) {
    switch (raw) {
      case 'authorized':
        return LocalLibraryAuthStatus.authorized;
      case 'denied':
      case 'restricted':
        return LocalLibraryAuthStatus.denied;
      case 'notDetermined':
        return LocalLibraryAuthStatus.notDetermined;
      default:
        return LocalLibraryAuthStatus.unsupported;
    }
  }

  @override
  Future<LocalLibraryAuthStatus> libraryAuthStatus() async {
    if (!supportsSystemLibrary) return LocalLibraryAuthStatus.unsupported;
    final raw = await _native.libraryAuthorizationStatus();
    if (raw == null) return LocalLibraryAuthStatus.unsupported;
    return _parseLibraryAuth(raw);
  }

  @override
  Future<LocalLibraryAuthStatus> requestLibraryAuthorization() async {
    if (!supportsSystemLibrary) return LocalLibraryAuthStatus.unsupported;
    final raw = await _native.requestLibraryAuthorization();
    if (raw == null) return LocalLibraryAuthStatus.unsupported;
    return _parseLibraryAuth(raw);
  }

  @override
  Future<LocalMusicScanOutcome> scan() async {
    try {
      final granted = await _native.requestPermission();
      if (!granted) {
        return const LocalMusicScanOutcome(
          status: LocalMusicScanStatus.permissionDenied,
        );
      }
      final rows = await _native.scan();
      // 标签与封面统一交给后台 isolate 的 scanTags 读，主 isolate 不做逐首解析。
      final base = _mapRows(rows, readTags: false);
      final withCovers = await _applyCovers(base);
      final libraryTracks = await _scanSystemLibrarySafe();
      final merged = _mergeTracks(withCovers, libraryTracks);
      final filled = fillLocalAlbumCovers(merged);
      KesongLog.instance.info(
        'local',
        'local.scan.done',
        message: '本地音乐扫描完成',
        fields: <String, Object?>{
          'files': base.length,
          'systemLibrary': libraryTracks.length,
          'withCover': filled.where((t) => t.coverPath.isNotEmpty).length,
          'missingCover': filled.where((t) => t.coverPath.isEmpty).length,
        },
      );
      return LocalMusicScanOutcome(
        status: LocalMusicScanStatus.ok,
        tracks: filled,
      );
    } on LocalMusicNativeException catch (error) {
      if (error.isPermissionDenied) {
        return const LocalMusicScanOutcome(
          status: LocalMusicScanStatus.permissionDenied,
        );
      }
      if (error.isUnsupported) {
        return LocalMusicScanOutcome(
          status: LocalMusicScanStatus.unsupported,
          message: error.message,
        );
      }
      throw LocalMusicException(error.message);
    }
  }

  Future<List<LocalMusicTrack>> _applyCovers(
    List<LocalMusicTrack> tracks,
  ) async {
    final candidates = <LocalMusicTrack>[
      for (final track in tracks)
        if (!track.isSystemLibrary &&
            _metadataExtensions.contains('.${track.extension}'))
          track,
    ];
    if (candidates.isEmpty) return tracks;
    try {
      final tagMap = await _tags.scanTags(<String>[
        for (final t in candidates) t.path,
      ]);
      if (tagMap.isEmpty) return tracks;
      final out = <LocalMusicTrack>[
        for (final t in tracks)
          if (tagMap[t.path] case final info?)
            LocalMusicTrack(
              id: t.id,
              path: t.path,
              fileName: t.fileName,
              title: info.title.isNotEmpty ? info.title : t.title,
              artist: info.artist.isNotEmpty ? info.artist : t.artist,
              album: info.album.isNotEmpty ? info.album : t.album,
              durationMs: info.durationMs > 0 ? info.durationMs : t.durationMs,
              sizeBytes: t.sizeBytes,
              modifiedAtMs: t.modifiedAtMs,
              extension: t.extension,
              mimeType: t.mimeType,
              coverPath: info.coverPath.isNotEmpty
                  ? info.coverPath
                  : t.coverPath,
            )
          else
            t,
      ];
      out.sort(compareLocalTracks);
      var embedded = 0;
      var sidecar = 0;
      var reused = 0;
      final missing = <String>[];
      for (final t in out) {
        final info = tagMap[t.path];
        if (t.coverPath.isEmpty) {
          missing.add('${t.title}(${t.artist})');
        } else if (info != null && t.coverPath == info.coverPath) {
          if (info.coverOrigin == 'embedded') {
            embedded++;
          } else if (info.coverOrigin == 'sidecar') {
            sidecar++;
          }
        } else {
          reused++;
        }
      }
      KesongLog.instance.info(
        'local',
        'local.cover.scan',
        message: '本地曲目封面抽取完成',
        fields: <String, Object?>{
          'total': out.length,
          'embedded': embedded,
          'sidecar': sidecar,
          'albumReused': reused,
          'missing': missing.length,
          if (missing.isNotEmpty) 'missingItems': missing.take(20).join('；'),
        },
      );
      for (final t in out) {
        if (t.coverPath.isNotEmpty) continue;
        final info = tagMap[t.path];
        KesongLog.instance.info(
          'local',
          'local.cover.scan.missing',
          message: '${t.title} · 未抽到内嵌或同目录封面',
          fields: <String, Object?>{
            'title': t.title,
            'artist': t.artist,
            'album': t.album,
            'path': t.path,
            'ext': t.extension,
            if (info != null) 'tagRead': true,
          },
        );
      }
      return out;
    } catch (error) {
      KesongLog.instance.warn(
        'local',
        'local.cover.extract_failed',
        message: '本地封面抽取异常，曲目仍正常列出',
        fields: <String, Object?>{
          'count': candidates.length,
          'error': '$error',
        },
      );
      // 封面抽取失败不影响曲库列出与播放。
      return tracks;
    }
  }

  Future<List<LocalMusicTrack>> _scanSystemLibrarySafe() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
      return const <LocalMusicTrack>[];
    }
    try {
      final result = await _native.scanSystemLibrary();
      if (!result.granted) return const <LocalMusicTrack>[];
      return _mapRows(result.items, readTags: false);
    } catch (_) {
      // 系统音乐资料库读取失败不影响沙盒与导入曲库。
      return const <LocalMusicTrack>[];
    }
  }

  List<LocalMusicTrack> _mergeTracks(
    List<LocalMusicTrack> base,
    List<LocalMusicTrack> extra,
  ) {
    if (extra.isEmpty) return base;
    final byPath = <String, LocalMusicTrack>{for (final t in base) t.path: t};
    for (final item in extra) {
      byPath[item.path] = item;
    }
    final merged = byPath.values.toList(growable: false)
      ..sort(compareLocalTracks);
    return List<LocalMusicTrack>.unmodifiable(merged);
  }

  @override
  Future<LocalMusicScanOutcome?> importFiles() async {
    try {
      final count = await _native.importFiles();
      if (count <= 0) return null;
      return await scan();
    } on LocalMusicNativeException catch (error) {
      if (error.isUnsupported) {
        return LocalMusicScanOutcome(
          status: LocalMusicScanStatus.unsupported,
          message: error.message,
        );
      }
      throw LocalMusicException(error.message);
    }
  }

  @override
  Future<void> openSettings() async {
    try {
      await _native.openSettings();
    } on LocalMusicNativeException catch (error) {
      throw LocalMusicException(error.message);
    }
  }

  @override
  Future<LocalMusicTrack> updateTags(
    LocalMusicTrack track, {
    required String title,
    String? artist,
    String? album,
  }) async {
    if (track.isSystemLibrary) {
      throw const LocalMusicException('系统音乐资料库的歌曲不支持修改标签');
    }
    if (!isEditableTagExtension(track.extension)) {
      throw const LocalMusicException('这种格式暂不支持编辑标签');
    }
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty) {
      throw const LocalMusicException('歌名不能为空');
    }
    try {
      final allowed = await _native.requestWritePermission(
        <Map<String, String>>[
          <String, String>{'id': track.id, 'path': track.path},
        ],
      );
      if (!allowed) {
        throw const LocalMusicException('没有写入这个文件的权限，请在系统弹窗中允许');
      }
      // Android 11+ 非本应用拥有的媒体文件只能通过 MediaStore 写回：
      // 原生先复制到缓存副本，Dart 写副本，再提交写回原文件。
      final target = await _native.prepareTagEdit(
        id: track.id,
        path: track.path,
      );
      final workPath = target.workPath.isEmpty ? track.path : target.workPath;
      try {
        await _tags.writeTags(
          path: workPath,
          title: cleanTitle,
          artist: artist?.trim(),
          album: album?.trim(),
        );
        final committed = await _native.commitTagEdit(
          id: track.id,
          path: track.path,
          workPath: workPath,
        );
        final nextPath = committed.path.isEmpty ? track.path : committed.path;
        return LocalMusicTrack(
          id: track.id,
          path: nextPath,
          fileName: track.fileName,
          title: cleanTitle,
          artist: (artist?.trim().isNotEmpty ?? false)
              ? artist!.trim()
              : (artist == null ? track.artist : ''),
          album: album != null ? album.trim() : track.album,
          durationMs: track.durationMs,
          sizeBytes: committed.size > 0
              ? committed.size
              : _fileSizeOf(nextPath, track.sizeBytes),
          modifiedAtMs: committed.modifiedAt > 0
              ? committed.modifiedAt
              : DateTime.now().millisecondsSinceEpoch,
          extension: track.extension,
          mimeType: track.mimeType,
          coverPath: track.coverPath,
        );
      } catch (_) {
        await _native.cancelTagEdit(workPath: workPath);
        rethrow;
      }
    } on LocalTagException catch (error) {
      throw LocalMusicException(error.message);
    } on LocalMusicNativeException catch (error) {
      throw LocalMusicException(error.message);
    } on FileSystemException catch (error) {
      throw LocalMusicException('保存标签失败：${error.message}');
    }
  }

  @override
  Future<LocalMusicTrack> renameFile(
    LocalMusicTrack track,
    String newFileName,
  ) async {
    if (track.isSystemLibrary) {
      throw const LocalMusicException('系统音乐资料库的歌曲请在系统「音乐」App 中管理');
    }
    final sanitized = sanitizeFileBaseName(newFileName);
    if (sanitized.isEmpty) {
      throw const LocalMusicException('文件名不能为空');
    }
    final targetName = '$sanitized.${track.extension}';
    try {
      final result = await _native.renameFile(
        id: track.id,
        path: track.path,
        newFileName: targetName,
      );
      final nextPathRaw = _readString(result['path']);
      final nextPath = nextPathRaw.isEmpty ? track.path : nextPathRaw;
      final nextNameRaw = _readString(result['fileName']);
      final nextName = nextNameRaw.isEmpty ? targetName : nextNameRaw;
      final nextIdRaw = _readString(result['id']);
      final nextId = nextIdRaw.isEmpty ? track.id : nextIdRaw;
      final sizeValue = _readInt(result['size']);
      final modifiedValue = _readInt(result['modifiedAt']);
      return LocalMusicTrack(
        id: nextId,
        path: nextPath,
        fileName: nextName,
        title: track.title,
        artist: track.artist,
        album: track.album,
        durationMs: track.durationMs,
        sizeBytes: sizeValue > 0 ? sizeValue : track.sizeBytes,
        modifiedAtMs: modifiedValue > 0 ? modifiedValue : track.modifiedAtMs,
        extension: track.extension,
        mimeType: track.mimeType,
        // 封面缓存是图片副本，改名后仍然有效；是否清理由控制器按引用决定，
        // 不能在这里直接删（同专辑多首曲目可能共用同一张封面）。
        coverPath: track.coverPath,
      );
    } on LocalMusicNativeException catch (error) {
      throw LocalMusicException(error.message);
    } on FileSystemException catch (error) {
      throw LocalMusicException('重命名失败：${error.message}');
    }
  }

  @override
  Future<bool> deleteFile(LocalMusicTrack track) async {
    if (track.isSystemLibrary) {
      throw const LocalMusicException('系统音乐资料库的歌曲不支持在可颂里删除');
    }
    try {
      // 封面缓存的清理交给控制器：同专辑/同歌名歌手可能多首共用一张封面，
      // 只有删除后不再被任何曲目引用时才能删文件。
      return await _native.deleteFile(id: track.id, path: track.path);
    } on LocalMusicNativeException catch (error) {
      throw LocalMusicException(error.message);
    }
  }

  List<LocalMusicTrack> _mapRows(
    List<Map<String, dynamic>> rows, {
    required bool readTags,
  }) {
    final isIOS = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    final byPath = <String, LocalMusicTrack>{};
    for (final row in rows) {
      final path = _readString(row['path']);
      if (path.isEmpty) continue;
      final fileNameRaw = _readString(row['fileName']);
      final fileName = fileNameRaw.isEmpty ? _fileNameOf(path) : fileNameRaw;
      var ext = _readString(row['ext']).toLowerCase();
      if (ext.isEmpty) ext = _extensionOf(fileName);
      if (ext.isEmpty && path.startsWith('ipod-library://')) ext = 'm4a';
      if (ext.isEmpty) continue;

      var title = _cleanTag(row['title']);
      var artist = _cleanTag(row['artist']);
      var album = _cleanTag(row['album']);
      var durationMs = math.max(0, _readInt(row['durationMs']));
      final sizeBytes = math.max(0, _readInt(row['size']));
      final modifiedAt = math.max(0, _readInt(row['modifiedAt']));
      final mime = _readString(row['mime']);
      final nativeCover = _readString(row['coverPath']);

      final needsTags = readTags && (isIOS || title.isEmpty);
      if (needsTags && _metadataExtensions.contains('.$ext')) {
        try {
          final meta = readMetadata(File(path), getImage: false);
          title = title.isEmpty ? _cleanTag(meta.title) : title;
          artist = artist.isEmpty ? _cleanTag(meta.artist) : artist;
          album = album.isEmpty ? _cleanTag(meta.album) : album;
          if (durationMs <= 0 && meta.duration != null) {
            durationMs = math.max(0, meta.duration!.inMilliseconds);
          }
        } catch (_) {
          // 标签损坏或格式不支持时用文件名兜底，不影响歌曲列出与播放。
        }
      }
      if (title.isEmpty) {
        final stem = _stemOf(fileName);
        final parsed = _parseArtistTitle(stem);
        title = parsed.$2;
        if (artist.isEmpty) artist = parsed.$1;
      }
      final id = _readString(row['id']);
      final track = LocalMusicTrack(
        id: id.isEmpty ? 'p:${path.hashCode.toUnsigned(32)}' : id,
        path: path,
        fileName: fileName,
        title: title,
        artist: artist,
        album: album,
        durationMs: durationMs,
        sizeBytes: sizeBytes,
        modifiedAtMs: modifiedAt,
        extension: ext,
        mimeType: mime.isEmpty ? (_mimeByExt[ext] ?? '') : mime,
        coverPath: nativeCover,
      );
      byPath[path] = track;
    }
    final out = byPath.values.toList(growable: false)..sort(compareLocalTracks);
    return out;
  }
}

class LocalMusicException implements Exception {
  const LocalMusicException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// audio_metadata_reader 有对应 writer 的容器：只有这些格式能写回标签，
const Set<String> kEditableTagExtensions = <String>{
  'mp3',
  'flac',
  'm4a',
  'mp4',
  'wav',
  'ape',
};

bool isEditableTagExtension(String extension) =>
    kEditableTagExtensions.contains(extension.trim().toLowerCase());

int compareLocalTracks(LocalMusicTrack a, LocalMusicTrack b) {
  final byTitle = normalizeLocalSearchText(a.title)
      .compareTo(normalizeLocalSearchText(b.title));
  if (byTitle != 0) return byTitle;
  return a.fileName.compareTo(b.fileName);
}

/// 文件名主体清洗：去掉路径分隔符与非法字符，避免重复附加音频扩展名。
String sanitizeFileBaseName(String raw) {
  var text = raw.trim();
  final dot = text.lastIndexOf('.');
  if (dot > 0) {
    final tail = text.substring(dot + 1).toLowerCase();
    if (_audioExtensionsForName.contains(tail)) {
      text = text.substring(0, dot);
    }
  }
  text = text.replaceAll(RegExp(r'[/\\:*?"<>|]'), '').trim();
  text = text.replaceAll(RegExp(r'\s+'), ' ');
  if (text == '.' || text == '..') return '';
  return text;
}

const Set<String> _audioExtensionsForName = <String>{
  'mp3',
  'flac',
  'm4a',
  'aac',
  'wav',
  'ogg',
  'opus',
  'aiff',
  'aif',
  'caf',
};

const Set<String> _metadataExtensions = <String>{
  '.mp3',
  '.flac',
  '.m4a',
  '.mp4',
  '.ogg',
  '.opus',
  '.wav',
  '.aif',
  '.aiff',
  '.aifc',
  '.ape',
};

const Map<String, String> _mimeByExt = <String, String>{
  'mp3': 'audio/mpeg',
  'flac': 'audio/flac',
  'm4a': 'audio/mp4',
  'aac': 'audio/aac',
  'wav': 'audio/wav',
  'ogg': 'audio/ogg',
  'opus': 'audio/opus',
  'aiff': 'audio/aiff',
  'aif': 'audio/aiff',
};

int _fileSizeOf(String path, int fallback) {
  try {
    final file = File(path);
    if (file.existsSync()) return file.lengthSync();
  } catch (_) {}
  return fallback;
}

String _readString(Object? value) => '${value ?? ''}'.trim();

int _readInt(Object? value) {
  if (value is num && value.isFinite) return value.toInt();
  return int.tryParse('${value ?? ''}') ?? 0;
}

String _cleanTag(Object? value) {
  final text = '${value ?? ''}'.trim();
  if (text.isEmpty) return '';
  final lower = text.toLowerCase();
  if (lower == '<unknown>' || lower == 'unknown' || lower == '未知艺术家') {
    return '';
  }
  return text.replaceAll(RegExp(r'\s+'), ' ');
}

String _fileNameOf(String path) {
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash >= 0 ? normalized.substring(slash + 1) : normalized;
}

String _extensionOf(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot < 0 || dot == fileName.length - 1) return '';
  return fileName.substring(dot + 1).toLowerCase();
}

String _stemOf(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0) return fileName;
  return fileName.substring(0, dot);
}

/// 文件名常见命名 `歌手 - 歌名` 的兜底解析；解析不出歌手时保持歌名为文件名。
(String artist, String title) _parseArtistTitle(String stem) {
  for (final sep in const <String>[' - ', ' – ', ' — ', '-']) {
    final index = stem.indexOf(sep);
    if (index > 0 && index + sep.length < stem.length) {
      final left = stem.substring(0, index).trim();
      final right = stem.substring(index + sep.length).trim();
      if (left.isNotEmpty && right.isNotEmpty) return (left, right);
    }
  }
  return ('', stem.trim());
}
