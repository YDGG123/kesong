import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/cache_models.dart';

class AudioExportException implements Exception {
  const AudioExportException(this.message);
  final String message;

  @override
  String toString() => message;
}

@immutable
class AudioExportFile {
  const AudioExportFile({required this.path, required this.name});

  final String path;
  final String name;
}

@immutable
class AudioExportReceipt {
  const AudioExportReceipt({required this.count, this.directory});

  final int count;

  /// Android 保存目录；iOS 走系统分享面板时为空。
  final String? directory;
}

/// 导出原始音频文件：iOS 拉起系统分享面板（可存储到「文件」），
/// Android 保存到公共音乐目录。测试里用 fake 覆盖。
abstract interface class AudioExportService {
  Future<AudioExportReceipt> exportFiles(List<AudioExportFile> files);
}

class KesongAudioExportService implements AudioExportService {
  const KesongAudioExportService({
    this.channel = const MethodChannel('com.yd.kesong.music/share'),
  });

  final MethodChannel channel;

  @override
  Future<AudioExportReceipt> exportFiles(List<AudioExportFile> files) async {
    if (files.isEmpty) throw const AudioExportException('没有可导出的歌曲');
    try {
      final raw = await channel.invokeMethod<Object?>('exportAudio', {
        'files': [
          for (final file in files) {'path': file.path, 'name': file.name},
        ],
      });
      final map = raw is Map
          ? raw.map((key, value) => MapEntry<String, dynamic>('$key', value))
          : const <String, dynamic>{};
      final count = (map['count'] as num?)?.toInt() ?? files.length;
      final dir = map['dir'] as String?;
      return AudioExportReceipt(
        count: count,
        directory: dir == null || dir.isEmpty ? null : dir,
      );
    } on MissingPluginException {
      throw const AudioExportException('当前设备暂未接入导出能力');
    } on PlatformException catch (error) {
      throw AudioExportException(error.message ?? '导出失败，请稍后再试');
    }
  }
}

final audioExportServiceProvider = Provider<AudioExportService>(
  (ref) => const KesongAudioExportService(),
);

const Set<String> _audioExtensions = <String>{
  'mp3',
  'flac',
  'm4a',
  'aac',
  'ogg',
  'opus',
  'wav',
  'wma',
  'ape',
};

/// 取缓存文件扩展名，限定在常见音频格式内；未知格式回退 m4a。
String audioExportExtension(String path) {
  final clean = path.split('?').first;
  final slash = clean.lastIndexOf('/');
  final dot = clean.lastIndexOf('.');
  if (dot > slash + 1 && dot < clean.length - 1) {
    final ext = clean.substring(dot + 1).toLowerCase();
    if (_audioExtensions.contains(ext)) return ext;
  }
  return 'm4a';
}

String _cleanFilePart(String raw) {
  var cleaned = raw
      .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  cleaned = cleaned.replaceAll(RegExp(r'[. ]+$'), '');
  return cleaned;
}

/// 导出文件名：`歌手 - 歌名.扩展名`，清理非法字符与首尾空白。
String buildAudioExportName({
  required String artist,
  required String title,
  required String sourcePath,
}) {
  final cleanArtist = _cleanFilePart(artist);
  final cleanTitle = _cleanFilePart(title);
  var stem = switch ((cleanArtist.isEmpty, cleanTitle.isEmpty)) {
    (true, true) => '可颂音乐',
    (true, false) => cleanTitle,
    (false, true) => cleanArtist,
    (false, false) => '$cleanArtist - $cleanTitle',
  };
  final runes = stem.runes.toList(growable: false);
  if (runes.length > 90) {
    stem = String.fromCharCodes(runes.take(90)).trim();
    if (stem.isEmpty) stem = '可颂音乐';
  }
  return '$stem.${audioExportExtension(sourcePath)}';
}

String _uniqueExportName(String desired, Set<String> used) {
  var candidate = desired;
  var index = 2;
  final dot = desired.lastIndexOf('.');
  final stem = dot > 0 ? desired.substring(0, dot) : desired;
  final ext = dot > 0 ? desired.substring(dot) : '';
  while (used.contains(candidate.toLowerCase())) {
    candidate = '$stem ($index)$ext';
    index += 1;
  }
  used.add(candidate.toLowerCase());
  return candidate;
}

/// 把一批缓存条目转成带友好文件名、同批不重名的导出列表。
List<AudioExportFile> buildAudioExportFiles(Iterable<CacheEntry> entries) {
  final used = <String>{};
  final out = <AudioExportFile>[];
  for (final entry in entries) {
    final desired = buildAudioExportName(
      artist: entry.track.artist,
      title: entry.track.title,
      sourcePath: entry.file,
    );
    out.add(
      AudioExportFile(path: entry.file, name: _uniqueExportName(desired, used)),
    );
  }
  return out;
}
