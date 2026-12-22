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
  });

  final Track track;
  final VoidCallback onTap;
  final int? index;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final coverPath = ref.watch(
      cacheControllerProvider.select((s) => s.entries[track.id]?.coverPath),
    );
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
              TrackMoreButton(track: track),
            ],
          ),
        ),
      ),
    );
  }
}
