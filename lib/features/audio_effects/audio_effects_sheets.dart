import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/haptics.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../player/widgets/player_sheets.dart' show showKesongSheet;
import '../plugins/manager/plugin_manager.dart';
import '../update/update_controller.dart';
import 'audio_effect_models.dart';
import 'audio_effect_preset_codec.dart';
import 'audio_effect_presets.dart';
import 'audio_effects_format.dart';
import 'audio_effects_controller.dart';

/// 保存自定义预设弹层的结果：返回名称与是否覆盖了已有同名预设。
class AudioEffectSaveResult {
  const AudioEffectSaveResult({required this.name, required this.overwritten});

  final String name;
  final bool overwritten;
}

/// 自定义预设管理弹层返回的动作。
enum AudioEffectManageAction { saveCurrent, importPreset, sharePreset }

class AudioEffectManageResult {
  const AudioEffectManageResult(this.action, {this.preset});

  final AudioEffectManageAction action;
  final AudioEffectPreset? preset;
}

/// 导入自定义预设成功后的结果。
class AudioEffectImportResult {
  const AudioEffectImportResult({
    required this.name,
    required this.overwritten,
  });

  final String name;
  final bool overwritten;
}

/// 从系统文件选择器读到的预设文件文本。
class AudioEffectPresetPickedFile {
  const AudioEffectPresetPickedFile({required this.name, required this.text});

  final String name;
  final String text;
}

/// 选择/读取预设文件失败时给用户看的原因。
class AudioEffectPresetPickException implements Exception {
  const AudioEffectPresetPickException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef AudioEffectsPresetFilePicker =
    Future<AudioEffectPresetPickedFile?> Function();
typedef AudioEffectsPresetFileWriter = Future<String> Function(
  String text,
  String fileName,
);

const int _kAudioEffectPresetFileMaxBytes = 64 * 1024;

Future<AudioEffectPresetPickedFile?> _pickAudioEffectsPresetFileFromHost(
  Ref ref,
) async {
  final picked = await ref
      .read(pluginHostProvider)
      .pickAudioEffectsPresetFile();
  if (picked == null) return null;
  try {
    final file = File(picked.path);
    final length = await file.length();
    if (length > _kAudioEffectPresetFileMaxBytes) {
      throw const AudioEffectPresetPickException('预设文件过大，最大 64 KB');
    }
    final text = await file.readAsString();
    return AudioEffectPresetPickedFile(name: picked.name, text: text);
  } on AudioEffectPresetPickException {
    rethrow;
  } on Object {
    throw const AudioEffectPresetPickException('读取预设文件失败');
  }
}

Future<String> writeAudioEffectPresetExportFile(
  String text,
  String fileName,
) async {
  final directory = Directory(
    '${Directory.systemTemp.path}/kesong_effects_export',
  );
  await directory.create(recursive: true);
  final safeName = fileName.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_');
  final file = File('${directory.path}/$safeName');
  await file.writeAsString(text, flush: true);
  return file.path;
}

/// 选择 `.json` 预设文件并读取文本；测试可覆盖。
final audioEffectsPresetFilePickerProvider =
    Provider<AudioEffectsPresetFilePicker>(
      (ref) =>
          () => _pickAudioEffectsPresetFileFromHost(ref),
    );

/// 把分享文本写到临时目录供系统分享；测试可覆盖。
final audioEffectsPresetFileWriterProvider =
    Provider<AudioEffectsPresetFileWriter>(
      (ref) => writeAudioEffectPresetExportFile,
    );

Future<AudioEffectSaveResult?> showAudioEffectSaveSheet(BuildContext context) {
  return showKesongSheet<AudioEffectSaveResult>(
    context: context,
    builder: (_) => const _SaveAudioPresetSheet(),
  );
}

Future<AudioEffectManageResult?> showManageAudioEffectPresetsSheet(
  BuildContext context,
) {
  return showKesongSheet<AudioEffectManageResult>(
    context: context,
    builder: (_) => const _ManageAudioPresetsSheet(),
  );
}

Future<void> showShareAudioEffectPresetSheet(
  BuildContext context,
  AudioEffectPreset preset,
) {
  return showKesongSheet<void>(
    context: context,
    builder: (_) => _ShareAudioPresetSheet(preset: preset),
  );
}

Future<AudioEffectImportResult?> showImportAudioEffectPresetSheet(
  BuildContext context,
) {
  return showKesongSheet<AudioEffectImportResult>(
    context: context,
    builder: (_) => const _ImportAudioPresetSheet(),
  );
}

Future<String?> showRenameAudioEffectPresetDialog(
  BuildContext context,
  AudioEffectPreset preset,
) {
  return showDialog<String>(
    context: context,
    builder: (_) => _RenamePresetDialog(preset: preset),
  );
}

Future<bool> showDeleteAudioEffectPresetDialog(
  BuildContext context,
  AudioEffectPreset preset,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('删除自定义预设？'),
      content: Text('删除「${preset.name}」后无法恢复；如果正在使用它，会回到「原声」。'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          style: TextButton.styleFrom(
            foregroundColor: KesongColors.of(dialogContext).danger,
          ),
          child: const Text('删除'),
        ),
      ],
    ),
  );
  return confirmed == true;
}

class _SheetGrabber extends StatelessWidget {
  const _SheetGrabber();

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
    this.primary = false,
    this.icon,
  });

  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final enabled = onTap != null;
    final jelly = colors.isJelly;
    final Color bg;
    final Gradient? gradient;
    final Color fg;
    final Color? border;
    if (primary) {
      bg = jelly ? Colors.transparent : colors.accentInk;
      gradient = jelly
          ? LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[colors.accent2, colors.accent],
            )
          : null;
      fg = colors.onAccent;
      border = null;
    } else {
      bg = colors.surfaceAt(0.72);
      gradient = null;
      fg = colors.ink;
      border = colors.lineSoft;
    }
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
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
              decoration: BoxDecoration(
                color: gradient == null ? bg : null,
                gradient: gradient,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
                border: border == null ? null : Border.all(color: border),
                boxShadow: primary && enabled
                    ? <BoxShadow>[
                        BoxShadow(
                          color: (jelly ? colors.accent : colors.accentInk)
                              .withValues(alpha: jelly ? 0.32 : 0.22),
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
                  if (icon != null) ...<Widget>[
                    Icon(icon, size: 18, color: fg),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(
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

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({
    super.key,
    required this.icon,
    required this.text,
    this.danger = false,
  });

  final IconData icon;
  final String text;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = danger ? colors.danger : colors.accentInk;
    final bg = danger
        ? colors.danger.withValues(alpha: 0.12)
        : colors.accentSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(KesongRadius.sm),
        border: Border.all(
          color: danger
              ? colors.danger.withValues(alpha: 0.24)
              : colors.accent.withValues(alpha: 0.24),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 17, color: fg),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w700,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SaveAudioPresetSheet extends ConsumerStatefulWidget {
  const _SaveAudioPresetSheet();

  @override
  ConsumerState<_SaveAudioPresetSheet> createState() =>
      _SaveAudioPresetSheetState();
}

class _SaveAudioPresetSheetState extends ConsumerState<_SaveAudioPresetSheet> {
  final TextEditingController _nameController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  String? _submitError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _nameController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  String? _validate(AudioEffectsState state, String raw) {
    final name = raw.trim();
    if (name.isEmpty) return null;
    if (name.runes.length > kAudioEffectMaxPresetNameLength) {
      return '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.name.toLowerCase() == lower) {
        return '名称与内置预设重复，换一个名字试试';
      }
    }
    final exists = state.customPresets.any(
      (preset) => preset.name.toLowerCase() == lower,
    );
    if (!exists && state.customPresets.length >= kAudioEffectMaxCustomPresets) {
      return '最多保存 $kAudioEffectMaxCustomPresets 个自定义预设，先到管理里删一个';
    }
    return null;
  }

  void _submit(AudioEffectsState state) {
    final raw = _nameController.text.trim();
    final error = _submitError ?? _validate(state, raw);
    if (raw.isEmpty || error != null) {
      setState(() => _submitError = error ?? '请输入预设名称');
      return;
    }
    final overwritten = state.customPresets.any(
      (preset) => preset.name.toLowerCase() == raw.toLowerCase(),
    );
    final result = ref
        .read(audioEffectsControllerProvider.notifier)
        .saveCustomPreset(raw);
    if (result != null) {
      setState(() => _submitError = result);
      return;
    }
    KesongHaptics.selection();
    Navigator.of(context)
        .pop(AudioEffectSaveResult(name: raw, overwritten: overwritten));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioEffectsControllerProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final raw = _nameController.text.trim();
    final count = raw.runes.length;
    final validationError = _validate(state, raw);
    final error = _submitError ?? validationError;
    final overwritten =
        raw.isNotEmpty &&
        state.customPresets.any(
          (preset) => preset.name.toLowerCase() == raw.toLowerCase(),
        );
    final canSave =
        raw.isNotEmpty && validationError == null && _submitError == null;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;

    return AnimatedPadding(
      duration: KesongMotion.fast,
      curve: KesongMotion.standard,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          key: const ValueKey<String>('audio-effects-save-sheet'),
          padding: const EdgeInsets.fromLTRB(
            KesongSpace.lg,
            KesongSpace.xs,
            KesongSpace.lg,
            KesongSpace.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Center(child: _SheetGrabber()),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(12),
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
                          '保存为预设',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '把当前曲线存成自己的预设',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  KesongIconButton(
                    icon: Icons.close_rounded,
                    iconSize: 18,
                    tooltip: '关闭',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Text(
                    '预设名称',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '1–$kAudioEffectMaxPresetNameLength 个字',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                height: 50,
                padding: const EdgeInsets.symmetric(horizontal: KesongSpace.sm),
                decoration: BoxDecoration(
                  color: colors.surfaceSolid,
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                  border: Border.all(
                    color: error != null ? colors.danger : colors.accent,
                    width: 1.5,
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: (error != null ? colors.danger : colors.accent)
                          .withValues(alpha: 0.14),
                      blurRadius: 0,
                      spreadRadius: 3,
                    ),
                  ],
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const ValueKey<String>(
                          'audio-effects-save-name-field',
                        ),
                        controller: _nameController,
                        focusNode: _focusNode,
                        maxLines: 1,
                        textInputAction: TextInputAction.done,
                        inputFormatters: <TextInputFormatter>[
                          LengthLimitingTextInputFormatter(
                            kAudioEffectMaxPresetNameLength,
                          ),
                        ],
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.ink,
                        ),
                        cursorColor: colors.accent,
                        onChanged: (_) {
                          if (_submitError != null) {
                            setState(() => _submitError = null);
                          } else {
                            setState(() {});
                          }
                        },
                        onSubmitted: (_) {
                          if (canSave) _submit(state);
                        },
                        decoration: InputDecoration(
                          isDense: true,
                          border: InputBorder.none,
                          hintText: '例如：通勤耳塞',
                          hintStyle: theme.textTheme.titleMedium?.copyWith(
                            color: colors.muted.withValues(alpha: 0.7),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$count/$kAudioEffectMaxPresetNameLength',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.muted,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (error != null) ...<Widget>[
                const SizedBox(height: 10),
                _NoticeBox(
                  icon: Icons.warning_amber_rounded,
                  text: error,
                  danger: true,
                ),
              ] else if (overwritten) ...<Widget>[
                const SizedBox(height: 10),
                _NoticeBox(
                  icon: Icons.info_rounded,
                  text: '已有同名自定义预设「$raw」，保存后会覆盖原曲线。',
                ),
              ],
              const SizedBox(height: 10),
              Text(
                '不能用内置预设的名字（如「流行」）；最多保存 '
                '$kAudioEffectMaxCustomPresets 个自定义预设。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SheetButton(
                      label: '取消',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 11,
                    child: _SheetButton(
                      key: const ValueKey<String>('audio-effects-save-confirm'),
                      label: overwritten ? '覆盖保存' : '保存预设',
                      icon: Icons.check_rounded,
                      primary: true,
                      onTap: canSave ? () => _submit(state) : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ManageAudioPresetsSheet extends ConsumerWidget {
  const _ManageAudioPresetsSheet();

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    AudioEffectPreset preset,
  ) async {
    final result = await showRenameAudioEffectPresetDialog(context, preset);
    if (result == null || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已重命名为「$result」')));
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    AudioEffectPreset preset,
  ) async {
    final confirmed = await showDeleteAudioEffectPresetDialog(context, preset);
    if (!confirmed || !context.mounted) return;
    final removed = ref
        .read(audioEffectsControllerProvider.notifier)
        .deleteCustomPreset(preset.id);
    if (!removed || !context.mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('已删除预设「${preset.name}」')));
  }

  void _import(BuildContext context) {
    Navigator.of(
      context,
    ).pop(const AudioEffectManageResult(AudioEffectManageAction.importPreset));
  }

  void _share(BuildContext context, AudioEffectPreset preset) {
    Navigator.of(context).pop(
      AudioEffectManageResult(
        AudioEffectManageAction.sharePreset,
        preset: preset,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(audioEffectsControllerProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final controller = ref.read(audioEffectsControllerProvider.notifier);
    final customs = state.customPresets;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
    final canSaveMore = customs.length < kAudioEffectMaxCustomPresets;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Padding(
        key: const ValueKey<String>('audio-effects-manage-sheet'),
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.lg,
          KesongSpace.xs,
          KesongSpace.lg,
          KesongSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Center(child: _SheetGrabber()),
            const SizedBox(height: KesongSpace.md),
            Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.headphones_rounded,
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
                        '自定义预设',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '共 ${customs.length} 个 · 最多 $kAudioEffectMaxCustomPresets 个 · 仅本机',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                KesongIconButton(
                  icon: Icons.close_rounded,
                  iconSize: 18,
                  tooltip: '关闭',
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: KesongSpace.sm),
            _ManageImportEntry(
              key: const ValueKey<String>('audio-effects-manage-import-entry'),
              onTap: () => _import(context),
            ),
            const SizedBox(height: KesongSpace.sm),
            if (customs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: KesongSpace.lg),
                child: Column(
                  children: <Widget>[
                    const KesongMascot(pose: KesongMascotPose.sleep, size: 64),
                    const SizedBox(height: KesongSpace.sm),
                    Text(
                      '还没有自定义预设',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '调好曲线后点「保存当前」，以后一键就能切回来。',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 4),
                  itemCount: customs.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: colors.lineSoft),
                  itemBuilder: (context, index) {
                    final preset = customs[index];
                    return _ManagePresetRow(
                      preset: preset,
                      active: preset.id == state.activePresetId,
                      onSelect: () {
                        controller.selectPreset(preset.id);
                        KesongHaptics.selection();
                        Navigator.of(context).pop();
                      },
                      onShare: () => _share(context, preset),
                      onRename: () => _rename(context, ref, preset),
                      onDelete: () => _delete(context, ref, preset),
                    );
                  },
                ),
              ),
            if (!canSaveMore) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                '已保存 $kAudioEffectMaxCustomPresets 个，删掉一个才能继续保存。',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
                textAlign: TextAlign.center,
              ),
            ],
            const SizedBox(height: KesongSpace.sm),
            _SheetButton(
              label: '保存当前曲线',
              icon: Icons.add_rounded,
              primary: true,
              onTap: canSaveMore
                  ? () => Navigator.of(context).pop(
                      const AudioEffectManageResult(
                        AudioEffectManageAction.saveCurrent,
                      ),
                    )
                  : null,
            ),
          ],
        ),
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
            child: KesongPressable(
              onTap: onSelect,
              haptic: false,
              scale: 0.98,
              semanticLabel: '选择预设 ${preset.name}',
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: KesongSpace.xs),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: active ? colors.accent : colors.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        active ? Icons.check_rounded : Icons.headphones_rounded,
                        size: 17,
                        color: active ? colors.onAccent : colors.accentInk,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            preset.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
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
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (active) ...<Widget>[
                      const SizedBox(width: 6),
                      Text(
                        '使用中',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.accentInk,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _IconAction(
            key: ValueKey<String>('audio-effects-manage-share-${preset.id}'),
            icon: Icons.ios_share_rounded,
            tooltip: '分享「${preset.name}」',
            onTap: onShare,
          ),
          _IconAction(
            icon: Icons.edit_rounded,
            tooltip: '重命名「${preset.name}」',
            onTap: onRename,
          ),
          _IconAction(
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

class _IconAction extends StatelessWidget {
  const _IconAction({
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

class _RenamePresetDialog extends ConsumerStatefulWidget {
  const _RenamePresetDialog({required this.preset});

  final AudioEffectPreset preset;

  @override
  ConsumerState<_RenamePresetDialog> createState() =>
      _RenamePresetDialogState();
}

class _RenamePresetDialogState extends ConsumerState<_RenamePresetDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.preset.name,
  );
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(AudioEffectsState state, String raw) {
    final name = raw.trim();
    if (name.isEmpty) return '请输入预设名称';
    if (name.runes.length > kAudioEffectMaxPresetNameLength) {
      return '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.name.toLowerCase() == lower) return '名称与内置预设重复';
    }
    for (final preset in state.customPresets) {
      if (preset.id == widget.preset.id) continue;
      if (preset.name.toLowerCase() == lower) return '已有同名自定义预设';
    }
    return null;
  }

  void _submit(AudioEffectsState state) {
    final raw = _controller.text.trim();
    final validation = _validate(state, raw);
    if (validation != null) {
      setState(() => _error = validation);
      return;
    }
    if (raw == widget.preset.name) {
      Navigator.of(context).pop();
      return;
    }
    final error = ref
        .read(audioEffectsControllerProvider.notifier)
        .renameCustomPreset(widget.preset.id, raw);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    KesongHaptics.selection();
    Navigator.of(context).pop(raw);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioEffectsControllerProvider);
    final colors = KesongColors.of(context);
    final raw = _controller.text.trim();
    final validation = _validate(state, raw);
    final error = _error ?? validation;
    final canSave = raw.isNotEmpty && validation == null && _error == null;
    return AlertDialog(
      key: const ValueKey<String>('audio-effects-rename-dialog'),
      title: const Text('重命名预设'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TextField(
              key: const ValueKey<String>('audio-effects-rename-field'),
              controller: _controller,
              autofocus: true,
              maxLines: 1,
              textInputAction: TextInputAction.done,
              inputFormatters: <TextInputFormatter>[
                LengthLimitingTextInputFormatter(
                  kAudioEffectMaxPresetNameLength,
                ),
              ],
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) {
                if (canSave) _submit(state);
              },
              decoration: InputDecoration(
                hintText: '1–$kAudioEffectMaxPresetNameLength 个字',
                errorText: error,
                counterText:
                    '${raw.runes.length}/$kAudioEffectMaxPresetNameLength',
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        TextButton(
          key: const ValueKey<String>('audio-effects-rename-confirm'),
          onPressed: canSave ? () => _submit(state) : null,
          child: Text(
            '保存',
            style: TextStyle(color: canSave ? colors.accentInk : colors.muted),
          ),
        ),
      ],
    );
  }
}

class _ManageImportEntry extends StatelessWidget {
  const _ManageImportEntry({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.98,
      semanticLabel: '导入预设',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: colors.accentSoft,
          borderRadius: BorderRadius.circular(KesongRadius.md),
          border: Border.all(
            color: colors.accent.withValues(alpha: 0.65),
            width: 1.3,
          ),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: colors.accent,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                Icons.download_rounded,
                size: 18,
                color: colors.onAccent,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '导入预设',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.accentInk,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    '粘贴分享文本，或选择 .json 文件',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: colors.accentInk,
            ),
          ],
        ),
      ),
    );
  }
}

class _ShareTag extends StatelessWidget {
  const _ShareTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: colors.surfaceAt(0.72),
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(color: colors.lineSoft),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: colors.inkSoft,
          fontWeight: FontWeight.w800,
          fontSize: 10.5,
        ),
      ),
    );
  }
}

class _PresetCurveBars extends StatelessWidget {
  const _PresetCurveBars({required this.curve, required this.color});

  final AudioEffectCurve curve;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 30,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          for (final gain in curve.bands)
            Expanded(
              child: Center(
                child: Container(
                  width: 5,
                  height: 8 + ((gain.clamp(-6.0, 12.0) + 6.0) / 18.0) * 22,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.82),
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ShareAudioPresetSheet extends ConsumerStatefulWidget {
  const _ShareAudioPresetSheet({required this.preset});

  final AudioEffectPreset preset;

  @override
  ConsumerState<_ShareAudioPresetSheet> createState() =>
      _ShareAudioPresetSheetState();
}

class _ShareAudioPresetSheetState
    extends ConsumerState<_ShareAudioPresetSheet> {
  bool _busy = false;
  String? _feedback;
  bool _feedbackDanger = false;

  String get _shareText => encodeAudioEffectPresetShare(
    name: widget.preset.name,
    curve: widget.preset.curve,
  );

  Future<void> _copyText() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    try {
      await Clipboard.setData(ClipboardData(text: _shareText));
      if (!mounted) return;
      KesongHaptics.selection();
      setState(() {
        _busy = false;
        _feedback = '已复制分享文本';
        _feedbackDanger = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _feedback = '复制失败，请重试';
        _feedbackDanger = true;
      });
    }
  }

  Future<void> _exportFile() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final text = _shareText;
    final fileName = buildAudioEffectPresetExportFileName(widget.preset.name);
    try {
      final path = await ref.read(audioEffectsPresetFileWriterProvider)(
        text,
        fileName,
      );
      await ref.read(updateBridgeProvider).shareFile(path, name: fileName);
      if (!mounted) return;
      KesongHaptics.selection();
      setState(() {
        _busy = false;
        _feedback = '已导出 $fileName';
        _feedbackDanger = false;
      });
    } catch (_) {
      try {
        await Clipboard.setData(ClipboardData(text: text));
        if (!mounted) return;
        setState(() {
          _busy = false;
          _feedback = '系统分享不可用，已复制分享文本';
          _feedbackDanger = false;
        });
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _busy = false;
          _feedback = '导出失败，请重试';
          _feedbackDanger = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final preset = widget.preset;
    final curve = preset.curve;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SingleChildScrollView(
        key: const ValueKey<String>('audio-effects-share-sheet'),
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.lg,
          KesongSpace.xs,
          KesongSpace.lg,
          KesongSpace.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const Center(child: _SheetGrabber()),
            const SizedBox(height: KesongSpace.md),
            Row(
              children: <Widget>[
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    Icons.ios_share_rounded,
                    size: 19,
                    color: colors.accentInk,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        '分享预设',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '把「${preset.name}」发给朋友，或留作备份',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                KesongIconButton(
                  icon: Icons.close_rounded,
                  iconSize: 18,
                  tooltip: '关闭',
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: KesongSpace.md),
            Container(
              key: const ValueKey<String>('audio-effects-share-preview'),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: colors.surfaceAt(0.72),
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
                          color: colors.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          Icons.headphones_rounded,
                          size: 18,
                          color: colors.accentInk,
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
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '自定义预设 · 格式版本 $kAudioEffectPresetShareVersion',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: colors.accentSoft,
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                          border: Border.all(color: colors.lineSoft),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.ios_share_rounded,
                              size: 11,
                              color: colors.accentInk,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '可分享',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.accentInk,
                                fontWeight: FontWeight.w800,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 9),
                  _PresetCurveBars(curve: curve, color: colors.accent),
                  const SizedBox(height: 9),
                  Wrap(
                    spacing: 5,
                    runSpacing: 5,
                    children: <Widget>[
                      const _ShareTag(label: '10 段均衡'),
                      _ShareTag(
                        label:
                            '宽度 ${formatAudioWidthPercent(curve.stereoWidth)}',
                      ),
                      _ShareTag(label: '自动前级${curve.autoPreamp ? '开' : '关'}'),
                      _ShareTag(label: '限幅${curve.limiter ? '开' : '关'}'),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            const _NoticeBox(
              icon: Icons.info_rounded,
              text: '分享内容只包含预设名称和曲线参数，不含账号与本机信息；对方在「导入预设」里粘贴文本或选择文件即可。',
            ),
            if (_feedback != null) ...<Widget>[
              const SizedBox(height: 8),
              _NoticeBox(
                icon: _feedbackDanger
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_rounded,
                text: _feedback!,
                danger: _feedbackDanger,
              ),
            ],
            const SizedBox(height: KesongSpace.md),
            Row(
              children: <Widget>[
                Expanded(
                  child: _SheetButton(
                    key: const ValueKey<String>(
                      'audio-effects-share-export-file',
                    ),
                    label: _busy ? '请稍候…' : '导出 .json',
                    icon: Icons.download_rounded,
                    onTap: _busy ? null : _exportFile,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _SheetButton(
                    key: const ValueKey<String>(
                      'audio-effects-share-copy-text',
                    ),
                    label: '复制分享文本',
                    icon: Icons.copy_rounded,
                    primary: true,
                    onTap: _busy ? null : _copyText,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _PasteChip extends StatelessWidget {
  const _PasteChip({required this.onTap, this.enabled = true});

  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '粘贴',
      child: ExcludeSemantics(
        child: KesongPressable(
          key: const ValueKey<String>('audio-effects-import-paste-button'),
          onTap: enabled ? onTap : null,
          haptic: false,
          scale: 0.94,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: KesongTouch.minTarget,
              minHeight: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                height: 28,
                padding: const EdgeInsets.symmetric(horizontal: 9),
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(Icons.copy_rounded, size: 12, color: colors.accentInk),
                    const SizedBox(width: 3),
                    Text(
                      '粘贴',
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
        ),
      ),
    );
  }
}

class _ImportAudioPresetSheet extends ConsumerStatefulWidget {
  const _ImportAudioPresetSheet();

  @override
  ConsumerState<_ImportAudioPresetSheet> createState() =>
      _ImportAudioPresetSheetState();
}

class _ImportAudioPresetSheetState
    extends ConsumerState<_ImportAudioPresetSheet> {
  final TextEditingController _textController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final FocusNode _nameFocus = FocusNode();
  AudioEffectPresetDraft? _draft;
  String? _parseError;
  String? _submitError;
  String? _pickedFileName;
  bool _busy = false;

  @override
  void dispose() {
    _textController.dispose();
    _nameController.dispose();
    _nameFocus.dispose();
    super.dispose();
  }

  void _applyText(String raw, {String? pickedName}) {
    final result = parseAudioEffectPresetShare(raw);
    if (!mounted) return;
    setState(() {
      _pickedFileName = pickedName;
      _submitError = null;
      if (raw.trim().isEmpty) {
        _draft = null;
        _parseError = null;
        return;
      }
      if (result.isValid) {
        final draft = result.draft!;
        if (_draft == null || _draft!.name != draft.name) {
          _nameController.value = TextEditingValue(
            text: draft.name,
            selection: TextSelection.collapsed(offset: draft.name.length),
          );
        }
        _draft = draft;
        _parseError = null;
      } else {
        _draft = null;
        _parseError = result.error;
      }
    });
  }

  Future<void> _paste() async {
    if (_busy) return;
    String text;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text ?? '';
    } catch (_) {
      if (!mounted) return;
      setState(() => _parseError = '无法读取剪贴板，请直接粘贴到输入框');
      return;
    }
    if (!mounted) return;
    if (text.trim().isEmpty) {
      setState(() => _parseError = '剪贴板里没有文本');
      return;
    }
    _textController.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _applyText(text);
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _parseError = null;
      _submitError = null;
    });
    try {
      final picked = await ref.read(audioEffectsPresetFilePickerProvider)();
      if (!mounted) return;
      if (picked == null) {
        setState(() => _busy = false);
        return;
      }
      _textController.value = TextEditingValue(
        text: picked.text,
        selection: TextSelection.collapsed(offset: picked.text.length),
      );
      _busy = false;
      _applyText(picked.text, pickedName: picked.name);
    } on AudioEffectPresetPickException catch (error) {
      if (!mounted) return;
      _textController.clear();
      setState(() {
        _busy = false;
        _draft = null;
        _pickedFileName = null;
        _parseError = error.message;
      });
    } catch (_) {
      if (!mounted) return;
      _textController.clear();
      setState(() {
        _busy = false;
        _draft = null;
        _pickedFileName = null;
        _parseError = '选择文件失败，请重试';
      });
    }
  }

  String? _validateName(AudioEffectsState state, String raw) {
    final name = raw.trim();
    if (name.isEmpty) return '请输入预设名称';
    if (name.runes.length > kAudioEffectMaxPresetNameLength) {
      return '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.name.toLowerCase() == lower) {
        return '名称与内置预设重复，换一个名字试试';
      }
    }
    final exists = state.customPresets.any(
      (preset) => preset.name.toLowerCase() == lower,
    );
    if (!exists && state.customPresets.length >= kAudioEffectMaxCustomPresets) {
      return '最多保存 $kAudioEffectMaxCustomPresets 个自定义预设，先到管理里删一个';
    }
    return null;
  }

  void _submit(AudioEffectsState state) {
    final draft = _draft;
    if (draft == null) return;
    final raw = _nameController.text.trim();
    final validation = _validateName(state, raw);
    if (validation != null) {
      setState(() => _submitError = validation);
      return;
    }
    final overwritten = state.customPresets.any(
      (preset) => preset.name.toLowerCase() == raw.toLowerCase(),
    );
    final error = ref
        .read(audioEffectsControllerProvider.notifier)
        .importCustomPreset(rawName: raw, curve: draft.curve);
    if (error != null) {
      setState(() => _submitError = error);
      return;
    }
    KesongHaptics.selection();
    Navigator.of(context)
        .pop(AudioEffectImportResult(name: raw, overwritten: overwritten));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(audioEffectsControllerProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final draft = _draft;
    final rawName = _nameController.text.trim();
    final nameError = _submitError ?? _validateName(state, rawName);
    final conflict =
        rawName.isNotEmpty &&
        state.customPresets.any(
          (preset) => preset.name.toLowerCase() == rawName.toLowerCase(),
        );
    final canImport = draft != null && nameError == null && !_busy;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;

    return AnimatedPadding(
      duration: KesongMotion.fast,
      curve: KesongMotion.standard,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SingleChildScrollView(
          key: const ValueKey<String>('audio-effects-import-sheet'),
          padding: const EdgeInsets.fromLTRB(
            KesongSpace.lg,
            KesongSpace.xs,
            KesongSpace.lg,
            KesongSpace.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const Center(child: _SheetGrabber()),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.download_rounded,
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
                          '导入预设',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '粘贴分享文本，或选择 .json 文件',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  KesongIconButton(
                    icon: Icons.close_rounded,
                    iconSize: 18,
                    tooltip: '关闭',
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Text(
                    '分享文本 / JSON',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '自动识别格式',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Container(
                decoration: BoxDecoration(
                  color: colors.surfaceSolid,
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                  border: Border.all(color: colors.line),
                ),
                child: Stack(
                  children: <Widget>[
                    TextField(
                      key: const ValueKey<String>(
                        'audio-effects-import-text-field',
                      ),
                      controller: _textController,
                      enabled: !_busy,
                      minLines: 3,
                      maxLines: 5,
                      keyboardType: TextInputType.multiline,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                        fontSize: 12.5,
                        height: 1.45,
                      ),
                      cursorColor: colors.accent,
                      onChanged: _applyText,
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        contentPadding: const EdgeInsets.fromLTRB(
                          12,
                          10,
                          62,
                          10,
                        ),
                        hintText: '粘贴分享文本或 JSON',
                        hintStyle: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                    Positioned(
                      right: 4,
                      top: 4,
                      child: _PasteChip(onTap: _paste, enabled: !_busy),
                    ),
                  ],
                ),
              ),
              if (_parseError != null) ...<Widget>[
                const SizedBox(height: 8),
                _NoticeBox(
                  key: const ValueKey<String>('audio-effects-import-error'),
                  icon: Icons.warning_amber_rounded,
                  text: _parseError!,
                  danger: true,
                ),
              ],
              const SizedBox(height: 8),
              KesongPressable(
                key: const ValueKey<String>('audio-effects-import-pick-file'),
                onTap: _busy ? null : _pickFile,
                haptic: false,
                scale: 0.98,
                semanticLabel: '选择 .json 文件',
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceAt(0.72),
                    borderRadius: BorderRadius.circular(KesongRadius.md),
                    border: Border.all(color: colors.lineSoft),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: colors.accentSoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          _busy
                              ? Icons.hourglass_top_rounded
                              : Icons.upload_file_rounded,
                          size: 17,
                          color: colors.accentInk,
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              '选择 .json 文件',
                              style: theme.textTheme.labelMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              _pickedFileName == null
                                  ? '也可以从系统分享面板用可颂音乐打开'
                                  : '已读取 ${_pickedFileName!}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: colors.muted,
                      ),
                    ],
                  ),
                ),
              ),
              if (draft != null) ...<Widget>[
                const SizedBox(height: 9),
                Container(
                  key: const ValueKey<String>('audio-effects-import-preview'),
                  padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
                  decoration: BoxDecoration(
                    color: colors.surfaceAt(0.72),
                    borderRadius: BorderRadius.circular(KesongRadius.md),
                    border: Border.all(color: colors.lineSoft),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: colors.accentSoft,
                              borderRadius: BorderRadius.circular(
                                KesongRadius.pill,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 12,
                                  color: colors.accentInk,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  '已识别预设',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.accentInk,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              '10 段均衡 · 宽度 ${formatAudioWidthPercent(draft.curve.stereoWidth)} · 自动前级${draft.curve.autoPreamp ? '开' : '关'}',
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
                      const SizedBox(height: 8),
                      Container(
                        height: 46,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: colors.surfaceSolid,
                          borderRadius: BorderRadius.circular(KesongRadius.sm),
                          border: Border.all(
                            color: nameError != null
                                ? colors.danger
                                : colors.line,
                          ),
                        ),
                        child: Row(
                          children: <Widget>[
                            Text(
                              '导入名称',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                                fontWeight: FontWeight.w700,
                                fontSize: 11,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: TextField(
                                key: const ValueKey<String>(
                                  'audio-effects-import-name-field',
                                ),
                                controller: _nameController,
                                focusNode: _nameFocus,
                                enabled: !_busy,
                                maxLines: 1,
                                textInputAction: TextInputAction.done,
                                inputFormatters: <TextInputFormatter>[
                                  LengthLimitingTextInputFormatter(
                                    kAudioEffectMaxPresetNameLength,
                                  ),
                                ],
                                style: theme.textTheme.labelMedium?.copyWith(
                                  color: colors.ink,
                                  fontWeight: FontWeight.w800,
                                ),
                                cursorColor: colors.accent,
                                onChanged: (_) {
                                  if (_submitError != null) {
                                    setState(() => _submitError = null);
                                  } else {
                                    setState(() {});
                                  }
                                },
                                onSubmitted: (_) {
                                  if (canImport) _submit(state);
                                },
                                decoration: const InputDecoration(
                                  isDense: true,
                                  border: InputBorder.none,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              '${rawName.runes.length}/$kAudioEffectMaxPresetNameLength',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.muted,
                                fontFeatures: const <FontFeature>[
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (nameError != null) ...<Widget>[
                        const SizedBox(height: 8),
                        _NoticeBox(
                          icon: Icons.warning_amber_rounded,
                          text: nameError,
                          danger: true,
                        ),
                      ] else if (conflict) ...<Widget>[
                        const SizedBox(height: 8),
                        _NoticeBox(
                          icon: Icons.info_rounded,
                          text: '已有同名自定义预设「$rawName」，直接导入会覆盖原曲线；想保留原预设可改一下名字。',
                        ),
                      ],
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Text(
                '不能使用内置预设的名字；数据不完整、数值越界或文件过大时会拦截并说明原因。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontSize: 11,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Expanded(
                    child: _SheetButton(
                      label: '取消',
                      onTap: () => Navigator.of(context).pop(),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _SheetButton(
                      key: const ValueKey<String>(
                        'audio-effects-import-confirm',
                      ),
                      label: conflict ? '覆盖导入' : '导入预设',
                      icon: Icons.check_rounded,
                      primary: true,
                      onTap: canImport ? () => _submit(state) : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
