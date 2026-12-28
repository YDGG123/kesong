import 'package:flutter/foundation.dart';

import '../../player/models/quality_preference.dart';
import '../../player/models/track.dart';

/// 批量下载队列的本地持久化 key。
const String kDownloadQueueKey = 'kesong.download.queue.v1';

/// 接口没给时长时按 3 分 30 秒估算空间。
const double kFallbackTrackDurationSeconds = 210;

enum DownloadJobStatus {
  queued,
  downloading,
  paused,
  waitingWifi,
  failed;

  static DownloadJobStatus fromName(Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return DownloadJobStatus.queued;
  }
}

/// 批量下载队列里的一首歌。进度百分比不在这里，实时进度仍由 cacheController 的 progress 提供。
@immutable
class DownloadJob {
  const DownloadJob({
    required this.track,
    required this.preference,
    required this.status,
    required this.addedAt,
    this.error,
  });

  final Track track;
  final AudioQualityPreference preference;
  final DownloadJobStatus status;
  final int addedAt;
  final String? error;

  String get id => track.id;
  bool get isActive => status == DownloadJobStatus.downloading;
  bool get isWaiting =>
      status == DownloadJobStatus.queued ||
      status == DownloadJobStatus.downloading ||
      status == DownloadJobStatus.waitingWifi;

  DownloadJob copyWith({
    AudioQualityPreference? preference,
    DownloadJobStatus? status,
    Object? error = _unset,
  }) {
    return DownloadJob(
      track: track,
      preference: preference ?? this.preference,
      status: status ?? this.status,
      addedAt: addedAt,
      error: identical(error, _unset) ? this.error : error as String?,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'track': track.toJson(),
    'preference': preference.name,
    'status': status.name,
    'addedAt': addedAt,
    if (error != null) 'error': error,
  };

  static DownloadJob? fromJson(Object? raw, {int? fallbackAddedAt}) {
    if (raw is! Map) return null;
    final track = Track.fromJson(raw['track']);
    if (track == null || track.id.isEmpty) return null;
    final addedRaw = raw['addedAt'];
    return DownloadJob(
      track: track,
      preference: AudioQualityPreference.fromName(raw['preference']),
      // 上次没下完的（含正在下载、等待 Wi-Fi）重启后一律回到排队，由控制器重新检查网络。
      status: switch (DownloadJobStatus.fromName(raw['status'])) {
        DownloadJobStatus.failed => DownloadJobStatus.failed,
        DownloadJobStatus.paused => DownloadJobStatus.paused,
        _ => DownloadJobStatus.queued,
      },
      addedAt: addedRaw is num
          ? addedRaw.toInt()
          : (fallbackAddedAt ?? DateTime.now().millisecondsSinceEpoch),
      error: raw['error'] is String ? raw['error'] as String : null,
    );
  }
}

const Object _unset = Object();

@immutable
class DownloadQueueState {
  const DownloadQueueState({
    this.jobs = const <DownloadJob>[],
    this.paused = false,
    this.loaded = false,
  });

  /// 按加入顺序排列；下载完成的会从队列移除并转为「已下载」。
  final List<DownloadJob> jobs;
  final bool paused;
  final bool loaded;

  bool get isEmpty => jobs.isEmpty;
  int get length => jobs.length;

  DownloadJob? get activeJob {
    for (final job in jobs) {
      if (job.status == DownloadJobStatus.downloading) return job;
    }
    return null;
  }

  DownloadJob? get nextQueued {
    for (final job in jobs) {
      if (job.status == DownloadJobStatus.queued) return job;
    }
    return null;
  }

  int get queuedCount =>
      jobs.where((job) => job.status == DownloadJobStatus.queued).length;
  int get downloadingCount => jobs.where((job) => job.isActive).length;
  int get waitingWifiCount =>
      jobs.where((job) => job.status == DownloadJobStatus.waitingWifi).length;
  int get failedCount =>
      jobs.where((job) => job.status == DownloadJobStatus.failed).length;
  int get remainingCount => jobs
      .where(
        (job) =>
            job.status != DownloadJobStatus.failed &&
            job.status != DownloadJobStatus.paused,
      )
      .length;
  bool get waitingWifi => waitingWifiCount > 0;
  bool get hasActiveWork => queuedCount > 0 || downloadingCount > 0;

  DownloadQueueState copyWith({
    List<DownloadJob>? jobs,
    bool? paused,
    bool? loaded,
  }) {
    return DownloadQueueState(
      jobs: List<DownloadJob>.unmodifiable(jobs ?? this.jobs),
      paused: paused ?? this.paused,
      loaded: loaded ?? this.loaded,
    );
  }
}

/// 按选定音质粗略估算下载体积（FLAC 900kbps / 高品 320kbps / 标准 128kbps）。
int estimateDownloadBytes(
  Iterable<Track> tracks,
  AudioQualityPreference preference,
) {
  final bytesPerSecond = switch (preference) {
    AudioQualityPreference.lossless => 112500,
    AudioQualityPreference.high => 40000,
    AudioQualityPreference.standard => 16000,
  };
  var total = 0;
  for (final track in tracks) {
    final duration = track.duration;
    final seconds = duration != null && duration > 0
        ? duration
        : kFallbackTrackDurationSeconds;
    total += (seconds * bytesPerSecond).round();
  }
  return total;
}
