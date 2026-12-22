import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/mini_player.dart';
import 'cache_controller.dart';
import 'models/cache_models.dart';

/// 离线缓存管理：容量总览、正在缓存/失败任务、已缓存歌曲（播放/删除/清空）。
class CachePage extends ConsumerWidget {
  const CachePage({super.key});

  Future<void> _play(WidgetRef ref, List<CacheEntry> entries, int index) async {
    if (index < 0 || index >= entries.length) return;
    final queue = <Track>[for (final entry in entries) entry.track];
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(entries[index].track, queue: queue, index: index);
  }

  Future<void> _confirmClear(
    BuildContext context,
    WidgetRef ref,
    CacheState cache,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空全部离线缓存？'),
        content: Text(
          '会删掉本机已缓存的 ${cache.count} 首歌（约 ${formatCacheBytes(cache.totalBytes)}）。'
          '以后联网听歌时会重新自动缓存，收藏和歌单不受影响。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空缓存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final ok = await ref.read(cacheControllerProvider.notifier).clearAll();
    if (!context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(ok ? '已清空离线缓存' : '清空缓存失败，请稍后再试')));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final cache = ref.watch(cacheControllerProvider);
    final limit = ref.watch(cacheLimitBytesProvider);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final entries = cache.sortedEntries.toList();
    final active = cache.progress.entries
        .where((item) => item.value.isActive)
        .toList();
    final failed = cache.progress.entries
        .where((item) => item.value.isError)
        .toList();

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: KesongPageHeader(
                  title: '离线缓存',
                  subtitle: cache.ready
                      ? '边听边自动缓存 · ${cache.count} 首'
                      : '正在核对本地缓存…',
                  trailing: entries.isEmpty && cache.progress.isEmpty
                      ? null
                      : TextButton(
                          onPressed: () => _confirmClear(context, ref, cache),
                          child: const Text('清空'),
                        ),
                ),
              ),
              Expanded(
                child: !cache.ready
                    ? const Center(
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      )
                    : !cache.available
                    ? KesongStateView(
                        icon: Icons.sd_storage_rounded,
                        mascot: KesongMascotPose.sleep,
                        title: '这台设备还没接入离线缓存',
                        message: cache.error ?? '离线缓存内核没准备好，重新检查或重启 App 再试。',
                        actionLabel: '重新检查',
                        actionIcon: Icons.refresh_rounded,
                        onAction: () {
                          // 重新构建控制器，触发一次原生对账。
                          ref.invalidate(cacheControllerProvider);
                        },
                      )
                    : ListView(
                        padding: EdgeInsets.fromLTRB(
                          KesongGutter.page,
                          KesongSpace.md,
                          KesongGutter.page,
                          hasPlayer ? 214 : 120,
                        ),
                        children: <Widget>[
                          _StorageHero(cache: cache, limitBytes: limit),
                          if (cache.error != null) ...<Widget>[
                            const SizedBox(height: KesongSpace.sm),
                            _NoticeBar(
                              message: cache.error!,
                              icon: Icons.warning_amber_rounded,
                            ),
                          ],
                          if (active.isNotEmpty) ...<Widget>[
                            const SizedBox(height: KesongSpace.lg),
                            Text('正在缓存', style: theme.textTheme.titleMedium),
                            const SizedBox(height: KesongSpace.xs),
                            for (final item in active)
                              _ProgressRow(
                                id: item.key,
                                progress: item.value,
                                title: cache.entries[item.key]?.track.title,
                              ),
                          ],
                          if (failed.isNotEmpty) ...<Widget>[
                            const SizedBox(height: KesongSpace.lg),
                            Text('没能缓存', style: theme.textTheme.titleMedium),
                            const SizedBox(height: KesongSpace.xs),
                            for (final item in failed)
                              _FailedRow(
                                title:
                                    cache.entries[item.key]?.track.title ??
                                    _titleFromId(item.key),
                                progress: item.value,
                                onDismiss: () => ref
                                    .read(cacheControllerProvider.notifier)
                                    .dismissProgress(item.key),
                              ),
                          ],
                          const SizedBox(height: KesongSpace.lg),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  '已缓存歌曲',
                                  style: theme.textTheme.titleMedium,
                                ),
                              ),
                              if (entries.isNotEmpty)
                                Text(
                                  '点歌即可离线播放',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: KesongSpace.xs),
                          if (entries.isEmpty)
                            KesongCard(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: KesongStateView(
                                compact: true,
                                icon: Icons.cloud_download_outlined,
                                title: '还没有缓存歌曲',
                                message: '播放任意一首歌时会在后台自动缓存到本机，下次断网也能直接听。',
                              ),
                            )
                          else
                            Column(
                              children: <Widget>[
                                for (var i = 0; i < entries.length; i++)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: _CachedRow(
                                      entry: entries[i],
                                      onTap: () => _play(ref, entries, i),
                                      onRemove: () async {
                                        final removed = entries[i];
                                        await ref
                                            .read(
                                              cacheControllerProvider.notifier,
                                            )
                                            .remove(removed.id);
                                        if (!context.mounted) return;
                                        ScaffoldMessenger.maybeOf(context)
                                          ?..hideCurrentSnackBar()
                                          ..showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                '已删除「${removed.track.title}」的离线缓存',
                                              ),
                                            ),
                                          );
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          const SizedBox(height: KesongSpace.sm),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KesongSpace.xs,
                            ),
                            child: Text(
                              '超出 ${formatCacheBytes(limit)} 上限时，先清最久没听的非收藏歌曲；'
                              '收藏的会尽量保留到最后。换到音质更好的源时会自动重缓存。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: hasPlayer
          ? const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: MiniPlayer(),
              ),
            )
          : null,
    );
  }

  static String _titleFromId(String id) {
    final colon = id.indexOf(':');
    return colon >= 0 && colon < id.length - 1 ? id.substring(colon + 1) : id;
  }
}

class _StorageHero extends StatelessWidget {
  const _StorageHero({required this.cache, required this.limitBytes});

  final CacheState cache;
  final int limitBytes;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final used = cache.totalBytes;
    final fraction = limitBytes > 0
        ? (used / limitBytes).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final percent = (fraction * 100).round();
    final remaining = math.max(0, limitBytes - used);
    return Container(
      padding: const EdgeInsets.all(KesongSpace.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(KesongRadius.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            colors.accentSoft,
            colors.surfaceOver(colors.coolStart, 0.68),
          ],
        ),
        border: Border.all(color: colors.lineSoft),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 92,
            height: 92,
            child: Stack(
              alignment: Alignment.center,
              children: <Widget>[
                SizedBox.expand(
                  child: CircularProgressIndicator(
                    value: fraction,
                    strokeWidth: 8,
                    strokeCap: StrokeCap.round,
                    backgroundColor: colors.surfaceAt(0.72),
                    valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '$percent%',
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.accentInk,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    Text(
                      '已用',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: KesongSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('离线占用', style: theme.textTheme.bodySmall),
                const SizedBox(height: 2),
                Text(
                  formatCacheBytes(used),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '上限 ${formatCacheBytes(limitBytes)} · 还能再存 ${formatCacheBytes(remaining)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
                const SizedBox(height: KesongSpace.xs),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    _Badge(
                      icon: Icons.favorite_rounded,
                      label: '账号喜欢优先保留',
                      color: colors.accentInk,
                    ),
                    _Badge(
                      icon: Icons.high_quality_rounded,
                      label: '换源自动升级',
                      color: colors.coolInk,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surfaceAt(0.78),
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({required this.id, required this.progress, this.title});
  final String id;
  final CacheProgress progress;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final queued = progress.state == 'queued';
    final fraction = progress.fraction;
    final detail = progress.total > 0
        ? '${formatCacheBytes(progress.received)} / ${formatCacheBytes(progress.total)}'
        : (queued ? '排队中，等前面的缓存完成' : '正在连接音源…');
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.xs),
      child: KesongCard(
        padding: const EdgeInsets.all(KesongSpace.sm),
        radius: KesongRadius.md,
        shadow: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  queued ? Icons.schedule_rounded : Icons.downloading_rounded,
                  size: 18,
                  color: colors.accentInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title ?? _cleanId(id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Text(
                  fraction == null ? '' : '${(fraction * 100).round()}%',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(KesongRadius.pill),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 6,
                backgroundColor: colors.surfaceSoft,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              detail,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }

  static String _cleanId(String id) {
    final colon = id.indexOf(':');
    return colon >= 0 && colon < id.length - 1 ? id.substring(colon + 1) : id;
  }
}

class _FailedRow extends StatelessWidget {
  const _FailedRow({
    required this.title,
    required this.progress,
    required this.onDismiss,
  });
  final String title;
  final CacheProgress progress;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.xs),
      child: KesongCard(
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.sm,
          10,
          KesongSpace.xs,
          10,
        ),
        radius: KesongRadius.md,
        shadow: false,
        child: Row(
          children: <Widget>[
            Icon(Icons.error_outline_rounded, size: 18, color: colors.danger),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    progress.message ?? '缓存失败，下次播放时会再试',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.danger,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: '忽略这条失败记录',
              onPressed: onDismiss,
              icon: Icon(Icons.close_rounded, size: 19, color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoticeBar extends StatelessWidget {
  const _NoticeBar({required this.message, required this.icon});
  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.sm,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.md),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: colors.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}

class _CachedRow extends StatelessWidget {
  const _CachedRow({
    required this.entry,
    required this.onTap,
    required this.onRemove,
  });

  final CacheEntry entry;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final track = entry.track;
    return KesongCard(
      padding: const EdgeInsets.fromLTRB(10, 9, 4, 9),
      radius: KesongRadius.md,
      shadow: false,
      child: Row(
        children: <Widget>[
          Expanded(
            child: KesongPressable(
              haptic: false,
              scale: 0.99,
              onTap: onTap,
              child: Row(
                children: <Widget>[
                  Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      KesongCoverArt(
                        cover: track.cover,
                        localPath: entry.coverPath,
                        size: 50,
                        radius: 13,
                      ),
                      Positioned(
                        right: -3,
                        bottom: -3,
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: colors.accentInk,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.surface, width: 2),
                          ),
                          child: Icon(
                            Icons.offline_pin_rounded,
                            size: 12,
                            color: colors.onAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: <Widget>[
                            _MiniTag(
                              icon: Icons.high_quality_rounded,
                              label: entry.qualityLabel,
                              color: colors.coolInk,
                              background: colors.coolStart.withValues(
                                alpha: 0.45,
                              ),
                            ),
                            _MiniTag(
                              icon: Icons.sd_storage_rounded,
                              label: formatCacheBytes(entry.size),
                              color: colors.inkSoft,
                              background: colors.surfaceSoft,
                            ),
                            if ((entry.lrc ?? '').isNotEmpty)
                              _MiniTag(
                                icon: Icons.lyrics_rounded,
                                label: '离线歌词',
                                color: colors.accentInk,
                                background: colors.accentSoft,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Tooltip(
            message: '删除离线缓存',
            child: Semantics(
              button: true,
              label: '删除${track.title}的离线缓存',
              child: KesongPressable(
                haptic: false,
                scale: 0.9,
                onTap: onRemove,
                child: SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    Icons.delete_outline_rounded,
                    size: 21,
                    color: colors.muted,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
