import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/app_info.dart';
import '../../core/diagnostics/kesong_log.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_search_field.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../update/update_config.dart';
import '../update/update_controller.dart';
import 'diagnostics_export_sheet.dart';

const int _visibleEntryLimit = 300;
const double _iconBadgeSize = 44;
const double _levelDotSize = 7;
const int _collapseMessageChars = 72;
const int _collapseFieldsChars = 96;
const int _collapsedMessageLines = 3;
const int _collapsedFieldLines = 4;

/// 导出头部使用的运行环境（版本、通道、系统），可由测试覆盖。
final kesongLogEnvironmentProvider = Provider<KesongLogEnvironment>((ref) {
  final resolvedVersion = ref.watch(appVersionProvider).value?.version;
  return KesongLogEnvironment(
    version: resolvedVersion ?? kAppVersion,
    channel: kIsDevUpdateChannel ? '开发通道' : '正式通道',
    platform: describeKesongLogPlatform(),
  );
});

/// 描述当前运行平台，不包含设备名、型号等个人标识。
String describeKesongLogPlatform() {
  var system = '未知系统';
  var version = '';
  try {
    system = switch (Platform.operatingSystem) {
      'ios' => 'iOS',
      'android' => 'Android',
      'macos' => 'macOS',
      'windows' => 'Windows',
      'linux' => 'Linux',
      final other => other,
    };
    version = Platform.operatingSystemVersion.split('\n').first.trim();
  } catch (_) {
    // 平台信息拿不到时只显示“未知系统”。
  }
  return version.isEmpty ? system : '$system $version';
}

class DiagnosticsPage extends ConsumerStatefulWidget {
  const DiagnosticsPage({super.key});

  @override
  ConsumerState<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends ConsumerState<DiagnosticsPage> {
  final TextEditingController _searchController = TextEditingController();
  String? _category;
  KesongLogLevel? _levelFloor;
  String _query = '';
  bool _clearing = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Set<KesongLogLevel>? _levelsForFloor() {
    final floor = _levelFloor;
    if (floor == null) return null;
    return <KesongLogLevel>{
      for (final level in KesongLogLevel.values)
        if (level.severity >= floor.severity) level,
    };
  }

  void _resetFilters() {
    _searchController.clear();
    setState(() {
      _category = null;
      _levelFloor = null;
      _query = '';
    });
  }

  Future<void> _openExport() async {
    await showDiagnosticsExportSheet(
      context,
      environment: ref.read(kesongLogEnvironmentProvider),
    );
  }

  Future<void> _copyFiltered(List<KesongLogEntry> entries) async {
    if (entries.isEmpty) return;
    final text = buildKesongLogExport(
      entries: entries,
      environment: ref.read(kesongLogEnvironmentProvider),
      exportedAt: DateTime.now(),
    );
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('已复制 ${entries.length} 条日志，可直接粘贴发送')),
        );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('复制失败，请改用导出日志')));
    }
  }

  Future<void> _confirmClear() async {
    if (_clearing) return;
    final colors = KesongColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final dialogColors = KesongColors.of(dialogContext);
        return AlertDialog(
          backgroundColor: dialogColors.surfaceSolid,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KesongRadius.lg),
          ),
          title: const Text('清空诊断日志？'),
          content: const Text('会删除本机保存的全部播放、取流与插件日志，清空后无法恢复。'),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              style: TextButton.styleFrom(foregroundColor: colors.danger),
              child: const Text('清空'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _clearing = true);
    await KesongLog.instance.clear();
    if (!mounted) return;
    setState(() => _clearing = false);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('已清空诊断日志')));
  }

  List<String> _categoryOrder(List<KesongLogEntry> entries) {
    final known = kKesongLogCategoryLabels.keys.toList(growable: false);
    final extras = <String>{};
    for (final entry in entries) {
      if (!kKesongLogCategoryLabels.containsKey(entry.category)) {
        extras.add(entry.category);
      }
    }
    return <String>[...known, ...extras.toList()..sort()];
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    if (kesongIsCompactLandscape(context)) {
      return ListenableBuilder(
        listenable: KesongLog.instance,
        builder: (context, _) => _buildLandscape(context, colors),
      );
    }
    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: KesongGutter.page,
                ),
                child: KesongPageHeader(
                  title: '诊断与日志',
                  subtitle: '遇到不好描述的问题，导出来就能看',
                ),
              ),
              Expanded(
                child: ListenableBuilder(
                  listenable: KesongLog.instance,
                  builder: (context, _) => _buildBody(context, colors),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, KesongColors colors) {
    final theme = Theme.of(context);
    final logger = KesongLog.instance;
    final allMemory = logger.entries;
    final categories = _categoryOrder(allMemory);
    final filtered = filterKesongLogs(
      allMemory,
      categories: _category == null ? null : <String>{_category!},
      levels: _levelsForFloor(),
      query: _query,
    );
    final visible = filtered.reversed
        .take(_visibleEntryLimit)
        .toList(growable: false);
    final hasFilter =
        _category != null || _levelFloor != null || _query.trim().isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        KesongGutter.page,
        KesongSpace.xs,
        KesongGutter.page,
        KesongSpace.xxl,
      ),
      children: <Widget>[
        _buildSummaryCard(context, colors, theme, logger, filtered.length),
        const SizedBox(height: KesongSpace.md),
        KesongSearchField(
          key: const ValueKey<String>('diagnostics-search'),
          controller: _searchController,
          hintText: '搜索歌名、事件或错误',
          onChanged: (value) => setState(() => _query = value),
          onClear: () {
            _searchController.clear();
            setState(() => _query = '');
          },
        ),
        const SizedBox(height: KesongSpace.sm),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              KesongPillChip(
                key: const ValueKey<String>('diagnostics-category-all'),
                label: '全部分类',
                selected: _category == null,
                dense: true,
                onTap: () => setState(() => _category = null),
              ),
              for (final category in categories) ...<Widget>[
                const SizedBox(width: KesongSpace.xs),
                KesongPillChip(
                  key: ValueKey<String>('diagnostics-category-$category'),
                  label: kesongLogCategoryLabel(category),
                  selected: _category == category,
                  dense: true,
                  onTap: () => setState(() => _category = category),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: <Widget>[
              for (final option in _levelOptions) ...<Widget>[
                if (option.floor != null) const SizedBox(width: KesongSpace.xs),
                KesongPillChip(
                  key: ValueKey<String>(
                    'diagnostics-level-${option.floor?.name ?? 'all'}',
                  ),
                  label: option.label,
                  selected: _levelFloor == option.floor,
                  dense: true,
                  onTap: () => setState(() => _levelFloor = option.floor),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        if (allMemory.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: Text(
              hasFilter
                  ? '当前筛选 ${filtered.length} 条 · 内存里共 ${allMemory.length} 条'
                  : '内存里共 ${allMemory.length} 条，按时间倒序展示',
              key: const ValueKey<String>('diagnostics-filter-count'),
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ),
        if (visible.isEmpty)
          KesongStateView(
            icon: hasFilter
                ? Icons.search_off_rounded
                : Icons.receipt_long_rounded,
            title: hasFilter ? '没有匹配的日志' : '还没有诊断日志',
            message: hasFilter
                ? '换个关键词，或者把分类和级别切回全部。'
                : '播放歌曲、换源和插件运行时会自动记录在这里，遇到问题再回来导出对应时间段。',
            actionLabel: hasFilter ? '清空筛选' : null,
            onAction: hasFilter ? _resetFilters : null,
            compact: true,
          )
        else ...<Widget>[
          for (final entry in visible) ...<Widget>[
            _LogEntryCard(entry: entry),
            const SizedBox(height: KesongSpace.sm),
          ],
          if (filtered.length > visible.length)
            Text(
              '仅预览最近 $_visibleEntryLimit 条；导出会包含所选时间段内的全部日志。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
        ],
      ],
    );
  }

  Widget _buildLandscape(BuildContext context, KesongColors colors) {
    final theme = Theme.of(context);
    final logger = KesongLog.instance;
    final allMemory = logger.entries;
    final categories = _categoryOrder(allMemory);
    final filtered = filterKesongLogs(
      allMemory,
      categories: _category == null ? null : <String>{_category!},
      levels: _levelsForFloor(),
      query: _query,
    );
    final visible = filtered.reversed
        .take(_visibleEntryLimit)
        .toList(growable: false);
    final hasFilter =
        _category != null || _levelFloor != null || _query.trim().isNotEmpty;
    final total = logger.memoryCount;
    final storageText = logger.isPersistent
        ? '本地滚动保存，最多 ${_formatMegabytes(logger.maxTotalBytes)}'
        : '仅保存在内存，重启后清空';

    final left = ListView(
      key: const ValueKey<String>('diagnostics-landscape-filters'),
      padding: const EdgeInsets.only(bottom: 4),
      children: <Widget>[
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.sm),
                    ),
                    child: Icon(
                      Icons.receipt_long_rounded,
                      color: colors.accentInk,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.xs),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '本机诊断记录',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '共 $total 条 · $storageText',
                          key: const ValueKey<String>(
                            'diagnostics-summary-count',
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (total > 0)
                    KesongPressable(
                      key: const ValueKey<String>('diagnostics-clear'),
                      onTap: _clearing ? null : _confirmClear,
                      haptic: false,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: KesongTouch.minTarget,
                          minHeight: KesongTouch.minTarget,
                        ),
                        child: Center(
                          child: Text(
                            _clearing ? '清空中' : '清空',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.danger,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: KesongSpace.xs),
              Row(
                children: <Widget>[
                  Expanded(
                    child: KesongPrimaryButton(
                      key: const ValueKey<String>('diagnostics-export'),
                      label: '导出日志',
                      icon: Icons.ios_share_rounded,
                      onTap: _openExport,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.xs),
                  KesongPressable(
                    key: const ValueKey<String>('diagnostics-copy'),
                    onTap: filtered.isEmpty
                        ? null
                        : () => _copyFiltered(
                            filterKesongLogs(
                              logger.entries,
                              categories: _category == null
                                  ? null
                                  : <String>{_category!},
                              levels: _levelsForFloor(),
                              query: _query,
                            ),
                          ),
                    scale: 0.96,
                    child: Opacity(
                      opacity: filtered.isEmpty ? 0.45 : 1,
                      child: Container(
                        height: KesongTouch.comfortable,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: colors.surfaceSoft,
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                          border: Border.all(color: colors.lineSoft),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(
                              Icons.copy_rounded,
                              size: 15,
                              color: colors.inkSoft,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '复制',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.inkSoft,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        KesongSearchField(
          key: const ValueKey<String>('diagnostics-search'),
          controller: _searchController,
          hintText: '搜索歌名、事件或错误',
          onChanged: (value) => setState(() => _query = value),
          onClear: () {
            _searchController.clear();
            setState(() => _query = '');
          },
        ),
        const SizedBox(height: KesongSpace.xs),
        Text(
          '分类',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.muted,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: KesongSpace.xxs),
        Wrap(
          spacing: KesongSpace.xs,
          runSpacing: KesongSpace.xxs,
          children: <Widget>[
            KesongPillChip(
              key: const ValueKey<String>('diagnostics-category-all'),
              label: '全部分类',
              selected: _category == null,
              dense: true,
              onTap: () => setState(() => _category = null),
            ),
            for (final category in categories)
              KesongPillChip(
                key: ValueKey<String>('diagnostics-category-$category'),
                label: kesongLogCategoryLabel(category),
                selected: _category == category,
                dense: true,
                onTap: () => setState(() => _category = category),
              ),
          ],
        ),
        const SizedBox(height: KesongSpace.xs),
        Text(
          '级别',
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.muted,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: KesongSpace.xxs),
        Wrap(
          spacing: KesongSpace.xs,
          runSpacing: KesongSpace.xxs,
          children: <Widget>[
            for (final option in _levelOptions)
              KesongPillChip(
                key: ValueKey<String>(
                  'diagnostics-level-${option.floor?.name ?? 'all'}',
                ),
                label: option.label,
                selected: _levelFloor == option.floor,
                dense: true,
                onTap: () => setState(() => _levelFloor = option.floor),
              ),
          ],
        ),
        if (allMemory.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Text(
            hasFilter
                ? '当前筛选 ${filtered.length} 条 · 内存里共 ${allMemory.length} 条'
                : '内存里共 ${allMemory.length} 条，按时间倒序展示',
            key: const ValueKey<String>('diagnostics-filter-count'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.muted,
              fontSize: 10.5,
            ),
          ),
        ],
      ],
    );

    Widget right;
    if (visible.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: hasFilter
              ? Icons.search_off_rounded
              : Icons.receipt_long_rounded,
          title: hasFilter ? '没有匹配的日志' : '还没有诊断日志',
          message: hasFilter
              ? '换个关键词，或者把分类和级别切回全部。'
              : '播放歌曲、换源和插件运行时会自动记录在这里，遇到问题再回来导出对应时间段。',
          actionLabel: hasFilter ? '清空筛选' : null,
          onAction: hasFilter ? _resetFilters : null,
        ),
      );
    } else {
      right = ListView.builder(
        key: const ValueKey<String>('diagnostics-landscape-list'),
        padding: const EdgeInsets.only(bottom: 4),
        itemCount: visible.length + (filtered.length > visible.length ? 1 : 0),
        itemBuilder: (context, index) {
          if (index >= visible.length) {
            return Padding(
              padding: const EdgeInsets.only(top: KesongSpace.xs),
              child: Text(
                '仅预览最近 $_visibleEntryLimit 条；导出会包含所选时间段内的全部日志。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontSize: 10.5,
                ),
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: _LogEntryCard(entry: visible[index]),
          );
        },
      );
    }

    return KesongLandscapeSecondaryPage(
      title: '诊断与日志',
      subtitle: '遇到不好描述的问题，导出来就能看',
      leftWidth: 252,
      left: left,
      child: right,
    );
  }

  Widget _buildSummaryCard(
    BuildContext context,
    KesongColors colors,
    ThemeData theme,
    KesongLog logger,
    int filteredCount,
  ) {
    final total = logger.memoryCount;
    final storageText = logger.isPersistent
        ? '本地滚动保存，最多 ${_formatMegabytes(logger.maxTotalBytes)}'
        : '仅保存在内存，重启后清空';
    return KesongCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Container(
                width: _iconBadgeSize,
                height: _iconBadgeSize,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                ),
                child: Icon(
                  Icons.receipt_long_rounded,
                  color: colors.accentInk,
                  size: 22,
                ),
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '本机诊断记录',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xxs),
                    Text(
                      '共 $total 条 · $storageText',
                      key: const ValueKey<String>('diagnostics-summary-count'),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
              if (total > 0)
                TextButton(
                  key: const ValueKey<String>('diagnostics-clear'),
                  onPressed: _clearing ? null : _confirmClear,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.danger,
                    minimumSize: const Size(
                      KesongTouch.minTarget,
                      KesongTouch.minTarget,
                    ),
                  ),
                  child: Text(_clearing ? '清空中' : '清空'),
                ),
            ],
          ),
          const SizedBox(height: KesongSpace.md),
          Row(
            children: <Widget>[
              Expanded(
                child: KesongPrimaryButton(
                  key: const ValueKey<String>('diagnostics-export'),
                  label: '导出日志',
                  icon: Icons.ios_share_rounded,
                  onTap: _openExport,
                ),
              ),
              const SizedBox(width: KesongSpace.xs),
              KesongGhostButton(
                key: const ValueKey<String>('diagnostics-copy'),
                label: '复制',
                icon: Icons.copy_rounded,
                onTap: filteredCount == 0
                    ? null
                    : () => _copyFiltered(
                        filterKesongLogs(
                          logger.entries,
                          categories: _category == null
                              ? null
                              : <String>{_category!},
                          levels: _levelsForFloor(),
                          query: _query,
                        ),
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _formatMegabytes(int bytes) {
    final mb = bytes / (1024 * 1024);
    final rounded = mb.toStringAsFixed(mb >= 10 ? 0 : 1);
    return '$rounded MB';
  }
}

class _LevelOption {
  const _LevelOption(this.floor, this.label);

  final KesongLogLevel? floor;
  final String label;
}

const List<_LevelOption> _levelOptions = <_LevelOption>[
  _LevelOption(null, '全部级别'),
  _LevelOption(KesongLogLevel.info, '信息及以上'),
  _LevelOption(KesongLogLevel.warn, '警告及以上'),
  _LevelOption(KesongLogLevel.error, '仅错误'),
];

class _LogEntryCard extends StatefulWidget {
  const _LogEntryCard({required this.entry});

  final KesongLogEntry entry;

  @override
  State<_LogEntryCard> createState() => _LogEntryCardState();
}

class _LogEntryCardState extends State<_LogEntryCard> {
  bool _expanded = false;

  String _displayTime(DateTime at) {
    final local = at.toLocal();
    final now = DateTime.now();
    final sameDay =
        local.year == now.year &&
        local.month == now.month &&
        local.day == now.day;
    String two(int value) => value.toString().padLeft(2, '0');
    final time =
        '${two(local.hour)}:${two(local.minute)}:${two(local.second)}.${local.millisecond.toString().padLeft(3, '0')}';
    if (sameDay) return time;
    return '${two(local.month)}-${two(local.day)} $time';
  }

  String _formatFields(Map<String, Object?> fields) {
    final buffer = StringBuffer();
    var index = 0;
    fields.forEach((key, value) {
      if (index > 0) buffer.write('\n');
      index += 1;
      buffer.write('$key：');
      if (value is String) {
        buffer.write(value.replaceAll('\n', ' ⏎ '));
      } else if (value is List) {
        buffer.write(
          value
              .map(
                (item) => item is String
                    ? item.replaceAll('\n', ' ⏎ ')
                    : jsonEncode(item),
              )
              .join(' / '),
        );
      } else if (value is Map) {
        buffer.write(
          value.entries.map((item) => '${item.key}=${item.value}').join(', '),
        );
      } else {
        buffer.write(value);
      }
    });
    return buffer.toString();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final entry = widget.entry;
    final fieldsText = entry.fields.isEmpty ? '' : _formatFields(entry.fields);
    final message = entry.message.isEmpty ? entry.event : entry.message;
    final expandable =
        message.length > _collapseMessageChars ||
        fieldsText.length > _collapseFieldsChars ||
        message.contains('\n') ||
        fieldsText.contains('\n');

    return KesongCard(
      key: ValueKey<String>('diagnostics-entry-${entry.seq}'),
      padding: const EdgeInsets.all(KesongSpace.sm),
      shadow: false,
      child: KesongPressable(
        onTap: expandable ? () => setState(() => _expanded = !_expanded) : null,
        haptic: false,
        button: false,
        scale: 0.99,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                _EntryBadge(
                  label: entry.level.label,
                  foreground: switch (entry.level) {
                    KesongLogLevel.error => colors.danger,
                    KesongLogLevel.warn => colors.accentInk,
                    KesongLogLevel.info => colors.inkSoft,
                    KesongLogLevel.debug => colors.muted,
                  },
                  background: switch (entry.level) {
                    KesongLogLevel.error => colors.danger.withValues(
                      alpha: 0.12,
                    ),
                    KesongLogLevel.warn => colors.accentSoft,
                    KesongLogLevel.info => colors.surfaceSoft,
                    KesongLogLevel.debug => colors.surfaceSoft,
                  },
                ),
                const SizedBox(width: KesongSpace.xs),
                _EntryBadge(
                  label: kesongLogCategoryLabel(entry.category),
                  foreground: colors.inkSoft,
                  background: colors.surfaceSoft,
                ),
                const Spacer(),
                Text(
                  _displayTime(entry.at),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: KesongSpace.xs),
            Text(
              message,
              maxLines: _expanded ? null : _collapsedMessageLines,
              overflow: _expanded ? null : TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.ink,
                height: 1.45,
                fontWeight: entry.level == KesongLogLevel.error
                    ? FontWeight.w600
                    : FontWeight.w500,
              ),
            ),
            const SizedBox(height: KesongSpace.xxs),
            Text(
              '${entry.event}${entry.attemptId == null ? '' : ' · ${entry.attemptId}'}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                height: 1.35,
              ),
            ),
            if (fieldsText.isNotEmpty) ...<Widget>[
              const SizedBox(height: KesongSpace.xs),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(KesongSpace.xs),
                decoration: BoxDecoration(
                  color: colors.surfaceSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.sm),
                ),
                child: Text(
                  fieldsText,
                  maxLines: _expanded ? null : _collapsedFieldLines,
                  overflow: _expanded ? null : TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                    height: 1.5,
                  ),
                ),
              ),
            ],
            if (expandable) ...<Widget>[
              const SizedBox(height: KesongSpace.xs),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  Text(
                    _expanded ? '收起详情' : '展开详情',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.accentInk,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.xxs),
                  Icon(
                    _expanded
                        ? Icons.expand_less_rounded
                        : Icons.expand_more_rounded,
                    size: 16,
                    color: colors.accentInk,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EntryBadge extends StatelessWidget {
  const _EntryBadge({
    required this.label,
    required this.foreground,
    required this.background,
  });

  final String label;
  final Color foreground;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.xs,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: _levelDotSize,
            height: _levelDotSize,
            decoration: BoxDecoration(
              color: foreground,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: KesongSpace.xxs),
          Text(
            label,
            style: Theme.of(context).textTheme.labelSmall
                ?.copyWith(color: foreground, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
