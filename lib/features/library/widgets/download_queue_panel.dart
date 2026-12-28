import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_card.dart';
import '../../player/widgets/cover_art.dart';
import '../cache_controller.dart';
import '../download_queue_controller.dart';
import '../models/cache_models.dart';
import '../models/download_queue_models.dart';

/// 下载队列面板：展示排队/下载/已暂停/等待 Wi-Fi/失败任务，并支持暂停、继续、重试、取消。
class DownloadQueuePanel extends ConsumerWidget {
  const DownloadQueuePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(downloadQueueProvider);
    if (!queue.loaded || queue.isEmpty) return const SizedBox.shrink();
    final progress = ref.watch(
      cacheControllerProvider.select((state) => state.progress),
    );
    final controller = ref.read(downloadQueueProvider.notifier);
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final activeWork = queue.hasActiveWork;
    final pausedJobs = queue.jobs
        .where((job) => job.status == DownloadJobStatus.paused)
        .length;
    final pendingCount = queue.jobs
        .where((job) => job.status != DownloadJobStatus.failed)
        .length;

    final String subtitle;
    if (queue.paused) {
      subtitle = '已暂停 · 还有 $pendingCount 首';
    } else if (queue.waitingWifi) {
      subtitle = '等待 Wi-Fi · 还有 $pendingCount 首';
    } else if (queue.downloadingCount > 0) {
      subtitle =
          '正在下载 · 排队 ${queue.queuedCount} 首'
          '${queue.failedCount > 0 ? ' · 失败 ${queue.failedCount} 首' : ''}';
    } else if (queue.queuedCount > 0) {
      subtitle = '准备下载 ${queue.queuedCount} 首';
    } else {
      subtitle = '${queue.failedCount} 首没能完成';
    }

    final shownJobs = queue.jobs.take(40).toList(growable: false);

    return KesongCard(
      key: const Key('download-queue-panel'),
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  queue.paused
                      ? Icons.pause_rounded
                      : queue.waitingWifi
                      ? Icons.wifi_off_rounded
                      : Icons.downloading_rounded,
                  size: 20,
                  color: colors.accentInk,
                ),
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '下载队列',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (queue.paused || queue.waitingWifi)
                TextButton.icon(
                  key: const Key('download-queue-resume'),
                  onPressed: controller.resumeQueue,
                  icon: Icon(
                    queue.paused
                        ? Icons.play_arrow_rounded
                        : Icons.refresh_rounded,
                    size: 18,
                  ),
                  label: Text(queue.paused ? '继续' : '重新检查'),
                )
              else if (activeWork)
                TextButton.icon(
                  key: const Key('download-queue-pause'),
                  onPressed: controller.pauseQueue,
                  icon: const Icon(Icons.pause_rounded, size: 18),
                  label: const Text('暂停'),
                ),
            ],
          ),
          if (queue.paused && pausedJobs > 0) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: const Key('download-queue-paused-banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surfaceSoft,
                borderRadius: BorderRadius.circular(KesongRadius.md),
              ),
              child: Text(
                '下载已暂停，点「继续」接着下；取消的任务不会保留',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkSoft,
                ),
              ),
            ),
          ],
          if (queue.waitingWifi && !queue.paused) ...<Widget>[
            const SizedBox(height: 8),
            Container(
              key: const Key('download-queue-wifi-banner'),
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: colors.surfaceSoft,
                borderRadius: BorderRadius.circular(KesongRadius.md),
              ),
              child: Text(
                '已开启仅 Wi-Fi 下载，连上 Wi-Fi 后会自动继续',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkSoft,
                ),
              ),
            ),
          ],
          if (queue.failedCount > 0) ...<Widget>[
            const SizedBox(height: 4),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '${queue.failedCount} 首失败，可以重试或移除',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.danger,
                    ),
                  ),
                ),
                TextButton(
                  key: const Key('download-queue-retry-failed'),
                  onPressed: controller.retryFailed,
                  child: const Text('全部重试'),
                ),
                TextButton(
                  key: const Key('download-queue-clear-failed'),
                  onPressed: controller.clearFailed,
                  child: const Text('移除失败'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 2),
          for (final job in shownJobs)
            _QueueJobRow(
              job: job,
              progress: progress[job.id],
              onRetry: () => controller.retryJob(job.id),
              onCancel: () => controller.cancelJob(job.id),
            ),
          if (queue.length > shownJobs.length)
            Padding(
              padding: const EdgeInsets.only(top: 4, left: 4),
              child: Text(
                '还有 ${queue.length - shownJobs.length} 首在队列里',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ),
        ],
      ),
    );
  }
}

class _QueueJobRow extends StatelessWidget {
  const _QueueJobRow({
    required this.job,
    required this.progress,
    required this.onRetry,
    required this.onCancel,
  });

  final DownloadJob job;
  final CacheProgress? progress;
  final VoidCallback onRetry;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final failed = job.status == DownloadJobStatus.failed;
    final pct = progress?.fraction;
    final quality = job.preference.label;
    final String status;
    Color statusColor = colors.muted;
    switch (job.status) {
      case DownloadJobStatus.queued:
        status = '排队中 · $quality';
      case DownloadJobStatus.downloading:
        if (pct != null) {
          status = '下载中 ${(pct * 100).round()}% · $quality';
        } else {
          status = '准备下载 · $quality';
        }
        statusColor = colors.accentInk;
      case DownloadJobStatus.paused:
        status = '已暂停 · $quality';
      case DownloadJobStatus.waitingWifi:
        status = '等待 Wi-Fi · $quality';
        statusColor = colors.accentInk;
      case DownloadJobStatus.failed:
        final message = job.error ?? '下载失败';
        status = message.length > 24 ? '${message.substring(0, 24)}…' : message;
        statusColor = colors.danger;
    }
    return Padding(
      key: Key('download-job-${job.id}'),
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          KesongCoverArt(
            cover: job.track.cover,
            size: 40,
            radius: 11,
            iconSize: 17,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  job.track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: statusColor,
                  ),
                ),
                if (job.status == DownloadJobStatus.downloading) ...<Widget>[
                  const SizedBox(height: 5),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                    child: LinearProgressIndicator(
                      value: pct,
                      minHeight: 4,
                      backgroundColor: colors.lineSoft,
                      color: colors.accent,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (failed) ...<Widget>[
            IconButton(
              key: Key('download-job-retry-${job.id}'),
              tooltip: '重试下载',
              visualDensity: VisualDensity.compact,
              onPressed: onRetry,
              icon: Icon(
                Icons.refresh_rounded,
                size: 20,
                color: colors.accentInk,
              ),
            ),
          ],
          IconButton(
            key: Key('download-job-cancel-${job.id}'),
            tooltip: failed ? '移除任务' : '取消下载',
            visualDensity: VisualDensity.compact,
            onPressed: onCancel,
            icon: Icon(
              failed ? Icons.delete_outline_rounded : Icons.close_rounded,
              size: 20,
              color: colors.muted,
            ),
          ),
        ],
      ),
    );
  }
}
