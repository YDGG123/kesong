import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../account/active_account.dart';
import '../../account/cloud_library_controller.dart';
import '../../library/cache_controller.dart';
import '../../library/widgets/audio_export_sheet.dart';
import '../../library/widgets/library_sheets.dart';
import '../dislike_actions.dart';
import '../dislike_controller.dart';
import '../models/track.dart';
import '../player_controller.dart';
import 'cover_art.dart';
import 'player_sheets.dart';

/// 歌曲「更多」按钮：搜索、收藏、歌单、最近播放、队列统一用它打开更多操作。
class TrackMoreButton extends StatelessWidget {
  const TrackMoreButton({super.key, required this.track, this.onRemove});

  final Track track;

  /// 传入时显示「从队列移除」，队列面板使用。
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Tooltip(
      message: '更多操作',
      child: Semantics(
        button: true,
        label: '${track.title} 更多操作',
        child: KesongPressable(
          haptic: false,
          scale: 0.9,
          onTap: () =>
              showTrackActionsSheet(context, track, onRemove: onRemove),
          child: SizedBox(
            width: KesongTouch.minTarget,
            height: KesongTouch.minTarget,
            child: Icon(
              Icons.more_horiz_rounded,
              size: 21,
              color: colors.muted,
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> showTrackActionsSheet(
  BuildContext context,
  Track track, {
  VoidCallback? onRemove,
}) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => _TrackActionsSheet(
      hostContext: context,
      track: track,
      onRemove: onRemove,
    ),
  );
}

class _TrackActionsSheet extends ConsumerWidget {
  const _TrackActionsSheet({
    required this.hostContext,
    required this.track,
    this.onRemove,
  });

  final BuildContext hostContext;
  final Track track;
  final VoidCallback? onRemove;

  void _closeAndSay(BuildContext context, String message) {
    Navigator.of(context).pop();
    final messenger = ScaffoldMessenger.maybeOf(hostContext);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final cloud = ref.watch(cloudLibraryControllerProvider);
    final cache = ref.watch(cacheControllerProvider);
    final dislike = ref.watch(dislikeControllerProvider);
    final favorite = cloud.isLikedTrack(track);
    final disliked = dislike.isDisliked(track);
    final entry = cache.entries[track.id];
    final progress = cache.progress[track.id];
    final cached = entry != null;
    final downloaded = entry?.downloaded == true;
    final caching = progress?.isActive == true;

    void playNext() {
      final hadTrack = ref.read(playerControllerProvider).hasTrack;
      final changed = ref
          .read(playerControllerProvider.notifier)
          .playNext(track);
      _closeAndSay(
        context,
        !hadTrack
            ? '开始播放《${track.title}》'
            : changed
            ? '下一首播放《${track.title}》'
            : '《${track.title}》正在播放中',
      );
    }

    void toggleFavorite() {
      final container = ProviderScope.containerOf(context, listen: false);
      Navigator.of(context).pop();
      Future<void>.microtask(() async {
        if (!hostContext.mounted) return;
        var loggedIn = container.read(activeAccountProvider).state.isLoggedIn;
        if (!loggedIn) {
          loggedIn = await showActiveLoginSheet(hostContext);
          if (!loggedIn || !hostContext.mounted) return;
        }
        final messenger = ScaffoldMessenger.maybeOf(hostContext);
        try {
          final added = await container
              .read(cloudLibraryControllerProvider.notifier)
              .toggleLike(track);
          if (added) await clearDislikeAfterLike(container, track);
          if (!hostContext.mounted) return;
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(added ? '已加入「我喜欢」' : '已取消喜欢')),
            );
        } catch (error) {
          if (!hostContext.mounted) return;
          messenger
            ?..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text('$error')));
        }
      });
    }

    void addToPlaylist() {
      Navigator.of(context).pop();
      Future<void>.microtask(() async {
        if (!hostContext.mounted) return;
        await showAddToPlaylistSheet(hostContext, track);
      });
    }

    void downloadOffline() {
      if (downloaded || caching) return;
      final hadCache = cached;
      final cachedQuality = entry?.qualityLabel ?? '当前';
      final controller = ref.read(playerControllerProvider.notifier);
      Navigator.of(context).pop();
      final messenger = ScaffoldMessenger.maybeOf(hostContext);
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              hadCache
                  ? '已按缓存的$cachedQuality音质下载《${track.title}》，清缓存也会保留'
                  : '已开始下载《${track.title}》，完成后可在「下载与缓存」查看',
            ),
          ),
        );
      unawaited(
        controller.downloadTrackOffline(track).catchError((Object error) {
          if (!hostContext.mounted) return;
          ScaffoldMessenger.maybeOf(hostContext)
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text('下载失败：${_shortError(error)}')),
            );
        }),
      );
    }

    void exportSong() {
      Navigator.of(context).pop();
      Future<void>.microtask(() async {
        if (!hostContext.mounted) return;
        await showAudioExportFlow(hostContext, <Track>[track]);
      });
    }

    void removeFromQueue() {
      final remove = onRemove;
      if (remove == null) return;
      Navigator.of(context).pop();
      remove();
      final messenger = ScaffoldMessenger.maybeOf(hostContext);
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已把《${track.title}》移出待播')));
    }

    void toggleDislike() {
      final container = ProviderScope.containerOf(context, listen: false);
      Navigator.of(context).pop();
      Future<void>.microtask(() async {
        if (!hostContext.mounted) return;
        await toggleDislikeFromUi(
          container: container,
          track: track,
          messenger: ScaffoldMessenger.maybeOf(hostContext),
        );
      });
    }

    final downloadLabel = downloaded
        ? '已下载'
        : caching
        ? '下载中'
        : '下载';

    return Padding(
      key: const Key('track-actions-sheet'),
      padding: const EdgeInsets.only(bottom: KesongSpace.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              KesongSpace.xl,
              KesongSpace.sm,
              KesongSpace.md,
              KesongSpace.xs,
            ),
            child: Column(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: colors.line,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                  ),
                ),
                const SizedBox(height: KesongSpace.md),
                Row(
                  children: <Widget>[
                    KesongCoverArt(
                      cover: track.cover,
                      localPath: entry?.coverPath,
                      size: 46,
                      radius: 13,
                    ),
                    const SizedBox(width: KesongSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KesongSpace.md,
                    KesongSpace.sm,
                    KesongSpace.md,
                    KesongSpace.xs,
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: _ActionTile(
                          icon: Icons.queue_play_next_rounded,
                          label: '下一首播放',
                          onTap: playNext,
                        ),
                      ),
                      Expanded(
                        child: _ActionTile(
                          icon: favorite
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          label: favorite ? '取消喜欢' : '喜欢',
                          active: favorite,
                          onTap: toggleFavorite,
                        ),
                      ),
                      Expanded(
                        child: _ActionTile(
                          icon: Icons.playlist_add_rounded,
                          label: '加入歌单',
                          onTap: addToPlaylist,
                        ),
                      ),
                      Expanded(
                        child: _ActionTile(
                          icon: downloaded
                              ? Icons.download_done_rounded
                              : caching
                              ? Icons.downloading_rounded
                              : Icons.download_rounded,
                          label: downloadLabel,
                          active: downloaded || caching,
                          onTap: downloaded || caching ? null : downloadOffline,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KesongSpace.md,
                    KesongSpace.xs,
                    KesongSpace.md,
                    KesongSpace.xs,
                  ),
                  child: KesongPressable(
                    key: const Key('track-action-export'),
                    onTap: exportSong,
                    haptic: false,
                    semanticLabel: '导出${track.title}',
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.md),
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            Icons.file_upload_outlined,
                            size: 20,
                            color: colors.muted,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '导出歌曲',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.inkSoft,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '保留原始音频',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (onRemove != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      KesongSpace.md,
                      KesongSpace.xs,
                      KesongSpace.md,
                      KesongSpace.xs,
                    ),
                    child: KesongPressable(
                      onTap: removeFromQueue,
                      haptic: false,
                      semanticLabel: '把${track.title}移出待播',
                      child: Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: colors.surfaceSoft,
                          borderRadius: BorderRadius.circular(KesongRadius.md),
                        ),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              Icons.playlist_remove_rounded,
                              size: 20,
                              color: colors.muted,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '从队列移除',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.inkSoft,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KesongSpace.md,
                    KesongSpace.xs,
                    KesongSpace.md,
                    KesongSpace.xs,
                  ),
                  child: KesongPressable(
                    onTap: toggleDislike,
                    haptic: false,
                    semanticLabel: disliked
                        ? '取消不喜欢${track.title}'
                        : '不喜欢${track.title}',
                    child: Container(
                      height: 46,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: disliked
                            ? colors.accentSoft
                            : colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.md),
                        border: disliked
                            ? Border.all(
                                color: colors.accent.withValues(alpha: 0.38),
                              )
                            : null,
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            disliked
                                ? Icons.thumb_down_rounded
                                : Icons.thumb_down_outlined,
                            size: 20,
                            color: disliked ? colors.accentInk : colors.muted,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            disliked ? '取消不喜欢，恢复推荐' : '不喜欢这首歌',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: disliked
                                  ? colors.accentInk
                                  : colors.inkSoft,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const Spacer(),
                          if (!disliked)
                            Text(
                              '少推类似的',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: KesongSpace.xs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  static String _shortError(Object error) {
    final text = '$error';
    return text.length <= 32 ? text : '${text.substring(0, 32)}…';
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final enabled = onTap != null;
    final ink = active
        ? colors.accentInk
        : enabled
        ? colors.inkSoft
        : colors.muted.withValues(alpha: 0.55);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.94,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: <Widget>[
              AnimatedContainer(
                duration: KesongMotion.normal,
                curve: KesongMotion.emphasized,
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: active ? colors.accentSoft : colors.surfaceSoft,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: active
                        ? colors.accent.withValues(alpha: 0.45)
                        : colors.lineSoft,
                  ),
                ),
                child: Icon(icon, size: 23, color: ink),
              ),
              const SizedBox(height: 7),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: active ? colors.accentInk : colors.inkSoft,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
