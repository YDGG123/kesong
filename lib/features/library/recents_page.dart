import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/widgets/account_track_tile.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import 'library_controller.dart';
import 'widgets/library_sheets.dart';

/// 最近播放：本机按最近听歌顺序保存，最多 60 首。
class RecentsPage extends ConsumerWidget {
  const RecentsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final library = ref.watch(libraryControllerProvider);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final recents = library.recents;

    Future<void> play(int index) async {
      if (index < 0 || index >= recents.length) return;
      await ref
          .read(playerControllerProvider.notifier)
          .playTrack(
            recents[index],
            queue: recents,
            index: index,
            origin: 'recent',
          );
    }

    Future<void> clearAll() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('清空最近播放？'),
          content: const Text('只是清掉这份列表，不会删除收藏和离线缓存。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('清空'),
            ),
          ],
        ),
      );
      if (confirmed != true || !context.mounted) return;
      ref.read(libraryControllerProvider.notifier).clearRecents();
    }

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        ref,
        colors: colors,
        theme: theme,
        recents: recents,
        play: play,
        clearAll: clearAll,
      );
    }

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
                  title: '最近播放',
                  subtitle: recents.isEmpty
                      ? '听过的歌会自动排在这里'
                      : '本机最近听了 ${recents.length} 首 · 最多保留 $kRecentLimit 首',
                  trailing: recents.isEmpty
                      ? null
                      : TextButton(
                          onPressed: clearAll,
                          child: const Text('清空'),
                        ),
                ),
              ),
              Expanded(
                child: recents.isEmpty
                    ? KesongStateView(
                        icon: Icons.history_rounded,
                        mascot: KesongMascotPose.sleep,
                        title: '还没有播放记录',
                        message: '随便点一首歌开始听，听过的歌会按时间倒序放在这里，方便接着听。',
                        actionLabel: '去搜索好听的歌',
                        actionIcon: Icons.search_rounded,
                        onAction: () => context.go('/search'),
                      )
                    : ListView(
                        padding: EdgeInsets.fromLTRB(
                          12,
                          KesongSpace.md,
                          12,
                          hasPlayer ? 214 : 120,
                        ),
                        children: <Widget>[
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KesongSpace.xs,
                            ),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: KesongGhostButton(
                                    label: '随机播放',
                                    icon: Icons.shuffle_rounded,
                                    expand: true,
                                    onTap: () async {
                                      final order = List<int>.generate(
                                        recents.length,
                                        (i) => i,
                                      )..shuffle();
                                      final queue = <Track>[
                                        for (final i in order) recents[i],
                                      ];
                                      await ref
                                          .read(
                                            playerControllerProvider.notifier,
                                          )
                                          .playTrack(
                                            queue.first,
                                            queue: queue,
                                            index: 0,
                                            origin: 'recent',
                                          );
                                    },
                                  ),
                                ),
                                const SizedBox(width: KesongSpace.sm),
                                Expanded(
                                  child: KesongPrimaryButton(
                                    label: '继续播放',
                                    icon: Icons.play_arrow_rounded,
                                    onTap: () => play(0),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: KesongSpace.sm),
                          KesongCard(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              children: <Widget>[
                                for (var i = 0; i < recents.length; i++)
                                  AccountTrackTile(
                                    track: recents[i],
                                    index: i,
                                    onTap: () => play(i),
                                    trailing:
                                        recents[i].source.id ==
                                            MusicSource.local.id
                                        ? null
                                        : Tooltip(
                                            message: '加入歌单',
                                            child: Semantics(
                                              button: true,
                                              label: '把${recents[i].title}加入歌单',
                                              child: KesongPressable(
                                                haptic: false,
                                                scale: 0.9,
                                                onTap: () =>
                                                    showAddToPlaylistSheet(
                                                      context,
                                                      recents[i],
                                                    ),
                                                child: SizedBox(
                                                  width: 44,
                                                  height: 44,
                                                  child: Icon(
                                                    Icons.playlist_add_rounded,
                                                    size: 21,
                                                    color: colors.inkSoft,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: KesongSpace.sm),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KesongSpace.xs,
                            ),
                            child: Text(
                              '只留最近 $kRecentLimit 首，旧记录会自动让位。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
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

  Widget _buildLandscape(
    BuildContext context,
    WidgetRef ref, {
    required KesongColors colors,
    required ThemeData theme,
    required List<Track> recents,
    required Future<void> Function(int index) play,
    required Future<void> Function() clearAll,
  }) {
    Future<void> playRandom() async {
      final order = List<int>.generate(recents.length, (i) => i)..shuffle();
      final queue = <Track>[for (final i in order) recents[i]];
      await ref
          .read(playerControllerProvider.notifier)
          .playTrack(queue.first, queue: queue, index: 0, origin: 'recent');
    }

    Widget playAddButton(Track track) {
      return Tooltip(
        message: '加入歌单',
        child: Semantics(
          button: true,
          label: '把${track.title}加入歌单',
          child: KesongPressable(
            haptic: false,
            scale: 0.9,
            onTap: () => showAddToPlaylistSheet(context, track),
            child: SizedBox(
              width: KesongTouch.minTarget,
              height: KesongTouch.minTarget,
              child: Icon(
                Icons.playlist_add_rounded,
                size: 21,
                color: colors.inkSoft,
              ),
            ),
          ),
        ),
      );
    }

    final first = recents.isEmpty ? null : recents.first;
    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: KesongLandscapeSecondaryScaffold(
            title: '最近播放',
            subtitle: recents.isEmpty
                ? '听过的歌会自动排在这里'
                : '本机最近听了 ${recents.length} 首 · 最多保留 $kRecentLimit 首',
            actions: <Widget>[
              if (recents.isNotEmpty)
                KesongLandscapeActionPill(
                  key: const ValueKey<String>('recents-landscape-clear'),
                  label: '清空',
                  icon: Icons.delete_outline_rounded,
                  tone: KesongLandscapeActionTone.danger,
                  onTap: clearAll,
                ),
            ],
            leftWidth: 222,
            left: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  KesongCard(
                    padding: const EdgeInsets.all(KesongSpace.md),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: colors.isJelly
                          ? <Color>[colors.warmStart, colors.sageStart]
                          : <Color>[colors.warmStart, colors.warmEnd],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Icon(
                              Icons.history_rounded,
                              size: 16,
                              color: colors.accentInk,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '接着听',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: colors.accentInk,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: KesongSpace.sm),
                        if (first == null)
                          Text(
                            '还没有播放记录',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.inkSoft,
                            ),
                          )
                        else ...<Widget>[
                          Text(
                            '上次听到',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.inkSoft,
                              fontSize: 10,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            first.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          Text(
                            first.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.inkSoft,
                            ),
                          ),
                        ],
                        const SizedBox(height: KesongSpace.sm),
                        KesongPrimaryButton(
                          key: const ValueKey<String>(
                            'recents-landscape-continue',
                          ),
                          label: '继续播放',
                          icon: Icons.play_arrow_rounded,
                          onTap: recents.isEmpty ? null : () => play(0),
                        ),
                        const SizedBox(height: KesongSpace.xs),
                        KesongGhostButton(
                          key: const ValueKey<String>(
                            'recents-landscape-shuffle',
                          ),
                          label: '随机播放',
                          icon: Icons.shuffle_rounded,
                          expand: true,
                          onTap: recents.isEmpty ? null : playRandom,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: KesongSpace.xs),
                  KesongCard(
                    padding: const EdgeInsets.all(KesongSpace.sm),
                    child: Text(
                      '只留最近 $kRecentLimit 首，旧记录会自动让位；只记录本机播放，不上传账号。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            child: recents.isEmpty
                ? KesongLandscapeStatePane(
                    child: KesongStateView(
                      compact: true,
                      icon: Icons.history_rounded,
                      mascot: KesongMascotPose.sleep,
                      title: '还没有播放记录',
                      message: '随便点一首歌开始听，听过的歌会按时间倒序放在这里，方便接着听。',
                      actionLabel: '去搜索好听的歌',
                      actionIcon: Icons.search_rounded,
                      onAction: () => context.go('/search'),
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey<String>('recents-landscape-list'),
                    padding: const EdgeInsets.only(bottom: 4),
                    itemCount: recents.length,
                    itemBuilder: (context, index) => AccountLandscapeTrackTile(
                      key: ValueKey<String>('recents-landscape-track-$index'),
                      track: recents[index],
                      onTap: () => play(index),
                      trailing: recents[index].source.id == MusicSource.local.id
                          ? null
                          : playAddButton(recents[index]),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}
