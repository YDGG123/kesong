import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';

/// 从音频文件里提取出的标签与封面信息（封面已落到 [LocalMusicTagService.coverDir]）。
class LocalTagInfo {
  const LocalTagInfo({
    this.title = '',
    this.artist = '',
    this.album = '',
    this.durationMs = 0,
    this.coverPath = '',
    this.coverOrigin = '',
  });

  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final String coverPath;

  /// 封面来源诊断：`embedded` / `sidecar` / 空字符串表示没有抽到。
  final String coverOrigin;
}

/// 本地音乐标签读写服务：所有重活放在后台 isolate，避免卡 UI。
class LocalMusicTagService {
  LocalMusicTagService({Future<String> Function()? coverDirLoader})
    : _coverDirLoader = coverDirLoader ?? defaultCoverCacheDir;

  final Future<String> Function() _coverDirLoader;
  String? _coverDir;

  static Future<String> defaultCoverCacheDir() async {
    final dir = Directory('${Directory.systemTemp.path}/kesong_local_covers');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  Future<String> coverDir() async {
    final cached = _coverDir;
    if (cached != null && cached.isNotEmpty) return cached;
    final resolved = await _coverDirLoader();
    _coverDir = resolved;
    return resolved;
  }

  /// 批量读取标签与内嵌封面；封面写入 [coverDir] 下以文件路径 md5 命名的图片文件。
  Future<Map<String, LocalTagInfo>> scanTags(
    List<String> paths, {
    String? coverDirOverride,
  }) async {
    if (paths.isEmpty) return const <String, LocalTagInfo>{};
    final dirPath = coverDirOverride ?? await coverDir();
    final result = await Isolate.run(
      () => _extractBatch(<Object?>[paths, dirPath]),
    );
    final out = <String, LocalTagInfo>{};
    for (final entry in result.entries) {
      final map = entry.value;
      out[entry.key] = LocalTagInfo(
        title: '${map['title'] ?? ''}',
        artist: '${map['artist'] ?? ''}',
        album: '${map['album'] ?? ''}',
        durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
        coverPath: '${map['coverPath'] ?? ''}',
        coverOrigin: '${map['coverOrigin'] ?? ''}',
      );
    }
    return out;
  }

  /// 播放时现读歌词：优先音频内嵌歌词（纯文本或 LRC 都交给 parseLyric 处理），
  Future<String?> readLyric(String path) async {
    if (path.isEmpty || path.startsWith('ipod-library://')) return null;
    return Isolate.run(() {
      try {
        final file = File(path);
        var embedded = '';
        if (file.existsSync()) {
          try {
            final meta = readMetadata(file, getImage: false);
            embedded = meta.lyrics?.trim() ?? '';
          } catch (_) {
            embedded = '';
          }
        }
        if (embedded.isNotEmpty) return embedded;
        return readSidecarLyric(path);
      } catch (_) {
        return null;
      }
    });
  }

  /// 用 `updateMetadata` 写回歌名/歌手/专辑；写前备份，失败回滚原文件。
  Future<void> writeTags({
    required String path,
    String? title,
    String? artist,
    String? album,
  }) async {
    await Isolate.run(() {
      final file = File(path);
      if (!file.existsSync()) {
        throw LocalTagException('文件已不存在，无法修改标签');
      }
      // 备份放系统临时目录，不在原文件旁边新建文件（Android 共享目录里没有新建文件的权限）。
      final backup = File(
        '${Directory.systemTemp.path}/kesong_tag_backup_'
        '${DateTime.now().microsecondsSinceEpoch}_${path.hashCode}.bak',
      );
      var backedUp = false;
      try {
        file.copySync(backup.path);
        backedUp = true;
        updateMetadata(file, (meta) {
          if (title != null) meta.setTitle(title);
          if (artist != null) meta.setArtist(artist);
          if (album != null) meta.setAlbum(album);
        });
        // 回读确认真的写进去了：没有对应格式 writer（或标签区不支持）时库会静默不写。
        final verify = readMetadata(file, getImage: false);
        bool sameText(String? expected, String? actual) =>
            expected == null || expected.trim() == (actual ?? '').trim();
        if (!sameText(title, verify.title) ||
            !sameText(artist, verify.artist) ||
            !sameText(album, verify.album)) {
          throw const LocalTagException('写入后标签校验失败，这个文件可能不支持编辑标签');
        }
        try {
          if (backup.existsSync()) backup.deleteSync();
        } catch (_) {}
      } catch (error) {
        if (backedUp && backup.existsSync()) {
          try {
            file.writeAsBytesSync(backup.readAsBytesSync(), flush: true);
            backup.deleteSync();
          } catch (_) {
            // 回滚也失败时保留备份文件供排查。
          }
        }
        if (error is LocalTagException) rethrow;
        throw LocalTagException('保存标签失败：$error');
      }
    });
  }

  /// 删除封面缓存（删歌后清理）。
  Future<void> deleteCover(String coverPath) async {
    if (coverPath.isEmpty) return;
    try {
      final file = File(coverPath);
      if (file.existsSync()) await file.delete();
    } catch (_) {}
  }
}

class LocalTagException implements Exception {
  const LocalTagException(this.message);
  final String message;

  @override
  String toString() => message;
}

Map<String, Map<String, Object?>> _extractBatch(List<Object?> args) {
  final paths = (args[0]! as List).cast<String>();
  final coverDirPath = args[1] as String;
  final coverDir = coverDirPath.isEmpty
      ? null
      : (Directory(coverDirPath)..createSync(recursive: true));
  final out = <String, Map<String, Object?>>{};
  for (final path in paths) {
    try {
      final file = File(path);
      if (!file.existsSync()) continue;
      final meta = readMetadata(file, getImage: true);
      var coverPath = '';
      var coverOrigin = '';
      final pictures = meta.pictures;
      if (coverDir != null && pictures.isNotEmpty) {
        Picture? best;
        for (final pic in pictures) {
          if (best == null || pic.bytes.length > best.bytes.length) best = pic;
        }
        final bytes = best?.bytes;
        if (bytes != null && bytes.isNotEmpty) {
          final key = md5.convert(utf8.encode(path)).toString();
          final mime = (best?.mimetype ?? '').toLowerCase();
          final suffix = mime.contains('png') ? 'png' : 'jpg';
          final target = File('${coverDir.path}/$key.$suffix');
          target.writeAsBytesSync(bytes, flush: true);
          coverPath = target.path;
          coverOrigin = 'embedded';
        }
      }
      // 没有内嵌封面时回退同目录图片：同名优先，其次 cover / folder。
      if (coverPath.isEmpty && coverDir != null) {
        final sidecar = _readSidecarCover(path);
        if (sidecar != null) {
          final key = md5.convert(utf8.encode(path)).toString();
          final target = File('${coverDir.path}/$key.${sidecar.ext}');
          target.writeAsBytesSync(sidecar.bytes, flush: true);
          coverPath = target.path;
          coverOrigin = 'sidecar';
        }
      }
      out[path] = <String, Object?>{
        'title': (meta.title ?? '').trim(),
        'artist': (meta.artist ?? '').trim(),
        'album': (meta.album ?? '').trim(),
        'durationMs': meta.duration?.inMilliseconds ?? 0,
        'coverPath': coverPath,
        'coverOrigin': coverOrigin,
      };
    } catch (_) {
      // 单个文件标签损坏不影响其他文件。
    }
  }
  return out;
}

class _SidecarCover {
  const _SidecarCover(this.bytes, this.ext);
  final List<int> bytes;
  final String ext;
}

/// 在音频同目录找封面图：先同名 `<base>.jpg/.jpeg/.png/.webp`（大小写都试），
_SidecarCover? _readSidecarCover(String audioPath) {
  final slash = audioPath.lastIndexOf(RegExp(r'[/\\]'));
  final dot = audioPath.lastIndexOf('.');
  final base = dot > slash ? audioPath.substring(0, dot) : audioPath;
  final dir = slash >= 0 ? audioPath.substring(0, slash + 1) : '';
  final candidates = <String>[
    for (final ext in const <String>[
      'jpg',
      'jpeg',
      'png',
      'webp',
      'JPG',
      'JPEG',
      'PNG',
      'WEBP',
    ])
      '$base.$ext',
    for (final name in const <String>[
      'cover.jpg',
      'cover.jpeg',
      'cover.png',
      'cover.webp',
      'folder.jpg',
      'folder.jpeg',
      'folder.png',
      'folder.webp',
      'Cover.jpg',
      'Cover.jpeg',
      'Cover.png',
      'Cover.webp',
      'Folder.jpg',
      'Folder.jpeg',
      'Folder.png',
      'Folder.webp',
      'COVER.JPG',
      'COVER.JPEG',
      'COVER.PNG',
      'COVER.WEBP',
      'FOLDER.JPG',
      'FOLDER.JPEG',
      'FOLDER.PNG',
      'FOLDER.WEBP',
    ])
      '$dir$name',
  ];
  for (final candidate in candidates) {
    try {
      final file = File(candidate);
      if (!file.existsSync()) continue;
      final len = file.lengthSync();
      if (len <= 0 || len > 8 * 1024 * 1024) continue;
      final bytes = file.readAsBytesSync();
      final ext = candidate.toLowerCase().endsWith('.png')
          ? 'png'
          : candidate.toLowerCase().endsWith('.webp')
          ? 'webp'
          : 'jpg';
      return _SidecarCover(bytes, ext);
    } catch (_) {
      // 单个候选读失败继续试下一个。
    }
  }
  return null;
}

/// 读取音频文件同目录下的同名 `.lrc`（大小写都试，兼容 UTF-8 BOM）。
String? readSidecarLyric(String audioPath) {
  final slash = audioPath.lastIndexOf(RegExp(r'[/\\]'));
  final dot = audioPath.lastIndexOf('.');
  final base = dot > slash ? audioPath.substring(0, dot) : audioPath;
  for (final ext in const <String>['.lrc', '.LRC']) {
    final file = File('$base$ext');
    try {
      if (!file.existsSync()) continue;
      if (file.lengthSync() > 1024 * 1024) continue;
      var text = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      text = text.trim();
      if (text.isNotEmpty) return text;
    } catch (_) {
      // 单个候选读失败继续试下一个。
    }
  }
  return null;
}
