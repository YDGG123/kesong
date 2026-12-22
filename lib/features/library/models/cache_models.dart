import 'package:flutter/foundation.dart';

import '../../player/models/track.dart';

/// 一条离线缓存记录。音频文件在原生沙盒里，其余元数据都在本地索引里。
@immutable
class CacheEntry {
  const CacheEntry({
    required this.id,
    required this.track,
    required this.file,
    required this.size,
    required this.addedAt,
    required this.atime,
    required this.viaSource,
    this.viaRef,
    this.viaResolver,
    this.coverPath,
    this.kbps,
    this.duration,
    this.lrc,
    this.lyricV,
    this.bitrate,
    this.resolveRev,
    this.upgradeSkippedFor,
  });

  final String id;
  final Track track;
  final String file;
  final int size;
  final int addedAt;
  final int atime;

  /// 实际出声的音源与解析器，换源后重新缓存时用来判断是否同一版本。
  final String viaSource;
  final String? viaRef;
  final String? viaResolver;

  /// 封面已落到沙盒时的本地路径。
  final String? coverPath;
  final int? kbps;
  final double? duration;
  final String? lrc;
  final int? lyricV;
  final int? bitrate;

  /// 取流规则版本：旧版本用错了 album_audio_id，酷狗高品/无损缓存可能是别的歌。
  final int? resolveRev;

  /// 已经尝试过在线升级但没换到明显更好的文件时，记下当时的音质偏好名。
  final String? upgradeSkippedFor;

  bool get hasCover => (coverPath ?? '').isNotEmpty;

  String get qualityLabel {
    final rate = kbps ?? 0;
    if (rate >= 700) return '无损';
    if (rate >= 192) return '高品';
    if (rate > 0) return '标准';
    return '音频';
  }

  CacheEntry copyWith({
    Object? track = _unset,
    Object? file = _unset,
    int? size,
    int? addedAt,
    int? atime,
    String? viaSource,
    Object? viaRef = _unset,
    Object? viaResolver = _unset,
    Object? coverPath = _unset,
    Object? kbps = _unset,
    Object? duration = _unset,
    Object? lrc = _unset,
    Object? lyricV = _unset,
    Object? bitrate = _unset,
    Object? upgradeSkippedFor = _unset,
  }) {
    return CacheEntry(
      id: id,
      track: identical(track, _unset) ? this.track : track as Track,
      file: identical(file, _unset) ? this.file : file as String,
      size: size ?? this.size,
      addedAt: addedAt ?? this.addedAt,
      atime: atime ?? this.atime,
      viaSource: viaSource ?? this.viaSource,
      viaRef: identical(viaRef, _unset) ? this.viaRef : viaRef as String?,
      viaResolver: identical(viaResolver, _unset)
          ? this.viaResolver
          : viaResolver as String?,
      coverPath: identical(coverPath, _unset)
          ? this.coverPath
          : coverPath as String?,
      kbps: identical(kbps, _unset) ? this.kbps : kbps as int?,
      duration: identical(duration, _unset)
          ? this.duration
          : duration as double?,
      lrc: identical(lrc, _unset) ? this.lrc : lrc as String?,
      lyricV: identical(lyricV, _unset) ? this.lyricV : lyricV as int?,
      bitrate: identical(bitrate, _unset) ? this.bitrate : bitrate as int?,
      resolveRev: resolveRev,
      upgradeSkippedFor: identical(upgradeSkippedFor, _unset)
          ? this.upgradeSkippedFor
          : upgradeSkippedFor as String?,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'track': track.toJson(),
    'file': file,
    'size': size,
    'addedAt': addedAt,
    'atime': atime,
    'via': viaSource,
    if (viaRef != null) 'viaRef': viaRef,
    if (viaResolver != null) 'viaResolver': viaResolver,
    if (coverPath != null) 'coverPath': coverPath,
    if (kbps != null) 'kbps': kbps,
    if (duration != null) 'duration': duration,
    if (lrc != null) 'lrc': lrc,
    if (lyricV != null) 'lyricV': lyricV,
    if (bitrate != null) 'bitrate': bitrate,
    if (resolveRev != null) 'rv': resolveRev,
    if (upgradeSkippedFor != null) 'upgradeSkippedFor': upgradeSkippedFor,
  };

  static CacheEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final file = raw['file'];
    final track = Track.fromJson(raw['track']);
    if (id is! String || id.isEmpty || file is! String || track == null) {
      return null;
    }
    final sizeRaw = raw['size'];
    final addedRaw = raw['addedAt'];
    final atimeRaw = raw['atime'];
    final kbpsRaw = raw['kbps'];
    final durRaw = raw['duration'];
    final bitrateRaw = raw['bitrate'];
    final lyricVRaw = raw['lyricV'];
    final resolveRevRaw = raw['rv'];
    return CacheEntry(
      id: id,
      track: track,
      file: migrateLegacyCachePath(file),
      size: sizeRaw is num ? sizeRaw.toInt() : 0,
      addedAt: addedRaw is num ? addedRaw.toInt() : 0,
      atime: atimeRaw is num ? atimeRaw.toInt() : 0,
      viaSource: raw['via'] as String? ?? track.source.id,
      viaRef: raw['viaRef'] as String?,
      viaResolver: raw['viaResolver'] as String?,
      coverPath: raw['coverPath'] == null
          ? null
          : migrateLegacyCachePath(raw['coverPath'] as String),
      kbps: kbpsRaw is num ? kbpsRaw.toInt() : null,
      duration: durRaw is num ? durRaw.toDouble() : null,
      lrc: raw['lrc'] as String?,
      lyricV: lyricVRaw is num ? lyricVRaw.toInt() : null,
      bitrate: bitrateRaw is num ? bitrateRaw.toInt() : null,
      resolveRev: resolveRevRaw is num ? resolveRevRaw.toInt() : null,
      upgradeSkippedFor: raw['upgradeSkippedFor'] as String?,
    );
  }
}

const Object _unset = Object();

/// 旧版缓存目录（改名前）→ 当前目录。
String migrateLegacyCachePath(String path) {
  final out = path
      .replaceAll('/moe-audio/', '/kesong-audio/')
      .replaceAll('/moe-cover/', '/kesong-cover/');
  if (out.endsWith('/moe-audio')) {
    return '${out.substring(0, out.length - '/moe-audio'.length)}/kesong-audio';
  }
  if (out.endsWith('/moe-cover')) {
    return '${out.substring(0, out.length - '/moe-cover'.length)}/kesong-cover';
  }
  return out;
}

@immutable
class CacheProgress {
  const CacheProgress({
    required this.state,
    this.received = 0,
    this.total = 0,
    this.message,
  });

  final String state; // queued / downloading / error
  final int received;
  final int total;
  final String? message;

  bool get isError => state == 'error';
  bool get isActive => state == 'queued' || state == 'downloading';
  double? get fraction =>
      total > 0 ? (received / total).clamp(0.0, 1.0).toDouble() : null;
}

@immutable
class CacheState {
  const CacheState({
    this.entries = const <String, CacheEntry>{},
    this.progress = const <String, CacheProgress>{},
    this.ready = false,
    this.available = false,
    this.coverDir = '',
    this.error,
  });

  final Map<String, CacheEntry> entries;
  final Map<String, CacheProgress> progress;
  final bool ready;

  /// 当前平台是否接入了原生缓存内核（iOS 已接，安卓在 M5 对齐）。
  final bool available;
  final String coverDir;
  final String? error;

  Iterable<CacheEntry> get sortedEntries {
    final list = entries.values.toList()
      ..sort((a, b) => b.atime.compareTo(a.atime));
    return list;
  }

  int get totalBytes =>
      entries.values.fold<int>(0, (sum, entry) => sum + entry.size);
  int get count => entries.length;
  int get activeCount => progress.values.where((item) => item.isActive).length;
  int get errorCount => progress.values.where((item) => item.isError).length;

  CacheState copyWith({
    Map<String, CacheEntry>? entries,
    Map<String, CacheProgress>? progress,
    bool? ready,
    bool? available,
    String? coverDir,
    Object? error = _unset,
  }) {
    return CacheState(
      entries: entries ?? this.entries,
      progress: progress ?? this.progress,
      ready: ready ?? this.ready,
      available: available ?? this.available,
      coverDir: coverDir ?? this.coverDir,
      error: identical(error, _unset) ? this.error : error as String?,
    );
  }
}

String formatCacheBytes(int bytes) {
  if (bytes < 1024) return '${bytes}B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)}KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)}MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)}GB';
}
