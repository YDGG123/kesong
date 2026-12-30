import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../player/widgets/player_sheets.dart';
import '../plugins/manager/plugin_manager.dart';
import 'audio_effect_autoeq.dart';
import 'audio_effect_plugin_data.dart';
import 'audio_effects_autoeq_widgets.dart';
import 'audio_effects_controller.dart';
import 'audio_effects_sheets.dart';

const int _kAutoEqFileMaxBytes = 64 * 1024;

Future<AudioEffectPresetPickedFile?> _pickAutoEqFile(Ref ref) async {
  final picked = await ref
      .read(pluginHostProvider)
      .pickAudioEffectsPresetFile();
  if (picked == null) return null;
  try {
    final file = File(picked.path);
    final length = await file.length();
    if (length > _kAutoEqFileMaxBytes) {
      throw const AudioEffectPresetPickException('耳机校正文件过大，最大 64 KB');
    }
    final text = await file.readAsString();
    return AudioEffectPresetPickedFile(name: picked.name, text: text);
  } on AudioEffectPresetPickException {
    rethrow;
  } on Object {
    throw const AudioEffectPresetPickException('读取耳机校正文件失败');
  }
}

/// 选择 `.txt` / `.json` 耳机校正文件；测试可覆盖。
final audioEffectsAutoEqFilePickerProvider =
    Provider<Future<AudioEffectPresetPickedFile?> Function()>(
      (ref) =>
          () => _pickAutoEqFile(ref),
    );

enum _AutoEqFilter { all, builtIn, plugin, imported }

/// 打开耳机校正选择弹层；返回 true 表示刚完成一次导入。
Future<bool?> showAudioEffectAutoEqPickerSheet(BuildContext context) {
  return showKesongSheet<bool>(
    context: context,
    builder: (_) => const _HeadphonePickerSheet(),
  );
}

/// 打开耳机校正详情弹层；返回 `'pick'` 表示用户想更换耳机。
Future<String?> showAudioEffectAutoEqDetailSheet(
  BuildContext context,
  String correctionId,
) {
  return showKesongSheet<String>(
    context: context,
    builder: (_) => _HeadphoneDetailSheet(correctionId: correctionId),
  );
}

Future<bool?> showImportAudioEffectAutoEqSheet(BuildContext context) {
  return showKesongSheet<bool>(
    context: context,
    builder: (_) => const _ImportAutoEqSheet(),
  );
}

Future<void> showAudioEffectPluginPresetsSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (_) => const _PluginPresetsSheet(),
  );
}

// ---------------------------------------------------------------------------
// 选择弹层
// ---------------------------------------------------------------------------

class _HeadphonePickerSheet extends ConsumerStatefulWidget {
  const _HeadphonePickerSheet();

  @override
  ConsumerState<_HeadphonePickerSheet> createState() =>
      _HeadphonePickerSheetState();
}

class _HeadphonePickerSheetState extends ConsumerState<_HeadphonePickerSheet> {
  final TextEditingController _searchController = TextEditingController();
  _AutoEqFilter _filter = _AutoEqFilter.all;
  bool _importing = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openImport() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      final result = await showImportAudioEffectAutoEqSheet(context);
      if (!mounted) return;
      if (result == true) {
        Navigator.of(context).pop(true);
        return;
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioEffectsControllerProvider);
    final controller = ref.read(audioEffectsControllerProvider.notifier);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final query = _searchController.text.trim().toLowerCase();
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    final builtIn = state.builtInAutoEq;
    final pluginEntries = state.pluginData.values
        .where((data) => data.corrections.isNotEmpty)
        .toList(growable: false);
    final imported = state.importedAutoEq;

    bool matches(AudioEffectHeadphoneCorrection c) {
      if (query.isEmpty) return true;
      return c.name.toLowerCase().contains(query) ||
          (c.brand ?? '').toLowerCase().contains(query);
    }

    final showBuiltIn =
        _filter == _AutoEqFilter.all || _filter == _AutoEqFilter.builtIn;
    final showPlugin =
        _filter == _AutoEqFilter.all || _filter == _AutoEqFilter.plugin;
    final showImported =
        _filter == _AutoEqFilter.all || _filter == _AutoEqFilter.imported;

    final builtInItems = showBuiltIn ? builtIn.where(matches).toList() : [];
    final pluginGroups =
        <(AudioEffectPluginData, List<AudioEffectHeadphoneCorrection>)>[];
    if (showPlugin) {
      for (final data in pluginEntries) {
        final items = data.corrections.where(matches).toList();
        if (items.isNotEmpty) pluginGroups.add((data, items));
      }
    }
    final importedItems = showImported ? imported.where(matches).toList() : [];
    final totalFound =
        builtInItems.length +
        pluginGroups.fold<int>(0, (sum, item) => sum + item.$2.length) +
        importedItems.length;

    void select(AudioEffectHeadphoneCorrection correction) {
      final ok = controller.selectAutoEq(correction.id);
      if (!ok) return;
      KesongHaptics.selection();
      Navigator.of(context).pop();
    }

    return AnimatedPadding(
      duration: KesongMotion.fast,
      curve: KesongMotion.standard,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 4),
              child: Column(
                children: <Widget>[
                  _SheetHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('耳机校正', style: theme.textTheme.titleLarge),
                            const SizedBox(height: 2),
                            Text(
                              '按耳机型号补偿频响 · AutoEq',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      KesongIconButton(
                        icon: Icons.close_rounded,
                        tooltip: '关闭耳机校正选择',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              child: Container(
                height: 44,
                decoration: BoxDecoration(
                  color: colors.surfaceSoft.withValues(alpha: 0.8),
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                  border: Border.all(color: colors.lineSoft),
                ),
                child: TextField(
                  key: const ValueKey<String>('autoeq-picker-search'),
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  style: theme.textTheme.bodyMedium,
                  decoration: InputDecoration(
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(vertical: 12),
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      size: 19,
                      color: colors.muted,
                    ),
                    hintText: '搜索耳机型号或品牌',
                    hintStyle: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.muted,
                    ),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: '清空搜索',
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                            icon: Icon(
                              Icons.close_rounded,
                              size: 17,
                              color: colors.muted,
                            ),
                          ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: <Widget>[
                  _FilterChip(
                    key: const ValueKey<String>('autoeq-filter-all'),
                    label: '全部',
                    count:
                        builtIn.length +
                        pluginEntries.fold<int>(
                          0,
                          (sum, data) => sum + data.corrections.length,
                        ) +
                        imported.length,
                    selected: _filter == _AutoEqFilter.all,
                    onTap: () => setState(() => _filter = _AutoEqFilter.all),
                  ),
                  _FilterChip(
                    key: const ValueKey<String>('autoeq-filter-builtin'),
                    label: '内置',
                    count: builtIn.length,
                    selected: _filter == _AutoEqFilter.builtIn,
                    onTap: () =>
                        setState(() => _filter = _AutoEqFilter.builtIn),
                  ),
                  _FilterChip(
                    key: const ValueKey<String>('autoeq-filter-plugin'),
                    label: '插件',
                    count: pluginEntries.fold<int>(
                      0,
                      (sum, data) => sum + data.corrections.length,
                    ),
                    selected: _filter == _AutoEqFilter.plugin,
                    onTap: () => setState(() => _filter = _AutoEqFilter.plugin),
                  ),
                  _FilterChip(
                    key: const ValueKey<String>('autoeq-filter-imported'),
                    label: '我的导入',
                    count: imported.length,
                    selected: _filter == _AutoEqFilter.imported,
                    onTap: () =>
                        setState(() => _filter = _AutoEqFilter.imported),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                children: <Widget>[
                  _ImportEntry(busy: _importing, onTap: _openImport),
                  const SizedBox(height: 12),
                  if (totalFound == 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(
                        children: <Widget>[
                          Icon(
                            Icons.headphones_battery_rounded,
                            size: 32,
                            color: colors.muted.withValues(alpha: 0.65),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            query.isEmpty
                                ? (_filter == _AutoEqFilter.plugin
                                      ? '还没有插件提供耳机校正'
                                      : _filter == _AutoEqFilter.imported
                                      ? '还没有导入的耳机校正'
                                      : '没有可用的耳机校正')
                                : '没有找到匹配的耳机型号',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (builtInItems.isNotEmpty) ...<Widget>[
                    _GroupHeader(
                      title: '内置精选',
                      subtitle: '${builtIn.length} 款 · AutoEq',
                    ),
                    for (final item in builtInItems)
                      _AutoEqRow(
                        correction: item,
                        selected: state.selectedAutoEqId == item.id,
                        onTap: () => select(item),
                      ),
                  ],
                  for (final group in pluginGroups) ...<Widget>[
                    _GroupHeader(
                      title: '来自「${group.$1.pluginName}」',
                      subtitle:
                          '${group.$1.pluginVersion} · ${group.$1.corrections.length} 款耳机校正',
                    ),
                    for (final item in group.$2)
                      _AutoEqRow(
                        correction: item,
                        selected: state.selectedAutoEqId == item.id,
                        onTap: () => select(item),
                      ),
                  ],
                  if (importedItems.isNotEmpty) ...<Widget>[
                    _GroupHeader(
                      title: '我的导入',
                      subtitle: '${imported.length} 款 · 仅本机',
                    ),
                    for (final item in importedItems)
                      _AutoEqRow(
                        correction: item,
                        selected: state.selectedAutoEqId == item.id,
                        onTap: () => select(item),
                      ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    '校正只补频响，不改左右声道与动态。内置数据来自 AutoEq（MIT）；佩戴、耳套与个体差异可再回均衡器微调。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportEntry extends StatelessWidget {
  const _ImportEntry({required this.busy, required this.onTap});

  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: '导入 AutoEq 参数',
      child: ExcludeSemantics(
        child: KesongPressable(
          key: const ValueKey<String>('autoeq-import-entry'),
          onTap: busy ? null : onTap,
          haptic: false,
          scale: 0.985,
          button: false,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
            decoration: BoxDecoration(
              color: colors.accentSoft.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(KesongRadius.lg),
              border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.add_circle_outline_rounded,
                  size: 20,
                  color: colors.accentInk,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '导入 AutoEq 参数',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.accentInk,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        '粘贴 ParametricEQ.txt · 选择 .txt / .json · 仅存本机',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
                if (busy)
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colors.accent,
                    ),
                  )
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.accentInk,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  const _FilterChip({
    super.key,
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '$label，$count 个',
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.94,
          button: false,
          child: Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? colors.accent : colors.surfaceSoft,
              borderRadius: BorderRadius.circular(KesongRadius.pill),
              border: Border.all(
                color: selected ? colors.accent : colors.lineSoft,
              ),
            ),
            child: Text(
              '$label $count',
              style: theme.textTheme.labelSmall?.copyWith(
                color: selected ? colors.onAccent : colors.muted,
                fontWeight: FontWeight.w800,
                fontSize: 11,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 8, 2, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.muted,
                fontSize: 10.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AutoEqRow extends StatelessWidget {
  const _AutoEqRow({
    required this.correction,
    required this.selected,
    required this.onTap,
  });

  final AudioEffectHeadphoneCorrection correction;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final subtitleParts = <String>[
      if (correction.brand != null && correction.brand!.trim().isNotEmpty)
        correction.brand!.trim(),
      autoEqTypeLabel(correction.type),
      '${correction.filters.length} 段',
      '预衰减 ${formatAutoEqDb(correction.preampDb)}',
    ];
    final sourceText = switch (correction.source) {
      AudioEffectCorrectionSource.plugin =>
        '${correction.pluginName ?? '插件'} ${correction.pluginVersion ?? ''}'
            .trim(),
      _ => null,
    };
    return Semantics(
      button: true,
      selected: selected,
      label: '${correction.name}，${subtitleParts.join('，')}',
      child: ExcludeSemantics(
        child: KesongPressable(
          key: ValueKey<String>('autoeq-row-${correction.id}'),
          onTap: onTap,
          haptic: false,
          scale: 0.99,
          button: false,
          child: Container(
            margin: const EdgeInsets.only(bottom: 7),
            padding: const EdgeInsets.fromLTRB(11, 9, 10, 9),
            decoration: BoxDecoration(
              color: selected
                  ? colors.accentSoft.withValues(alpha: 0.72)
                  : colors.surfaceSolid,
              borderRadius: BorderRadius.circular(KesongRadius.lg),
              border: Border.all(
                color: selected ? colors.accent : colors.lineSoft,
                width: selected ? 1.4 : 1,
              ),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: selected ? colors.accent : colors.surfaceSoft,
                    borderRadius: BorderRadius.circular(KesongRadius.sm + 2),
                  ),
                  child: Icon(
                    Icons.headphones_rounded,
                    size: 17,
                    color: selected ? colors.onAccent : colors.accentInk,
                  ),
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
                              correction.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 5),
                          AutoEqSourceTag(source: correction.source),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitleParts.join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                          fontSize: 11,
                        ),
                      ),
                      if (sourceText != null)
                        Text(
                          '来自「$sourceText」',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.coolInk,
                            fontSize: 10,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (selected)
                  Icon(
                    Icons.check_circle_rounded,
                    size: 19,
                    color: colors.accent,
                  )
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: colors.muted.withValues(alpha: 0.75),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 详情弹层
// ---------------------------------------------------------------------------

class _HeadphoneDetailSheet extends ConsumerWidget {
  const _HeadphoneDetailSheet({required this.correctionId});

  final String correctionId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(audioEffectsControllerProvider);
    final controller = ref.read(audioEffectsControllerProvider.notifier);
    final correction = state.autoEqById(correctionId);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    if (correction == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _SheetHandle(),
            const SizedBox(height: 18),
            Text('校正已不可用', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              '这条耳机校正可能来自已停用的插件或已被删除。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
            const SizedBox(height: 14),
            _SheetButton(label: '关闭', onTap: () => Navigator.of(context).pop()),
          ],
        ),
      );
    }

    final configured =
        state.autoEqEnabled && state.selectedAutoEqId == correction.id;
    final active = configured && state.enabled;
    final presetName =
        state.activePluginPreset?.name ?? state.activePreset?.name ?? '原声';
    final statusTitle = !configured
        ? '校正已关闭'
        : (active ? '校正已开启' : '总开关关闭，校正未生效');
    final statusSubtitle = configured && !active
        ? '打开音效总开关后生效'
        : '与当前「$presetName」预设叠加 · 可随时关闭';
    final source = switch (correction.source) {
      AudioEffectCorrectionSource.builtIn => '内置精选',
      AudioEffectCorrectionSource.plugin =>
        '插件「${correction.pluginName ?? ''}」${correction.pluginVersion ?? ''}'
            .trim(),
      AudioEffectCorrectionSource.imported => '本机导入',
    };
    Future<void> deleteImported() async {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: colors.surfaceSolid,
          title: const Text('删除导入的耳机校正？'),
          content: Text('「${correction.name}」会从本机移除，无法恢复。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: colors.danger),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      controller.deleteImportedAutoEq(correction.id);
      if (context.mounted) Navigator.of(context).pop();
    }

    return AnimatedPadding(
      duration: KesongMotion.fast,
      curve: KesongMotion.standard,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 2),
              child: Column(
                children: <Widget>[
                  _SheetHandle(),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              correction.name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${autoEqTypeLabel(correction.type)} · $source · AutoEq · ${correction.filters.length} 段',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      KesongIconButton(
                        icon: Icons.close_rounded,
                        tooltip: '关闭耳机校正详情',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Container(
                      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                      decoration: BoxDecoration(
                        color: active
                            ? colors.accentSoft.withValues(alpha: 0.6)
                            : colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.lg),
                      ),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  statusTitle,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: active
                                        ? colors.accentInk
                                        : colors.inkSoft,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  statusSubtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.muted,
                                    fontSize: 11.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          _SheetSwitch(
                            key: const ValueKey<String>('autoeq-detail-switch'),
                            value: configured,
                            label: '耳机校正开关',
                            onChanged: (value) {
                              if (value) {
                                if (state.selectedAutoEqId != correction.id) {
                                  controller.selectAutoEq(correction.id);
                                } else {
                                  controller.setAutoEqEnabled(true);
                                }
                              } else {
                                controller.setAutoEqEnabled(false);
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    AutoEqResponseChart(correction: correction),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 7,
                      runSpacing: 6,
                      children: <Widget>[
                        _InfoChip(
                          label: '预衰减 ${formatAutoEqDb(correction.preampDb)}',
                          tone: colors.accentInk,
                          background: colors.accentSoft,
                        ),
                        for (final part in autoEqTypeSummary(
                          correction,
                        ).split(' · '))
                          if (part.trim().isNotEmpty)
                            _InfoChip(
                              label: part,
                              tone: colors.inkSoft,
                              background: colors.surfaceSoft,
                            ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: <Widget>[
                        Text(
                          'ParametricEQ 参数',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '只读 · 按原始 Fc / Gain / Q 应用',
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.muted,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: colors.surfaceSoft.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(KesongRadius.lg),
                        border: Border.all(color: colors.lineSoft),
                      ),
                      child: Column(
                        children: <Widget>[
                          _ParamRow(
                            index: '前级',
                            type: 'PRE',
                            detail:
                                '${formatAutoEqDb(correction.preampDb)} · 先于全部滤波',
                            emphasize: true,
                          ),
                          for (var i = 0; i < correction.filters.length; i++)
                            _ParamRow(
                              index: '${i + 1}',
                              type: correction.filters[i].type.code,
                              detail:
                                  '${formatAutoEqNumber(correction.filters[i].fcHz, maxDecimals: 0)} Hz · ${formatAutoEqDb(correction.filters[i].gainDb)} · Q ${formatAutoEqNumber(correction.filters[i].q, maxDecimals: 2)}',
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'AutoEq 滤波器不拟合成 10 段均衡器；校正先于用户预设生效，总前级与峰值限幅继续防削波。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        fontSize: 11,
                        height: 1.4,
                      ),
                    ),
                    if (correction.source ==
                        AudioEffectCorrectionSource.imported) ...<Widget>[
                      const SizedBox(height: 8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton.icon(
                          key: const ValueKey<String>('autoeq-delete-import'),
                          onPressed: deleteImported,
                          style: TextButton.styleFrom(
                            foregroundColor: colors.danger,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            minimumSize: const Size(44, 44),
                          ),
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 18,
                          ),
                          label: const Text('删除导入'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _SheetButton(
                      key: const ValueKey<String>('autoeq-detail-replace'),
                      label: '更换耳机',
                      outlined: true,
                      onTap: () => Navigator.of(context).pop('pick'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SheetButton(
                      key: const ValueKey<String>('autoeq-detail-close'),
                      label: '完成',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ParamRow extends StatelessWidget {
  const _ParamRow({
    required this.index,
    required this.type,
    required this.detail,
    this.emphasize = false,
  });

  final String index;
  final String type;
  final String detail;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: colors.lineSoft.withValues(alpha: emphasize ? 0.55 : 0.45),
          ),
        ),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 28,
            child: Text(
              index,
              style: theme.textTheme.labelSmall?.copyWith(
                color: emphasize ? colors.accentInk : colors.muted,
                fontWeight: FontWeight.w800,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          Container(
            width: 38,
            padding: const EdgeInsets.symmetric(vertical: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: emphasize
                  ? colors.accentSoft
                  : colors.surfaceSolid.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(KesongRadius.sm),
            ),
            child: Text(
              type,
              style: theme.textTheme.labelSmall?.copyWith(
                color: emphasize ? colors.accentInk : colors.inkSoft,
                fontWeight: FontWeight.w800,
                fontSize: 10,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.inkSoft,
                fontSize: 11,
                fontWeight: emphasize ? FontWeight.w700 : FontWeight.w600,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoChip extends StatelessWidget {
  const _InfoChip({
    required this.label,
    required this.tone,
    required this.background,
  });

  final String label;
  final Color tone;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: tone,
          fontWeight: FontWeight.w800,
          fontSize: 10.5,
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 导入弹层
// ---------------------------------------------------------------------------

class _ImportAutoEqSheet extends ConsumerStatefulWidget {
  const _ImportAutoEqSheet();

  @override
  ConsumerState<_ImportAutoEqSheet> createState() => _ImportAutoEqSheetState();
}

class _ImportAutoEqSheetState extends ConsumerState<_ImportAutoEqSheet> {
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  AudioEffectAutoEqParseResult? _parsed;
  String? _parseError;
  String? _submitError;
  String? _pickError;
  bool _nameEdited = false;
  bool _busy = false;

  @override
  void dispose() {
    _textController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _applyText(String text, {String? pickedFileName}) {
    final result = parseAudioEffectAutoEqInput(text);
    final draftName = result.draft?.name?.trim();
    final fallbackName = pickedFileName == null
        ? null
        : _nameFromFileName(pickedFileName);
    final suggestedName = (draftName != null && draftName.isNotEmpty)
        ? draftName
        : (fallbackName != null && fallbackName.isNotEmpty
              ? fallbackName
              : null);
    setState(() {
      if (_textController.text != text) {
        _textController.value = TextEditingValue(
          text: text,
          selection: TextSelection.collapsed(offset: text.length),
        );
      }
      _parsed = result;
      _parseError = result.isValid ? null : result.error;
      _submitError = null;
      _pickError = null;
      if (result.isValid && !_nameEdited && suggestedName != null) {
        _nameController.text = suggestedName;
        _nameController.selection = TextSelection.collapsed(
          offset: _nameController.text.length,
        );
      }
    });
  }

  String _nameFromFileName(String fileName) {
    final base = fileName.split(RegExp(r'[/\\]')).last;
    final dot = base.lastIndexOf('.');
    var name = (dot > 0 ? base.substring(0, dot) : base).trim();
    if (name.length > kAudioEffectAutoEqMaxNameLength) {
      name = name.substring(0, kAudioEffectAutoEqMaxNameLength).trim();
    }
    return name;
  }

  Future<void> _paste() async {
    try {
      final data = await Clipboard.getData('text/plain');
      final text = data?.text ?? '';
      if (!mounted) return;
      if (text.trim().isEmpty) {
        setState(() => _pickError = '剪贴板里没有可粘贴的文本');
        return;
      }
      _applyText(text);
    } on Object {
      if (!mounted) return;
      setState(() => _pickError = '读取剪贴板失败，请手动粘贴');
    }
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _pickError = null;
    });
    try {
      final picked = await ref.read(audioEffectsAutoEqFilePickerProvider)();
      if (!mounted) return;
      setState(() => _busy = false);
      if (picked == null) return;
      _applyText(picked.text, pickedFileName: picked.name);
    } on AudioEffectPresetPickException catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pickError = error.message;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _pickError = '读取耳机校正文件失败';
      });
    }
  }

  void _submit({required bool overwrite}) {
    final text = _textController.text;
    final name = _nameController.text.trim();
    final error = ref
        .read(audioEffectsControllerProvider.notifier)
        .importAutoEq(rawText: text, rawName: name, overwrite: overwrite);
    if (error != null) {
      setState(() => _submitError = error);
      return;
    }
    KesongHaptics.selection();
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioEffectsControllerProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final parsed = _parsed;
    final draft = parsed?.draft;
    final name = _nameController.text.trim();
    final lowerName = name.toLowerCase();
    final existingImported =
        name.isNotEmpty &&
        state.importedAutoEq.any(
          (item) => item.name.toLowerCase() == lowerName,
        );
    final existingBuiltIn =
        name.isNotEmpty &&
        state.builtInAutoEq.any((item) => item.name.toLowerCase() == lowerName);
    final existingPlugin =
        name.isNotEmpty &&
        state.pluginAutoEq.any((item) => item.name.toLowerCase() == lowerName);
    final nameTooLong = name.runes.length > kAudioEffectAutoEqMaxNameLength;
    final nameError = existingBuiltIn
        ? '已有同名的内置耳机校正，请换一个名称'
        : existingPlugin
        ? '已有同名的插件耳机校正，请换一个名称'
        : nameTooLong
        ? '耳机校正名称最多 $kAudioEffectAutoEqMaxNameLength 个字符'
        : null;
    final canSubmit =
        draft != null &&
        name.isNotEmpty &&
        nameError == null &&
        !_busy &&
        _pickError == null;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.9;

    return AnimatedPadding(
      duration: KesongMotion.fast,
      curve: KesongMotion.standard,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 12, 2),
              child: Column(
                children: <Widget>[
                  _SheetHandle(),
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '导入 AutoEq 参数',
                              style: theme.textTheme.titleLarge,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '粘贴 ParametricEQ.txt 或选择 .json 文件',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      KesongIconButton(
                        icon: Icons.close_rounded,
                        tooltip: '关闭导入耳机校正',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Text(
                            'ParametricEQ 文本 / JSON',
                            style: theme.textTheme.labelMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Text(
                          'EqualizerAPO 格式',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.muted,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Container(
                      decoration: BoxDecoration(
                        color: colors.surfaceSoft.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(KesongRadius.lg),
                        border: Border.all(color: colors.lineSoft),
                      ),
                      child: TextField(
                        key: const ValueKey<String>('autoeq-import-text-field'),
                        controller: _textController,
                        onChanged: (value) => _applyText(value),
                        minLines: 5,
                        maxLines: 9,
                        keyboardType: TextInputType.multiline,
                        style: theme.textTheme.bodySmall?.copyWith(
                          height: 1.45,
                          color: colors.inkSoft,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.all(12),
                          hintText: 'Preamp: -6.2 dB\nFilter 1: ON PK Fc 105 Hz Gain 5.4 dB Q 0.71\nFilter 2: ON LSC Fc 82 Hz Gain 4.0 dB Q 0.70\n…',
                          hintStyle: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted.withValues(alpha: 0.7),
                            height: 1.45,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: <Widget>[
                        _SmallActionChip(
                          key: const ValueKey<String>('autoeq-import-paste'),
                          icon: Icons.copy_rounded,
                          label: '粘贴',
                          onTap: _paste,
                        ),
                        const SizedBox(width: 8),
                        _SmallActionChip(
                          key: const ValueKey<String>('autoeq-import-file'),
                          icon: _busy
                              ? Icons.hourglass_top_rounded
                              : Icons.folder_open_rounded,
                          label: _busy ? '读取中…' : '选择 .txt / .json 文件',
                          onTap: _busy ? null : _pickFile,
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    Text(
                      'AutoEq 导出的 ParametricEQ.txt 可直接粘贴；只解析 PK / LSC / HSC，OFF 与 GraphicEQ 会被拦截。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                    if (_pickError != null) ...<Widget>[
                      const SizedBox(height: 9),
                      _NoticeBox(message: _pickError!, tone: colors.danger),
                    ],
                    if (_parseError != null &&
                        _textController.text.trim().isNotEmpty) ...<Widget>[
                      const SizedBox(height: 9),
                      _NoticeBox(message: _parseError!, tone: colors.danger),
                    ],
                    if (draft != null) ...<Widget>[
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: colors.accentSoft.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(KesongRadius.lg),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Icon(
                              Icons.check_circle_rounded,
                              size: 18,
                              color: colors.accentInk,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '已识别 ${draft.filters.length} 段滤波 · 预衰减 ${formatAutoEqDb(draft.preampDb)} · ${autoEqFilterSummary(draft.filters)}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.accentInk,
                                  fontWeight: FontWeight.w700,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: Text(
                              '显示名称',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          Text(
                            '${name.runes.length}/$kAudioEffectAutoEqMaxNameLength',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: nameTooLong ? colors.danger : colors.muted,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      TextField(
                        key: const ValueKey<String>('autoeq-import-name-field'),
                        controller: _nameController,
                        onChanged: (value) {
                          _nameEdited = true;
                          setState(() => _submitError = null);
                        },
                        maxLength: kAudioEffectAutoEqMaxNameLength,
                        maxLengthEnforcement: MaxLengthEnforcement.enforced,
                        style: theme.textTheme.bodyMedium,
                        decoration: InputDecoration(
                          counterText: '',
                          filled: true,
                          fillColor: colors.surfaceSolid,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              KesongRadius.md,
                            ),
                            borderSide: BorderSide(color: colors.lineSoft),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              KesongRadius.md,
                            ),
                            borderSide: BorderSide(color: colors.lineSoft),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(
                              KesongRadius.md,
                            ),
                            borderSide: BorderSide(
                              color: colors.accent,
                              width: 1.5,
                            ),
                          ),
                          hintText: '例如：Sony WH-1000XM5',
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                        ),
                      ),
                      if (existingImported) ...<Widget>[
                        const SizedBox(height: 8),
                        _NoticeBox(
                          message: '已有同名导入「$name」，可改名保留两份，或直接覆盖。',
                          tone: colors.accentInk,
                          icon: Icons.info_outline_rounded,
                        ),
                      ],
                      if (nameError != null) ...<Widget>[
                        const SizedBox(height: 8),
                        _NoticeBox(message: nameError, tone: colors.danger),
                      ],
                      if (_submitError != null) ...<Widget>[
                        const SizedBox(height: 8),
                        _NoticeBox(message: _submitError!, tone: colors.danger),
                      ],
                    ],
                    const SizedBox(height: 8),
                    Text(
                      '只支持 PK / LSC / HSC，最多 10 段；超过范围、缺字段或 GraphicEQ 会拦截并说明原因。导入数据仅存本机。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        fontSize: 11,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: _SheetButton(
                      key: const ValueKey<String>('autoeq-import-cancel'),
                      label: '取消',
                      outlined: true,
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: _SheetButton(
                      key: const ValueKey<String>('autoeq-import-submit'),
                      label: existingImported ? '覆盖导入' : '导入耳机校正',
                      onTap: canSubmit
                          ? () => _submit(overwrite: existingImported)
                          : null,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SmallActionChip extends StatelessWidget {
  const _SmallActionChip({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: label,
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.94,
          button: false,
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: colors.accentSoft,
              borderRadius: BorderRadius.circular(KesongRadius.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(icon, size: 14, color: colors.accentInk),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w800,
                    fontSize: 11,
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

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({
    required this.message,
    required this.tone,
    this.icon = Icons.error_outline_rounded,
  });

  final String message;
  final Color tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tone.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(KesongRadius.md),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 16, color: tone),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: tone,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 插件预设包弹层
// ---------------------------------------------------------------------------

class _PluginPresetsSheet extends ConsumerWidget {
  const _PluginPresetsSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(audioEffectsControllerProvider);
    final controller = ref.read(audioEffectsControllerProvider.notifier);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final dataList = state.pluginData.values
        .where((data) => data.hasPresets)
        .toList(growable: false);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.88;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 12, 2),
            child: Column(
              children: <Widget>[
                _SheetHandle(),
                const SizedBox(height: 10),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text('插件预设', style: theme.textTheme.titleLarge),
                          const SizedBox(height: 2),
                          Text(
                            '来自已启用的音效数据插件 · 只读提供',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    KesongIconButton(
                      icon: Icons.close_rounded,
                      tooltip: '关闭插件预设',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  if (dataList.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 26),
                      child: Text(
                        '还没有插件提供预设包。到「设置 › 插件」启用音效数据插件后会出现在这里。',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.muted,
                          height: 1.4,
                        ),
                      ),
                    ),
                  for (final data in dataList)
                    for (final pack in data.packs) ...<Widget>[
                      Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.fromLTRB(12, 11, 12, 12),
                        decoration: BoxDecoration(
                          color: colors.surfaceSolid,
                          borderRadius: BorderRadius.circular(KesongRadius.lg),
                          border: Border.all(color: colors.lineSoft),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: colors.coolInk.withValues(
                                      alpha: 0.12,
                                    ),
                                    borderRadius: BorderRadius.circular(
                                      KesongRadius.sm + 2,
                                    ),
                                  ),
                                  child: Icon(
                                    Icons.inventory_2_rounded,
                                    size: 17,
                                    color: colors.coolInk,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        pack.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.labelLarge
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '来自「${data.pluginName}」${data.pluginVersion} · ${pack.presets.length} 个预设',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: colors.muted,
                                              fontSize: 10.5,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                const spacing = 8.0;
                                final width =
                                    (constraints.maxWidth - spacing * 2) / 3;
                                return Wrap(
                                  spacing: spacing,
                                  runSpacing: spacing,
                                  children: <Widget>[
                                    for (final preset in pack.presets)
                                      _PluginPresetChip(
                                        key: ValueKey<String>(
                                          'plugin-preset-${preset.id}',
                                        ),
                                        preset: preset,
                                        selected:
                                            state.activePluginPresetId ==
                                            preset.id,
                                        width: width,
                                        onTap: () {
                                          if (!controller.selectPluginPreset(
                                            preset.id,
                                          )) {
                                            return;
                                          }
                                          KesongHaptics.selection();
                                        },
                                      ),
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                    ],
                  const SizedBox(height: 2),
                  Text(
                    '插件预设不占本机 20 个自定义名额，点一下立即生效；微调后可另存为自己的预设。停用插件后自动隐藏并切回内置预设。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 14),
            child: _SheetButton(
              key: const ValueKey<String>('plugin-presets-close'),
              label: '完成',
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

class _PluginPresetChip extends StatelessWidget {
  const _PluginPresetChip({
    super.key,
    required this.preset,
    required this.selected,
    required this.width,
    required this.onTap,
  });

  final AudioEffectPluginPreset preset;
  final bool selected;
  final double width;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '插件预设 ${preset.name}',
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.96,
          button: false,
          child: SizedBox(
            width: width,
            child: Container(
              height: 42,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: selected ? colors.accent : colors.surfaceSoft,
                borderRadius: BorderRadius.circular(KesongRadius.md),
                border: Border.all(
                  color: selected ? colors.accent : colors.lineSoft,
                ),
              ),
              child: Text(
                preset.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? colors.onAccent : colors.inkSoft,
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 公共小组件
// ---------------------------------------------------------------------------

class _SheetHandle extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      width: 38,
      height: 4.5,
      decoration: BoxDecoration(
        color: colors.line,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({
    super.key,
    required this.label,
    required this.onTap,
    this.outlined = false,
  });

  final String label;
  final VoidCallback? onTap;
  final bool outlined;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final enabled = onTap != null;
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.97,
      button: false,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        child: Container(
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: outlined ? colors.surfaceSolid : colors.accent,
            borderRadius: BorderRadius.circular(KesongRadius.lg),
            border: outlined ? Border.all(color: colors.line) : null,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelLarge?.copyWith(
              color: outlined ? colors.inkSoft : colors.onAccent,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

class _SheetSwitch extends StatelessWidget {
  const _SheetSwitch({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      toggled: value,
      label: label,
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: () => onChanged(!value),
          haptic: false,
          scale: 0.92,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: KesongTouch.minTarget,
              minHeight: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: AnimatedContainer(
                duration: KesongMotion.fast,
                curve: KesongMotion.standard,
                width: 46,
                height: 28,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: value ? colors.accent : colors.line,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
                child: AnimatedAlign(
                  duration: KesongMotion.fast,
                  curve: KesongMotion.standard,
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: colors.onAccent,
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
