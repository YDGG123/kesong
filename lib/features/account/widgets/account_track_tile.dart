import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../library/cache_controller.dart';
import '../../player/models/track.dart';
import '../../player/widgets/cover_art.dart';
import '../../player/widgets/track_actions_sheet.dart';

/// 歌单/每日推荐/FM 共用的歌曲行：封面 + 歌名/歌手 + 音质/会员标记。
class AccountTrackTile extends ConsumerWidget {
  const AccountTrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.index,
    this.trailing,
    this.leading,
    this.showMore = true,
  });

  final Track track;
  final VoidCallback onTap;
  final int? index;
  final Widget? trailing;
  final Widget? leading;
  final bool showMore;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cachedCoverPath = ref.watch(
      cacheControllerProvider.select((s) => s.entries[track.id]?.coverPath),
    );
    final coverPath = kesongLocalCoverPathOf(track) ?? cachedCoverPath;
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final subtitle = <String>[
      track.artist,
      if ((track.album ?? '').isNotEmpty) track.album!,
    ].join(' · ');
    return Semantics(
      button: true,
      label: '${track.title}，${track.artist}',
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.985,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: KesongSpace.sm,
            vertical: 7,
          ),
          child: Row(
            children: <Widget>[
              if (leading != null) ...<Widget>[
                leading!,
                const SizedBox(width: 6),
              ],
              if (index != null)
                SizedBox(
                  width: 26,
                  child: Text(
                    '${index! + 1}',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
              KesongCoverArt(
                cover: track.cover,
                localPath: coverPath,
                size: 46,
                radius: 12,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            track.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        if (track.vip) ...<Widget>[
                          const SizedBox(width: 5),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accentSoft,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'VIP',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.accentInk,
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ],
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
              ?trailing,
              if (showMore) TrackMoreButton(track: track),
            ],
          ),
        ),
      ),
    );
  }
}

/// 横屏二级页用的紧凑歌曲行：高 46pt、圆角浅底，右侧保留更多操作（44pt 热区）。
class AccountLandscapeTrackTile extends ConsumerWidget {
  const AccountLandscapeTrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.highlight = false,
    this.trailing,
    this.showMore = true,
    this.subtitleOverride,
    this.titleSuffix,
    this.rowKey,
  });

  final Track track;
  final VoidCallback onTap;
  final bool highlight;
  final Widget? trailing;
  final bool showMore;
  final String? subtitleOverride;
  final Widget? titleSuffix;
  final Key? rowKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cachedCoverPath = ref.watch(
      cacheControllerProvider.select((s) => s.entries[track.id]?.coverPath),
    );
    final coverPath = kesongLocalCoverPathOf(track) ?? cachedCoverPath;
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final subtitle =
        subtitleOverride ??
        <String>[
          track.artist,
          if ((track.album ?? '').isNotEmpty) track.album!,
        ].join(' · ');
    return Padding(
      key: rowKey,
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        label: '${track.title}，${track.artist}',
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.985,
          child: Container(
            height: 46,
            padding: const EdgeInsets.only(left: 8),
            decoration: BoxDecoration(
              color: highlight ? colors.accentSoft : colors.surface,
              borderRadius: BorderRadius.circular(KesongRadius.md),
              border: Border.all(
                color: highlight
                    ? colors.accent.withValues(alpha: 0.28)
                    : colors.lineSoft,
              ),
            ),
            child: Row(
              children: <Widget>[
                KesongCoverArt(
                  cover: track.cover,
                  localPath: coverPath,
                  size: 32,
                  radius: KesongRadius.xs,
                  iconSize: 15,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: highlight
                                    ? colors.accentInk
                                    : colors.ink,
                              ),
                            ),
                          ),
                          if (track.vip) ...<Widget>[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.accentSoft,
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                'VIP',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.accentInk,
                                  fontSize: 8,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                          ?titleSuffix,
                        ],
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                          fontSize: 10,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null)
                  trailing!
                else if (showMore)
                  TrackMoreButton(track: track),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 本地曲目优先用内嵌封面落盘路径；在线曲目返回 null 走原有逻辑。
String? kesongLocalCoverPathOf(Track track) {
  final raw = track.data['localCoverPath'];
  if (raw is String && raw.trim().isNotEmpty) return raw.trim();
  return null;
}
