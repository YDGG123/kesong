import 'dart:async';

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/artifacts/artifact_downloader.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_background.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_card.dart';
import '../../../core/widgets/kesong_image_cache.dart';
import '../../../core/widgets/kesong_image_headers.dart';
import '../../../core/widgets/kesong_network_image.dart';
import '../../../core/widgets/kesong_landscape_secondary.dart';
import '../../../core/widgets/kesong_page_header.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../../../core/widgets/kesong_pill_chip.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../../../core/widgets/kesong_state_view.dart';
import '../../audio_effects/audio_effect_plugin_data.dart';
import '../auth/plugin_account_manager.dart';
import '../manager/plugin_manager.dart';
import '../manager/plugin_source_index.dart' show pluginClockProvider;
import '../models/plugin_manifest.dart';
import '../manager/plugin_update.dart';
import '../models/plugin_record.dart';
import 'install_confirm_sheet.dart';
import 'lx_import_sheet.dart';
import 'plugin_download_dialog.dart';
import 'plugin_login_sheet.dart';
import 'plugin_widgets.dart';

/// 插件详情页：清单信息、权限与域名、来源与摘要、操作、日志。
class PluginDetailPage extends ConsumerStatefulWidget {
  const PluginDetailPage({super.key, required this.pluginId});

  final String pluginId;

  @override
  ConsumerState<PluginDetailPage> createState() => _PluginDetailPageState();
}

class _PluginDetailPageState extends ConsumerState<PluginDetailPage> {
  bool _busy = false;
  bool _checkingUpdate = false;
  bool _downloadingUpdate = false;
  PluginUpdateCheckOutcome? _updateOutcome;
  String? _actionError;
  List<Map<String, Object?>>? _logs;
  bool _logsLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_loadLogs());
      unawaited(_checkForUpdate());
      unawaited(ref.read(pluginAccountManagerProvider.notifier).bootstrap());
    });
  }

  Future<void> _checkForUpdate() async {
    if (_checkingUpdate || _downloadingUpdate) return;
    final entry = ref.read(pluginManagerProvider).entry(widget.pluginId);
    final manifest = entry?.manifest;
    final updateUrl = manifest?.updateURL;
    if (manifest == null || updateUrl == null || updateUrl.isEmpty) return;
    setState(() => _checkingUpdate = true);
    try {
      final outcome = await ref
          .read(pluginUpdateCheckerProvider)
          .check(
            pluginId: widget.pluginId,
            updateUrl: updateUrl,
            currentVersion: manifest.version,
          );
      if (!mounted) return;
      setState(() => _updateOutcome = outcome);
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  Future<void> _downloadAndInstallUpdate(PluginEntryState entry) async {
    final info = _updateOutcome?.latest;
    if (info == null || _downloadingUpdate || _busy) return;
    setState(() {
      _downloadingUpdate = true;
      _actionError = null;
    });
    try {
      final downloader = ref.read(pluginPackageDownloaderProvider);
      final segments = Uri.tryParse(info.url)?.pathSegments ?? const <String>[];
      final fileName = segments.isNotEmpty && segments.last.trim().isNotEmpty
          ? segments.last
          : '${entry.id}-${info.version}.mplugin';
      final outcome = await showPluginDownloadDialog<DownloadedArtifact>(
        context,
        title: '正在下载更新',
        subtitle: '${entry.name} · v${info.version}',
        task: (onProgress, isCancelled) => downloader.downloadVerified(
          pluginId: entry.id,
          urls: info.downloadUrls,
          expectedSha256: info.sha256,
          onProgress: onProgress,
          isCancelled: isCancelled,
        ),
      );
      if (!mounted) return;
      if (outcome.cancelled) {
        _showSnack('已取消下载');
        return;
      }
      if (outcome.error != null) {
        setState(() => _actionError = outcome.error);
        return;
      }
      final artifact = outcome.result!;
      try {
        final record = await showInstallConfirmSheet(
          context,
          filePath: artifact.file.path,
          fileName: fileName,
          fileSize: artifact.size,
          origin: PluginOrigin.url(info.url),
          expectedPackageSha256: info.sha256,
        );
        if (record == null || !mounted) return;
        final updated = ref.read(pluginManagerProvider).entry(widget.pluginId);
        final error = updated?.error;
        setState(() => _updateOutcome = null);
        if (error != null) {
          _showSnack('已更新「${entry.name}」，但启动失败：$error');
        } else {
          _showSnack('已更新并启用「${entry.name}」');
        }
        unawaited(_loadLogs());
      } finally {
        try {
          if (await artifact.file.exists()) await artifact.file.delete();
        } catch (_) {}
      }
    } catch (error) {
      if (mounted) setState(() => _actionError = pluginErrorText(error));
    } finally {
      if (mounted) setState(() => _downloadingUpdate = false);
    }
  }

  String _updateHost(String updateUrl) {
    final host = Uri.tryParse(updateUrl)?.host;
    return host == null || host.isEmpty ? updateUrl : host;
  }

  Future<void> _loadLogs() async {
    if (!mounted) return;
    setState(() => _logsLoading = true);
    try {
      final logs = await ref
          .read(pluginManagerProvider.notifier)
          .logsFor(widget.pluginId);
      if (!mounted) return;
      setState(() {
        _logs = logs;
        _logsLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _logs = const <Map<String, Object?>>[];
        _logsLoading = false;
      });
    }
  }

  void _showSnack(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(
    Future<void> Function() action, {
    String? successMessage,
    bool refreshLogs = true,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await action();
      if (!mounted) return;
      final entry = ref.read(pluginManagerProvider).entry(widget.pluginId);
      final error = entry?.error;
      if (error != null) {
        setState(() => _actionError = error);
      } else if (successMessage != null) {
        _showSnack(successMessage);
      }
      if (refreshLogs) unawaited(_loadLogs());
    } catch (error) {
      if (!mounted) return;
      setState(() => _actionError = '操作失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggle(PluginEntryState entry) async {
    final manager = ref.read(pluginManagerProvider.notifier);
    final turningOff =
        entry.record.enabled ||
        entry.status == PluginStatus.running ||
        entry.status == PluginStatus.starting;
    KesongHaptics.selection();
    await _run(
      () async {
        if (turningOff) {
          await manager.disablePlugin(entry.id);
        } else {
          await manager.enablePlugin(entry.id);
        }
      },
      successMessage: turningOff ? '已停用「${entry.name}」' : '已启用「${entry.name}」',
    );
  }

  Future<void> _reimportLx(PluginEntryState entry) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final record = await showLxImportSheet(context);
      if (record == null || !mounted) return;
      final updated = ref.read(pluginManagerProvider).entry(record.id);
      final error = updated?.error;
      final name = updated?.name ?? record.id;
      if (record.id == widget.pluginId) {
        _showSnack(error != null ? '已更新「$name」，但启动失败：$error' : '已更新并启用「$name」');
      } else {
        _showSnack(error != null ? '已导入「$name」，但启动失败：$error' : '已导入并启用「$name」');
      }
      unawaited(_loadLogs());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearData(PluginEntryState entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除插件数据？'),
        content: Text('会删除「${entry.name}」的本地存储、Cookie、账号登录状态与日志，插件保持安装与启用状态。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _run(
      () => ref.read(pluginManagerProvider.notifier).clearPluginData(entry.id),
      successMessage: '已清除「${entry.name}」的数据',
    );
  }

  Future<void> _uninstall(PluginEntryState entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('卸载「${entry.name}」？'),
        content: const Text('会删除插件文件、本地存储、账号登录状态与日志，无法恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('卸载'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() {
      _busy = true;
      _actionError = null;
    });
    try {
      await ref.read(pluginManagerProvider.notifier).uninstallPlugin(entry.id);
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已卸载「${entry.name}」')));
      if (context.canPop()) {
        context.pop();
      } else {
        context.go('/plugins');
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _actionError = '卸载失败：$error';
      });
    }
  }

  Future<void> _openLogin(
    PluginEntryState entry,
    PluginSourceDecl source,
  ) async {
    final record = await showPluginLoginSheet(
      context,
      pluginId: entry.id,
      sourceId: source.id,
      sourceName: source.name,
    );
    if (!mounted || record == null) return;
    _showSnack('已登录「${record.displayName}」');
  }

  Future<void> _refreshAccount(String sourceId) async {
    try {
      final record = await ref
          .read(pluginAccountManagerProvider.notifier)
          .refresh(sourceId);
      if (!mounted) return;
      if (record == null) {
        _showSnack('登录已失效，请重新登录');
      } else {
        _showSnack('登录状态已更新');
      }
    } catch (error) {
      if (!mounted) return;
      _showSnack('续期失败：${pluginErrorText(error)}');
    }
  }

  Future<void> _logoutAccount(PluginSourceDecl source) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出登录？'),
        content: Text('将退出「${source.name}」账号，并删除本机保存的登录凭证。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('plugin-logout-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('plugin-logout-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(pluginAccountManagerProvider.notifier).logout(source.id);
    if (!mounted) return;
    _showSnack('已退出登录');
  }

  Future<void> _reapprove(PluginEntryState entry) async {
    await _run(
      () => ref.read(pluginManagerProvider.notifier).reapprovePlugin(entry.id),
      successMessage: '已重新确认当前文件，请手动启用',
    );
  }

  Future<void> _openLink(String url) async {
    final ok = await ref.read(pluginHostProvider).openUrl(url);
    if (!mounted) return;
    if (!ok) _showSnack('无法打开链接：$url');
  }

  Future<void> _copyDigest(String digest) async {
    await Clipboard.setData(ClipboardData(text: digest));
    if (!mounted) return;
    _showSnack('已复制完整内容摘要');
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final state = ref.watch(pluginManagerProvider);
    final entry = state.entry(widget.pluginId);

    if (kesongIsCompactLandscape(context)) {
      final title = entry?.name ?? '插件';
      final subtitle = entry == null
          ? null
          : '${entry.id} · v${entry.manifest?.version ?? entry.record.version}';
      Widget? left;
      Widget right;
      if (entry == null && !state.bootstrapped) {
        right = const _DetailLoading();
      } else if (entry == null) {
        right = KesongLandscapeStatePane(
          child: KesongStateView(
            compact: true,
            icon: Icons.extension_off_rounded,
            title: '插件不存在',
            message: '它可能已被卸载，或者链接已经失效。',
            actionLabel: '返回插件列表',
            actionIcon: Icons.arrow_back_rounded,
            onAction: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.go('/plugins');
              }
            },
          ),
        );
      } else {
        final needsReapprove =
            entry.digestMismatch || (entry.error?.contains('需重新确认') ?? false);
        left = ListView(
          key: const ValueKey<String>('plugin-detail-landscape-left'),
          padding: const EdgeInsets.only(bottom: 4),
          children: <Widget>[
            _OverviewCard(entry: entry, busy: _busy, onOpenLink: _openLink),
            if (entry.error != null ||
                entry.status == PluginStatus.error) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              _ErrorBanner(
                message:
                    entry.error ?? (needsReapprove ? '文件已变化，需重新确认' : '插件运行出错'),
                busy: _busy,
                actionLabel: needsReapprove ? '重新确认' : '重新加载',
                onAction: needsReapprove
                    ? () => _reapprove(entry)
                    : () => _run(
                        () => ref
                            .read(pluginManagerProvider.notifier)
                            .reloadPlugin(entry.id),
                      ),
              ),
            ],
            if (_actionError != null &&
                _actionError != entry.error) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              KesongCard(
                padding: const EdgeInsets.all(KesongSpace.sm),
                color: colors.danger.withValues(alpha: 0.08),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      Icons.error_outline_rounded,
                      size: 20,
                      color: colors.danger,
                    ),
                    const SizedBox(width: KesongSpace.xs),
                    Expanded(
                      child: Text(
                        _actionError!,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        );
        right = _buildContent(context, entry, landscape: true);
      }
      return KesongLandscapeSecondaryPage(
        title: title,
        subtitle: subtitle,
        leftWidth: 286,
        left: left,
        child: right,
      );
    }

    Widget body;
    if (entry == null && !state.bootstrapped) {
      body = const _DetailLoading();
    } else if (entry == null) {
      body = KesongStateView(
        icon: Icons.extension_off_rounded,
        title: '插件不存在',
        message: '它可能已被卸载，或者链接已经失效。',
        actionLabel: '返回插件列表',
        actionIcon: Icons.arrow_back_rounded,
        onAction: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/plugins');
          }
        },
      );
    } else {
      body = _buildContent(context, entry);
    }

    return Scaffold(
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
                  0,
                ),
                child: KesongPageHeader(
                  title: entry?.name ?? '插件',
                  subtitle: entry == null
                      ? null
                      : '${entry.id} · v${entry.manifest?.version ?? entry.record.version}',
                ),
              ),
              Expanded(child: body),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEffectsDataCard(
    ThemeData theme,
    KesongColors colors,
    PluginEntryState entry,
    PluginManifest manifest,
    AudioEffectPluginData? effectsData,
  ) {
    final enabledSwitch =
        entry.record.enabled ||
        entry.status == PluginStatus.running ||
        entry.status == PluginStatus.starting;
    final hasError = entry.error != null || entry.status == PluginStatus.error;
    return PluginInfoCard(
      key: const ValueKey<String>('plugin-detail-effects-data-card'),
      title: '音效数据',
      icon: Icons.graphic_eq_rounded,
      children: <Widget>[
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            PluginTag(
              label: manifest.isPureEffectsDataPlugin ? '音效数据插件' : '音效数据扩展',
              icon: Icons.graphic_eq_rounded,
            ),
            PluginTag(
              label: kHostCapabilityPlaybackEffectsV1,
              icon: Icons.extension_rounded,
            ),
            const PluginTag(label: '只读数据', icon: Icons.lock_outline_rounded),
            const PluginTag(label: '不联网', icon: Icons.cloud_off_rounded),
          ],
        ),
        const SizedBox(height: KesongSpace.sm),
        if (effectsData != null) ...<Widget>[
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              PluginTag(
                label: '${effectsData.corrections.length} 款耳机校正',
                icon: Icons.headphones_rounded,
              ),
              PluginTag(
                label: '${effectsData.packs.length} 个预设包',
                icon: Icons.inventory_2_rounded,
              ),
              PluginTag(
                label: '${effectsData.presetCount} 个预设',
                icon: Icons.tune_rounded,
              ),
            ],
          ),
          const SizedBox(height: KesongSpace.sm),
        ] else if (hasError) ...<Widget>[
          Text(
            '音效数据加载失败，暂时不会出现在音效页；修正插件或重新启用后重试。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.danger,
              height: 1.4,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: KesongSpace.sm),
        ] else if (enabledSwitch) ...<Widget>[
          Text(
            '正在加载音效数据…',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
          const SizedBox(height: KesongSpace.sm),
        ] else ...<Widget>[
          Text(
            '启用后加载音效数据。',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
          const SizedBox(height: KesongSpace.sm),
        ],
        PluginGuideRow(
          icon: Icons.graphic_eq_rounded,
          text: '为音效页补充耳机 AutoEq 校正与预设包，不提供账号、搜索或播放源。',
        ),
        const SizedBox(height: KesongSpace.xs),
        PluginGuideRow(
          icon: Icons.tune_rounded,
          text: '数据会出现在「音效页 › 耳机校正 › 来自插件」和「我的 › 预设包」。',
        ),
        const SizedBox(height: KesongSpace.xs),
        const PluginGuideRow(
          icon: Icons.info_outline_rounded,
          text: '只读数据，不联网；停用或卸载后自动隐藏，正在使用的插件预设 / 耳机校正会回退到最近的内置选择，本机自定义保留。',
        ),
      ],
    );
  }

  Widget _buildContent(
    BuildContext context,
    PluginEntryState entry, {
    bool landscape = false,
  }) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final manifest = entry.manifest;
    final record = entry.record;
    final accountsState = ref.watch(pluginAccountManagerProvider);
    final effectsData = ref.watch(
      pluginManagerProvider.select((s) => s.effectsData[entry.id]),
    );
    final authSources =
        manifest?.sources
            .where((source) => source.requires.contains('auth@1'))
            .toList(growable: false) ??
        const <PluginSourceDecl>[];
    final digest = record.approvedDigest.isNotEmpty
        ? record.approvedDigest
        : record.digest;
    final digestShort = digest.length > 12 ? digest.substring(0, 12) : digest;
    final enabledSwitch =
        record.enabled ||
        entry.status == PluginStatus.running ||
        entry.status == PluginStatus.starting;
    final needsReapprove =
        entry.digestMismatch || (entry.error?.contains('需重新确认') ?? false);

    return ListView(
      key: landscape
          ? const ValueKey<String>('plugin-detail-landscape-list')
          : null,
      padding: landscape
          ? const EdgeInsets.only(bottom: 4)
          : const EdgeInsets.fromLTRB(
              KesongGutter.page,
              KesongSpace.md,
              KesongGutter.page,
              KesongSpace.xxl,
            ),
      children: <Widget>[
        if (entry.error != null || entry.status == PluginStatus.error)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.lg),
            child: _ErrorBanner(
              message:
                  entry.error ?? (needsReapprove ? '文件已变化，需重新确认' : '插件运行出错'),
              busy: _busy,
              actionLabel: needsReapprove ? '重新确认' : '重新加载',
              onAction: needsReapprove
                  ? () => _reapprove(entry)
                  : () => _run(
                      () => ref
                          .read(pluginManagerProvider.notifier)
                          .reloadPlugin(entry.id),
                    ),
            ),
          ),
        if (_actionError != null && _actionError != entry.error)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.lg),
            child: KesongCard(
              padding: const EdgeInsets.all(KesongSpace.sm),
              color: colors.danger.withValues(alpha: 0.08),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    Icons.error_outline_rounded,
                    size: 20,
                    color: colors.danger,
                  ),
                  const SizedBox(width: KesongSpace.xs),
                  Expanded(
                    child: Text(
                      _actionError!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        if (!landscape) ...<Widget>[
          _OverviewCard(entry: entry, busy: _busy, onOpenLink: _openLink),
          const SizedBox(height: KesongSpace.lg),
        ],
        if (manifest != null) ...<Widget>[
          PluginInfoCard(
            title: '平台与能力',
            icon: Icons.auto_awesome_rounded,
            children: <Widget>[
              if (manifest.capabilities.isNotEmpty) ...<Widget>[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final capability in manifest.capabilities)
                      PluginTag(
                        label:
                            '${pluginCapabilityLabel(capability)} · $capability',
                        icon: Icons.check_circle_outline_rounded,
                      ),
                  ],
                ),
                if (manifest.sources.isNotEmpty)
                  const SizedBox(height: KesongSpace.sm),
              ],
              if (pluginQualityBadgeLabel(entry.record.qualities)
                  case final qualityBadge?) ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '最高音质',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ),
                    PluginQualityBadge(
                      key: ValueKey<String>(
                        'plugin-detail-quality-${entry.id}',
                      ),
                      label: qualityBadge,
                    ),
                  ],
                ),
                const SizedBox(height: KesongSpace.sm),
              ],
              for (final source in manifest.sources) ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '${source.name}（${source.id}）',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    Text(
                      source.shortName,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final capability in source.requires)
                      PluginTag(
                        label:
                            '${pluginCapabilityLabel(capability)} · $capability',
                        icon: Icons.check_circle_outline_rounded,
                      ),
                  ],
                ),
                if (source.enableNotice != null &&
                    source.enableNotice!.trim().isNotEmpty) ...<Widget>[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(KesongSpace.sm),
                    decoration: BoxDecoration(
                      color: colors.surfaceSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.sm),
                    ),
                    child: Text(
                      source.enableNotice!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                        height: 1.45,
                      ),
                    ),
                  ),
                ],
              ],
            ],
          ),
          if (manifest.hasPlaybackEffectsCapability) ...<Widget>[
            _buildEffectsDataCard(theme, colors, entry, manifest, effectsData),
            const SizedBox(height: KesongSpace.lg),
          ],
          if (authSources.isNotEmpty)
            _buildAccountCard(theme, colors, entry, authSources, accountsState),
          if (manifest.isLxScript) ...<Widget>[
            PluginInfoCard(
              title: '洛雪兼容脚本',
              icon: Icons.music_note_rounded,
              children: <Widget>[
                const Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    PluginTag(label: '洛雪兼容'),
                    PluginTag(label: '未验证第三方脚本', warning: true),
                  ],
                ),
                const SizedBox(height: KesongSpace.sm),
                Text(
                  '脚本由第三方作者编写，可颂音乐只负责加载与取流兜底，不保证长期可用；只实现 musicUrl 取流，不含搜索、歌单、账号与歌词。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: KesongSpace.sm),
                Divider(height: 1, color: colors.lineSoft),
                const SizedBox(height: KesongSpace.sm),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '允许 HTTP 明文请求',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            record.lxAllowHttp
                                ? '已开启：脚本请求与播放地址可用 HTTP / HTTPS（仅公网地址）'
                                : '已关闭：脚本请求与播放地址仅允许 HTTPS',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              height: 1.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      key: const ValueKey<String>('plugin-lx-http-switch'),
                      value: record.lxAllowHttp,
                      onChanged: (_busy || needsReapprove)
                          ? null
                          : (value) => _run(
                              () => ref
                                  .read(pluginManagerProvider.notifier)
                                  .setLxAllowHttp(entry.id, value),
                              successMessage: value
                                  ? '已允许 HTTP 明文请求'
                                  : '已关闭 HTTP 明文请求',
                            ),
                      activeThumbColor: colors.onAccent,
                      activeTrackColor: colors.accent,
                    ),
                  ],
                ),
                const SizedBox(height: KesongSpace.sm),
                Divider(height: 1, color: colors.lineSoft),
                const SizedBox(height: KesongSpace.sm),
                Text(
                  '取流优先级',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  record.lxPriority == 1
                      ? '优先：同一平台同时有多个音源时，优先尝试这个脚本'
                      : record.lxPriority == -1
                      ? '后置：同一平台同时有多个音源时，最后尝试这个脚本'
                      : '普通：按失败记录和启用顺序尝试；失败后短暂降权',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: KesongSpace.sm),
                Wrap(
                  spacing: KesongSpace.xs,
                  children: <Widget>[
                    for (final option in const <({int value, String label})>[
                      (value: 1, label: '优先'),
                      (value: 0, label: '普通'),
                      (value: -1, label: '后置'),
                    ])
                      KesongPillChip(
                        key: ValueKey<String>(
                          'plugin-lx-priority-${option.value}',
                        ),
                        label: option.label,
                        dense: true,
                        selected: record.lxPriority == option.value,
                        onTap: () {
                          if (_busy ||
                              needsReapprove ||
                              record.lxPriority == option.value) {
                            return;
                          }
                          unawaited(
                            _run(
                              () => ref
                                  .read(pluginManagerProvider.notifier)
                                  .setLxPriority(entry.id, option.value),
                              successMessage: '已设为${option.label}优先级',
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: KesongSpace.lg),
          ],
          PluginInfoCard(
            title: '权限与域名',
            icon: Icons.shield_outlined,
            children: <Widget>[
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final permission in manifest.permissions)
                    PluginTag(
                      label: pluginPermissionLabel(permission),
                      icon: Icons.key_rounded,
                    ),
                  if (manifest.permissions.isEmpty) const PluginTag(label: '无'),
                ],
              ),
              if (manifest.isLxScript) ...<Widget>[
                const SizedBox(height: KesongSpace.sm),
                const PluginGuideRow(
                  icon: Icons.wifi_protected_setup_rounded,
                  text: '洛雪兼容通道只允许访问公网地址，会拦截内网与本地地址；不携带可颂音乐 Cookie 或登录凭证，只转发脚本自己的请求头。',
                ),
              ] else ...<Widget>[
                const SizedBox(height: KesongSpace.sm),
                Text(
                  '可访问域名',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final host in manifest.hosts)
                      PluginTag(
                        label: host,
                        icon: pluginHostOpensEverything(host)
                            ? Icons.warning_amber_rounded
                            : Icons.public_rounded,
                        warning: pluginHostOpensEverything(host),
                      ),
                    if (manifest.hosts.isEmpty) const PluginTag(label: '无网络访问'),
                  ],
                ),
              ],
              if (manifest.secrets.isNotEmpty) ...<Widget>[
                const SizedBox(height: KesongSpace.sm),
                Text(
                  '安全存储槽位',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.muted,
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final slot in manifest.secrets)
                      PluginTag(label: slot, icon: Icons.lock_rounded),
                  ],
                ),
              ],
            ],
          ),
        ],
        if (manifest != null &&
            manifest.updateURL != null &&
            manifest.updateURL!.isNotEmpty) ...<Widget>[
          _buildUpdateCard(theme, colors, entry),
          const SizedBox(height: KesongSpace.lg),
        ],
        PluginInfoCard(
          title: '来源与安装信息',
          icon: Icons.receipt_long_rounded,
          children: <Widget>[
            PluginMetaRow(label: '插件类型', value: pluginRoleLabel(manifest)),
            PluginMetaRow(label: '来源', value: record.origin.label),
            PluginMetaRow(
              label: '安装时间',
              value: formatPluginDateTime(record.installedAt),
            ),
            PluginMetaRow(
              label: '确认时间',
              value: formatPluginDateTime(record.approvedAt),
            ),
            PluginMetaRow(
              label: '内容摘要',
              value: '$digestShort…',
              valueSelectable: true,
              trailing: IconButton(
                tooltip: '复制完整摘要',
                onPressed: digest.isEmpty ? null : () => _copyDigest(digest),
                constraints: const BoxConstraints(
                  minWidth: KesongTouch.minTarget,
                  minHeight: KesongTouch.minTarget,
                ),
                icon: Icon(Icons.copy_rounded, size: 17, color: colors.muted),
              ),
            ),
            PluginMetaRow(
              label: '签名状态',
              value: record.signer == null
                  ? '未签名'
                  : record.signer!.isOfficial
                  ? '官方签名（${record.signer!.keyId}）'
                  : '已验签（${record.signer!.keyId}）',
              valueColor: record.signer == null
                  ? colors.muted
                  : colors.accentInk,
            ),
          ],
        ),
        PluginInfoCard(
          title: '操作',
          icon: Icons.tune_rounded,
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: KesongPrimaryButton(
                    label: enabledSwitch ? '停用插件' : '启用插件',
                    icon: enabledSwitch
                        ? Icons.pause_circle_outline_rounded
                        : Icons.play_circle_outline_rounded,
                    expand: true,
                    onTap: (_busy || needsReapprove)
                        ? null
                        : () => _toggle(entry),
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: KesongGhostButton(
                    label: '重新加载',
                    icon: Icons.refresh_rounded,
                    expand: true,
                    onTap: _busy
                        ? null
                        : () => _run(
                            () => ref
                                .read(pluginManagerProvider.notifier)
                                .reloadPlugin(entry.id),
                          ),
                  ),
                ),
              ],
            ),
            if (manifest?.isLxScript == true) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              KesongGhostButton(
                key: const ValueKey<String>('plugin-lx-reimport'),
                label: '重新导入更新',
                icon: Icons.upload_file_rounded,
                expand: true,
                onTap: _busy ? null : () => _reimportLx(entry),
              ),
            ],
            if (needsReapprove) ...<Widget>[
              const SizedBox(height: KesongSpace.xs),
              Text(
                '插件文件与确认时不一致。重新确认会把当前文件绑定为已批准版本，不会自动启用。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  height: 1.45,
                ),
              ),
            ],
            const SizedBox(height: KesongSpace.sm),
            Divider(height: 1, color: colors.lineSoft),
            const SizedBox(height: KesongSpace.sm),
            Row(
              children: <Widget>[
                Expanded(
                  child: KesongGhostButton(
                    label: '清除数据',
                    icon: Icons.cleaning_services_rounded,
                    expand: true,
                    onTap: _busy ? null : () => _clearData(entry),
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: KesongGhostButton(
                    key: const ValueKey<String>('plugin-detail-uninstall'),
                    label: '卸载插件',
                    icon: Icons.delete_outline_rounded,
                    expand: true,
                    onTap: _busy ? null : () => _uninstall(entry),
                  ),
                ),
              ],
            ),
          ],
        ),
        _LogsSection(
          logs: _logs,
          loading: _logsLoading,
          busy: _busy,
          onRefresh: _loadLogs,
          onClear: () async {
            await ref
                .read(pluginManagerProvider.notifier)
                .clearPluginLogs(entry.id);
            await _loadLogs();
            if (!mounted) return;
            _showSnack('已清空日志');
          },
        ),
      ],
    );
  }

  Widget _buildAccountCard(
    ThemeData theme,
    KesongColors colors,
    PluginEntryState entry,
    List<PluginSourceDecl> sources,
    PluginAccountsState accounts,
  ) {
    final nowMs = ref.read(pluginClockProvider)();
    final running = entry.status == PluginStatus.running;
    final starting = entry.status == PluginStatus.starting;
    final children = <Widget>[];
    if (!accounts.bootstrapped) {
      children.add(
        Semantics(
          label: '正在读取账号状态',
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const KesongSkeleton(height: 16, width: 160),
              const SizedBox(height: KesongSpace.xs),
              const KesongSkeleton(height: 14, width: 220),
              const SizedBox(height: KesongSpace.sm),
              Text(
                '正在读取账号状态…',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
      );
      return PluginInfoCard(
        title: '账号与登录',
        icon: Icons.person_outline_rounded,
        children: children,
      );
    }
    for (var i = 0; i < sources.length; i++) {
      final source = sources[i];
      if (i > 0) {
        children.add(const SizedBox(height: KesongSpace.sm));
        children.add(Divider(height: 1, color: colors.lineSoft));
        children.add(const SizedBox(height: KesongSpace.sm));
      }
      final record = accounts.accounts[source.id];
      final refreshing = accounts.refreshing.contains(source.id);
      final error = accounts.errors[source.id];
      final expired = record != null && record.isExpiredAt(nowMs);
      children.add(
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
                Icons.account_circle_rounded,
                size: 19,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(width: KesongSpace.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    source.name,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    source.id,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (record != null)
              PluginTag(
                label: expired ? '已过期' : '已登录',
                icon: expired
                    ? Icons.warning_amber_rounded
                    : Icons.check_circle_outline_rounded,
                warning: expired,
              ),
          ],
        ),
      );
      children.add(const SizedBox(height: KesongSpace.sm));
      if (record == null) {
        children.add(
          Text(
            '尚未登录。登录后可使用「${source.name}」提供的账号能力。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.inkSoft,
              height: 1.45,
            ),
          ),
        );
        if (!running) {
          children.add(const SizedBox(height: KesongSpace.xs));
          children.add(
            Text(
              starting ? '插件启动中，请稍候…' : '插件未运行，启用后才能登录。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                height: 1.4,
              ),
            ),
          );
        }
        if (error != null) {
          children.add(const SizedBox(height: KesongSpace.sm));
          children.add(_buildAccountError(theme, colors, error));
        }
        children.add(const SizedBox(height: KesongSpace.sm));
        children.add(
          KesongPrimaryButton(
            key: ValueKey<String>('plugin-account-login-${source.id}'),
            label: starting ? '插件启动中…' : '登录',
            icon: Icons.login_rounded,
            expand: true,
            onTap: running ? () => unawaited(_openLogin(entry, source)) : null,
          ),
        );
      } else {
        final membership = record.membershipLabel?.trim();
        final vip = record.vipType?.trim();
        final details = <String>[
          if (record.displayName != record.userId) record.userId,
          if (membership != null && membership.isNotEmpty) membership,
          if ((membership == null || membership.isEmpty) &&
              vip != null &&
              vip.isNotEmpty)
            vip,
        ];
        children.add(
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ClipOval(
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: record.avatarUrl != null
                      ? Image(
                          image: kesongSizedImageProvider(
                            KesongNetworkImageProvider(
                              record.avatarUrl!,
                              headers: kesongImageHeaders(record.avatarUrl!),
                            ),
                            width: 40,
                            height: 40,
                          ),
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.person_rounded,
                            size: 22,
                            color: colors.muted,
                          ),
                        )
                      : Container(
                          color: colors.surfaceSoft,
                          alignment: Alignment.center,
                          child: Icon(
                            Icons.person_rounded,
                            size: 22,
                            color: colors.muted,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        Text(
                          record.displayName,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: colors.ink,
                          ),
                        ),
                        if (record.isMember == true)
                          PluginTag(
                            label: membership?.isNotEmpty == true
                                ? membership!
                                : '会员',
                            icon: Icons.workspace_premium_rounded,
                          ),
                      ],
                    ),
                    if (details.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        details.join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Text(
                      expired
                          ? '登录已过期（${formatPluginDateTime(record.expireAtMs!)}），请续期或重新登录。'
                          : record.expireAtMs != null
                          ? '有效期至 ${formatPluginDateTime(record.expireAtMs!)}'
                          : '登录有效',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: expired ? colors.danger : colors.muted,
                        fontWeight: expired ? FontWeight.w600 : null,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
        if (error != null) {
          children.add(const SizedBox(height: KesongSpace.sm));
          children.add(_buildAccountError(theme, colors, error));
        }
        children.add(const SizedBox(height: KesongSpace.sm));
        if (refreshing) {
          children.add(
            Row(
              children: <Widget>[
                const SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                const SizedBox(width: KesongSpace.xs),
                Text(
                  '正在更新登录状态…',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          );
        } else {
          children.add(
            Row(
              children: <Widget>[
                Expanded(
                  child: KesongGhostButton(
                    key: ValueKey<String>(
                      'plugin-account-refresh-${source.id}',
                    ),
                    label: '续期',
                    icon: Icons.refresh_rounded,
                    expand: true,
                    onTap: () => unawaited(_refreshAccount(source.id)),
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: KesongGhostButton(
                    key: ValueKey<String>('plugin-account-logout-${source.id}'),
                    label: '退出登录',
                    icon: Icons.logout_rounded,
                    expand: true,
                    onTap: () => unawaited(_logoutAccount(source)),
                  ),
                ),
              ],
            ),
          );
        }
      }
    }
    return PluginInfoCard(
      title: '账号与登录',
      icon: Icons.person_outline_rounded,
      children: children,
    );
  }

  Widget _buildAccountError(
    ThemeData theme,
    KesongColors colors,
    String message,
  ) {
    return Container(
      padding: const EdgeInsets.all(KesongSpace.sm),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(KesongRadius.sm),
        border: Border.all(color: colors.danger.withValues(alpha: 0.22)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 18, color: colors.danger),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.ink,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUpdateCard(
    ThemeData theme,
    KesongColors colors,
    PluginEntryState entry,
  ) {
    final manifest = entry.manifest!;
    final updateUrl = manifest.updateURL!;
    final outcome = _updateOutcome;
    final busy = _busy || _checkingUpdate || _downloadingUpdate;
    final latest = outcome?.latest;
    final hasUpdate = outcome?.hasUpdate == true && latest != null;
    final throttled = outcome?.throttled == true;
    final nextAllowed = outcome?.nextAllowedAt;

    final children = <Widget>[];
    if (_checkingUpdate || (_downloadingUpdate && outcome == null)) {
      children.add(
        Row(
          children: <Widget>[
            const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: KesongSpace.sm),
            Text(
              '正在检查更新…',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      );
    } else if (hasUpdate) {
      children.add(
        Row(
          children: <Widget>[
            Icon(
              Icons.system_update_alt_rounded,
              size: 20,
              color: colors.accentInk,
            ),
            const SizedBox(width: KesongSpace.xs),
            Expanded(
              child: Text(
                '发现新版本 v${latest.version}（当前 v${manifest.version}）',
                style: theme.textTheme.titleSmall?.copyWith(color: colors.ink),
              ),
            ),
          ],
        ),
      );
      children.add(const SizedBox(height: KesongSpace.xs));
      children.add(
        Text(
          '更新前会再次确认权限：权限扩大时完整确认并列出新增项，权限无变化时简化确认。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.muted,
            height: 1.45,
          ),
        ),
      );
      children.add(const SizedBox(height: KesongSpace.sm));
      children.add(
        KesongPrimaryButton(
          key: const ValueKey<String>('plugin-detail-update'),
          label: _downloadingUpdate ? '正在下载更新…' : '下载并更新',
          icon: Icons.system_update_alt_rounded,
          expand: true,
          onTap: busy ? null : () => _downloadAndInstallUpdate(entry),
        ),
      );
    } else {
      children.add(
        Row(
          children: <Widget>[
            Icon(
              outcome?.error != null
                  ? Icons.error_outline_rounded
                  : Icons.check_circle_outline_rounded,
              size: 19,
              color: outcome?.error != null ? colors.danger : colors.accentInk,
            ),
            const SizedBox(width: KesongSpace.xs),
            Expanded(
              child: Text(
                outcome?.error ?? '已是最新版本 v${manifest.version}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: outcome?.error != null ? colors.danger : colors.ink,
                  fontWeight: FontWeight.w600,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
      );
    }
    children.add(const SizedBox(height: KesongSpace.xs));
    children.add(
      Text(
        outcome == null
            ? '更新地址：${_updateHost(updateUrl)} · 每小时最多检查一次'
            : throttled && nextAllowed != null
            ? '已检查过，每小时最多检查一次；下次可检查：${formatPluginDateTime(nextAllowed)}'
            : '更新地址：${_updateHost(updateUrl)} · 每小时最多检查一次',
        style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
      ),
    );
    if (!hasUpdate) {
      children.add(const SizedBox(height: KesongSpace.xs));
      children.add(
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey<String>('plugin-detail-check-update'),
            onPressed: busy ? null : _checkForUpdate,
            child: const Text('检查更新'),
          ),
        ),
      );
    }
    return PluginInfoCard(
      title: '插件更新',
      icon: Icons.system_update_alt_rounded,
      children: children,
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.entry,
    required this.busy,
    required this.onOpenLink,
  });

  final PluginEntryState entry;
  final bool busy;
  final Future<void> Function(String url) onOpenLink;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final manifest = entry.manifest;
    final author = manifest?.author?.trim();
    final description = manifest?.description?.trim();
    final links = <(String, String, IconData)>[
      if (_isHttps(manifest?.homepage))
        ('主页', manifest!.homepage!, Icons.home_rounded),
      if (_isHttps(manifest?.repository))
        ('源码', manifest!.repository!, Icons.code_rounded),
      if (_isHttps(manifest?.bugs))
        ('问题反馈', manifest!.bugs!, Icons.bug_report_rounded),
    ];

    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              PluginIcon(
                manifest: manifest,
                pluginId: entry.id,
                size: 44,
                radius: KesongRadius.md,
                iconSize: 23,
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(entry.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      [
                        entry.id,
                        'v${manifest?.version ?? entry.record.version}',
                        if (author != null && author.isNotEmpty) author,
                      ].join(' · '),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: <Widget>[
                        PluginRoleBadge(manifest: manifest),
                        PluginStatusBadge(entry: entry),
                        if (busy) ...<Widget>[
                          const SizedBox(width: 2),
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (description != null && description.isNotEmpty) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            Text(
              description,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.inkSoft,
                height: 1.5,
              ),
            ),
          ],
          if (links.isNotEmpty) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            Wrap(
              spacing: KesongSpace.xs,
              runSpacing: KesongSpace.xs,
              children: <Widget>[
                for (final (label, url, icon) in links)
                  KesongPressable(
                    onTap: () => onOpenLink(url),
                    semanticLabel: '打开$label：$url',
                    button: true,
                    child: PluginTag(label: label, icon: icon),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  static bool _isHttps(String? url) {
    if (url == null || url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty;
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({
    required this.message,
    required this.busy,
    required this.actionLabel,
    required this.onAction,
  });

  final String message;
  final bool busy;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.sm),
      color: colors.danger.withValues(alpha: 0.08),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 20, color: colors.danger),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.ink,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(width: KesongSpace.xs),
          TextButton(
            onPressed: busy ? null : onAction,
            style: TextButton.styleFrom(
              minimumSize: const Size(
                KesongTouch.minTarget,
                KesongTouch.minTarget,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 10),
            ),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _LogsSection extends StatelessWidget {
  const _LogsSection({
    required this.logs,
    required this.loading,
    required this.busy,
    required this.onRefresh,
    required this.onClear,
  });

  final List<Map<String, Object?>>? logs;
  final bool loading;
  final bool busy;
  final Future<void> Function() onRefresh;
  final Future<void> Function() onClear;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final items = logs ?? const <Map<String, Object?>>[];
    final hasLogs = items.isNotEmpty;

    return PluginInfoCard(
      title: '最近日志',
      icon: Icons.article_outlined,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextButton(
            onPressed: (busy || loading || !hasLogs) ? null : () => onClear(),
            style: TextButton.styleFrom(
              minimumSize: const Size(
                KesongTouch.minTarget,
                KesongTouch.minTarget,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('清空'),
          ),
          IconButton(
            tooltip: '刷新日志',
            onPressed: loading ? null : () => onRefresh(),
            constraints: const BoxConstraints(
              minWidth: KesongTouch.minTarget,
              minHeight: KesongTouch.minTarget,
            ),
            padding: EdgeInsets.zero,
            icon: Icon(Icons.refresh_rounded, size: 18, color: colors.muted),
          ),
        ],
      ),
      children: <Widget>[
        if (loading)
          const Column(
            children: <Widget>[
              KesongSkeleton(height: 14),
              SizedBox(height: 8),
              KesongSkeleton(height: 14, width: 220),
            ],
          )
        else if (!hasLogs)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: KesongSpace.md),
            child: Column(
              children: <Widget>[
                Icon(
                  Icons.notes_rounded,
                  size: 26,
                  color: colors.muted.withValues(alpha: 0.6),
                ),
                const SizedBox(height: 6),
                Text(
                  '还没有日志',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          )
        else
          for (var i = 0; i < items.length; i++) ...<Widget>[
            if (i > 0) Divider(height: 1, color: colors.lineSoft),
            _LogRow(item: items[i]),
          ],
      ],
    );
  }
}

class _LogRow extends StatelessWidget {
  const _LogRow({required this.item});

  final Map<String, Object?> item;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final level = (item['level'] as String? ?? 'info').toLowerCase();
    final at = item['at'] is num ? (item['at'] as num).toInt() : 0;
    final message = item['message'] as String? ?? '';
    final tone = switch (level) {
      'error' => colors.danger,
      'warn' || 'warning' => colors.accentDeep,
      _ => colors.muted,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            formatPluginLogTime(at),
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.muted,
              fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            margin: const EdgeInsets.only(top: 2),
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SelectableText(
              message.isEmpty ? '（空）' : message,
              style: theme.textTheme.bodySmall?.copyWith(
                color:
                    (level == 'error' || level == 'warn' || level == 'warning')
                    ? tone
                    : colors.inkSoft,
                fontWeight:
                    (level == 'error' || level == 'warn' || level == 'warning')
                    ? FontWeight.w600
                    : FontWeight.w400,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailLoading extends StatelessWidget {
  const _DetailLoading();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: '正在加载插件详情',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          KesongGutter.page,
          KesongSpace.md,
          KesongGutter.page,
          KesongSpace.xxl,
        ),
        children: const <Widget>[
          KesongCard(
            padding: EdgeInsets.all(KesongSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    KesongSkeleton(width: 44, height: 44, radius: 16),
                    SizedBox(width: KesongSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          KesongSkeleton(height: 16, width: 130),
                          SizedBox(height: 8),
                          KesongSkeleton(height: 11, width: 180),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: KesongSpace.md),
                KesongSkeleton(height: 12),
                SizedBox(height: 8),
                KesongSkeleton(height: 12, width: 220),
              ],
            ),
          ),
          SizedBox(height: KesongSpace.lg),
          KesongSkeleton(height: 110, radius: KesongRadius.lg),
          SizedBox(height: KesongSpace.lg),
          KesongSkeleton(height: 88, radius: KesongRadius.lg),
        ],
      ),
    );
  }
}
