import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_responsive.dart';
import 'audio_effect_models.dart';
import 'audio_effect_presets.dart';
import 'audio_effects_autoeq_sheets.dart';
import 'audio_effects_autoeq_widgets.dart';
import 'audio_effects_controller.dart';
import 'audio_effects_format.dart';
import 'audio_effects_sheets.dart';

class AudioEffectsPage extends ConsumerStatefulWidget {
  const AudioEffectsPage({super.key});

  @override
  ConsumerState<AudioEffectsPage> createState() => _AudioEffectsPageState();
}

class _AudioEffectsPageState extends ConsumerState<AudioEffectsPage> {
  bool _presetsExpanded = false;

  void _showMessage(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _openSaveSheet(AudioEffectsState state) async {
    final result = await showAudioEffectSaveSheet(context);
    if (!mounted || result == null) return;
    _showMessage(
      result.overwritten ? '已覆盖预设「${result.name}」' : '已保存为预设「${result.name}」',
    );
  }

  Future<void> _openManageSheet() async {
    final result = await showManageAudioEffectPresetsSheet(context);
    if (!mounted || result == null) return;
    switch (result.action) {
      case AudioEffectManageAction.saveCurrent:
        await _openSaveSheet(ref.read(audioEffectsControllerProvider));
      case AudioEffectManageAction.importPreset:
        await _openImportSheet();
      case AudioEffectManageAction.sharePreset:
        final preset = result.preset;
        if (preset != null) await _openShareSheet(preset);
    }
  }

  Future<void> _openImportSheet() async {
    final result = await showImportAudioEffectPresetSheet(context);
    if (!mounted || result == null) return;
    _showMessage(
      result.overwritten ? '已覆盖导入预设「${result.name}」' : '已导入预设「${result.name}」',
    );
  }

  Future<void> _openShareSheet(AudioEffectPreset preset) {
    return showShareAudioEffectPresetSheet(context, preset);
  }

  void _togglePresetsExpanded() {
    KesongHaptics.selection();
    setState(() => _presetsExpanded = !_presetsExpanded);
  }

  Future<void> _openAutoEqPicker() async {
    final imported = await showAudioEffectAutoEqPickerSheet(context);
    if (!mounted || imported != true) return;
    final name =
        ref.read(audioEffectsControllerProvider).selectedAutoEq?.name ?? '耳机校正';
    _showMessage('已导入并启用「$name」');
  }

  Future<void> _openAutoEqDetail(String id) async {
    final action = await showAudioEffectAutoEqDetailSheet(context, id);
    if (!mounted) return;
    if (action == 'pick') {
      await _openAutoEqPicker();
    }
  }

  Future<void> _openPluginPresets() async {
    await showAudioEffectPluginPresetsSheet(context);
  }

  List<AudioEffectPreset> get _visibleBuiltInPresets => _presetsExpanded
      ? kBuiltInAudioEffectPresets
      : kBuiltInAudioEffectPresets.take(4).toList(growable: false);

  void _revert(AudioEffectsState state) {
    final name =
        state.activePreset?.name ?? state.activePluginPreset?.name ?? '原声';
    final changed = ref
        .read(audioEffectsControllerProvider.notifier)
        .revertToPreset();
    if (!changed) return;
    KesongHaptics.selection();
    _showMessage('已还原为「$name」');
  }

  Future<void> _renamePreset(AudioEffectPreset preset) async {
    final result = await showRenameAudioEffectPresetDialog(context, preset);
    if (!mounted || result == null) return;
    _showMessage('已重命名为「$result」');
  }

  Future<void> _deletePreset(AudioEffectPreset preset) async {
    final confirmed = await showDeleteAudioEffectPresetDialog(context, preset);
    if (!mounted || !confirmed) return;
    final removed = ref
        .read(audioEffectsControllerProvider.notifier)
        .deleteCustomPreset(preset.id);
    if (!removed) return;
    _showMessage('已删除预设「${preset.name}」');
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioEffectsControllerProvider);
    final controller = ref.read(audioEffectsControllerProvider.notifier);
    final presetName =
        state.activePreset?.name ?? state.activePluginPreset?.name ?? '原声';
    ref.listen<int>(
      audioEffectsControllerProvider.select((s) => s.autoEqNoticeSeq),
      (previous, next) {
        final message = ref.read(audioEffectsControllerProvider).autoEqNotice;
        if (message == null || message.isEmpty) return;
        _showMessage(message);
        ref.read(audioEffectsControllerProvider.notifier).clearAutoEqNotice();
      },
    );

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        state,
        controller,
        presetName: presetName,
      );
    }

    final colors = KesongColors.of(context);
    return Scaffold(
      key: const ValueKey<String>('audio-effects-page'),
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
                  4,
                ),
                child: const KesongPageHeader(
                  title: '音效',
                  subtitle: '10 段均衡 · 声场与输出',
                ),
              ),
              Expanded(
                child: ListView(
                  key: const ValueKey<String>('audio-effects-scroll'),
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.xs,
                    KesongGutter.page,
                    KesongSpace.lg,
                  ),
                  children: <Widget>[
                    KesongCard(
                      radius: KesongRadius.xl,
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                      child: _HeroContent(
                        state: state,
                        onToggle: (value) {
                          KesongHaptics.selection();
                          controller.setEnabled(value);
                        },
                      ),
                    ),
                    const SizedBox(height: KesongSpace.md),
                    _SectionHeader(
                      title: '预设',
                      subtitle: _presetsExpanded
                          ? '${kBuiltInAudioEffectPresets.length} / ${kBuiltInAudioEffectPresets.length} · 已展开'
                          : '4 / ${kBuiltInAudioEffectPresets.length} · 默认收起',
                      trailing: '管理自定义',
                      onTrailingTap: _openManageSheet,
                      pillKey: const ValueKey<String>(
                        'audio-effects-presets-toggle',
                      ),
                      pillLabel: _presetsExpanded ? '收起' : '展开 12',
                      pillSemanticLabel: _presetsExpanded
                          ? '收起预设'
                          : '展开全部 12 个预设',
                      pillExpanded: _presetsExpanded,
                      onPillTap: _togglePresetsExpanded,
                    ),
                    const SizedBox(height: KesongSpace.xs),
                    _PresetGrid(
                      presets: _visibleBuiltInPresets,
                      activeId: state.activePresetId,
                      onSelect: (preset) {
                        KesongHaptics.selection();
                        controller.selectPreset(preset.id);
                      },
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    _CustomPresetsRow(
                      presets: state.customPresets,
                      activeId: state.activePresetId,
                      onSelect: (preset) {
                        KesongHaptics.selection();
                        controller.selectPreset(preset.id);
                      },
                      onSaveCurrent: () => _openSaveSheet(state),
                      onImport: _openImportSheet,
                      hasPluginPresets: state.hasPluginPresets,
                      onOpenPluginPresets: _openPluginPresets,
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    AudioEffectsAutoEqCard(
                      state: state,
                      onPick: _openAutoEqPicker,
                      onOpenDetail: _openAutoEqDetail,
                      onToggle: (value) {
                        KesongHaptics.selection();
                        controller.setAutoEqEnabled(value);
                      },
                    ),
                    const SizedBox(height: KesongSpace.md),
                    _BandEqCard(
                      curve: state.curve,
                      onChanged: controller.setBandDb,
                      onReset: controller.resetEqBands,
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    const _ScrollHint(),
                    const SizedBox(height: KesongSpace.sm),
                    _ShelfCard(
                      curve: state.curve,
                      onBassChanged: controller.setBassDb,
                      onTrebleChanged: controller.setTrebleDb,
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    _StageCard(
                      curve: state.curve,
                      onWidthChanged: controller.setStereoWidth,
                      onPreampChanged: controller.setPreampDb,
                      onAutoPreampChanged: controller.setAutoPreamp,
                      onLimiterChanged: controller.setLimiter,
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    _CustomPresetsManageCard(
                      presets: state.customPresets,
                      activeId: state.activePresetId,
                      onSelect: (preset) {
                        KesongHaptics.selection();
                        controller.selectPreset(preset.id);
                      },
                      onShare: _openShareSheet,
                      onRename: _renamePreset,
                      onDelete: _deletePreset,
                      onManage: _openManageSheet,
                    ),
                    const SizedBox(height: KesongSpace.sm),
                    const KesongMascotTip(
                      pose: KesongMascotPose.heart,
                      text: '酥酥：听感不合口味就拉一拉，不满意点重置；开关音效不会打断播放。',
                      mascotSize: 46,
                    ),
                    const SizedBox(height: KesongSpace.xs),
                  ],
                ),
              ),
              _BottomBar(
                presetName: presetName,
                canRevert: state.dirty,
                onRevert: () => _revert(state),
                onSave: () => _openSaveSheet(state),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLandscape(
    BuildContext context,
    AudioEffectsState state,
    AudioEffectsController controller, {
    required String presetName,
  }) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 760;
    final dirtySuffix = state.dirty ? '（已微调）' : '';
    final subtitle = '10 段均衡 · 声场与输出 · $presetName$dirtySuffix';

    return KesongLandscapeSecondaryPage(
      key: const ValueKey<String>('audio-effects-page-landscape'),
      title: '音效',
      subtitle: subtitle,
      leftWidth: wide ? 286 : 210,
      actions: <Widget>[
        KesongLandscapeActionPill(
          key: const ValueKey<String>('audio-effects-revert-button'),
          label: '还原',
          icon: Icons.restart_alt_rounded,
          tone: KesongLandscapeActionTone.soft,
          tooltip: '还原为当前预设',
          onTap: state.dirty ? () => _revert(state) : null,
        ),
        KesongLandscapeActionPill(
          key: const ValueKey<String>('audio-effects-save-preset-button'),
          label: '保存预设',
          icon: Icons.add_rounded,
          tone: KesongLandscapeActionTone.primary,
          onTap: () => _openSaveSheet(state),
        ),
      ],
      left: SingleChildScrollView(
        key: const ValueKey<String>('audio-effects-landscape-left'),
        padding: const EdgeInsets.only(bottom: 4),
        child: KesongCard(
          radius: KesongRadius.xl,
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              _HeroContent(
                state: state,
                compact: true,
                onToggle: (value) {
                  KesongHaptics.selection();
                  controller.setEnabled(value);
                },
              ),
              const SizedBox(height: 10),
              _SectionHeader(
                title: '预设',
                subtitle: _presetsExpanded
                    ? '${kBuiltInAudioEffectPresets.length} / ${kBuiltInAudioEffectPresets.length}'
                    : '4 / ${kBuiltInAudioEffectPresets.length}',
                trailing: '管理',
                compact: true,
                onTrailingTap: _openManageSheet,
                pillKey: const ValueKey<String>('audio-effects-presets-toggle'),
                pillLabel: _presetsExpanded ? '收起' : '展开 12',
                pillSemanticLabel: _presetsExpanded ? '收起预设' : '展开全部 12 个预设',
                pillExpanded: _presetsExpanded,
                onPillTap: _togglePresetsExpanded,
              ),
              const SizedBox(height: 6),
              _PresetGrid(
                presets: _visibleBuiltInPresets,
                activeId: state.activePresetId,
                compact: true,
                onSelect: (preset) {
                  KesongHaptics.selection();
                  controller.selectPreset(preset.id);
                },
              ),
              const SizedBox(height: 8),
              _CustomPresetsRow(
                presets: state.customPresets,
                activeId: state.activePresetId,
                compact: true,
                onSelect: (preset) {
                  KesongHaptics.selection();
                  controller.selectPreset(preset.id);
                },
                onSaveCurrent: () => _openSaveSheet(state),
                onImport: _openImportSheet,
                hasPluginPresets: state.hasPluginPresets,
                onOpenPluginPresets: _openPluginPresets,
              ),
              const SizedBox(height: 8),
              AudioEffectsAutoEqCompactRow(
                state: state,
                onPick: _openAutoEqPicker,
                onOpenDetail: _openAutoEqDetail,
              ),
              const SizedBox(height: 10),
              const _CompactMascotTip(),
            ],
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final eq = _BandEqCard(
            curve: state.curve,
            compact: true,
            onChanged: controller.setBandDb,
            onReset: controller.resetEqBands,
          );
          final shelf = _ShelfCard(
            curve: state.curve,
            compact: true,
            onBassChanged: controller.setBassDb,
            onTrebleChanged: controller.setTrebleDb,
          );
          final stage = _StageCard(
            curve: state.curve,
            compact: true,
            onWidthChanged: controller.setStereoWidth,
            onPreampChanged: controller.setPreampDb,
            onAutoPreampChanged: controller.setAutoPreamp,
            onLimiterChanged: controller.setLimiter,
          );
          if (constraints.maxWidth >= 520) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  flex: 118,
                  child: SingleChildScrollView(
                    key: const ValueKey<String>(
                      'audio-effects-landscape-eq-scroll',
                    ),
                    padding: const EdgeInsets.only(bottom: 4),
                    child: eq,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 92,
                  child: SingleChildScrollView(
                    key: const ValueKey<String>(
                      'audio-effects-landscape-output-scroll',
                    ),
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        shelf,
                        const SizedBox(height: 10),
                        stage,
                      ],
                    ),
                  ),
                ),
              ],
            );
          }
          return ListView(
            key: const ValueKey<String>('audio-effects-landscape-scroll'),
            padding: const EdgeInsets.only(bottom: 4),
            children: <Widget>[
              eq,
              const SizedBox(height: 10),
              shelf,
              const SizedBox(height: 10),
              stage,
            ],
          );
        },
      ),
    );
  }
}

class _HeroContent extends StatelessWidget {
  const _HeroContent({
    required this.state,
    required this.onToggle,
    this.compact = false,
  });

  final AudioEffectsState state;
  final ValueChanged<bool> onToggle;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final pluginPreset = state.activePluginPreset;
    final preset = state.activePreset;
    final name = pluginPreset?.name ?? preset?.name ?? '原声';
    final custom = pluginPreset == null && preset != null && !preset.builtIn;
    final status =
        '${pluginPreset != null ? '插件预设' : (custom ? '自定义预设' : '当前预设')} · ${state.enabled ? '已开启' : '已关闭'}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
                Icons.tune_rounded,
                size: 20,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    status,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      fontWeight: FontWeight.w800,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: <Widget>[
                      Flexible(
                        flex: 3,
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            height: 1.15,
                          ),
                        ),
                      ),
                      if (state.dirty) ...<Widget>[
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _Badge(label: '已微调'),
                          ),
                        ),
                      ] else if (pluginPreset != null) ...<Widget>[
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _Badge(label: '插件'),
                          ),
                        ),
                      ] else if (custom) ...<Widget>[
                        const SizedBox(width: 6),
                        Flexible(
                          flex: 2,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _Badge(label: '自定义'),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Semantics(
              button: true,
              toggled: state.enabled,
              label: '音效总开关，${state.enabled ? '已开启' : '已关闭'}',
              child: ExcludeSemantics(
                child: KesongPressable(
                  key: const ValueKey<String>('audio-effects-master-switch'),
                  onTap: () => onToggle(!state.enabled),
                  haptic: false,
                  scale: 0.95,
                  button: false,
                  child: SizedBox(
                    height: KesongTouch.minTarget,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          state.enabled ? '开启' : '关闭',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: state.enabled
                                ? colors.accentInk
                                : colors.muted,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 6),
                        _ToggleVisual(value: state.enabled),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        if (!compact) ...<Widget>[
          const SizedBox(height: 10),
          Container(height: 1, color: colors.lineSoft),
          const SizedBox(height: 10),
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              _CurveBars(curve: state.curve),
              const SizedBox(width: 12),
              Expanded(child: _CurveMeta(curve: state.curve)),
            ],
          ),
        ] else ...<Widget>[
          const SizedBox(height: 8),
          _CurveMeta(curve: state.curve),
        ],
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: colors.accentInk,
          fontWeight: FontWeight.w800,
          fontSize: 10,
        ),
      ),
    );
  }
}

class _CurveBars extends StatelessWidget {
  const _CurveBars({required this.curve});

  final AudioEffectCurve curve;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return SizedBox(
      width: 84,
      height: 32,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: <Widget>[
          for (final gain in curve.bands)
            Container(
              width: 5,
              height: _barHeight(gain, 30),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(KesongRadius.pill),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[colors.accent2, colors.accent],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

double _barHeight(double gain, double maxHeight, {double minHeight = 4}) {
  final clamped = ((gain + 6) / 18).clamp(0.0, 1.0);
  return minHeight + clamped * (maxHeight - minHeight);
}

class _Sparkline extends StatelessWidget {
  const _Sparkline({
    required this.gains,
    required this.color,
    this.barCount = 5,
    this.height = 16,
  });

  final List<double> gains;
  final Color color;
  final int barCount;
  final double height;

  @override
  Widget build(BuildContext context) {
    final sampled = <double>[];
    if (gains.length >= barCount && barCount > 1) {
      for (var i = 0; i < barCount; i += 1) {
        final index = (i * (gains.length - 1) / (barCount - 1)).round();
        sampled.add(gains[index]);
      }
    } else {
      sampled.addAll(gains.take(barCount));
    }
    return SizedBox(
      height: height,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          for (var i = 0; i < sampled.length; i += 1) ...<Widget>[
            Container(
              width: 3,
              height: _barHeight(sampled[i], height, minHeight: 2.5),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
            ),
            if (i < sampled.length - 1) const SizedBox(width: 2),
          ],
        ],
      ),
    );
  }
}

class _CurveMeta extends StatelessWidget {
  const _CurveMeta({required this.curve});

  final AudioEffectCurve curve;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final items = <(String, String)>[
      ('低频', formatAudioGainDb(curve.bassDb)),
      ('高频', formatAudioGainDb(curve.trebleDb)),
      ('声场宽度', formatAudioWidthPercent(curve.stereoWidth)),
      (
        '自动前级',
        curve.autoPreamp ? formatAudioGainDb(curve.autoPreampDb) : '已关闭',
      ),
    ];
    Widget cell((String, String) item) => Expanded(
      child: Text.rich(
        TextSpan(
          children: <InlineSpan>[
            TextSpan(
              text: '${item.$1} ',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(
              text: item.$2,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.inkSoft,
                fontSize: 11,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            cell(items[0]),
            const SizedBox(width: 8),
            cell(items[1]),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: <Widget>[
            cell(items[2]),
            const SizedBox(width: 8),
            cell(items[3]),
          ],
        ),
      ],
    );
  }
}

class _ToggleVisual extends StatelessWidget {
  const _ToggleVisual({required this.value, this.compact = false});

  final bool value;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final width = compact ? 38.0 : 44.0;
    final height = compact ? 22.0 : 26.0;
    final knob = height - 6;
    return AnimatedContainer(
      duration: KesongMotion.normal,
      curve: KesongMotion.emphasized,
      width: width,
      height: height,
      padding: const EdgeInsets.all(3),
      alignment: value ? Alignment.centerRight : Alignment.centerLeft,
      decoration: BoxDecoration(
        color: value ? colors.accent : colors.surfaceSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(color: value ? colors.accent : colors.line),
        boxShadow: value
            ? <BoxShadow>[
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.28),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ]
            : null,
      ),
      child: Container(
        width: knob,
        height: knob,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: value ? Colors.white : colors.surfaceSolid,
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: colors.shadowSoft,
              blurRadius: 4,
              offset: const Offset(0, 1),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTrailingTap,
    this.pillKey,
    this.pillLabel,
    this.pillSemanticLabel,
    this.pillExpanded = false,
    this.onPillTap,
    this.compact = false,
  });

  final String title;
  final String? subtitle;
  final String? trailing;
  final VoidCallback? onTrailingTap;
  final Key? pillKey;
  final String? pillLabel;
  final String? pillSemanticLabel;
  final bool pillExpanded;
  final VoidCallback? onPillTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Text(
          title,
          style:
              (compact
                      ? theme.textTheme.labelMedium
                      : theme.textTheme.titleSmall)
                  ?.copyWith(fontWeight: FontWeight.w800),
        ),
        if (subtitle != null) ...<Widget>[
          SizedBox(width: compact ? 4 : 6),
          Expanded(
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                fontSize: compact ? 10.5 : 11.5,
              ),
            ),
          ),
        ] else
          const Spacer(),
        if (trailing != null)
          Semantics(
            button: true,
            label: trailing,
            child: ExcludeSemantics(
              child: KesongPressable(
                onTap: onTrailingTap,
                haptic: false,
                scale: 0.95,
                button: false,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: KesongTouch.minTarget,
                    minWidth: KesongTouch.minTarget,
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 2 : 3,
                      ),
                      child: Text(
                        trailing!,
                        maxLines: 1,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.accentInk,
                          fontWeight: FontWeight.w800,
                          fontSize: compact ? 10.5 : 11.5,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (pillLabel != null) ...<Widget>[
          SizedBox(width: compact ? 2 : 4),
          Semantics(
            button: true,
            label: pillSemanticLabel ?? pillLabel,
            child: ExcludeSemantics(
              child: KesongPressable(
                key: pillKey,
                onTap: onPillTap,
                haptic: false,
                scale: 0.95,
                button: false,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minHeight: KesongTouch.minTarget,
                    minWidth: KesongTouch.minTarget,
                  ),
                  child: Center(
                    widthFactor: 1,
                    child: Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: pillExpanded
                            ? colors.surfaceAt(0.72)
                            : colors.accentSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                        border: Border.all(
                          color: pillExpanded
                              ? colors.lineSoft
                              : colors.accent.withValues(alpha: 0.6),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            pillExpanded
                                ? Icons.keyboard_arrow_up_rounded
                                : Icons.keyboard_arrow_down_rounded,
                            size: 13,
                            color: pillExpanded
                                ? colors.inkSoft
                                : colors.accentInk,
                          ),
                          const SizedBox(width: 2),
                          Text(
                            pillLabel!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: pillExpanded
                                  ? colors.inkSoft
                                  : colors.accentInk,
                              fontWeight: FontWeight.w800,
                              fontSize: compact ? 10.5 : 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _PresetGrid extends StatelessWidget {
  const _PresetGrid({
    required this.presets,
    required this.activeId,
    required this.onSelect,
    this.compact = false,
  });

  final List<AudioEffectPreset> presets;
  final String activeId;
  final ValueChanged<AudioEffectPreset> onSelect;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      itemCount: presets.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        mainAxisSpacing: compact ? 6 : 8,
        crossAxisSpacing: compact ? 6 : 8,
        mainAxisExtent: compact ? 44 : 60,
      ),
      itemBuilder: (context, index) {
        final preset = presets[index];
        return _PresetTile(
          preset: preset,
          selected: preset.id == activeId,
          compact: compact,
          onTap: () => onSelect(preset),
        );
      },
    );
  }
}

class _PresetTile extends StatelessWidget {
  const _PresetTile({
    required this.preset,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final AudioEffectPreset preset;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = selected ? colors.accentInk : colors.inkSoft;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '预设 ${preset.name}${selected ? '，已选中' : ''}',
      child: ExcludeSemantics(
        child: KesongPressable(
          key: ValueKey<String>('audio-effects-preset-${preset.id}'),
          onTap: onTap,
          haptic: false,
          scale: 0.95,
          button: false,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: <Widget>[
              AnimatedContainer(
                duration: KesongMotion.normal,
                curve: KesongMotion.emphasized,
                width: double.infinity,
                height: compact ? 44 : 60,
                decoration: BoxDecoration(
                  color: selected ? colors.accentSoft : colors.surfaceAt(0.72),
                  borderRadius: BorderRadius.circular(
                    compact ? KesongRadius.sm : KesongRadius.md,
                  ),
                  border: Border.all(
                    color: selected ? colors.accent : colors.lineSoft,
                    width: selected ? 1.4 : 1,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadowSoft,
                      blurRadius: compact ? 8 : 12,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    _Sparkline(
                      gains: preset.curve.bands,
                      color: fg.withValues(alpha: 0.72),
                      barCount: compact ? 3 : 5,
                      height: compact ? 11 : 16,
                    ),
                    SizedBox(height: compact ? 2 : 4),
                    Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w800,
                        fontSize: compact ? 10.5 : 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Positioned(
                  right: -3,
                  top: -3,
                  child: Container(
                    width: 18,
                    height: 18,
                    decoration: BoxDecoration(
                      color: colors.accent,
                      shape: BoxShape.circle,
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: colors.shadowSoft,
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Icon(
                      Icons.check_rounded,
                      size: 12,
                      color: colors.onAccent,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomPresetsRow extends StatelessWidget {
  const _CustomPresetsRow({
    required this.presets,
    required this.activeId,
    required this.onSelect,
    required this.onSaveCurrent,
    required this.onImport,
    this.hasPluginPresets = false,
    this.onOpenPluginPresets,
    this.compact = false,
  });

  final List<AudioEffectPreset> presets;
  final String activeId;
  final ValueChanged<AudioEffectPreset> onSelect;
  final VoidCallback onSaveCurrent;
  final VoidCallback onImport;
  final bool hasPluginPresets;
  final VoidCallback? onOpenPluginPresets;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Text(
          '我的',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.muted,
            fontWeight: FontWeight.w800,
            fontSize: 11,
          ),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: <Widget>[
                for (final preset in presets) ...<Widget>[
                  _CustomPresetChip(
                    preset: preset,
                    selected: preset.id == activeId,
                    compact: compact,
                    onTap: () => onSelect(preset),
                  ),
                  const SizedBox(width: 6),
                ],
                if (hasPluginPresets &&
                    onOpenPluginPresets != null) ...<Widget>[
                  _AddCustomPresetChip(
                    key: const ValueKey<String>(
                      'audio-effects-plugin-packs-chip',
                    ),
                    compact: compact,
                    label: '预设包',
                    icon: Icons.inventory_2_rounded,
                    semanticLabel: '打开插件预设包',
                    onTap: onOpenPluginPresets!,
                  ),
                  const SizedBox(width: 6),
                ],
                _AddCustomPresetChip(
                  key: const ValueKey<String>(
                    'audio-effects-save-current-chip',
                  ),
                  compact: compact,
                  onTap: onSaveCurrent,
                ),
                const SizedBox(width: 6),
                _AddCustomPresetChip(
                  key: const ValueKey<String>('audio-effects-import-chip'),
                  compact: compact,
                  label: '导入',
                  icon: Icons.download_rounded,
                  semanticLabel: '导入自定义预设',
                  onTap: onImport,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CustomPresetChip extends StatelessWidget {
  const _CustomPresetChip({
    required this.preset,
    required this.selected,
    required this.onTap,
    this.compact = false,
  });

  final AudioEffectPreset preset;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = selected ? colors.accentInk : colors.inkSoft;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '我的预设 ${preset.name}${selected ? '，已选中' : ''}',
      child: ExcludeSemantics(
        child: KesongPressable(
          key: ValueKey<String>('audio-effects-custom-preset-${preset.id}'),
          onTap: onTap,
          haptic: false,
          scale: 0.95,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KesongTouch.minTarget,
              minWidth: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                height: compact ? 30 : 34,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: selected ? colors.accentSoft : colors.surfaceAt(0.72),
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                  border: Border.all(
                    color: selected ? colors.accent : colors.lineSoft,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      selected ? Icons.check_rounded : Icons.headphones_rounded,
                      size: 14,
                      color: fg,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      preset.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w800,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AddCustomPresetChip extends StatelessWidget {
  const _AddCustomPresetChip({
    super.key,
    required this.onTap,
    this.compact = false,
    this.label = '保存当前',
    this.icon = Icons.add_rounded,
    this.semanticLabel = '保存当前为自定义预设',
  });

  final VoidCallback onTap;
  final bool compact;
  final String label;
  final IconData icon;
  final String semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.95,
      semanticLabel: semanticLabel,
      child: ConstrainedBox(
        constraints: const BoxConstraints(
          minHeight: KesongTouch.minTarget,
          minWidth: KesongTouch.minTarget,
        ),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: Container(
            height: compact ? 30 : 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: colors.surfaceAt(0.35),
              borderRadius: BorderRadius.circular(KesongRadius.pill),
              border: Border.all(color: colors.line),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 14, color: colors.muted),
                const SizedBox(width: 3),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    fontWeight: FontWeight.w800,
                    fontSize: 11.5,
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

class _BandEqCard extends StatefulWidget {
  const _BandEqCard({
    required this.curve,
    required this.onChanged,
    required this.onReset,
    this.compact = false,
  });

  final AudioEffectCurve curve;
  final void Function(int index, double value) onChanged;
  final VoidCallback onReset;
  final bool compact;

  @override
  State<_BandEqCard> createState() => _BandEqCardState();
}

class _BandEqCardState extends State<_BandEqCard> {
  int _activeIndex = -1;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final trackHeight = widget.compact ? 128.0 : 146.0;
    return KesongCard(
      radius: KesongRadius.lg,
      padding: EdgeInsets.fromLTRB(
        widget.compact ? 12 : 14,
        widget.compact ? 10 : 12,
        widget.compact ? 12 : 14,
        widget.compact ? 10 : 12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text(
                      '10 段均衡器',
                      style:
                          (widget.compact
                                  ? theme.textTheme.labelMedium
                                  : theme.textTheme.titleSmall)
                              ?.copyWith(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        widget.compact ? '±12 dB · 即时生效' : '±12 dB · 拖动即时生效',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                          fontSize: widget.compact ? 10 : 11.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _TextAction(
                key: const ValueKey<String>('audio-effects-eq-reset'),
                label: '重置',
                icon: Icons.restart_alt_rounded,
                semanticLabel: '重置均衡器',
                onTap: () {
                  KesongHaptics.selection();
                  setState(() => _activeIndex = -1);
                  widget.onReset();
                },
              ),
            ],
          ),
          SizedBox(height: widget.compact ? 6 : 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              SizedBox(
                width: 20,
                child: Padding(
                  padding: const EdgeInsets.only(top: 22, bottom: 18),
                  child: SizedBox(
                    height: trackHeight,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: <Widget>[
                        for (final label in const <String>[
                          '+12',
                          '+6',
                          '0',
                          '−6',
                          '−12',
                        ])
                          Text(
                            label,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.muted,
                              fontSize: 9,
                              fontWeight: FontWeight.w700,
                              height: 1,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (var i = 0; i < kAudioEffectBandCount; i += 1)
                      Expanded(
                        child: _EqBandColumn(
                          index: i,
                          gain: widget.curve.bands[i],
                          trackHeight: trackHeight,
                          active: _activeIndex == i,
                          onActivate: () => setState(() => _activeIndex = i),
                          onChanged: (value) => widget.onChanged(i, value),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _EqBandColumn extends StatelessWidget {
  const _EqBandColumn({
    required this.index,
    required this.gain,
    required this.trackHeight,
    required this.active,
    required this.onActivate,
    required this.onChanged,
  });

  final int index;
  final double gain;
  final double trackHeight;
  final bool active;
  final VoidCallback onActivate;
  final ValueChanged<double> onChanged;

  double _gainForDy(double dy) {
    final fraction = (dy / trackHeight).clamp(0.0, 1.0);
    return normalizeEffectGainDb(12.0 - fraction * 24.0);
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final valueY = trackHeight / 2 - (gain / 24.0) * trackHeight;
    final zeroY = trackHeight / 2;
    final fillTop = valueY < zeroY ? valueY : zeroY;
    final fillHeight = (valueY - zeroY).abs().clamp(2.0, trackHeight);
    final freq = formatAudioFrequency(index);
    final nextUp = normalizeEffectGainDb(gain + 0.5);
    final nextDown = normalizeEffectGainDb(gain - 0.5);

    return Semantics(
      container: true,
      slider: true,
      label: '$freq 赫兹',
      value: '${formatAudioBandGain(gain)} dB',
      increasedValue: '${formatAudioBandGain(nextUp)} dB',
      decreasedValue: '${formatAudioBandGain(nextDown)} dB',
      onIncrease: () => onChanged(nextUp),
      onDecrease: () => onChanged(nextDown),
      child: ExcludeSemantics(
        child: Column(
          children: <Widget>[
            SizedBox(
              height: 18,
              child: Center(
                child: AnimatedContainer(
                  duration: KesongMotion.fast,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  alignment: Alignment.center,
                  decoration: active
                      ? BoxDecoration(
                          color: colors.accent,
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                        )
                      : null,
                  child: Text(
                    formatAudioBandGain(gain),
                    maxLines: 1,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: active ? colors.onAccent : colors.muted,
                      fontSize: 10,
                      fontWeight: active ? FontWeight.w800 : FontWeight.w700,
                      fontFeatures: const <FontFeature>[
                        FontFeature.tabularFigures(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 4),
            GestureDetector(
              key: ValueKey<String>('audio-effects-band-$index'),
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) {
                onActivate();
                onChanged(_gainForDy(details.localPosition.dy));
              },
              onVerticalDragStart: (details) {
                onActivate();
                onChanged(_gainForDy(details.localPosition.dy));
              },
              onVerticalDragUpdate: (details) {
                onChanged(_gainForDy(details.localPosition.dy));
              },
              child: SizedBox(
                height: trackHeight,
                width: double.infinity,
                child: Stack(
                  alignment: Alignment.topCenter,
                  clipBehavior: Clip.none,
                  children: <Widget>[
                    Positioned(
                      top: zeroY - 0.5,
                      left: -3,
                      right: -3,
                      child: Container(height: 1, color: colors.line),
                    ),
                    Container(
                      width: 4,
                      height: trackHeight,
                      decoration: BoxDecoration(
                        color: colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                      ),
                    ),
                    Positioned(
                      top: fillTop,
                      child: Container(
                        width: 4,
                        height: fillHeight,
                        decoration: BoxDecoration(
                          color: colors.accent,
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      top: valueY - 8,
                      child: AnimatedContainer(
                        duration: KesongMotion.fast,
                        width: active ? 16 : 13,
                        height: active ? 16 : 13,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: active ? colors.accent : colors.surfaceSolid,
                          border: Border.all(
                            color: active ? colors.surfaceSolid : colors.accent,
                            width: 2,
                          ),
                          boxShadow: <BoxShadow>[
                            if (active)
                              BoxShadow(
                                color: colors.accent.withValues(alpha: 0.26),
                                blurRadius: 0,
                                spreadRadius: 3,
                              ),
                            BoxShadow(
                              color: colors.shadowSoft,
                              blurRadius: 5,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              height: 14,
              child: Text(
                freq,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: active ? colors.accentInk : colors.muted,
                  fontSize: 10,
                  fontWeight: active ? FontWeight.w800 : FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.semanticLabel,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: semanticLabel ?? label,
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.95,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: KesongTouch.minTarget,
              minWidth: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (icon != null) ...<Widget>[
                    Icon(icon, size: 15, color: colors.accentInk),
                    const SizedBox(width: 3),
                  ],
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.accentInk,
                      fontWeight: FontWeight.w800,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScrollHint extends StatelessWidget {
  const _ScrollHint();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.surfaceAt(0.6),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.lineSoft),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.info_rounded, size: 15, color: colors.accentInk),
          const SizedBox(width: 6),
          Text(
            '继续往下',
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.accentInk,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '低频 / 高频搁架 · 声场宽度 · 前级 · 限幅',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                fontSize: 11,
              ),
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            Icons.keyboard_arrow_down_rounded,
            size: 17,
            color: colors.muted,
          ),
        ],
      ),
    );
  }
}

class _ShelfCard extends StatelessWidget {
  const _ShelfCard({
    required this.curve,
    required this.onBassChanged,
    required this.onTrebleChanged,
    this.compact = false,
  });

  final AudioEffectCurve curve;
  final ValueChanged<double> onBassChanged;
  final ValueChanged<double> onTrebleChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongCard(
      radius: KesongRadius.lg,
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 14,
        compact ? 10 : 12,
        compact ? 12 : 14,
        compact ? 8 : 10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                '低频与高频',
                style:
                    (compact
                            ? theme.textTheme.labelMedium
                            : theme.textTheme.titleSmall)
                        ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 6),
              Text(
                '搁架 ±12 dB',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontSize: compact ? 10 : 11.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _ShelfSliderRow(
            key: const ValueKey<String>('audio-effects-bass-slider'),
            icon: Icons.waves_rounded,
            title: '低音',
            subtitle: '100 Hz 低架',
            valueText: formatAudioGainDb(curve.bassDb),
            value: curve.bassDb,
            min: -12,
            max: 12,
            neutral: 0,
            step: 0.5,
            semanticLabel: '低音搁架',
            valueFormatter: formatAudioGainDb,
            compact: compact,
            onChanged: onBassChanged,
          ),
          Divider(height: 1, color: colors.lineSoft),
          _ShelfSliderRow(
            key: const ValueKey<String>('audio-effects-treble-slider'),
            icon: Icons.surround_sound_rounded,
            title: '高音',
            subtitle: '10 kHz 高架',
            valueText: formatAudioGainDb(curve.trebleDb),
            value: curve.trebleDb,
            min: -12,
            max: 12,
            neutral: 0,
            step: 0.5,
            semanticLabel: '高音搁架',
            valueFormatter: formatAudioGainDb,
            compact: compact,
            onChanged: onTrebleChanged,
          ),
        ],
      ),
    );
  }
}

class _ShelfSliderRow extends StatelessWidget {
  const _ShelfSliderRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.neutral,
    required this.step,
    required this.semanticLabel,
    required this.onChanged,
    this.valueFormatter,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final double neutral;
  final double step;
  final String semanticLabel;
  final ValueChanged<double> onChanged;
  final String Function(double value)? valueFormatter;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 4 : 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: compact ? 24 : 28,
                height: compact ? 24 : 28,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  icon,
                  size: compact ? 14 : 16,
                  color: colors.accentInk,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    fontSize: compact ? 10 : 11,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                valueText,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.accentInk,
                  fontWeight: FontWeight.w800,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          _EffectSlider(
            value: value,
            min: min,
            max: max,
            neutral: neutral,
            step: step,
            semanticLabel: semanticLabel,
            onChanged: onChanged,
            valueFormatter: valueFormatter,
            leftLabel: '${min.toInt()}',
            middleLabel: '${neutral.toInt()}',
            rightLabel: '${max > 0 ? '+' : ''}${max.toInt()}',
          ),
        ],
      ),
    );
  }
}

class _StageCard extends StatelessWidget {
  const _StageCard({
    required this.curve,
    required this.onWidthChanged,
    required this.onPreampChanged,
    required this.onAutoPreampChanged,
    required this.onLimiterChanged,
    this.compact = false,
  });

  final AudioEffectCurve curve;
  final ValueChanged<double> onWidthChanged;
  final ValueChanged<double> onPreampChanged;
  final ValueChanged<bool> onAutoPreampChanged;
  final ValueChanged<bool> onLimiterChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongCard(
      radius: KesongRadius.lg,
      padding: EdgeInsets.fromLTRB(
        compact ? 12 : 14,
        compact ? 10 : 12,
        compact ? 12 : 14,
        compact ? 10 : 12,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: <Widget>[
              Text(
                '声场与输出',
                style:
                    (compact
                            ? theme.textTheme.labelMedium
                            : theme.textTheme.titleSmall)
                        ?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(width: 6),
              Text(
                '实时 DSP · 平滑过渡',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontSize: compact ? 10 : 11.5,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          _ShelfSliderRow(
            key: const ValueKey<String>('audio-effects-width-slider'),
            icon: Icons.headphones_rounded,
            title: '立体声宽度',
            subtitle: '0% 集中 · 150% 宽广',
            valueText: formatAudioWidthPercent(curve.stereoWidth),
            value: curve.stereoWidth,
            min: 0,
            max: 1.5,
            neutral: 1.0,
            step: 0.05,
            semanticLabel: '立体声宽度',
            valueFormatter: (value) => formatAudioWidthPercent(value),
            compact: compact,
            onChanged: onWidthChanged,
          ),
          Divider(height: 1, color: colors.lineSoft),
          _ShelfSliderRow(
            key: const ValueKey<String>('audio-effects-preamp-slider'),
            icon: Icons.volume_up_rounded,
            title: '用户前级',
            subtitle: '−12 到 +6 dB',
            valueText: formatAudioGainDb(curve.preampDb),
            value: curve.preampDb,
            min: -12,
            max: 6,
            neutral: 0,
            step: 0.5,
            semanticLabel: '用户前级',
            valueFormatter: formatAudioGainDb,
            compact: compact,
            onChanged: onPreampChanged,
          ),
          const SizedBox(height: 4),
          Divider(height: 1, color: colors.lineSoft),
          const SizedBox(height: 4),
          _EffectSwitchRow(
            key: const ValueKey<String>('audio-effects-auto-preamp-switch'),
            icon: Icons.verified_user_rounded,
            title: '自动前级',
            subtitle: '按最大提升自动衰减，当前 ${formatAudioGainDb(curve.autoPreampDb)}',
            value: curve.autoPreamp,
            compact: compact,
            semanticLabel: '自动前级',
            onChanged: onAutoPreampChanged,
          ),
          _EffectSwitchRow(
            key: const ValueKey<String>('audio-effects-limiter-switch'),
            icon: Icons.graphic_eq_rounded,
            title: '峰值限幅',
            subtitle: '立体声联动 · 天花板 −0.5 dBFS',
            value: curve.limiter,
            compact: compact,
            semanticLabel: '峰值限幅',
            onChanged: onLimiterChanged,
          ),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceAt(0.6),
              borderRadius: BorderRadius.circular(KesongRadius.sm),
              border: Border.all(color: colors.lineSoft),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(Icons.info_rounded, size: 15, color: colors.accentInk),
                const SizedBox(width: 6),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: <InlineSpan>[
                        const TextSpan(text: '总前级 = 用户前级 + 自动前级 = '),
                        TextSpan(
                          text: formatAudioGainDb(curve.effectivePreampDb),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        const TextSpan(text: '；开关音效 15ms 平滑淡入淡出，不打断播放。'),
                      ],
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: compact ? 10 : 11,
                      height: 1.45,
                      fontWeight: FontWeight.w600,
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

class _EffectSwitchRow extends StatelessWidget {
  const _EffectSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.semanticLabel,
    required this.onChanged,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final String semanticLabel;
  final ValueChanged<bool> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      toggled: value,
      label: '$semanticLabel，${value ? '已开启' : '已关闭'}',
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: () => onChanged(!value),
          haptic: true,
          scale: 0.99,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: compact ? 5 : 6),
              child: Row(
                children: <Widget>[
                  Container(
                    width: compact ? 24 : 28,
                    height: compact ? 24 : 28,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      icon,
                      size: compact ? 14 : 16,
                      color: colors.accentInk,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          title,
                          style: theme.textTheme.labelMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                            fontSize: compact ? 10 : 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  _ToggleVisual(value: value, compact: true),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EffectSlider extends StatefulWidget {
  const _EffectSlider({
    required this.value,
    required this.min,
    required this.max,
    required this.neutral,
    required this.step,
    required this.semanticLabel,
    required this.onChanged,
    this.valueFormatter,
    this.leftLabel,
    this.middleLabel,
    this.rightLabel,
  });

  final double value;
  final double min;
  final double max;
  final double neutral;
  final double step;
  final String semanticLabel;
  final ValueChanged<double> onChanged;
  final String Function(double value)? valueFormatter;
  final String? leftLabel;
  final String? middleLabel;
  final String? rightLabel;

  @override
  State<_EffectSlider> createState() => _EffectSliderState();
}

class _EffectSliderState extends State<_EffectSlider> {
  bool _dragging = false;

  double _valueForDx(double dx, double width) {
    const pad = 9.0;
    final trackWidth = width - pad * 2;
    if (trackWidth <= 0) return widget.value;
    final fraction = ((dx - pad) / trackWidth).clamp(0.0, 1.0);
    final raw = widget.min + fraction * (widget.max - widget.min);
    final stepped = (raw / widget.step).round() * widget.step;
    return stepped.clamp(widget.min, widget.max).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final range = widget.max - widget.min;
    final fraction = range <= 0
        ? 0.0
        : ((widget.value - widget.min) / range).clamp(0.0, 1.0);
    final neutralFraction = range <= 0
        ? 0.0
        : ((widget.neutral - widget.min) / range).clamp(0.0, 1.0);
    final nextUp = (widget.value + widget.step)
        .clamp(widget.min, widget.max)
        .toDouble();
    final nextDown = (widget.value - widget.step)
        .clamp(widget.min, widget.max)
        .toDouble();

    String fmt(double v) =>
        widget.valueFormatter?.call(v) ?? v.toStringAsFixed(2);
    return Semantics(
      container: true,
      slider: true,
      label: widget.semanticLabel,
      value: fmt(widget.value),
      increasedValue: fmt(nextUp),
      decreasedValue: fmt(nextDown),
      onIncrease: () => widget.onChanged(nextUp),
      onDecrease: () => widget.onChanged(nextDown),
      child: ExcludeSemantics(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                const pad = 9.0;
                final trackWidth = (width - pad * 2).clamp(
                  1.0,
                  double.infinity,
                );
                double dxToValue(double dx) => _valueForDx(dx, width);
                final valueX = pad + fraction * trackWidth;
                final neutralX = pad + neutralFraction * trackWidth;
                final fillLeft = valueX < neutralX ? valueX : neutralX;
                final fillWidth = (valueX - neutralX).abs();
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (details) {
                    widget.onChanged(dxToValue(details.localPosition.dx));
                  },
                  onHorizontalDragStart: (details) {
                    setState(() => _dragging = true);
                    KesongHaptics.selection();
                    widget.onChanged(dxToValue(details.localPosition.dx));
                  },
                  onHorizontalDragUpdate: (details) {
                    widget.onChanged(dxToValue(details.localPosition.dx));
                  },
                  onHorizontalDragEnd: (_) {
                    if (mounted) setState(() => _dragging = false);
                  },
                  onHorizontalDragCancel: () {
                    if (mounted) setState(() => _dragging = false);
                  },
                  child: SizedBox(
                    height: KesongTouch.minTarget,
                    child: Stack(
                      alignment: Alignment.centerLeft,
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        Positioned(
                          left: pad,
                          right: pad,
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              color: colors.surfaceSoft,
                              borderRadius: BorderRadius.circular(
                                KesongRadius.pill,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: fillLeft,
                          width: fillWidth.clamp(2.0, trackWidth),
                          child: Container(
                            height: 5,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(
                                KesongRadius.pill,
                              ),
                              gradient: LinearGradient(
                                colors: <Color>[colors.accent2, colors.accent],
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          left: neutralX - 0.5,
                          child: Container(
                            width: 1.2,
                            height: 11,
                            color: colors.line,
                          ),
                        ),
                        AnimatedPositioned(
                          duration: _dragging
                              ? Duration.zero
                              : KesongMotion.fast,
                          curve: KesongMotion.emphasized,
                          left: valueX - 8,
                          top: (KesongTouch.minTarget - 16) / 2,
                          child: AnimatedContainer(
                            duration: KesongMotion.fast,
                            width: _dragging ? 19 : 16,
                            height: _dragging ? 19 : 16,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.surfaceSolid,
                              border: Border.all(
                                color: colors.accent,
                                width: 2,
                              ),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: colors.shadowSoft,
                                  blurRadius: 5,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (widget.leftLabel != null ||
                widget.middleLabel != null ||
                widget.rightLabel != null) ...<Widget>[
              SizedBox(
                height: 16,
                child: Stack(
                  children: <Widget>[
                    if (widget.leftLabel != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                          widget.leftLabel!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.muted,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (widget.middleLabel != null)
                      Align(
                        alignment: Alignment(neutralFraction * 2 - 1, 0),
                        child: Text(
                          widget.middleLabel!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.muted,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (widget.rightLabel != null)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Text(
                          widget.rightLabel!,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.muted,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CustomPresetsManageCard extends StatelessWidget {
  const _CustomPresetsManageCard({
    required this.presets,
    required this.activeId,
    required this.onSelect,
    required this.onShare,
    required this.onRename,
    required this.onDelete,
    required this.onManage,
  });

  final List<AudioEffectPreset> presets;
  final String activeId;
  final ValueChanged<AudioEffectPreset> onSelect;
  final ValueChanged<AudioEffectPreset> onShare;
  final ValueChanged<AudioEffectPreset> onRename;
  final ValueChanged<AudioEffectPreset> onDelete;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongCard(
      radius: KesongRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: <Widget>[
                    Text(
                      '自定义预设',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        '仅本机 · 最多 $kAudioEffectMaxCustomPresets 个',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              _TextAction(
                label: '管理',
                semanticLabel: '管理自定义预设',
                onTap: onManage,
              ),
            ],
          ),
          if (presets.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4, right: 4),
              child: Text(
                '还没有自定义预设，调好曲线后点「保存当前」存一个。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  height: 1.45,
                ),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 2),
              child: Column(
                children: <Widget>[
                  for (var i = 0; i < presets.length; i += 1) ...<Widget>[
                    if (i > 0) Divider(height: 1, color: colors.lineSoft),
                    _ManagePresetRow(
                      preset: presets[i],
                      active: presets[i].id == activeId,
                      onSelect: () => onSelect(presets[i]),
                      onShare: () => onShare(presets[i]),
                      onRename: () => onRename(presets[i]),
                      onDelete: () => onDelete(presets[i]),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _ManagePresetRow extends StatelessWidget {
  const _ManagePresetRow({
    required this.preset,
    required this.active,
    required this.onSelect,
    required this.onShare,
    required this.onRename,
    required this.onDelete,
  });

  final AudioEffectPreset preset;
  final bool active;
  final VoidCallback onSelect;
  final VoidCallback onShare;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Semantics(
              button: true,
              selected: active,
              label: '选择预设 ${preset.name}',
              child: ExcludeSemantics(
                child: KesongPressable(
                  onTap: onSelect,
                  haptic: false,
                  scale: 0.98,
                  button: false,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: <Widget>[
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: active ? colors.accent : colors.accentSoft,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            active
                                ? Icons.check_rounded
                                : Icons.headphones_rounded,
                            size: 16,
                            color: active ? colors.onAccent : colors.accentInk,
                          ),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                preset.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: active ? colors.accentInk : colors.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                audioEffectCurveSummary(preset.curve),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.muted,
                                  fontSize: 10.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (active) ...<Widget>[
                          const SizedBox(width: 4),
                          Text(
                            '使用中',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.accentInk,
                              fontWeight: FontWeight.w800,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _PresetIconButton(
            key: ValueKey<String>('audio-effects-share-preset-${preset.id}'),
            icon: Icons.ios_share_rounded,
            tooltip: '分享「${preset.name}」',
            onTap: onShare,
          ),
          _PresetIconButton(
            icon: Icons.edit_rounded,
            tooltip: '重命名「${preset.name}」',
            onTap: onRename,
          ),
          _PresetIconButton(
            icon: Icons.delete_outline_rounded,
            tooltip: '删除「${preset.name}」',
            danger: true,
            onTap: onDelete,
          ),
        ],
      ),
    );
  }
}

class _PresetIconButton extends StatelessWidget {
  const _PresetIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final fg = danger ? colors.danger : colors.inkSoft;
    return Tooltip(
      message: tooltip,
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        scale: 0.94,
        semanticLabel: tooltip,
        child: SizedBox(
          width: KesongTouch.minTarget,
          height: KesongTouch.minTarget,
          child: Center(
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.surfaceAt(0.72),
                shape: BoxShape.circle,
                border: Border.all(color: colors.lineSoft),
              ),
              child: Icon(icon, size: 17, color: fg),
            ),
          ),
        ),
      ),
    );
  }
}

class _CompactMascotTip extends StatelessWidget {
  const _CompactMascotTip();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        const KesongMascot(pose: KesongMascotPose.heart, size: 34),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            '左右两栏各自滚动，低频与声场不用来回翻页。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.muted,
              fontSize: 10.5,
              height: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.presetName,
    required this.canRevert,
    required this.onRevert,
    required this.onSave,
  });

  final String presetName;
  final bool canRevert;
  final VoidCallback onRevert;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.bg.withValues(alpha: 0.94),
        border: Border(top: BorderSide(color: colors.lineSoft)),
      ),
      child: SafeArea(
        top: false,
        minimum: const EdgeInsets.only(bottom: 4),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            KesongGutter.page,
            KesongSpace.xs,
            KesongGutter.page,
            KesongSpace.xs,
          ),
          child: Row(
            children: <Widget>[
              Expanded(
                flex: 10,
                child: _BottomBarButton(
                  key: const ValueKey<String>('audio-effects-revert-button'),
                  icon: Icons.restart_alt_rounded,
                  label: '还原为「$presetName」',
                  onTap: canRevert ? onRevert : null,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 11,
                child: _BottomBarButton(
                  key: const ValueKey<String>(
                    'audio-effects-save-preset-button',
                  ),
                  icon: Icons.add_rounded,
                  label: '保存为预设',
                  primary: true,
                  onTap: onSave,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomBarButton extends StatelessWidget {
  const _BottomBarButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.primary = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final enabled = onTap != null;
    final jelly = colors.isJelly;
    final fg = primary ? colors.onAccent : colors.ink;
    return KesongPressable(
      onTap: onTap,
      scale: 0.97,
      child: Semantics(
        button: true,
        enabled: enabled,
        label: label,
        child: ExcludeSemantics(
          child: Opacity(
            opacity: enabled ? 1 : 0.42,
            child: Container(
              height: KesongTouch.comfortable,
              padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
              decoration: BoxDecoration(
                color: primary
                    ? (jelly ? null : colors.accentInk)
                    : colors.surfaceAt(0.72),
                gradient: primary && jelly
                    ? LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[colors.accent2, colors.accent],
                      )
                    : null,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
                border: primary ? null : Border.all(color: colors.lineSoft),
                boxShadow: primary && enabled
                    ? <BoxShadow>[
                        BoxShadow(
                          color: (jelly ? colors.accent : colors.accentInk)
                              .withValues(alpha: jelly ? 0.3 : 0.2),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Icon(icon, size: 17, color: fg),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: fg,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
