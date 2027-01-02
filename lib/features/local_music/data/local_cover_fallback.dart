import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/diagnostics/kesong_log.dart';
import '../../player/data/aggregate_search.dart' show normalizeKeyPart;
import '../../player/data/kesong_http.dart';
import '../../player/data/music_catalog.dart';
import '../../player/player_controller.dart' show musicCatalogProvider;
import '../../player/models/track.dart';
import 'local_music_native.dart';
import 'local_music_tags.dart';

/// 本地音乐封面解析：同目录图片/内嵌封面重抽 + 按歌名歌手在线匹配封面。
abstract interface class LocalCoverResolver {
  /// 对给定音频路径重抽内嵌封面或同目录封面，返回 `音频路径 -> 封面缓存路径`（没抽到的路径不在结果里）。
  Future<Map<String, String>> extractLocalCovers(List<String> paths);

  /// 按歌名 + 歌手（+ 时长容差）在线搜索匹配封面并下载到封面缓存目录，
  Future<String> fetchOnlineCover({
    required String title,
    required String artist,
    Duration? duration,
  });
}

/// 默认封面缓存目录：优先原生 `coverCacheDir`（iOS Caches/local_covers、Android filesDir/local_covers），
Future<String> defaultLocalCoverCacheDir() async {
  try {
    final nativeDir = await LocalMusicNative().coverCacheDir();
    if (nativeDir != null && nativeDir.trim().isNotEmpty) {
      final dir = Directory(nativeDir.trim());
      if (!dir.existsSync()) dir.createSync(recursive: true);
      return dir.path;
    }
  } catch (_) {}
  final fallback = Directory(
    '${Directory.systemTemp.path}/kesong_local_covers',
  );
  if (!fallback.existsSync()) fallback.createSync(recursive: true);
  return fallback.path;
}

/// 在线封面图片下载器：只接受 http/https、8 秒超时、最大 6MB，失败返回 null（不抛异常）。
Future<Uint8List?> downloadCoverImageBytes(Uri uri) async {
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 6)
    ..idleTimeout = const Duration(seconds: 10)
    ..autoUncompress = true;
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 8));
    request.headers.set(
      HttpHeaders.userAgentHeader,
      KesongHttpClient.defaultUserAgent,
    );
    request.headers.set(HttpHeaders.acceptHeader, 'image/*,*/*;q=0.8');
    final response = await request.close().timeout(const Duration(seconds: 8));
    if (response.statusCode != 200) return null;
    if (response.contentLength > 6 * 1024 * 1024) return null;
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 8))) {
      builder.add(chunk);
      if (builder.length > 6 * 1024 * 1024) return null;
    }
    final bytes = builder.takeBytes();
    return bytes.isEmpty ? null : bytes;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

final localCoverCacheDirLoaderProvider = Provider<Future<String> Function()>((
  ref,
) {
  return defaultLocalCoverCacheDir;
});

final localCoverImageDownloaderProvider =
    Provider<Future<Uint8List?> Function(Uri)>((ref) {
      return downloadCoverImageBytes;
    });

final localCoverResolverProvider = Provider<LocalCoverResolver>((ref) {
  return DefaultLocalCoverResolver(
    catalog: ref.watch(musicCatalogProvider),
    downloader: ref.watch(localCoverImageDownloaderProvider),
    coverDirLoader: ref.watch(localCoverCacheDirLoaderProvider),
  );
});

/// 把候选封面地址规范成可请求的 http/https 地址；协议相对 URL 补 https。
Uri? normalizeCoverImageUri(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;
  final candidate = text.startsWith('//') ? 'https:$text' : text;
  final uri = Uri.tryParse(candidate);
  if (uri == null) return null;
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  return uri;
}

/// 在线候选是否和本地曲目是同一首歌：歌名标准化后相等，歌手互相包含，
bool localCoverCandidateMatches({
  required String title,
  required String artist,
  Duration? duration,
  required Track candidate,
}) {
  final titleKey = normalizeKeyPart(title);
  final artistKey = normalizeKeyPart(artist);
  if (titleKey.isEmpty || artistKey.isEmpty) return false;
  if (normalizeKeyPart(candidate.title) != titleKey) return false;
  final candidateArtist = normalizeKeyPart(candidate.artist);
  if (candidateArtist.isEmpty) return false;
  if (!(artistKey == candidateArtist ||
      artistKey.contains(candidateArtist) ||
      candidateArtist.contains(artistKey))) {
    return false;
  }
  final localMs = duration?.inMilliseconds ?? 0;
  final candidateSeconds = candidate.duration ?? 0;
  if (localMs > 0 && candidateSeconds > 0) {
    final diffMs = (localMs - candidateSeconds * 1000).abs();
    if (diffMs > 10000) return false;
  }
  return true;
}

/// 根据图片魔数判断真实格式，只接受 jpg / png / webp。
String? coverImageExtension(Uint8List bytes) {
  if (bytes.length < 12) return null;
  if (bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF) return 'jpg';
  if (bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47 &&
      bytes[4] == 0x0D &&
      bytes[5] == 0x0A &&
      bytes[6] == 0x1A &&
      bytes[7] == 0x0A) {
    return 'png';
  }
  if (bytes[0] == 0x52 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x46 &&
      bytes[8] == 0x57 &&
      bytes[9] == 0x45 &&
      bytes[10] == 0x42 &&
      bytes[11] == 0x50) {
    return 'webp';
  }
  return null;
}

class DefaultLocalCoverResolver implements LocalCoverResolver {
  DefaultLocalCoverResolver({
    required this.catalog,
    required this.downloader,
    required this.coverDirLoader,
    LocalMusicTagService? tagService,
  }) : _tags = tagService;

  final MusicCatalog catalog;
  final Future<Uint8List?> Function(Uri) downloader;
  final Future<String> Function() coverDirLoader;
  LocalMusicTagService? _tags;
  Future<String>? _coverDirFuture;

  final Map<String, Future<String>> _inFlight = <String, Future<String>>{};
  final Set<String> _missed = <String>{};
  static const Set<String> _imageExts = <String>{'jpg', 'png', 'webp'};

  Future<String> _coverDir() {
    return _coverDirFuture ??= coverDirLoader().then((dir) {
      final directory = Directory(dir);
      if (!directory.existsSync()) directory.createSync(recursive: true);
      return dir;
    });
  }

  LocalMusicTagService get _tagService {
    return _tags ??= LocalMusicTagService(coverDirLoader: _coverDir);
  }

  @override
  Future<Map<String, String>> extractLocalCovers(List<String> paths) async {
    if (paths.isEmpty) return const <String, String>{};
    try {
      final dir = await _coverDir();
      final result = await _tagService.scanTags(paths, coverDirOverride: dir);
      final out = <String, String>{};
      for (final entry in result.entries) {
        if (entry.value.coverPath.isNotEmpty) {
          out[entry.key] = entry.value.coverPath;
        }
      }
      return out;
    } catch (error) {
      KesongLog.instance.warn(
        'local',
        'local.cover.extract_failed',
        message: '重新抽取本地封面失败',
        fields: <String, Object?>{'count': paths.length, 'error': '$error'},
      );
      return const <String, String>{};
    }
  }

  @override
  Future<String> fetchOnlineCover({
    required String title,
    required String artist,
    Duration? duration,
  }) {
    final cleanTitle = title.trim();
    final cleanArtist = artist.trim();
    if (cleanTitle.isEmpty || cleanArtist.isEmpty || cleanArtist == '未知歌手') {
      return Future<String>.value('');
    }
    final key =
        '${normalizeKeyPart(cleanTitle)}|${normalizeKeyPart(cleanArtist)}';
    if (_missed.contains(key)) return Future<String>.value('');
    return _inFlight.putIfAbsent(key, () {
      return _fetchOnlineCover(
        key: key,
        title: cleanTitle,
        artist: cleanArtist,
        duration: duration,
      ).whenComplete(() {
        _inFlight.remove(key);
      });
    });
  }

  Future<String> _fetchOnlineCover({
    required String key,
    required String title,
    required String artist,
    Duration? duration,
  }) async {
    final log = KesongLog.instance;
    try {
      final dir = await _coverDir();
      final fileKey = md5.convert(utf8.encode(key)).toString();
      for (final ext in _imageExts) {
        final cached = File('$dir/online_$fileKey.$ext');
        if (cached.existsSync() && cached.lengthSync() > 0) {
          return cached.path;
        }
      }
      final result = await catalog
          .search('$title $artist', page: 1, pageSize: 10)
          .timeout(const Duration(seconds: 8));
      final candidates = <Track>[];
      for (final item in result.items) {
        candidates.add(item);
        candidates.addAll(item.alts);
      }
      String? coverUrl;
      String? matchedSource;
      for (final candidate in candidates) {
        if (!localCoverCandidateMatches(
          title: title,
          artist: artist,
          duration: duration,
          candidate: candidate,
        )) {
          continue;
        }
        final url = candidate.cover?.trim() ?? '';
        if (normalizeCoverImageUri(url) == null) continue;
        coverUrl = url;
        matchedSource = candidate.source.id;
        break;
      }
      if (coverUrl == null) {
        _missed.add(key);
        log.info(
          'local',
          'local.cover.online.miss',
          message: '在线未匹配到本地曲目封面',
          fields: <String, Object?>{
            'title': title,
            'artist': artist,
            'candidates': candidates.length,
          },
        );
        return '';
      }
      final bytes = await downloader(normalizeCoverImageUri(coverUrl)!)
          .timeout(const Duration(seconds: 10));
      if (bytes == null || bytes.isEmpty) {
        // 网络失败不记入 _missed，下次进入页面/重新播放还能再试。
        log.warn(
          'local',
          'local.cover.online.failed',
          message: '在线封面下载失败',
          fields: <String, Object?>{
            'title': title,
            'artist': artist,
            'source': matchedSource,
          },
        );
        return '';
      }
      final ext = coverImageExtension(bytes);
      if (ext == null) {
        _missed.add(key);
        log.warn(
          'local',
          'local.cover.online.invalid',
          message: '在线封面不是可识别的 jpg/png/webp 图片',
          fields: <String, Object?>{
            'title': title,
            'artist': artist,
            'bytes': bytes.length,
          },
        );
        return '';
      }
      final target = File('$dir/online_$fileKey.$ext');
      final tmp = File('${target.path}.tmp');
      tmp.writeAsBytesSync(bytes, flush: true);
      tmp.renameSync(target.path);
      log.info(
        'local',
        'local.cover.online.ok',
        message: '在线补齐本地曲目封面',
        fields: <String, Object?>{
          'title': title,
          'artist': artist,
          'source': matchedSource,
          'coverPath': target.path,
        },
      );
      return target.path;
    } catch (error) {
      log.warn(
        'local',
        'local.cover.online.failed',
        message: '在线补封面异常，保持占位',
        fields: <String, Object?>{
          'title': title,
          'artist': artist,
          'error': '$error',
        },
      );
      return '';
    }
  }
}
