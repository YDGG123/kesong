import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/diagnostics/kesong_log.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../update/update_controller.dart';

const double _sheetHandleWidth = 38;
const double _sheetHandleHeight = 4.5;
const double _sheetBarrierAlpha = 0.34;
const double _sheetMaxHeightFactor = 0.86;
const double _countIndicatorHeight = 2;
const double _iconSizeSmall = 17;
const double _iconSizeTiny = 16;

/// 导出文件名：`kesong-log-YYYYMMDD-HHmmss.txt`。
String buildDiagnosticsExportFileName(DateTime now) {
  String two(int value) => value.toString().padLeft(2, '0');
  final local = now.toLocal();
  return 'kesong-log-${local.year}${two(local.month)}${two(local.day)}-'
      '${two(local.hour)}${two(local.minute)}${two(local.second)}.txt';
}

/// 把导出文本写到临时目录，返回可供系统分享的文件绝对路径。
Future<String> writeDiagnosticsExportFile(String text, String fileName) async {
  final directory = Directory('${Directory.systemTemp.path}/kesong_log_export');
  await directory.create(recursive: true);
  final file = File('${directory.path}/$fileName');
  await file.writeAsString(text, flush: true);
  return file.path;
}

typedef DiagnosticsExportFileSaver = Future<String> Function(
  String text,
  String fileName,
);

/// 导出文件写入器；测试可覆盖避免真实磁盘 IO。
final diagnosticsExportFileSaverProvider = Provider<DiagnosticsExportFileSaver>(
  (ref) => writeDiagnosticsExportFile,
);

Future<void> showDiagnosticsExportSheet(
  BuildContext context, {
  required KesongLogEnvironment environment,
  DateTime Function()? now,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: _sheetBarrierAlpha),
    builder: (sheetContext) {
      final colors = KesongColors.of(sheetContext);
      final bottomInset = MediaQuery.paddingOf(sheetContext).bottom;
      return Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          key: const ValueKey<String>('diagnostics-export-sheet-panel'),
          constraints: BoxConstraints(
            maxHeight:
                MediaQuery.sizeOf(sheetContext).height * _sheetMaxHeightFactor,
          ),
          decoration: BoxDecoration(
            color: colors.surfaceSolid,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(KesongRadius.xl),
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 32,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: DiagnosticsExportSheet(environment: environment, now: now),
          ),
        ),
      );
    },
  );
}

enum DiagnosticsExportPreset {
  all('全部', 'all'),
  last15m('最近 15 分钟', '15m'),
  last1h('最近 1 小时', '1h'),
  last6h('最近 6 小时', '6h'),
  last24h('最近 24 小时', '24h'),
  custom('自定义', 'custom');

  const DiagnosticsExportPreset(this.label, this.keyName);

  final String label;
  final String keyName;
}

class DiagnosticsExportWindow {
  const DiagnosticsExportWindow({this.from, this.to});

  final DateTime? from;
  final DateTime? to;
}

/// 按预设时间段计算导出范围；全部记录返回空边界。
DiagnosticsExportWindow resolveDiagnosticsExportWindow(
  DiagnosticsExportPreset preset,
  DateTime now, {
  DateTime? customStart,
  DateTime? customEnd,
}) {
  return switch (preset) {
    DiagnosticsExportPreset.all => const DiagnosticsExportWindow(),
    DiagnosticsExportPreset.last15m => DiagnosticsExportWindow(
      from: now.subtract(const Duration(minutes: 15)),
      to: now,
    ),
    DiagnosticsExportPreset.last1h => DiagnosticsExportWindow(
      from: now.subtract(const Duration(hours: 1)),
      to: now,
    ),
    DiagnosticsExportPreset.last6h => DiagnosticsExportWindow(
      from: now.subtract(const Duration(hours: 6)),
      to: now,
    ),
    DiagnosticsExportPreset.last24h => DiagnosticsExportWindow(
      from: now.subtract(const Duration(hours: 24)),
      to: now,
    ),
    DiagnosticsExportPreset.custom => DiagnosticsExportWindow(
      from: customStart,
      to: customEnd,
    ),
  };
}

/// 导出日志弹层：选择全部 / 最近时段 / 自定义起止时间，预览条数并分享。
class DiagnosticsExportSheet extends ConsumerStatefulWidget {
  const DiagnosticsExportSheet({
    super.key,
    required this.environment,
    this.now,
    this.initialPreset = DiagnosticsExportPreset.all,
    this.initialCustomStart,
    this.initialCustomEnd,
  });

  final KesongLogEnvironment environment;
  final DateTime Function()? now;
  final DiagnosticsExportPreset initialPreset;
  final DateTime? initialCustomStart;
  final DateTime? initialCustomEnd;

  @override
  ConsumerState<DiagnosticsExportSheet> createState() =>
      _DiagnosticsExportSheetState();
}

class _DiagnosticsExportSheetState
    extends ConsumerState<DiagnosticsExportSheet> {
  late DiagnosticsExportPreset _preset;
  late DateTime _customStart;
  late DateTime _customEnd;
  List<KesongLogEntry> _matches = const <KesongLogEntry>[];
  bool _loading = true;
  bool _exporting = false;
  String? _invalid;
  String? _status;
  int _generation = 0;

  DateTime _now() => widget.now?.call() ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _preset = widget.initialPreset;
    final now = _now();
    _customEnd = widget.initialCustomEnd ?? now;
    _customStart =
        widget.initialCustomStart ?? now.subtract(const Duration(hours: 1));
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    final generation = ++_generation;
    final now = _now();
    final invalid =
        _preset == DiagnosticsExportPreset.custom &&
        _customStart.isAfter(_customEnd);
    if (invalid) {
      setState(() {
        _invalid = '开始时间不能晚于结束时间';
        _loading = false;
        _matches = const <KesongLogEntry>[];
        _status = null;
      });
      return;
    }
    setState(() {
      _invalid = null;
      _loading = true;
      _status = null;
    });
    final window = resolveDiagnosticsExportWindow(
      _preset,
      now,
      customStart: _customStart,
      customEnd: _customEnd,
    );
    try {
      final entries = await KesongLog.instance.readEntries(
        from: window.from,
        to: window.to,
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _matches = entries;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _matches = const <KesongLogEntry>[];
        _status = '读取日志失败：$error';
      });
    }
  }

  void _selectPreset(DiagnosticsExportPreset preset) {
    if (_preset == preset) return;
    setState(() {
      _preset = preset;
      if (preset == DiagnosticsExportPreset.custom) {
        final now = _now();
        if (_customEnd.isAfter(now)) _customEnd = now;
      }
    });
    unawaited(_refresh());
  }

  Future<void> _pickCustomTime({required bool isStart}) async {
    final initial = isStart ? _customStart : _customEnd;
    final now = _now();
    final firstDate = DateTime(2020);
    final lastDate = DateTime(now.year, now.month, now.day + 1);
    final initialDate = initial.isBefore(firstDate)
        ? firstDate
        : (initial.isAfter(lastDate) ? lastDate : initial);
    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: firstDate,
      lastDate: lastDate,
      helpText: isStart ? '选择开始日期' : '选择结束日期',
      cancelText: '取消',
      confirmText: '下一步',
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      helpText: isStart ? '选择开始时间' : '选择结束时间',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (time == null || !mounted) return;
    final picked = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    setState(() {
      if (isStart) {
        _customStart = picked;
      } else {
        _customEnd = picked;
      }
    });
    unawaited(_refresh());
  }

  Future<void> _submit() async {
    if (_exporting || _loading || _matches.isEmpty || _invalid != null) return;
    setState(() {
      _exporting = true;
      _status = null;
    });
    final now = _now();
    final window = resolveDiagnosticsExportWindow(
      _preset,
      now,
      customStart: _customStart,
      customEnd: _customEnd,
    );
    try {
      final entries = await KesongLog.instance.readEntries(
        from: window.from,
        to: window.to,
      );
      if (!mounted) return;
      if (entries.isEmpty) {
        setState(() {
          _exporting = false;
          _matches = const <KesongLogEntry>[];
          _status = '这个时间段没有日志';
        });
        return;
      }
      final text = buildKesongLogExport(
        entries: entries,
        environment: widget.environment,
        exportedAt: now,
        from: window.from,
        to: window.to,
      );
      final fileName = buildDiagnosticsExportFileName(now);
      final savedPath = await ref.read(diagnosticsExportFileSaverProvider)(
        text,
        fileName,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      final navigator = Navigator.of(context);
      try {
        await ref
            .read(updateBridgeProvider)
            .shareFile(savedPath, name: fileName);
        if (!mounted) return;
        navigator.maybePop();
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text('已生成诊断日志（${entries.length} 条）')),
          );
      } catch (_) {
        await Clipboard.setData(ClipboardData(text: text));
        if (!mounted) return;
        setState(() {
          _exporting = false;
          _status = '系统分享不可用，已复制 ${entries.length} 条日志到剪贴板';
        });
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _exporting = false;
        _status = '导出失败：$error';
      });
    }
  }

  String get _rangeText {
    if (_preset == DiagnosticsExportPreset.custom) {
      return '${formatKesongLogDateTime(_customStart)} ~ '
          '${formatKesongLogDateTime(_customEnd)}';
    }
    if (_preset == DiagnosticsExportPreset.all) return '全部已保存的日志';
    final now = _now();
    final window = resolveDiagnosticsExportWindow(_preset, now);
    return '${formatKesongLogDateTime(window.from!)} ~ '
        '${formatKesongLogDateTime(window.to!)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final canExport =
        !_loading && !_exporting && _matches.isNotEmpty && _invalid == null;
    final countText = _invalid != null
        ? _invalid!
        : _loading
        ? '正在统计这个时间段的日志…'
        : _matches.isEmpty
        ? '这个时间段没有日志'
        : '这个时间段内有 ${_matches.length} 条日志';

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(
        KesongGutter.page,
        KesongSpace.sm,
        KesongGutter.page,
        KesongSpace.xl,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Center(
            child: Container(
              width: _sheetHandleWidth,
              height: _sheetHandleHeight,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
            ),
          ),
          const SizedBox(height: KesongSpace.md),
          Text(
            '导出日志',
            key: const ValueKey<String>('diagnostics-export-title'),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: KesongSpace.xxs),
          Text(
            '选择要导出的时间段，导出所选范围内的全部日志',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
          const SizedBox(height: KesongSpace.md),
          Wrap(
            spacing: KesongSpace.xs,
            runSpacing: KesongSpace.xxs,
            children: <Widget>[
              for (final preset in DiagnosticsExportPreset.values)
                KesongPillChip(
                  key: ValueKey<String>('diagnostics-preset-${preset.keyName}'),
                  label: preset.label,
                  selected: _preset == preset,
                  dense: true,
                  onTap: () => _selectPreset(preset),
                ),
            ],
          ),
          const SizedBox(height: KesongSpace.sm),
          if (_preset == DiagnosticsExportPreset.custom) ...<Widget>[
            KesongCard(
              padding: const EdgeInsets.symmetric(
                horizontal: KesongSpace.md,
                vertical: KesongSpace.xxs,
              ),
              child: Column(
                children: <Widget>[
                  _DateTimeRow(
                    key: const ValueKey<String>('diagnostics-custom-start'),
                    label: '开始时间',
                    value: formatKesongLogDateTime(_customStart),
                    onTap: () => _pickCustomTime(isStart: true),
                  ),
                  Divider(height: 1, color: colors.lineSoft),
                  _DateTimeRow(
                    key: const ValueKey<String>('diagnostics-custom-end'),
                    label: '结束时间',
                    value: formatKesongLogDateTime(_customEnd),
                    onTap: () => _pickCustomTime(isStart: false),
                  ),
                ],
              ),
            ),
            const SizedBox(height: KesongSpace.sm),
          ] else ...<Widget>[
            Text(
              _rangeText,
              key: const ValueKey<String>('diagnostics-export-range'),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
            const SizedBox(height: KesongSpace.sm),
          ],
          KesongCard(
            padding: const EdgeInsets.all(KesongSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(
                      Icons.history_rounded,
                      size: _iconSizeSmall,
                      color: colors.accentInk,
                    ),
                    const SizedBox(width: KesongSpace.xs),
                    Expanded(
                      child: Text(
                        countText,
                        key: const ValueKey<String>('diagnostics-export-count'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: _invalid != null ? colors.danger : colors.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_loading) ...<Widget>[
                  const SizedBox(height: KesongSpace.xs),
                  LinearProgressIndicator(
                    minHeight: _countIndicatorHeight,
                    color: colors.accent,
                    backgroundColor: colors.lineSoft,
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: KesongSpace.sm),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.shield_outlined,
                size: _iconSizeTiny,
                color: colors.muted,
              ),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Text(
                  '链接签名参数、Cookie、令牌、账号与手机号在写入时已脱敏；日志只从本机导出。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
          if (_status != null) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            Text(
              _status!,
              key: const ValueKey<String>('diagnostics-export-status'),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
            ),
          ],
          const SizedBox(height: KesongSpace.lg),
          KesongPrimaryButton(
            key: const ValueKey<String>('diagnostics-export-submit'),
            label: _exporting ? '正在导出…' : '导出并分享',
            icon: Icons.ios_share_rounded,
            enabled: canExport,
            onTap: _submit,
          ),
          const SizedBox(height: KesongSpace.xs),
          Center(
            child: TextButton(
              onPressed: _exporting ? null : () => Navigator.of(context).pop(),
              child: const Text('取消'),
            ),
          ),
        ],
      ),
    );
  }
}

class _DateTimeRow extends StatelessWidget {
  const _DateTimeRow({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.99,
      semanticLabel: '$label $value',
      child: SizedBox(
        height: KesongTouch.comfortable + KesongSpace.sm,
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: KesongSpace.xs),
            Icon(
              Icons.edit_calendar_rounded,
              size: _iconSizeSmall,
              color: colors.accentInk,
            ),
          ],
        ),
      ),
    );
  }
}
