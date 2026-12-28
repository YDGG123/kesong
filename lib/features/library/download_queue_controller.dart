import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_lifecycle.dart';
import '../../app/state/app_settings.dart';
import '../../core/storage/key_value_store.dart';
import '../player/models/quality_preference.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import 'cache_controller.dart';
import 'data/cache_native.dart';
import 'models/cache_models.dart';
import 'models/download_queue_models.dart';

final downloadQueueProvider =
    NotifierProvider<DownloadQueueController, DownloadQueueState>(
      DownloadQueueController.new,
    );

/// 批量加入下载队列的结果，用于给用户一句准确反馈。
class DownloadEnqueueResult {
  const DownloadEnqueueResult({
    this.added = 0,
    this.requeued = 0,
    this.skippedDownloaded = 0,
    this.skippedQueued = 0,
  });

  final int added;
  final int requeued;
  final int skippedDownloaded;
  final int skippedQueued;

  int get totalAdded => added + requeued;
  bool get isEmpty =>
      totalAdded == 0 && skippedDownloaded == 0 && skippedQueued == 0;
}

/// 账号歌单 /「我喜欢」的批量离线下载队列。
///
/// - 一次只下载一首，避免和多选/单曲下载抢并发与磁盘；
/// - 状态持久化，重启后恢复队列（失败项保留、未完成项回到排队）；
/// - 暂停/取消会中断正在进行的原生下载，不写入「没能完成」；
/// - 开启「仅 Wi-Fi 下载」时，非 Wi-Fi 环境停在等待 Wi-Fi，联网后继续。
class DownloadQueueController extends Notifier<DownloadQueueState> {
  late KeyValueStore _store;
  late Future<void> _restoreFuture;
  bool _running = false;
  int _epoch = 0;
  String? _activeId;

  @override
  DownloadQueueState build() {
    _store = ref.read(keyValueStoreProvider);
    _restoreFuture = _restore();
    ref.listen<bool>(
      appSettingsProvider.select((settings) => settings.downloadWifiOnly),
      (_, next) {
        if (!next && ref.mounted && state.loaded && !state.paused) {
          if (state.waitingWifi) unawaited(resumeQueue());
        }
      },
    );
    ref.listen<AppLifecycleState>(appLifecycleProvider, (_, next) {
      if (next == AppLifecycleState.resumed &&
          ref.mounted &&
          state.loaded &&
          !state.paused &&
          state.waitingWifi) {
        unawaited(resumeQueue());
      }
    });
    return const DownloadQueueState();
  }

  Future<void> ensureReady() => _restoreFuture;

  Future<void> _restore() async {
    try {
      await ref.read(cacheControllerProvider.notifier).ensureReady();
      if (!ref.mounted) return;
      final raw = await _store.getString(kDownloadQueueKey);
      final jobs = <DownloadJob>[];
      var paused = false;
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          paused = decoded['paused'] == true;
          final list = decoded['jobs'];
          if (list is List) {
            for (final item in list) {
              final job = DownloadJob.fromJson(item);
              if (job == null) continue;
              final downloaded =
                  ref
                      .read(cacheControllerProvider)
                      .entries[job.id]
                      ?.downloaded ==
                  true;
              if (downloaded) continue;
              jobs.add(job);
            }
          }
        }
      }
      if (!ref.mounted) return;
      state = DownloadQueueState(jobs: jobs, paused: paused, loaded: true);
      if (!paused &&
          jobs.any((job) => job.status == DownloadJobStatus.queued)) {
        unawaited(_pump());
      }
    } catch (_) {
      if (ref.mounted) state = const DownloadQueueState(loaded: true);
    }
  }

  DownloadJob? _jobById(String id) {
    for (final job in state.jobs) {
      if (job.id == id) return job;
    }
    return null;
  }

  void _setJobs(List<DownloadJob> jobs, {bool? paused}) {
    if (!ref.mounted) return;
    state = state.copyWith(jobs: jobs, paused: paused);
  }

  void _setJob(DownloadJob job, {bool? paused}) {
    final jobs = <DownloadJob>[
      for (final item in state.jobs)
        if (item.id == job.id) job else item,
    ];
    _setJobs(jobs, paused: paused);
  }

  void _removeJob(String id) {
    _setJobs(<DownloadJob>[
      for (final job in state.jobs)
        if (job.id != id) job,
    ]);
  }

  Future<void> _persist() async {
    if (!ref.mounted) return;
    final payload = <String, Object?>{
      'version': 1,
      'paused': state.paused,
      'jobs': <Object?>[for (final job in state.jobs) job.toJson()],
    };
    try {
      await _store.setString(kDownloadQueueKey, jsonEncode(payload));
    } catch (_) {
      // 队列落盘失败不阻塞下载，最坏重启后丢失未完成队列。
    }
  }

  Future<DownloadNetworkType> _networkType() async {
    try {
      return await ref.read(cacheNativeProvider).networkType();
    } catch (_) {
      return DownloadNetworkType.unknown;
    }
  }

  /// 加入批量下载队列；已下载的跳过，排队中的不重复加，失败/暂停的重新排队并更新音质。
  Future<DownloadEnqueueResult> enqueueTracks(
    List<Track> tracks, {
    AudioQualityPreference? preference,
  }) async {
    await ensureReady();
    if (!ref.mounted || tracks.isEmpty) return const DownloadEnqueueResult();
    final pref = preference ?? ref.read(appSettingsProvider).qualityPreference;
    final cache = ref.read(cacheControllerProvider);
    final jobs = List<DownloadJob>.of(state.jobs);
    final now = DateTime.now().millisecondsSinceEpoch;
    final seen = <String>{};
    var added = 0;
    var requeued = 0;
    var skippedDownloaded = 0;
    var skippedQueued = 0;
    for (final track in tracks) {
      if (!seen.add(track.id)) continue;
      if (cache.entries[track.id]?.downloaded == true) {
        skippedDownloaded++;
        continue;
      }
      final index = jobs.indexWhere((job) => job.id == track.id);
      if (index >= 0) {
        final old = jobs[index];
        if (old.status == DownloadJobStatus.failed ||
            old.status == DownloadJobStatus.paused ||
            old.status == DownloadJobStatus.waitingWifi) {
          jobs[index] = old.copyWith(
            preference: pref,
            status: DownloadJobStatus.queued,
            error: null,
          );
          requeued++;
        } else {
          skippedQueued++;
        }
        continue;
      }
      jobs.add(
        DownloadJob(
          track: track,
          preference: pref,
          status: DownloadJobStatus.queued,
          addedAt: now,
        ),
      );
      added++;
    }
    if (added == 0 && requeued == 0) {
      return DownloadEnqueueResult(
        skippedDownloaded: skippedDownloaded,
        skippedQueued: skippedQueued,
      );
    }
    _setJobs(jobs, paused: false);
    await _persist();
    unawaited(_pump());
    return DownloadEnqueueResult(
      added: added,
      requeued: requeued,
      skippedDownloaded: skippedDownloaded,
      skippedQueued: skippedQueued,
    );
  }

  Future<void> _pump() async {
    if (_running || !ref.mounted || !state.loaded || state.paused) return;
    final next = state.nextQueued;
    if (next == null) return;
    _running = true;
    final epoch = ++_epoch;
    _activeId = next.id;
    try {
      if (ref.read(appSettingsProvider).downloadWifiOnly) {
        final type = await _networkType();
        if (!ref.mounted) return;
        if (ref.read(appSettingsProvider).downloadWifiOnly &&
            type != DownloadNetworkType.wifi) {
          if (_epoch == epoch) {
            _setJobs(<DownloadJob>[
              for (final job in state.jobs)
                if (job.status == DownloadJobStatus.queued)
                  job.copyWith(status: DownloadJobStatus.waitingWifi)
                else
                  job,
            ]);
            await _persist();
          }
          return;
        }
      }
      if (!ref.mounted || _epoch != epoch || state.paused) return;
      final current = _jobById(next.id);
      if (current == null || current.status != DownloadJobStatus.queued) {
        return;
      }
      _setJob(
        current.copyWith(status: DownloadJobStatus.downloading, error: null),
      );
      await ref
          .read(playerControllerProvider.notifier)
          .downloadTrackOffline(
            current.track,
            preference: current.preference,
            isCancelled: () => !ref.mounted || _epoch != epoch || state.paused,
          );
      if (!ref.mounted) return;
      if (_epoch == epoch) _removeJob(current.id);
    } on CacheDownloadCanceled {
      if (ref.mounted && _epoch == epoch) {
        final job = _jobById(next.id);
        if (job != null && job.status == DownloadJobStatus.downloading) {
          _setJob(job.copyWith(status: DownloadJobStatus.queued));
        }
      }
    } catch (error) {
      if (ref.mounted && _epoch == epoch) {
        final job = _jobById(next.id);
        if (job != null && job.status == DownloadJobStatus.downloading) {
          _setJob(
            job.copyWith(
              status: DownloadJobStatus.failed,
              error: _friendlyError(error),
            ),
          );
        }
      }
    } finally {
      _running = false;
      _activeId = null;
    }
    if (!ref.mounted) return;
    await _persist();
    if (!state.paused) unawaited(_pump());
  }

  static String _friendlyError(Object error) {
    if (error is CacheNativeException) return error.message;
    var text = '$error'.trim();
    text = text.replaceFirst(RegExp(r'^[A-Za-z0-9_.]+Exception:\s*'), '');
    return text.isEmpty ? '下载失败' : text;
  }

  /// 暂停整个队列：正在下载的立即中断，其余（除失败项）标成已暂停。
  Future<void> pauseQueue() async {
    await ensureReady();
    if (!ref.mounted || state.paused) return;
    if (state.isEmpty) return;
    final activeId = _activeId;
    _epoch++;
    _setJobs(<DownloadJob>[
      for (final job in state.jobs)
        if (job.status == DownloadJobStatus.failed)
          job
        else
          job.copyWith(status: DownloadJobStatus.paused),
    ], paused: true);
    await _persist();
    if (activeId != null) {
      unawaited(
        ref.read(cacheControllerProvider.notifier).cancelDownload(activeId),
      );
    }
  }

  /// 继续队列：已暂停和等待 Wi-Fi 的任务重新排队并立即检查网络。
  Future<void> resumeQueue() async {
    await ensureReady();
    if (!ref.mounted) return;
    var changed = state.paused;
    final jobs = <DownloadJob>[
      for (final job in state.jobs)
        if (job.status == DownloadJobStatus.paused ||
            job.status == DownloadJobStatus.waitingWifi)
          (() {
            changed = true;
            return job.copyWith(status: DownloadJobStatus.queued);
          })()
        else
          job,
    ];
    if (changed) {
      _setJobs(jobs, paused: false);
      await _persist();
    }
    unawaited(_pump());
  }

  /// 重试单条失败任务。
  Future<void> retryJob(String id) async {
    await ensureReady();
    if (!ref.mounted) return;
    final job = _jobById(id);
    if (job == null || job.status != DownloadJobStatus.failed) return;
    _setJob(
      job.copyWith(status: DownloadJobStatus.queued, error: null),
      paused: false,
    );
    await _persist();
    unawaited(_pump());
  }

  /// 重试全部失败任务。
  Future<void> retryFailed() async {
    await ensureReady();
    if (!ref.mounted || state.failedCount == 0) return;
    _setJobs(<DownloadJob>[
      for (final job in state.jobs)
        if (job.status == DownloadJobStatus.failed)
          job.copyWith(status: DownloadJobStatus.queued, error: null)
        else
          job,
    ], paused: false);
    await _persist();
    unawaited(_pump());
  }

  /// 取消一首歌的下载/排队（暂停状态下取消也保留暂停状态）。
  Future<void> cancelJob(String id) async {
    await ensureReady();
    if (!ref.mounted) return;
    final job = _jobById(id);
    if (job == null) return;
    final wasActive =
        id == _activeId || job.status == DownloadJobStatus.downloading;
    if (wasActive) _epoch++;
    _removeJob(id);
    await _persist();
    if (wasActive) {
      unawaited(ref.read(cacheControllerProvider.notifier).cancelDownload(id));
    } else if (job.status == DownloadJobStatus.failed) {
      ref.read(cacheControllerProvider.notifier).dismissProgress(id);
    }
    if (!state.paused) unawaited(_pump());
  }

  /// 清掉全部失败记录。
  Future<void> clearFailed() async {
    await ensureReady();
    if (!ref.mounted || state.failedCount == 0) return;
    final failedIds = <String>[
      for (final job in state.jobs)
        if (job.status == DownloadJobStatus.failed) job.id,
    ];
    _setJobs(<DownloadJob>[
      for (final job in state.jobs)
        if (job.status != DownloadJobStatus.failed) job,
    ]);
    for (final id in failedIds) {
      ref.read(cacheControllerProvider.notifier).dismissProgress(id);
    }
    await _persist();
  }
}
