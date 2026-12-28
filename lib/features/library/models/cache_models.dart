import 'package:flutter/foundation.dart';

import '../../player/models/lyric.dart';
import '../../player/models/quality_preference.dart';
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
    this.lyricFormat,
    this.lyricV,
    this.bitrate,
    this.resolveRev,
    this.upgradeSkippedFor,
    this.upgradeSkippedAtMs,
    this.downloaded = false,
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

  /// 歌词原文格式（`lrc` / `krc` / `yrc` / `qrc`）；旧缓存没有时按内容自动识别。
  final String? lyricFormat;
  final int? lyricV;
  final int? bitrate;

  /// 取流规则版本：旧版本用错了 album_audio_id，酷狗高品/无损缓存可能是别的歌，
  /// 启动对账时按这个版本号把没标记的旧条目作废重下。
  final int? resolveRev;

  /// 已经尝试过在线升级但没换到明显更好的文件时，记下当时的音质偏好名
  /// （如 `lossless`）与标记时间 [upgradeSkippedAtMs]；仅在有效期内跳过重复升级。
  final String? upgradeSkippedFor;

  /// 「升级没换到更好文件」标记写入时间（epoch ms）。
  final int? upgradeSkippedAtMs;

  /// 同一音质偏好下的「升级无改善」标记是否仍在有效期内（默认 30 分钟）。
  /// 接口风控抖动恢复后允许再次在线升级，避免一次抖动把低档缓存永久锁死。
  bool isUpgradeSkippedRecently(
    AudioQualityPreference preference, {
    DateTime? now,
    Duration ttl = kCacheUpgradeSkipTtl,
  }) {
    if (upgradeSkippedFor != preference.name) return false;
    final ts = upgradeSkippedAtMs;
    if (ts == null || ts <= 0) return true;
    final current = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return current - ts < ttl.inMilliseconds;
  }

  /// 用户主动下载保留的歌曲：不参与自动缓存上限淘汰，清空自动缓存时保留。
  final bool downloaded;

  bool get hasCover => (coverPath ?? '').isNotEmpty;

  String get qualityLabel {
    final storedKbps = kbps ?? 0;
    final rate = storedKbps > 0
        ? storedKbps
        : ((bitrate ?? 0) > 0 ? (bitrate! / 1000).round() : 0);
    if (rate >= 700) return '无损';
    if (rate >= 192) return '高品';
    if (rate > 0) return '标准';
    return '音频';
  }

  int get qualityRank {
    final rate = bitrate ?? ((kbps ?? 0) > 0 ? (kbps! * 1000) : null);
    return qualityRankForBitrate(rate);
  }

  /// 码率未知时按够用处理，避免对已有缓存反复重新取流。
  bool meetsPreference(AudioQualityPreference preference) {
    final rank = qualityRank;
    return rank == 0 || rank >= preference.expectedRank;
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
    Object? lyricFormat = _unset,
    Object? lyricV = _unset,
    Object? bitrate = _unset,
    Object? upgradeSkippedFor = _unset,
    Object? upgradeSkippedAtMs = _unset,
    Object? downloaded = _unset,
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
      lyricFormat: identical(lyricFormat, _unset)
          ? this.lyricFormat
          : lyricFormat as String?,
      lyricV: identical(lyricV, _unset) ? this.lyricV : lyricV as int?,
      bitrate: identical(bitrate, _unset) ? this.bitrate : bitrate as int?,
      resolveRev: resolveRev,
      upgradeSkippedFor: identical(upgradeSkippedFor, _unset)
          ? this.upgradeSkippedFor
          : upgradeSkippedFor as String?,
      upgradeSkippedAtMs: identical(upgradeSkippedAtMs, _unset)
          ? this.upgradeSkippedAtMs
          : upgradeSkippedAtMs as int?,
      downloaded: identical(downloaded, _unset)
          ? this.downloaded
          : downloaded == true,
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
    if (lyricFormat != null) 'lyricFormat': lyricFormat,
    if (lyricV != null) 'lyricV': lyricV,
    if (bitrate != null) 'bitrate': bitrate,
    if (resolveRev != null) 'rv': resolveRev,
    if (upgradeSkippedFor != null) 'upgradeSkippedFor': upgradeSkippedFor,
    if (upgradeSkippedAtMs != null) 'upgradeSkippedAtMs': upgradeSkippedAtMs,
    if (downloaded) 'downloaded': true,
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
      lyricFormat: normalizeLyricFormat(
        raw['lyricFormat'] is String ? raw['lyricFormat'] as String : null,
      ),
      lyricV: lyricVRaw is num ? lyricVRaw.toInt() : null,
      bitrate: bitrateRaw is num ? bitrateRaw.toInt() : null,
      resolveRev: resolveRevRaw is num ? resolveRevRaw.toInt() : null,
      upgradeSkippedFor: raw['upgradeSkippedFor'] as String?,
      // 旧版本没有记录跳过时间：升级到新版时给一个 30 分钟宽限期，到期后自然恢复升级尝试，
      // 不会在升级后立刻对所有旧缓存重新发起一轮在线取流，也不会永久锁死。
      upgradeSkippedAtMs: raw['upgradeSkippedAtMs'] is num
          ? (raw['upgradeSkippedAtMs'] as num).toInt()
          : (raw['upgradeSkippedFor'] is String
                ? DateTime.now().millisecondsSinceEpoch
                : null),
      downloaded: raw['downloaded'] == true,
    );
  }
}

const Object _unset = Object();

/// 用户暂停/取消批量下载时抛出的取消信号，不按失败记入「没能完成」。
class CacheDownloadCanceled implements Exception {
  const CacheDownloadCanceled();
  @override
  String toString() => '下载已取消';
}

/// 「在线升级没换到更好文件」标记的有效期：30 分钟后自动允许重新尝试升级。
const Duration kCacheUpgradeSkipTtl = Duration(minutes: 30);

/// 旧版缓存目录（改名前）→ 当前目录。原生侧会把旧目录整体迁到新目录，
/// 本地索引里的绝对路径在这里同步改写，升级后已下载的离线歌曲与封面仍可直接命中。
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

  Iterable<CacheEntry> get downloadedEntries =>
      entries.values.where((entry) => entry.downloaded);
  Iterable<CacheEntry> get autoCacheEntries =>
      entries.values.where((entry) => !entry.downloaded);
  int get downloadedCount => downloadedEntries.length;
  int get downloadedBytes =>
      downloadedEntries.fold<int>(0, (sum, entry) => sum + entry.size);
  int get autoCacheCount => autoCacheEntries.length;
  int get autoCacheBytes =>
      autoCacheEntries.fold<int>(0, (sum, entry) => sum + entry.size);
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
