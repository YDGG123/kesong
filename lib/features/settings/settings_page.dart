import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/app_info.dart';
import '../../core/haptics.dart';
import '../../core/widgets/moe_mascot.dart';
import '../../core/widgets/moe_background.dart';
import '../../core/widgets/moe_card.dart';
import '../../core/widgets/moe_page_header.dart';
import '../../core/widgets/moe_pressable.dart';
import '../player/dislike_controller.dart';
import '../player/models/quality_preference.dart';
import '../update/update_controller.dart';
import '../update/update_sheet.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final dislikeCount = ref.watch(
      dislikeControllerProvider.select((state) => state.items.length),
    );
    final versionAsync = ref.watch(appVersionProvider);
    final version =
        versionAsync.asData?.value ??
        const AppVersion(version: kAppVersion, build: kAppBuild);
    final updateAvailable = ref.watch(
      updateControllerProvider.select(
        (state) => state.phase == UpdatePhase.available,
      ),
    );
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);

    return Scaffold(
      backgroundColor: colors.bg,
      body: MoeBackground(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.fromLTRB(
                  MoeGutter.page,
                  12,
                  MoeGutter.page,
                  0,
                ),
                child: MoePageHeader(title: '设置与外观', subtitle: '把可颂调成你最舒服的样子'),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    MoeGutter.page,
                    MoeSpace.xl,
                    MoeGutter.page,
                    MoeSpace.xxl,
                  ),
                  children: <Widget>[
                    const _SectionLabel('外观'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: _ThemeStylePicker(
                        value: settings.themeStyle,
                        onChanged: (style) {
                          MoeHaptics.selection();
                          notifier.setThemeStyle(style);
                        },
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: _ThemePicker(
                        value: settings.themeMode,
                        style: settings.themeStyle,
                        onChanged: notifier.setThemeMode,
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _SectionLabel('体验'),
                    MoeCard(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        children: <Widget>[
                          _SettingSwitchRow(
                            icon: Icons.vibration_rounded,
                            title: '触感反馈',
                            subtitle: '点按与选择时给出轻微震动',
                            value: settings.hapticsEnabled,
                            onChanged: (value) {
                              notifier.setHapticsEnabled(value);
                              if (value) MoeHaptics.selection();
                            },
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            icon: Icons.animation_rounded,
                            title: '减弱动效',
                            subtitle: '关闭按压缩放与部分转场',
                            value: settings.reduceMotion,
                            onChanged: notifier.setReduceMotion,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _SectionLabel('歌词'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: _LyricSizePicker(
                        value: settings.lyricTextSize,
                        onChanged: (size) {
                          MoeHaptics.selection();
                          notifier.setLyricTextSize(size);
                        },
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _SectionLabel('音质'),
                    MoeCard(
                      padding: const EdgeInsets.all(MoeSpace.md),
                      child: _QualityPicker(
                        value: settings.qualityPreference,
                        onChanged: (preference) {
                          MoeHaptics.selection();
                          notifier.setQualityPreference(preference);
                        },
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _SectionLabel('推荐'),
                    MoeCard(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: _SettingRow(
                        icon: Icons.thumb_down_outlined,
                        title: '不喜欢的歌',
                        subtitle: '不想被推荐的歌，随时可以恢复推荐',
                        trailingText: dislikeCount == 0
                            ? null
                            : '$dislikeCount 首',
                        onTap: () => context.push('/dislikes'),
                      ),
                    ),
                    const SizedBox(height: MoeSpace.lg),
                    const _SectionLabel('关于'),
                    MoeCard(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        children: <Widget>[
                          _SettingRow(
                            icon: Icons.info_outline_rounded,
                            title: '版本',
                            trailingText: version.version,
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            icon: Icons.system_update_alt_rounded,
                            title: '检查更新',
                            subtitle: '整包下载并覆盖安装，保留本地数据',
                            trailingText: updateAvailable ? '有新版本' : null,
                            onTap: () => showUpdateSheet(context),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: MoeSpace.xl),
                    Center(
                      child: Column(
                        children: <Widget>[
                          const MoeMascotTip(
                            pose: MoeMascotPose.heart,
                            text: '先别急，歌单我来翻；你只管点播放。',
                            mascotSize: 46,
                          ),
                          const SizedBox(height: MoeSpace.sm),
                          Text(
                            '可颂 ${version.version}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.muted,
                              letterSpacing: 0.4,
                            ),
                          ),
                          const SizedBox(height: 2),
                          TextButton(
                            onPressed: () => showLicensePage(
                              context: context,
                              applicationName: '可颂',
                              applicationVersion: version.version,
                              applicationLegalese: '本页仅列示所用第三方组件的许可声明。',
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.muted,
                              minimumSize: const Size(44, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.2,
                              ),
                            ),
                            child: const Text('第三方组件许可'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: MoeSpace.xs, bottom: MoeSpace.xs),
      child: Text(
        text,
        style: Theme.of(context).textTheme.labelMedium
            ?.copyWith(color: colors.muted, letterSpacing: 0.6),
      ),
    );
  }
}

class _ThemeStylePicker extends StatelessWidget {
  const _ThemeStylePicker({required this.value, required this.onChanged});

  final MoeThemeStyle value;
  final ValueChanged<MoeThemeStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('主题风格', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text('两套风格各自自带浅色与深色，点选立即生效', style: theme.textTheme.bodySmall),
        const SizedBox(height: MoeSpace.md),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final style in MoeThemeStyle.values) ...<Widget>[
              if (style != MoeThemeStyle.values.first)
                const SizedBox(width: MoeSpace.sm),
              Expanded(
                child: _ThemeStyleOption(
                  style: style,
                  selected: value == style,
                  onTap: () => onChanged(style),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _ThemeStyleOption extends StatelessWidget {
  const _ThemeStyleOption({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final MoeThemeStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);

    return Semantics(
      button: true,
      selected: selected,
      label: '主题风格：${style.label}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: MoePressable(
          onTap: onTap,
          haptic: false,
          scale: 0.97,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AnimatedContainer(
                duration: MoeMotion.normal,
                curve: MoeMotion.emphasized,
                height: 122,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(MoeRadius.md),
                  border: Border.all(
                    color: selected ? colors.accent : colors.line,
                    width: selected ? 2 : 1,
                  ),
                  boxShadow: selected
                      ? <BoxShadow>[
                          BoxShadow(
                            color: colors.accent.withValues(alpha: 0.2),
                            blurRadius: 14,
                            offset: const Offset(0, 5),
                          ),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(MoeRadius.md - 2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      _ThemeStyleScene(style: style),
                      if (selected)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.accent,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: colors.onAccent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              AnimatedDefaultTextStyle(
                duration: MoeMotion.normal,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall!.copyWith(
                  color: selected ? colors.accentInk : colors.inkSoft,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                child: Text(style.label),
              ),
              const SizedBox(height: 2),
              Text(
                style.blurb,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontSize: 10.5,
                  height: 1.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePicker extends StatelessWidget {
  const _ThemePicker({
    required this.value,
    required this.style,
    required this.onChanged,
  });

  final ThemeMode value;
  final MoeThemeStyle style;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    const options = <(ThemeMode, String)>[
      (ThemeMode.system, '跟随系统'),
      (ThemeMode.light, '浅色'),
      (ThemeMode.dark, '深色'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('明暗模式', style: theme.textTheme.titleMedium),
        const SizedBox(height: 2),
        Text('当前是「${style.label}」', style: theme.textTheme.bodySmall),
        const SizedBox(height: MoeSpace.md),
        Row(
          children: <Widget>[
            for (var i = 0; i < options.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: MoeSpace.xs),
              Expanded(
                child: _ThemeOption(
                  mode: options[i].$1,
                  label: options[i].$2,
                  style: style,
                  selected: value == options[i].$1,
                  onTap: () {
                    MoeHaptics.selection();
                    onChanged(options[i].$1);
                  },
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: MoeSpace.xs),
        Row(
          children: <Widget>[
            Icon(Icons.light_mode_rounded, size: 14, color: colors.muted),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                '主题切换会立即生效，并同步到状态栏',
                style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _LyricSizePicker extends StatelessWidget {
  const _LyricSizePicker({required this.value, required this.onChanged});

  final LyricTextSize value;
  final ValueChanged<LyricTextSize> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            _IconBadge(icon: Icons.format_size_rounded),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('歌词字号', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text('只调整播放页歌词，系统字体缩放仍会叠加', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            for (var i = 0; i < LyricTextSize.values.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: MoeSpace.xs),
              Expanded(
                child: _LyricSizeOption(
                  size: LyricTextSize.values[i],
                  selected: value == LyricTextSize.values[i],
                  onTap: () => onChanged(LyricTextSize.values[i]),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(MoeRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: AnimatedDefaultTextStyle(
            duration: MoeMotion.normal,
            curve: MoeMotion.emphasized,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium!.copyWith(
              fontSize: 17 * value.scale,
              fontWeight: FontWeight.w700,
              height: 1.36,
            ),
            child: Text.rich(
              TextSpan(
                children: <InlineSpan>[
                  TextSpan(
                    text: '春风再美',
                    style: TextStyle(color: colors.accentInk),
                  ),
                  TextSpan(
                    text: '也比不上你的笑',
                    style: TextStyle(color: colors.muted),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}

class _LyricSizeOption extends StatelessWidget {
  const _LyricSizeOption({
    required this.size,
    required this.selected,
    required this.onTap,
  });

  final LyricTextSize size;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '歌词字号：${size.label}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: MoePressable(
          onTap: onTap,
          haptic: false,
          scale: 0.96,
          child: AnimatedContainer(
            duration: MoeMotion.normal,
            curve: MoeMotion.emphasized,
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? colors.accentSoft : colors.surfaceSoft,
              borderRadius: BorderRadius.circular(MoeRadius.md),
              border: Border.all(
                color: selected ? colors.accent : colors.lineSoft,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Text(
              size.label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: selected ? colors.accentInk : colors.inkSoft,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _QualityPicker extends StatelessWidget {
  const _QualityPicker({required this.value, required this.onChanged});

  final AudioQualityPreference value;
  final ValueChanged<AudioQualityPreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            const _IconBadge(icon: Icons.high_quality_rounded),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('音质偏好', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text('取流按偏好选档位，降级在播放页如实提示', style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            for (var i = 0; i < AudioQualityPreference.values.length; i++) ...[
              if (i > 0) const SizedBox(width: MoeSpace.xs),
              Expanded(
                child: _QualityOption(
                  preference: AudioQualityPreference.values[i],
                  selected: value == AudioQualityPreference.values[i],
                  onTap: () => onChanged(AudioQualityPreference.values[i]),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(MoeRadius.md),
            border: Border.all(color: colors.lineSoft),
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
                  value.description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _QualityOption extends StatelessWidget {
  const _QualityOption({
    required this.preference,
    required this.selected,
    required this.onTap,
  });

  final AudioQualityPreference preference;
  final bool selected;
  final VoidCallback onTap;

  String get _tier => switch (preference) {
    AudioQualityPreference.lossless => 'FLAC',
    AudioQualityPreference.high => '320K',
    AudioQualityPreference.standard => '128K',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '音质偏好：${preference.label}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: MoePressable(
          onTap: onTap,
          haptic: false,
          scale: 0.96,
          child: AnimatedContainer(
            duration: MoeMotion.normal,
            curve: MoeMotion.emphasized,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            decoration: BoxDecoration(
              color: selected ? colors.accentSoft : colors.surfaceSoft,
              borderRadius: BorderRadius.circular(MoeRadius.md),
              border: Border.all(
                color: selected ? colors.accent : colors.lineSoft,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              children: <Widget>[
                Text(
                  preference.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? colors.accentInk : colors.inkSoft,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _tier,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 9.5,
                    letterSpacing: 0.6,
                    color: selected ? colors.accentInk : colors.muted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeOption extends StatelessWidget {
  const _ThemeOption({
    required this.mode,
    required this.label,
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final String label;
  final MoeThemeStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    final lightPreview = _PreviewPane(
      colors: MoeColors.forTheme(style, Brightness.light),
    );
    final darkPreview = _PreviewPane(
      colors: MoeColors.forTheme(style, Brightness.dark),
    );

    return MoePressable(
      onTap: onTap,
      haptic: false,
      scale: 0.96,
      semanticLabel: '主题：$label',
      child: Column(
        children: <Widget>[
          AnimatedContainer(
            duration: MoeMotion.normal,
            curve: MoeMotion.emphasized,
            height: 92,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(MoeRadius.md),
              border: Border.all(
                color: selected ? colors.accent : colors.line,
                width: selected ? 2 : 1,
              ),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: colors.accent.withValues(alpha: 0.2),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ]
                  : null,
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(MoeRadius.md - 2),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  switch (mode) {
                    ThemeMode.light => lightPreview,
                    ThemeMode.dark => darkPreview,
                    ThemeMode.system => Row(
                      children: <Widget>[
                        Expanded(child: lightPreview),
                        Expanded(child: darkPreview),
                      ],
                    ),
                  },
                  if (selected)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: colors.accent,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: colors.onAccent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          AnimatedDefaultTextStyle(
            duration: MoeMotion.normal,
            style: theme.textTheme.labelSmall!.copyWith(
              color: selected ? colors.accentInk : colors.inkSoft,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
            child: Text(label),
          ),
        ],
      ),
    );
  }
}

/// 主题风格选择卡里的迷你场景。
class _ThemeStyleScene extends StatelessWidget {
  const _ThemeStyleScene({required this.style});

  final MoeThemeStyle style;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.forTheme(style, Brightness.light);
    final jelly = style == MoeThemeStyle.jelly;
    return Container(
      key: ValueKey<String>('theme-style-scene-${style.name}'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: jelly
              ? const <Color>[
                  Color(0xFFE2F7F0),
                  Color(0xFFD3EDF2),
                  Color(0xFFF8EBDE),
                ]
              : <Color>[colors.bg, Color(0xFFF8E6D4)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (jelly) ...<Widget>[
            Positioned(
              right: -16,
              top: -18,
              child: _sceneBlob(58, const Color(0x33FFFFFF)),
            ),
            Positioned(
              left: -20,
              bottom: -22,
              child: _sceneBlob(58, const Color(0x2E5BDCC4)),
            ),
          ] else ...<Widget>[
            Positioned(
              right: -14,
              top: -16,
              child: _sceneBlob(54, colors.warmStart.withValues(alpha: 0.55)),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 8, 9, 7),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _ThemeSceneHeader(style: style, colors: colors),
                const SizedBox(height: 6),
                Expanded(
                  child: jelly
                      ? _JellySceneBody(colors: colors)
                      : _CreamSceneBody(colors: colors),
                ),
                const SizedBox(height: 6),
                _MiniNavScene(colors: colors, jelly: jelly),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _sceneBlob(double size, Color color) {
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}

Widget _sceneBar(Color color, double width, double height) {
  return Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(height),
    ),
  );
}

Widget _sceneMascot(MoeThemeStyle style, String pose, double size) {
  final dir = style == MoeThemeStyle.jelly ? 'jelly' : 'cream';
  return Image.asset(
    'assets/mascot/$dir/$pose.png',
    width: size,
    height: size,
    fit: BoxFit.contain,
  );
}

class _ThemeSceneHeader extends StatelessWidget {
  const _ThemeSceneHeader({required this.style, required this.colors});

  final MoeThemeStyle style;
  final MoeColors colors;

  @override
  Widget build(BuildContext context) {
    final jelly = style == MoeThemeStyle.jelly;
    return Row(
      children: <Widget>[
        Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: jelly
                ? Colors.white.withValues(alpha: 0.58)
                : colors.surface,
            shape: jelly ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: jelly ? null : BorderRadius.circular(7),
            border: Border.all(
              color: jelly ? colors.glassLine : colors.lineSoft,
            ),
          ),
          padding: const EdgeInsets.all(1.5),
          child: _sceneMascot(style, 'hero', 18),
        ),
        const SizedBox(width: 5),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sceneBar(colors.ink.withValues(alpha: 0.72), 26, 3.5),
            const SizedBox(height: 3),
            _sceneBar(colors.inkSoft.withValues(alpha: 0.5), 17, 2.5),
          ],
        ),
        const Spacer(),
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: jelly
                ? Colors.white.withValues(alpha: 0.55)
                : colors.surface,
            shape: BoxShape.circle,
            border: Border.all(
              color: jelly ? colors.glassLine : colors.lineSoft,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.tune_rounded, size: 8, color: colors.inkSoft),
        ),
      ],
    );
  }
}

class _CreamSceneBody extends StatelessWidget {
  const _CreamSceneBody({required this.colors});

  final MoeColors colors;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _BakedCard(
            colors: colors,
            start: colors.warmStart,
            end: colors.warmEnd,
            pose: 'sun',
            icon: Icons.wb_sunny_rounded,
            iconColor: colors.accentInk,
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          child: _BakedCard(
            colors: colors,
            start: colors.coolStart,
            end: colors.coolEnd,
            pose: 'radio',
            icon: Icons.radio_rounded,
            iconColor: colors.coolInk,
          ),
        ),
      ],
    );
  }
}

class _BakedCard extends StatelessWidget {
  const _BakedCard({
    required this.colors,
    required this.start,
    required this.end,
    required this.pose,
    required this.icon,
    required this.iconColor,
  });

  final MoeColors colors;
  final Color start;
  final Color end;
  final String pose;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(11),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[start, end],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned(
            left: 5,
            top: 5,
            child: Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.surfaceAt(0.55),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 7, color: iconColor),
            ),
          ),
          Positioned(
            right: -3,
            bottom: -5,
            child: IgnorePointer(
              child: _sceneMascot(MoeThemeStyle.cream, pose, 34),
            ),
          ),
          Positioned(
            left: 5,
            bottom: 7,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _sceneBar(colors.ink.withValues(alpha: 0.78), 20, 3),
                const SizedBox(height: 2.5),
                _sceneBar(colors.inkSoft.withValues(alpha: 0.55), 14, 2.2),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _JellySceneBody extends StatelessWidget {
  const _JellySceneBody({required this.colors});

  final MoeColors colors;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Align(
          alignment: Alignment.center,
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.44),
              border: Border.all(color: colors.glassLine, width: 1.4),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.16),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            padding: const EdgeInsets.all(4),
            child: _sceneMascot(MoeThemeStyle.jelly, 'radio', 40),
          ),
        ),
        Positioned(
          left: 0,
          top: 1,
          child: Container(
            width: 36,
            height: 11,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.52),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: colors.glassLine),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: 2),
                _sceneBar(colors.inkSoft.withValues(alpha: 0.6), 20, 2.2),
              ],
            ),
          ),
        ),
        Positioned(
          right: 1,
          top: 0,
          child: Container(
            width: 15,
            height: 15,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.5),
              border: Border.all(color: colors.glassLine),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.arrow_outward_rounded,
              size: 8,
              color: colors.inkSoft,
            ),
          ),
        ),
        Positioned(
          left: 1,
          bottom: 5,
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 3,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  gradient: LinearGradient(
                    colors: <Color>[colors.accent, colors.accent2],
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.accent,
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[colors.accent, colors.accent2],
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.28),
                  blurRadius: 7,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.play_arrow_rounded,
              size: 13,
              color: colors.onAccent,
            ),
          ),
        ),
      ],
    );
  }
}

class _MiniNavScene extends StatelessWidget {
  const _MiniNavScene({required this.colors, required this.jelly});

  final MoeColors colors;
  final bool jelly;

  @override
  Widget build(BuildContext context) {
    final selectedGradient = jelly
        ? LinearGradient(colors: <Color>[colors.accent, colors.accent2])
        : LinearGradient(
            colors: <Color>[
              Color.lerp(colors.surface, colors.accent, 0.2)!,
              Color.lerp(colors.surface, colors.accent, 0.36)!,
            ],
          );
    final fg = jelly ? colors.onAccent : colors.accentInk;
    return Container(
      height: 15,
      decoration: BoxDecoration(
        color: jelly
            ? Colors.white.withValues(alpha: 0.5)
            : colors.surface.withValues(alpha: 0.92),
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: jelly ? colors.glassLine : colors.lineSoft),
      ),
      padding: const EdgeInsets.all(2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(7),
                gradient: selectedGradient,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Container(
                    width: 4.5,
                    height: 4.5,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: fg,
                    ),
                  ),
                  const SizedBox(width: 2.5),
                  _sceneBar(fg, 12, 2.4),
                ],
              ),
            ),
          ),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(
                  Icons.favorite_border_rounded,
                  size: 8,
                  color: colors.muted,
                ),
                const SizedBox(width: 2),
                _sceneBar(colors.muted.withValues(alpha: 0.6), 9, 2.2),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewPane extends StatelessWidget {
  const _PreviewPane({required this.colors});

  final MoeColors colors;

  @override
  Widget build(BuildContext context) {
    final jelly = colors.isJelly;
    return Container(
      color: colors.bg,
      padding: const EdgeInsets.all(9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: jelly ? null : colors.accent,
                  gradient: jelly
                      ? LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[colors.accent2, colors.accent],
                        )
                      : null,
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.ink.withValues(alpha: 0.75),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: 22,
            decoration: BoxDecoration(
              color: jelly ? null : colors.surface,
              gradient: jelly
                  ? LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[colors.glassShine, colors.surface],
                    )
                  : null,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: jelly ? colors.glassLine : colors.lineSoft,
              ),
            ),
          ),
          const Spacer(),
          Row(
            children: <Widget>[
              Expanded(
                child: Container(
                  height: 16,
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(6),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: jelly
                      ? colors.accent
                      : colors.sage.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(jelly ? 8 : 6),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MoeSpace.md,
        vertical: 10,
      ),
      child: Row(
        children: <Widget>[
          _IconBadge(icon: icon),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 2),
                Text(subtitle, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: onChanged,
            activeTrackColor: colors.accent,
            activeThumbColor: Colors.white,
            inactiveTrackColor: colors.surfaceSoft,
            inactiveThumbColor: colors.surface,
          ),
        ],
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = MoeColors.of(context);

    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: MoeSpace.md,
        vertical: 13,
      ),
      child: Row(
        children: <Widget>[
          _IconBadge(icon: icon),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleSmall),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          if (trailingText != null)
            Text(
              trailingText!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          if (onTap != null) ...<Widget>[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 20, color: colors.muted),
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return MoePressable(
      onTap: onTap,
      haptic: false,
      scale: 0.99,
      child: content,
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: colors.surfaceSoft,
        borderRadius: BorderRadius.circular(MoeRadius.sm),
      ),
      child: Icon(icon, size: 18, color: colors.accentInk),
    );
  }
}
