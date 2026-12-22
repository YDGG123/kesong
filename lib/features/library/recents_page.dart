import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_page_header.dart';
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
          .playTrack(recents[index], queue: recents, index: index);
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
                                    trailing: Tooltip(
                                      message: '加入歌单',
                                      child: Semantics(
                                        button: true,
                                        label: '把${recents[i].title}加入歌单',
                                        child: KesongPressable(
                                          haptic: false,
                                          scale: 0.9,
                                          onTap: () => showAddToPlaylistSheet(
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
}
