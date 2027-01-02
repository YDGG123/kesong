import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../account/widgets/account_track_tile.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import 'data/local_music_repository.dart';
import 'local_music_controller.dart';
import 'local_music_models.dart';

/// 搜索页里的「本地音乐」分组：独立展示本机匹配曲目，不进入在线聚合竞速，
class LocalSearchSection extends ConsumerStatefulWidget {
  const LocalSearchSection({super.key, required this.query, this.maxItems = 5});

  final String query;
  final int maxItems;

  @override
  ConsumerState<LocalSearchSection> createState() => _LocalSearchSectionState();
}

class _LocalSearchSectionState extends ConsumerState<LocalSearchSection> {
  bool _kickedLoad = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _kickedLoad) return;
      _kickedLoad = true;
      ref.read(localMusicControllerProvider.notifier).ensureLoaded();
    });
  }

  Future<void> _play(List<LocalMusicTrack> matches, int index) async {
    final queue = <Track>[for (final item in matches) item.toTrack()];
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(queue[index], queue: queue, index: index, origin: 'local');
    if (!mounted) return;
    await openKesongPlayer<void>(context, 'search_local');
  }

  @override
  Widget build(BuildContext context) {
    final query = widget.query.trim();
    if (query.isEmpty) return const SizedBox.shrink();
    final state = ref.watch(localMusicControllerProvider);
    if (state.status == LocalMusicStatus.permissionDenied ||
        state.status == LocalMusicStatus.unsupported) {
      return const SizedBox.shrink();
    }
    // 未扫描或本机没有任何可搜曲目时整块隐藏，不占位、不挂扫描提示。
    if (state.scannedAt == null || state.tracks.isEmpty) {
      return const SizedBox.shrink();
    }
    final matches = filterLocalTracks(state.tracks, query);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    if (matches.isEmpty) return const SizedBox.shrink();

    final shown = matches.length <= widget.maxItems
        ? matches
        : matches.sublist(0, widget.maxItems);
    return Padding(
      key: const ValueKey<String>('local-search-section'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 6),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.phone_iphone_rounded,
                  size: 16,
                  color: colors.accentInk,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '本地音乐 · 找到 ${matches.length} 首',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.inkSoft,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (matches.length > shown.length)
                  KesongGhostButton(
                    label: '播全部',
                    icon: Icons.play_arrow_rounded,
                    onTap: () => _play(matches, 0),
                  ),
              ],
            ),
          ),
          KesongCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: <Widget>[
                for (var i = 0; i < shown.length; i++)
                  AccountTrackTile(
                    key: ValueKey<String>('local-search-track-${shown[i].id}'),
                    track: shown[i].toTrack(),
                    onTap: () => _play(matches, i),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

/// 搜索空态 / 历史提示位的一行轻提示：本机还没扫描或未连接资料库时，
class LocalSearchHint extends ConsumerWidget {
  const LocalSearchHint({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localMusicControllerProvider);
    final loaded = state.loaded || state.tracks.isNotEmpty;
    if (!loaded || state.tracks.isNotEmpty) return const SizedBox.shrink();
    final needsScan = state.scannedAt == null;
    final needsLibrary =
        state.supportsSystemLibrary &&
        state.libraryAuth != LocalLibraryAuthStatus.authorized;
    if (!needsScan && !needsLibrary) return const SizedBox.shrink();
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final asTab = ref.watch(
      appSettingsProvider.select((settings) => settings.bottomNavLocalMusic),
    );
    void open() {
      if (asTab) {
        context.go('/local-music');
      } else {
        unawaited(context.push('/local-music'));
      }
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: KesongPressable(
        key: const ValueKey<String>('local-search-hint'),
        onTap: open,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            children: <Widget>[
              Icon(Icons.music_note_rounded, size: 16, color: colors.accentInk),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '想听手机里的歌？',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
              Text(
                '扫描本地音乐 ›',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.accentInk,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
