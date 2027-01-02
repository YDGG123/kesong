import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../player/models/track.dart';
import '../local_music_models.dart';

const MethodChannel _localMusicChannel = MethodChannel(
  'com.yd.kesong.music/local_music',
);

/// iOS 沙盒 Documents 根目录；Android 与测试环境返回 null。
Future<String?> readLocalMusicDocumentsRoot() async {
  // 只有 iOS 沙盒路径需要重挂；其它平台与测试环境不查平台通道。
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return null;
  try {
    return await _localMusicChannel.invokeMethod<String>('documentsDir');
  } catch (_) {
    return null;
  }
}

/// 封面缓存目录；重挂 iOS 容器路径后封面路径也要指向新容器。
Future<String?> readLocalMusicCoverCacheDir() async {
  try {
    return await _localMusicChannel.invokeMethod<String>('coverCacheDir');
  } catch (_) {
    return null;
  }
}

/// 把 iOS 沙盒里持久化的绝对路径改挂到当前 Documents 根目录。
String rebaseDocumentsPath(String path, String documentsRoot) {
  if (path.isEmpty || documentsRoot.isEmpty) return path;
  final root = documentsRoot.endsWith('/')
      ? documentsRoot.substring(0, documentsRoot.length - 1)
      : documentsRoot;
  if (root.isEmpty) return path;
  if (path == root || path.startsWith('$root/')) return path;
  const marker = '/Documents/';
  final index = path.indexOf(marker);
  if (index < 0) return path;
  final relative = path.substring(index + marker.length);
  if (relative.isEmpty) return path;
  return '$root/$relative';
}

String _rebaseCoverPath(String coverPath, String coverDir) {
  if (coverPath.isEmpty || coverDir.isEmpty) return coverPath;
  final base = coverDir.endsWith('/')
      ? coverDir.substring(0, coverDir.length - 1)
      : coverDir;
  if (base.isEmpty) return coverPath;
  if (coverPath.startsWith('$base/')) return coverPath;
  final slash = coverPath.lastIndexOf('/');
  final name = slash >= 0 ? coverPath.substring(slash + 1) : coverPath;
  if (name.isEmpty) return coverPath;
  return '$base/$name';
}

/// 重建 iOS 本地曲目路径与封面路径；其它平台原样返回。
LocalMusicTrack rebaseLocalMusicTrack(
  LocalMusicTrack track,
  String documentsRoot,
  String coverDir,
) {
  if (documentsRoot.isEmpty) return track;
  var path = track.path;
  if (track.id.startsWith('i:')) {
    final relative = track.id.substring(2);
    final root = documentsRoot.endsWith('/')
        ? documentsRoot.substring(0, documentsRoot.length - 1)
        : documentsRoot;
    if (relative.isNotEmpty) path = '$root/$relative';
  } else {
    path = rebaseDocumentsPath(path, documentsRoot);
  }
  final coverPath = _rebaseCoverPath(track.coverPath, coverDir);
  if (path == track.path && coverPath == track.coverPath) return track;
  return LocalMusicTrack(
    id: track.id,
    path: path,
    fileName: track.fileName,
    title: track.title,
    artist: track.artist,
    album: track.album,
    durationMs: track.durationMs,
    sizeBytes: track.sizeBytes,
    modifiedAtMs: track.modifiedAtMs,
    extension: track.extension,
    mimeType: track.mimeType,
    coverPath: coverPath,
  );
}

/// 最近播放 / 播放会话里缓存的本地 Track 同样重挂路径；非本地曲目原样返回。
Track rebaseLocalTrackData(Track track, String documentsRoot, String coverDir) {
  if (documentsRoot.isEmpty || track.source.id != MusicSource.local.id) {
    return track;
  }
  final rawPath = track.data['localPath'];
  final rawCover = track.data['localCoverPath'];
  final nextPath = rawPath is String
      ? rebaseDocumentsPath(rawPath, documentsRoot)
      : rawPath;
  final nextCover = rawCover is String && rawCover.isNotEmpty
      ? _rebaseCoverPath(rawCover, coverDir)
      : rawCover;
  if (nextPath == rawPath && nextCover == rawCover) return track;
  final data = Map<String, dynamic>.of(track.data);
  if (nextPath is String && nextPath.isNotEmpty) data['localPath'] = nextPath;
  if (nextCover is String && nextCover.isNotEmpty) {
    data['localCoverPath'] = nextCover;
  }
  return track.copyWith(data: data);
}
