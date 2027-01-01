import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/state/app_settings.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../player/models/quality_preference.dart';
import '../../player/widgets/player_sheets.dart';

/// 搜索播放音质弹层：只影响从搜索页播放、下载和导出，不改全局音质设置。
Future<void> showSearchQualitySheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => const _SearchQualitySheet(),
  );
}

class _SearchQualitySheet extends ConsumerWidget {
  const _SearchQualitySheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final settings = ref.watch(appSettingsProvider);
    final global = settings.qualityPreference;
    final current = settings.searchAuditionQuality;
    final notifier = ref.read(appSettingsProvider.notifier);

    void select(AudioQualityPreference? preference) {
      KesongHaptics.selection();
      if (current != preference) {
        notifier.setSearchAuditionQuality(preference);
      }
      Navigator.of(context).pop();
    }

    return SingleChildScrollView(
      key: const Key('search-quality-sheet'),
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.sm,
        KesongSpace.md,
        KesongSpace.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Center(
            child: Container(
              width: 38,
              height: 4.5,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
            ),
          ),
          const SizedBox(height: KesongSpace.md),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  Icons.tune_rounded,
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
                      '搜索播放音质',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '只影响从搜索页播放、下载和导出',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              KesongPressable(
                key: const Key('search-quality-close'),
                haptic: false,
                scale: 0.9,
                semanticLabel: '关闭搜索播放音质',
                onTap: () => Navigator.of(context).pop(),
                child: SizedBox(
                  width: KesongTouch.minTarget,
                  height: KesongTouch.minTarget,
                  child: Icon(Icons.close_rounded, color: colors.muted),
                ),
              ),
            ],
          ),
          const SizedBox(height: KesongSpace.md),
          _QualityOption(
            optionKey: const Key('search-quality-option-follow'),
            icon: Icons.tune_rounded,
            title: '跟随全局设置',
            subtitle: '当前 ${global.label} · 设置改了这里也跟着变',
            trailingLabel: '跟随',
            selected: current == null,
            onTap: () => select(null),
          ),
          const SizedBox(height: 8),
          _QualityOption(
            optionKey: const Key('search-quality-option-standard'),
            icon: Icons.data_usage_rounded,
            title: '标准 128K',
            subtitle: '省流，够用就够',
            selected: current == AudioQualityPreference.standard,
            onTap: () => select(AudioQualityPreference.standard),
          ),
          const SizedBox(height: 8),
          _QualityOption(
            optionKey: const Key('search-quality-option-high'),
            icon: Icons.graphic_eq_rounded,
            title: '高品 320K',
            subtitle: '均衡，官方音质最常见',
            selected: current == AudioQualityPreference.high,
            onTap: () => select(AudioQualityPreference.high),
          ),
          const SizedBox(height: 8),
          _QualityOption(
            optionKey: const Key('search-quality-option-lossless'),
            icon: Icons.high_quality_rounded,
            title: '无损 FLAC',
            subtitle: '最高还原；没有无损时按高品/标准降级',
            selected: current == AudioQualityPreference.lossless,
            onTap: () => select(AudioQualityPreference.lossless),
          ),
          const SizedBox(height: KesongSpace.sm),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: colors.warmStart.withValues(alpha: 0.38),
              borderRadius: BorderRadius.circular(KesongRadius.md),
              border: Border.all(color: colors.warmEnd.withValues(alpha: 0.25)),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: colors.accentInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '离开搜索队列恢复全局设置；单曲指定优先于这里。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.inkSoft,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QualityOption extends StatelessWidget {
  const _QualityOption({
    required this.optionKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.trailingLabel,
  });

  final Key optionKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final String? trailingLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '搜索播放音质：$title',
      child: KesongPressable(
        key: optionKey,
        onTap: onTap,
        haptic: false,
        scale: 0.98,
        child: AnimatedContainer(
          duration: KesongMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.5)
                  : colors.lineSoft,
              width: selected ? 1.3 : 1,
            ),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: selected
                      ? colors.accent.withValues(alpha: 0.16)
                      : colors.surfaceAt(0.7),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: selected ? colors.accentInk : colors.inkSoft,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: selected ? colors.accentInk : colors.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        fontSize: 11.5,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (trailingLabel != null) ...<Widget>[
                Text(
                  trailingLabel!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? colors.accentInk : colors.muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: selected ? colors.accentInk : colors.line,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
