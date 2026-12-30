import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/state/app_settings.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/artifacts/artifact_downloader.dart';
import '../../../core/haptics.dart';
import '../../../core/storage/key_value_store.dart';
import '../../../core/widgets/kesong_background.dart';
import '../../../core/widgets/kesong_card.dart';
import '../../../core/widgets/kesong_mascot.dart';
import '../../../core/widgets/kesong_landscape_secondary.dart';
import '../../../core/widgets/kesong_page_header.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../../../core/widgets/kesong_state_view.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../manager/plugin_manager.dart';
import '../manager/plugin_source_index.dart';
import '../manager/plugin_sources.dart';
import '../manager/plugin_storage_fs.dart';
import '../manager/plugin_update.dart';
import '../models/plugin_manifest.dart';
import '../models/plugin_record.dart';
import 'install_confirm_sheet.dart';
import 'lx_import_sheet.dart';
import 'plugin_distribution_widgets.dart';
import 'plugin_download_dialog.dart';
import 'plugin_widgets.dart';

/// 插件列表页：已安装插件（启停 / 重载 / 卸载）+ 从文件安装入口。
class PluginsPage extends ConsumerStatefulWidget {
  const PluginsPage({super.key});

  @override
  ConsumerState<PluginsPage> createState() => _PluginsPageState();
}

class _PluginsPageState extends ConsumerState<PluginsPage> {
  static const String _groupExpansionKey = 'kesong.plugins.group_expansion.v1';

  final Set<String> _busy = <String>{};
  final Set<String> _distributionBusy = <String>{};
  final Map<String, PluginUpdateCheckOutcome> _updateOutcomes =
      <String, PluginUpdateCheckOutcome>{};
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _sourceController = TextEditingController();
  bool _picking = false;
  bool _urlInstalling = false;
  bool _addingSource = false;
  bool _refreshingAllSources = false;
  bool _checkedUpdateUrls = false;
  bool _showUrlPanel = false;
  bool _showSourcesPanel = false;
  bool _accountGroupExpanded = true;
  bool _sourceGroupExpanded = false;
  bool _lxGroupExpanded = true;
  bool _effectsGroupExpanded = true;
  bool _groupExpansionTouched = false;
  String? _actionError;
  VoidCallback? _retryAction;
  final GlobalKey _actionErrorKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(_bootstrapSources());
    });
    unawaited(_restoreGroupExpansion());
    ref.listenManual<PluginManagerState>(pluginManagerProvider, (_, next) {
      if (next.bootstrapped && !_checkedUpdateUrls) {
        _checkedUpdateUrls = true;
        unawaited(_checkUpdateUrls());
      }
    });
    if (ref.read(pluginManagerProvider).bootstrapped) {
      _checkedUpdateUrls = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_checkUpdateUrls());
      });
    }
  }

  @override
  void dispose() {
    _urlController.dispose();
    _sourceController.dispose();
    super.dispose();
  }

  Future<void> _bootstrapSources() async {
    final notifier = ref.read(pluginSourcesProvider.notifier);
    await notifier.bootstrap();
    if (!mounted) return;
    await notifier.autoRefresh();
  }

  Future<void> _restoreGroupExpansion() async {
    String? raw;
    try {
      raw = await ref.read(keyValueStoreProvider).getString(_groupExpansionKey);
    } catch (_) {
      return;
    }
    if (!mounted ||
        raw == null ||
        raw.trim().isEmpty ||
        _groupExpansionTouched) {
      return;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final account = decoded['account'];
    final source = decoded['source'];
    final lx = decoded['lx'];
    final effects = decoded['effects'];
    if (account is! bool &&
        source is! bool &&
        lx is! bool &&
        effects is! bool) {
      return;
    }
    setState(() {
      if (account is bool) _accountGroupExpanded = account;
      if (source is bool) _sourceGroupExpanded = source;
      if (lx is bool) _lxGroupExpanded = lx;
      if (effects is bool) _effectsGroupExpanded = effects;
    });
  }

  void _setGroupExpanded({required bool account, required bool expanded}) {
    if (account) {
      if (_accountGroupExpanded == expanded) return;
      _accountGroupExpanded = expanded;
    } else {
      if (_sourceGroupExpanded == expanded) return;
      _sourceGroupExpanded = expanded;
    }
    _groupExpansionTouched = true;
    setState(() {});
    unawaited(_saveGroupExpansion());
  }

  void _setLxGroupExpanded(bool expanded) {
    if (_lxGroupExpanded == expanded) return;
    _lxGroupExpanded = expanded;
    _groupExpansionTouched = true;
    setState(() {});
    unawaited(_saveGroupExpansion());
  }

  void _setEffectsGroupExpanded(bool expanded) {
    if (_effectsGroupExpanded == expanded) return;
    _effectsGroupExpanded = expanded;
    _groupExpansionTouched = true;
    setState(() {});
    unawaited(_saveGroupExpansion());
  }

  Future<void> _saveGroupExpansion() async {
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(
            _groupExpansionKey,
            jsonEncode(<String, bool>{
              'account': _accountGroupExpanded,
              'source': _sourceGroupExpanded,
              'lx': _lxGroupExpanded,
              'effects': _effectsGroupExpanded,
            }),
          );
    } catch (_) {
      // 本地持久化失败不影响当前页面的展开状态。
    }
  }

  Future<void> _checkUpdateUrls() async {
    final entries = ref.read(pluginManagerProvider).entries;
    final checker = ref.read(pluginUpdateCheckerProvider);
    for (final entry in entries) {
      final manifest = entry.manifest;
      final updateUrl = manifest?.updateURL;
      if (manifest == null || updateUrl == null || updateUrl.isEmpty) continue;
      final outcome = await checker.check(
        pluginId: entry.id,
        updateUrl: updateUrl,
        currentVersion: manifest.version,
      );
      if (!mounted) return;
      setState(() => _updateOutcomes[entry.id] = outcome);
    }
  }

  String _fileNameForUrl(String rawUrl, String fallback) {
    final uri = Uri.tryParse(rawUrl.trim());
    final segments = uri?.pathSegments ?? const <String>[];
    if (segments.isNotEmpty && segments.last.trim().isNotEmpty) {
      return segments.last;
    }
    return fallback;
  }

  Future<void> _deleteTempFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _downloadAndConfirm({
    required String title,
    required String subtitle,
    required Future<DownloadedArtifact> Function(
      ArtifactProgressCallback onProgress,
      bool Function() isCancelled,
    )
    download,
    required String fileName,
    required PluginOrigin origin,
    required String? expectedSha256,
    required bool updating,
  }) async {
    final outcome = await showPluginDownloadDialog<DownloadedArtifact>(
      context,
      title: title,
      subtitle: subtitle,
      task: download,
    );
    if (!mounted) return;
    if (outcome.cancelled) {
      _showSnack('已取消下载');
      return;
    }
    if (outcome.error != null) {
      _setActionError(outcome.error!, null);
      return;
    }
    final artifact = outcome.result!;
    try {
      final record = await showInstallConfirmSheet(
        context,
        filePath: artifact.file.path,
        fileName: fileName,
        fileSize: artifact.size,
        origin: origin,
        expectedPackageSha256: expectedSha256 ?? artifact.sha256Hex,
      );
      if (record == null || !mounted) return;
      final entry = ref.read(pluginManagerProvider).entry(record.id);
      final error = entry?.error;
      setState(() => _updateOutcomes.remove(record.id));
      final name = entry?.name ?? record.id;
      if (error != null) {
        _showSnack('${updating ? '已更新' : '已安装'}「$name」，但启动失败：$error');
      } else {
        _showSnack('${updating ? '已更新并启用' : '已安装并启用'}「$name」');
      }
    } finally {
      await _deleteTempFile(artifact.file);
    }
  }

  void _showSnack(String text) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  void _setActionError(String message, VoidCallback? retry) {
    if (!mounted) return;
    setState(() {
      _actionError = message;
      _retryAction = retry;
    });
    // 错误卡片位于列表顶部；从网址/插件源/底部按钮触发时滚回可见位置。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _actionErrorKey.currentContext;
      if (!mounted || target == null) return;
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: 0.08,
      );
    });
  }

  void _clearActionError() {
    if (!mounted) return;
    setState(() {
      _actionError = null;
      _retryAction = null;
    });
  }

  Future<void> _installFromUrl() async {
    if (_urlInstalling) return;
    final raw = _urlController.text.trim();
    if (raw.isEmpty) {
      _setActionError('请输入插件下载地址', null);
      return;
    }
    setState(() => _urlInstalling = true);
    _clearActionError();
    try {
      final downloader = ref.read(pluginPackageDownloaderProvider);
      final allowHttp = ref.read(pluginAllowInsecureDownloadsProvider);
      await _downloadAndConfirm(
        title: '正在下载插件包',
        subtitle: raw,
        download: (onProgress, isCancelled) => downloader.downloadFromUrl(
          raw,
          onProgress: onProgress,
          isCancelled: isCancelled,
          allowHttp: allowHttp,
        ),
        fileName: _fileNameForUrl(raw, 'plugin.mplugin'),
        origin: PluginOrigin.url(raw),
        expectedSha256: null,
        updating: false,
      );
    } catch (error) {
      _setActionError(pluginErrorText(error), _installFromUrl);
    } finally {
      if (mounted) setState(() => _urlInstalling = false);
    }
  }

  Future<void> _installSourceEntry({
    required PluginSourceConfig config,
    required PluginSourceEntry entry,
    required bool updating,
  }) async {
    if (_distributionBusy.contains(entry.id) || _urlInstalling) return;
    setState(() => _distributionBusy.add(entry.id));
    _clearActionError();
    try {
      final downloader = ref.read(pluginPackageDownloaderProvider);
      final fileName = _fileNameForUrl(
        entry.url,
        '${entry.id}-${entry.version}.mplugin',
      );
      await _downloadAndConfirm(
        title: updating ? '正在下载更新' : '正在下载插件包',
        subtitle: '${entry.name ?? entry.id} · v${entry.version}',
        download: (onProgress, isCancelled) => downloader.downloadVerified(
          pluginId: entry.id,
          urls: entry.downloadUrls,
          expectedSha256: entry.sha256,
          onProgress: onProgress,
          isCancelled: isCancelled,
        ),
        fileName: fileName,
        origin: PluginOrigin.source(entry.url, config.url),
        expectedSha256: entry.sha256,
        updating: updating,
      );
    } catch (error) {
      _setActionError(pluginErrorText(error), null);
    } finally {
      if (mounted) setState(() => _distributionBusy.remove(entry.id));
    }
  }

  Future<void> _updateFromUrlInfo(PluginUpdateItem item) async {
    final info = item.updateInfo;
    if (info == null) return;
    if (_distributionBusy.contains(item.pluginId) || _urlInstalling) return;
    setState(() => _distributionBusy.add(item.pluginId));
    _clearActionError();
    try {
      final downloader = ref.read(pluginPackageDownloaderProvider);
      final fileName = _fileNameForUrl(
        info.url,
        '${item.pluginId}-${info.version}.mplugin',
      );
      await _downloadAndConfirm(
        title: '正在下载更新',
        subtitle: '${item.pluginName} · v${info.version}',
        download: (onProgress, isCancelled) => downloader.downloadVerified(
          pluginId: item.pluginId,
          urls: info.downloadUrls,
          expectedSha256: info.sha256,
          onProgress: onProgress,
          isCancelled: isCancelled,
        ),
        fileName: fileName,
        origin: PluginOrigin.url(info.url),
        expectedSha256: info.sha256,
        updating: true,
      );
    } catch (error) {
      _setActionError(pluginErrorText(error), null);
    } finally {
      if (mounted) setState(() => _distributionBusy.remove(item.pluginId));
    }
  }

  Future<void> _addSource() async {
    if (_addingSource) return;
    final raw = _sourceController.text.trim();
    if (raw.isEmpty) {
      _setActionError('请输入插件源地址', null);
      return;
    }
    setState(() => _addingSource = true);
    _clearActionError();
    try {
      final error = await ref
          .read(pluginSourcesProvider.notifier)
          .addSource(raw);
      if (!mounted) return;
      if (error != null) {
        _setActionError('添加插件源失败：$error', _addSource);
      } else {
        _sourceController.clear();
        _showSnack('已添加插件源');
      }
    } on PluginSourceException catch (error) {
      _setActionError(error.message, _addSource);
    } catch (error) {
      _setActionError(pluginErrorText(error), _addSource);
    } finally {
      if (mounted) setState(() => _addingSource = false);
    }
  }

  Future<void> _refreshSource(PluginSourceConfig config) async {
    final error = await ref
        .read(pluginSourcesProvider.notifier)
        .refresh(config.url);
    if (!mounted) return;
    if (error != null) {
      _showSnack('刷新失败：$error');
    } else {
      _showSnack('已刷新插件源');
    }
  }

  Future<void> _refreshAllSources() async {
    if (_refreshingAllSources) return;
    setState(() => _refreshingAllSources = true);
    _clearActionError();
    try {
      await ref.read(pluginSourcesProvider.notifier).refreshAll();
      if (mounted) _showSnack('已刷新全部插件源');
    } finally {
      if (mounted) setState(() => _refreshingAllSources = false);
    }
  }

  Future<void> _removeSource(PluginSourceConfig config) async {
    final label = config.name?.trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('移除这个插件源？'),
        content: Text(
          '会移除「${label == null || label.isEmpty ? config.url : label}」及其索引缓存，不会卸载已安装的插件。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(pluginSourcesProvider.notifier).removeSource(config.url);
    if (!mounted) return;
    _showSnack('已移除插件源');
  }

  Future<void> _installFromFile() async {
    if (_picking) return;
    setState(() => _picking = true);
    _clearActionError();
    try {
      final picked = await ref.read(pluginHostProvider).pickPluginFile();
      if (picked == null) return;
      if (!mounted) return;
      final record = await showInstallConfirmSheet(
        context,
        filePath: picked.path,
        fileName: picked.name,
        fileSize: picked.size,
      );
      if (record == null || !mounted) return;
      final entry = ref.read(pluginManagerProvider).entry(record.id);
      final error = entry?.error;
      if (error != null) {
        _showSnack('已安装「${entry?.name ?? record.id}」，但启动失败：$error');
      } else {
        _showSnack('已安装并启用「${entry?.name ?? record.id}」');
      }
    } on PluginHostUnavailable catch (error) {
      _setActionError(error.message, _installFromFile);
    } catch (error) {
      _setActionError('选择插件文件失败：$error', _installFromFile);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _importLxScript() async {
    if (_picking) return;
    setState(() => _picking = true);
    _clearActionError();
    try {
      final record = await showLxImportSheet(context);
      if (record == null || !mounted) return;
      final entry = ref.read(pluginManagerProvider).entry(record.id);
      final error = entry?.error;
      final name = entry?.name ?? record.id;
      if (error != null) {
        _showSnack('已导入「$name」，但启动失败：$error');
      } else {
        _showSnack('已导入并启用「$name」');
      }
    } catch (error) {
      _setActionError('导入洛雪音源失败：$error', _importLxScript);
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _toggle(PluginEntryState entry) async {
    final id = entry.id;
    if (_busy.contains(id)) return;
    if (entry.digestMismatch || (entry.error?.contains('需重新确认') ?? false)) {
      _showSnack('文件已变化，请先进入详情页重新确认');
      return;
    }
    final turningOff =
        entry.record.enabled ||
        entry.status == PluginStatus.running ||
        entry.status == PluginStatus.starting;
    KesongHaptics.selection();
    setState(() => _busy.add(id));
    _clearActionError();
    final manager = ref.read(pluginManagerProvider.notifier);
    try {
      if (turningOff) {
        await manager.disablePlugin(id);
      } else {
        await manager.enablePlugin(id);
      }
      if (!mounted) return;
      final updated = ref.read(pluginManagerProvider).entry(id);
      final error = updated?.error;
      if (!turningOff && error != null) {
        _setActionError('「${entry.name}」启动失败：$error', () => _toggle(entry));
      } else {
        _showSnack(turningOff ? '已停用「${entry.name}」' : '已启用「${entry.name}」');
      }
    } catch (error) {
      _setActionError('操作失败：$error', () => _toggle(entry));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _reload(PluginEntryState entry) async {
    final id = entry.id;
    if (_busy.contains(id)) return;
    setState(() => _busy.add(id));
    _clearActionError();
    try {
      await ref.read(pluginManagerProvider.notifier).reloadPlugin(id);
      if (!mounted) return;
      final updated = ref.read(pluginManagerProvider).entry(id);
      final error = updated?.error;
      if (error != null) {
        _setActionError('「${entry.name}」重新加载失败：$error', () => _reload(entry));
      } else {
        _showSnack('已重新加载「${entry.name}」');
      }
    } catch (error) {
      _setActionError('重新加载失败：$error', () => _reload(entry));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _uninstall(PluginEntryState entry) async {
    final id = entry.id;
    if (_busy.contains(id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('卸载「${entry.name}」？'),
        content: const Text('会删除插件文件、本地存储与日志，无法恢复。'),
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
    setState(() => _busy.add(id));
    _clearActionError();
    try {
      await ref.read(pluginManagerProvider.notifier).uninstallPlugin(id);
      if (!mounted) return;
      _showSnack('已卸载「${entry.name}」');
    } catch (error) {
      _setActionError('卸载失败：$error', () => _uninstall(entry));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final state = ref.watch(pluginManagerProvider);
    final entries = state.entries;
    final sourcesState = ref.watch(pluginSourcesProvider);
    final sourceUpdates = sourcesState.availableUpdates(entries);
    final updateItems = <PluginUpdateItem>[
      for (final candidate in sourceUpdates)
        PluginUpdateItem(
          pluginId: candidate.entry.id,
          pluginName: candidate.pluginName,
          installedVersion: candidate.installedVersion,
          newVersion: candidate.entry.version,
          sourceLabel: candidate.config.name?.trim().isNotEmpty == true
              ? candidate.config.name!.trim()
              : '插件源',
          kind: PluginUpdateKind.source,
          sourceConfig: candidate.config,
          sourceEntry: candidate.entry,
        ),
    ];
    for (final entry in entries) {
      if (updateItems.any((item) => item.pluginId == entry.id)) continue;
      final outcome = _updateOutcomes[entry.id];
      final latest = outcome?.latest;
      if (outcome?.hasUpdate == true && latest != null) {
        updateItems.add(
          PluginUpdateItem(
            pluginId: entry.id,
            pluginName: entry.name,
            installedVersion: entry.record.version,
            newVersion: latest.version,
            sourceLabel: '插件更新地址',
            kind: PluginUpdateKind.url,
            updateInfo: latest,
          ),
        );
      }
    }

    final accountEntries = <PluginEntryState>[];
    final sourceEntries = <PluginEntryState>[];
    final lxEntries = <PluginEntryState>[];
    final effectsEntries = <PluginEntryState>[];
    for (final entry in entries) {
      if (pluginInAccountGroup(entry.manifest)) {
        accountEntries.add(entry);
      } else if (entry.manifest?.isLxScript == true) {
        lxEntries.add(entry);
      } else if (pluginInEffectsDataGroup(entry.manifest)) {
        effectsEntries.add(entry);
      } else {
        sourceEntries.add(entry);
      }
    }
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    final accountIds = <String>{for (final entry in accountEntries) entry.id};
    final lxIds = <String>{for (final entry in lxEntries) entry.id};
    final effectsIds = <String>{for (final entry in effectsEntries) entry.id};
    final accountUpdateCount = updateItems
        .where((item) => accountIds.contains(item.pluginId))
        .length;
    final lxUpdateCount = updateItems
        .where((item) => lxIds.contains(item.pluginId))
        .length;
    final effectsUpdateCount = updateItems
        .where((item) => effectsIds.contains(item.pluginId))
        .length;
    final sourceUpdateCount =
        updateItems.length -
        accountUpdateCount -
        lxUpdateCount -
        effectsUpdateCount;

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        colors: colors,
        theme: theme,
        state: state,
        sourcesState: sourcesState,
        entries: entries,
        updateItems: updateItems,
        accountEntries: accountEntries,
        sourceEntries: sourceEntries,
        lxEntries: lxEntries,
        effectsEntries: effectsEntries,
        reduceMotion: reduceMotion,
        accountUpdateCount: accountUpdateCount,
        sourceUpdateCount: sourceUpdateCount,
        lxUpdateCount: lxUpdateCount,
        effectsUpdateCount: effectsUpdateCount,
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
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: KesongPageHeader(
                  title: '插件',
                  subtitle: '账号插件管登录与云端，音源插件管搜索与播放',
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.md,
                    KesongGutter.page,
                    KesongSpace.xxl,
                  ),
                  children: <Widget>[
                    const PluginSafetyNotice(),
                    const SizedBox(height: KesongSpace.lg),
                    if (_actionError != null) ...<Widget>[
                      KeyedSubtree(
                        key: _actionErrorKey,
                        child: _ActionErrorCard(
                          message: _actionError!,
                          onRetry: _retryAction,
                          onDismiss: _clearActionError,
                        ),
                      ),
                      const SizedBox(height: KesongSpace.lg),
                    ],
                    if (updateItems.isNotEmpty) ...<Widget>[
                      PluginUpdatesSection(
                        updates: updateItems,
                        busyIds: _distributionBusy,
                        onUpdate: (item) {
                          if (item.kind == PluginUpdateKind.source) {
                            unawaited(
                              _installSourceEntry(
                                config: item.sourceConfig!,
                                entry: item.sourceEntry!,
                                updating: true,
                              ),
                            );
                          } else {
                            unawaited(_updateFromUrlInfo(item));
                          }
                        },
                      ),
                    ],
                    if (!state.bootstrapped)
                      const _PluginsLoadingSkeleton()
                    else ...<Widget>[
                      if (entries.isEmpty)
                        _EmptyPlugins(
                          onInstall: _picking ? null : _installFromFile,
                        )
                      else ...<Widget>[
                        Padding(
                          padding: const EdgeInsets.only(
                            left: KesongSpace.xs,
                            bottom: KesongSpace.sm,
                          ),
                          child: Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  '已安装',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: colors.muted,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                              Text(
                                '${entries.length} 个 · 运行中 ${state.runningCount} 个',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.muted,
                                ),
                              ),
                            ],
                          ),
                        ),
                        _PluginGroupSection(
                          sectionKey: const ValueKey<String>(
                            'plugins-section-account',
                          ),
                          toggleKey: const ValueKey<String>(
                            'plugins-group-toggle-account',
                          ),
                          account: true,
                          title: '账号插件',
                          subtitle: '登录、会员与云端歌单，同一时间只用一个账号',
                          icon: Icons.account_circle_rounded,
                          entries: accountEntries,
                          emptyText: '还没有账号插件，账号登录与云端歌单由它提供',
                          expanded: _accountGroupExpanded,
                          reduceMotion: reduceMotion,
                          runningCount: accountEntries
                              .where(
                                (entry) => entry.status == PluginStatus.running,
                              )
                              .length,
                          updateCount: accountUpdateCount,
                          onToggleExpanded: () => _setGroupExpanded(
                            account: true,
                            expanded: !_accountGroupExpanded,
                          ),
                          busyIds: _busy,
                          onTap: (entry) =>
                              context.push('/plugins/${entry.id}'),
                          onToggle: _toggle,
                          onReload: _reload,
                          onUninstall: _uninstall,
                        ),
                        const SizedBox(height: KesongSpace.lg),
                        _PluginGroupSection(
                          sectionKey: const ValueKey<String>(
                            'plugins-section-source',
                          ),
                          toggleKey: const ValueKey<String>(
                            'plugins-group-toggle-source',
                          ),
                          account: false,
                          title: '音源插件',
                          subtitle: '搜索、取流和歌词，可以同时启用多个',
                          icon: Icons.library_music_rounded,
                          entries: sourceEntries,
                          emptyText: '还没有音源插件，搜索、取流与歌词由它提供',
                          expanded: _sourceGroupExpanded,
                          reduceMotion: reduceMotion,
                          runningCount: sourceEntries
                              .where(
                                (entry) => entry.status == PluginStatus.running,
                              )
                              .length,
                          updateCount: sourceUpdateCount,
                          onToggleExpanded: () => _setGroupExpanded(
                            account: false,
                            expanded: !_sourceGroupExpanded,
                          ),
                          busyIds: _busy,
                          onTap: (entry) =>
                              context.push('/plugins/${entry.id}'),
                          onToggle: _toggle,
                          onReload: _reload,
                          onUninstall: _uninstall,
                        ),
                        if (lxEntries.isNotEmpty) ...<Widget>[
                          const SizedBox(height: KesongSpace.lg),
                          _PluginGroupSection(
                            sectionKey: const ValueKey<String>(
                              'plugins-section-lx',
                            ),
                            toggleKey: const ValueKey<String>(
                              'plugins-group-toggle-lx',
                            ),
                            account: false,
                            tone: _lxGroupTone(colors),
                            title: '洛雪音源',
                            subtitle: 'LX Music .js 脚本，可同时启用多个',
                            icon: Icons.queue_music_rounded,
                            entries: lxEntries,
                            emptyText: '还没有洛雪音源',
                            expanded: _lxGroupExpanded,
                            reduceMotion: reduceMotion,
                            runningCount: lxEntries
                                .where(
                                  (entry) =>
                                      entry.status == PluginStatus.running,
                                )
                                .length,
                            updateCount: lxUpdateCount,
                            onToggleExpanded: () =>
                                _setLxGroupExpanded(!_lxGroupExpanded),
                            busyIds: _busy,
                            onTap: (entry) =>
                                context.push('/plugins/${entry.id}'),
                            onToggle: _toggle,
                            onReload: _reload,
                            onUninstall: _uninstall,
                          ),
                        ],
                        if (effectsEntries.isNotEmpty) ...<Widget>[
                          const SizedBox(height: KesongSpace.lg),
                          _PluginGroupSection(
                            sectionKey: const ValueKey<String>(
                              'plugins-section-effects',
                            ),
                            toggleKey: const ValueKey<String>(
                              'plugins-group-toggle-effects',
                            ),
                            account: false,
                            tone: pluginGroupTone(
                              colors,
                              account: false,
                              effectsData: true,
                            ),
                            title: '音效数据',
                            subtitle: '只补充耳机校正与预设包，不登录、不负责任何音源',
                            icon: Icons.graphic_eq_rounded,
                            entries: effectsEntries,
                            emptyText: '还没有音效数据插件',
                            expanded: _effectsGroupExpanded,
                            reduceMotion: reduceMotion,
                            runningCount: effectsEntries
                                .where(
                                  (entry) =>
                                      entry.status == PluginStatus.running,
                                )
                                .length,
                            updateCount: effectsUpdateCount,
                            onToggleExpanded: () => _setEffectsGroupExpanded(
                              !_effectsGroupExpanded,
                            ),
                            busyIds: _busy,
                            onTap: (entry) =>
                                context.push('/plugins/${entry.id}'),
                            onToggle: _toggle,
                            onReload: _reload,
                            onUninstall: _uninstall,
                          ),
                        ],
                        const SizedBox(height: KesongSpace.xl),
                      ],
                      // 添加洛雪音源独立于 .mplugin 插件安装：紧跟在分组下方上移展示，
                      // 不依赖洛雪分组是否显示，未添加任何洛雪脚本时也能直接找到。
                      KesongCard(
                        key: const ValueKey<String>('plugins-lx-entry-card'),
                        padding: EdgeInsets.zero,
                        child: _InstallMethodRow(
                          key: const ValueKey<String>('plugins-import-lx'),
                          icon: Icons.music_note_rounded,
                          title: '添加洛雪音源',
                          subtitle: '导入 LX Music 第三方 .js 音源脚本',
                          trailing: _picking
                              ? const Icon(Icons.hourglass_top_rounded)
                              : Icon(
                                  Icons.chevron_right_rounded,
                                  color: colors.muted,
                                ),
                          onTap: _picking ? null : _importLxScript,
                        ),
                      ),
                      const SizedBox(height: KesongSpace.xl),
                      _SectionHeading(
                        icon: Icons.add_rounded,
                        title: '安装与管理',
                        subtitle: '安装 .mplugin 插件包，或从插件源发现更多',
                        tone: PluginGroupTone(
                          background: colors.surfaceSoft,
                          foreground: colors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: KesongSpace.xs),
                      KesongCard(
                        padding: EdgeInsets.zero,
                        child: Column(
                          children: <Widget>[
                            _InstallMethodRow(
                              key: const ValueKey<String>(
                                'plugins-install-from-file',
                              ),
                              icon: Icons.folder_open_rounded,
                              title: '从文件安装',
                              subtitle: _picking
                                  ? '正在打开文件选择器…'
                                  : '选择本地 .mplugin 或 .zip 插件包',
                              trailing: Icon(
                                _picking
                                    ? Icons.hourglass_top_rounded
                                    : Icons.chevron_right_rounded,
                                color: colors.muted,
                              ),
                              onTap: _picking ? null : _installFromFile,
                            ),
                            Divider(
                              height: 1,
                              indent: 64,
                              color: colors.lineSoft,
                            ),
                            _InstallMethodRow(
                              key: const ValueKey<String>('plugins-url-toggle'),
                              icon: Icons.link_rounded,
                              title: '从网址安装',
                              subtitle: '粘贴 .mplugin 下载链接',
                              trailing: _ExpandChevron(
                                expanded: _showUrlPanel,
                                reduceMotion: reduceMotion,
                              ),
                              onTap: () => setState(
                                () => _showUrlPanel = !_showUrlPanel,
                              ),
                            ),
                            _InlineAccordionPanel(
                              expanded: _showUrlPanel,
                              reduceMotion: reduceMotion,
                              child: PluginUrlInstallForm(
                                controller: _urlController,
                                busy: _urlInstalling,
                                allowInsecure: ref.read(
                                  pluginAllowInsecureDownloadsProvider,
                                ),
                                onInstall: _installFromUrl,
                              ),
                            ),
                            Divider(
                              height: 1,
                              indent: 64,
                              color: colors.lineSoft,
                            ),
                            _InstallMethodRow(
                              key: const ValueKey<String>(
                                'plugins-sources-toggle',
                              ),
                              icon: Icons.rss_feed_rounded,
                              title: '插件源',
                              subtitle: sourcesState.sources.isEmpty
                                  ? '还没有添加插件源'
                                  : '已内置官方源 · 共 ${sourcesState.sources.length} 个来源',
                              trailing: _ExpandChevron(
                                expanded: _showSourcesPanel,
                                reduceMotion: reduceMotion,
                              ),
                              onTap: () => setState(
                                () => _showSourcesPanel = !_showSourcesPanel,
                              ),
                            ),
                            _InlineAccordionPanel(
                              expanded: _showSourcesPanel,
                              reduceMotion: reduceMotion,
                              child: PluginSourceSection(
                                sourcesState: sourcesState,
                                installedEntries: entries,
                                controller: _sourceController,
                                adding: _addingSource,
                                refreshingAll: _refreshingAllSources,
                                busyIds: _distributionBusy,
                                onAdd: _addSource,
                                onRefresh: (config) =>
                                    unawaited(_refreshSource(config)),
                                onRefreshAll: _refreshAllSources,
                                onRemove: (config) =>
                                    unawaited(_removeSource(config)),
                                onInstallEntry: (config, entry) {
                                  final installed = entries
                                      .where((item) => item.id == entry.id)
                                      .firstOrNull;
                                  final updating =
                                      installed != null &&
                                      comparePluginVersions(
                                            entry.version,
                                            installed.record.version,
                                          ) >
                                          0;
                                  unawaited(
                                    _installSourceEntry(
                                      config: config,
                                      entry: entry,
                                      updating: updating,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (entries.isNotEmpty) ...<Widget>[
                        const SizedBox(height: KesongSpace.lg),
                        const Center(
                          child: KesongMascotTip(
                            pose: KesongMascotPose.heart,
                            text: '装好插件后，搜索页会多一颗来源胶囊。',
                            mascotSize: 44,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLandscape(
    BuildContext context, {
    required KesongColors colors,
    required ThemeData theme,
    required PluginManagerState state,
    required PluginSourcesState sourcesState,
    required List<PluginEntryState> entries,
    required List<PluginUpdateItem> updateItems,
    required List<PluginEntryState> accountEntries,
    required List<PluginEntryState> sourceEntries,
    required List<PluginEntryState> lxEntries,
    required List<PluginEntryState> effectsEntries,
    required bool reduceMotion,
    required int accountUpdateCount,
    required int sourceUpdateCount,
    required int lxUpdateCount,
    required int effectsUpdateCount,
  }) {
    final left = ListView(
      key: const ValueKey<String>('plugins-landscape-actions'),
      padding: const EdgeInsets.only(bottom: 4),
      children: <Widget>[
        const PluginSafetyNotice(),
        const SizedBox(height: KesongSpace.sm),
        if (_actionError != null) ...<Widget>[
          KeyedSubtree(
            key: _actionErrorKey,
            child: _ActionErrorCard(
              message: _actionError!,
              onRetry: _retryAction,
              onDismiss: _clearActionError,
            ),
          ),
          const SizedBox(height: KesongSpace.sm),
        ],
        KesongCard(
          key: const ValueKey<String>('plugins-lx-entry-card'),
          padding: EdgeInsets.zero,
          child: _InstallMethodRow(
            key: const ValueKey<String>('plugins-import-lx'),
            icon: Icons.music_note_rounded,
            title: '添加洛雪音源',
            subtitle: '导入 LX Music 第三方 .js 音源脚本',
            trailing: _picking
                ? const Icon(Icons.hourglass_top_rounded)
                : Icon(Icons.chevron_right_rounded, color: colors.muted),
            onTap: _picking ? null : _importLxScript,
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        _SectionHeading(
          icon: Icons.add_rounded,
          title: '安装与管理',
          subtitle: '安装 .mplugin 插件包，或从插件源发现更多',
          tone: PluginGroupTone(
            background: colors.surfaceSoft,
            foreground: colors.inkSoft,
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        KesongCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: <Widget>[
              _InstallMethodRow(
                key: const ValueKey<String>('plugins-install-from-file'),
                icon: Icons.folder_open_rounded,
                title: '从文件安装',
                subtitle: _picking ? '正在打开文件选择器…' : '选择本地 .mplugin 或 .zip 插件包',
                trailing: Icon(
                  _picking
                      ? Icons.hourglass_top_rounded
                      : Icons.chevron_right_rounded,
                  color: colors.muted,
                ),
                onTap: _picking ? null : _installFromFile,
              ),
              Divider(height: 1, indent: 64, color: colors.lineSoft),
              _InstallMethodRow(
                key: const ValueKey<String>('plugins-url-toggle'),
                icon: Icons.link_rounded,
                title: '从网址安装',
                subtitle: '粘贴 .mplugin 下载链接',
                trailing: _ExpandChevron(
                  expanded: _showUrlPanel,
                  reduceMotion: reduceMotion,
                ),
                onTap: () => setState(() => _showUrlPanel = !_showUrlPanel),
              ),
              _InlineAccordionPanel(
                expanded: _showUrlPanel,
                reduceMotion: reduceMotion,
                child: PluginUrlInstallForm(
                  controller: _urlController,
                  busy: _urlInstalling,
                  allowInsecure: ref.read(pluginAllowInsecureDownloadsProvider),
                  onInstall: _installFromUrl,
                ),
              ),
              Divider(height: 1, indent: 64, color: colors.lineSoft),
              _InstallMethodRow(
                key: const ValueKey<String>('plugins-sources-toggle'),
                icon: Icons.rss_feed_rounded,
                title: '插件源',
                subtitle: sourcesState.sources.isEmpty
                    ? '还没有添加插件源'
                    : '已内置官方源 · 共 ${sourcesState.sources.length} 个来源',
                trailing: _ExpandChevron(
                  expanded: _showSourcesPanel,
                  reduceMotion: reduceMotion,
                ),
                onTap: () =>
                    setState(() => _showSourcesPanel = !_showSourcesPanel),
              ),
              _InlineAccordionPanel(
                expanded: _showSourcesPanel,
                reduceMotion: reduceMotion,
                child: PluginSourceSection(
                  sourcesState: sourcesState,
                  installedEntries: entries,
                  controller: _sourceController,
                  adding: _addingSource,
                  refreshingAll: _refreshingAllSources,
                  busyIds: _distributionBusy,
                  onAdd: _addSource,
                  onRefresh: (config) => unawaited(_refreshSource(config)),
                  onRefreshAll: _refreshAllSources,
                  onRemove: (config) => unawaited(_removeSource(config)),
                  onInstallEntry: (config, entry) {
                    final installed = entries
                        .where((item) => item.id == entry.id)
                        .firstOrNull;
                    final updating =
                        installed != null &&
                        comparePluginVersions(
                              entry.version,
                              installed.record.version,
                            ) >
                            0;
                    unawaited(
                      _installSourceEntry(
                        config: config,
                        entry: entry,
                        updating: updating,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ],
    );

    Widget right;
    if (!state.bootstrapped) {
      right = const _PluginsLoadingSkeleton();
    } else if (entries.isEmpty) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.extension_rounded,
          title: '还没有安装插件',
          message: '安装 .mplugin 文件后，新的音源会出现在搜索页，播放与歌词由插件提供。',
          actionLabel: '从文件安装',
          actionIcon: Icons.folder_open_rounded,
          onAction: _picking ? null : _installFromFile,
        ),
      );
    } else {
      right = ListView(
        key: const ValueKey<String>('plugins-landscape-list'),
        padding: const EdgeInsets.only(bottom: 4),
        children: <Widget>[
          if (updateItems.isNotEmpty) ...<Widget>[
            PluginUpdatesSection(
              updates: updateItems,
              busyIds: _distributionBusy,
              onUpdate: (item) {
                if (item.kind == PluginUpdateKind.source) {
                  unawaited(
                    _installSourceEntry(
                      config: item.sourceConfig!,
                      entry: item.sourceEntry!,
                      updating: true,
                    ),
                  );
                } else {
                  unawaited(_updateFromUrlInfo(item));
                }
              },
            ),
            const SizedBox(height: KesongSpace.sm),
          ],
          Padding(
            padding: const EdgeInsets.only(
              left: KesongSpace.xs,
              bottom: KesongSpace.xs,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '已安装',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.muted,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                Text(
                  '${entries.length} 个 · 运行中 ${state.runningCount} 个',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          _PluginGroupSection(
            sectionKey: const ValueKey<String>('plugins-section-account'),
            toggleKey: const ValueKey<String>('plugins-group-toggle-account'),
            account: true,
            title: '账号插件',
            subtitle: '登录、会员与云端歌单，同一时间只用一个账号',
            icon: Icons.account_circle_rounded,
            entries: accountEntries,
            emptyText: '还没有账号插件，账号登录与云端歌单由它提供',
            expanded: _accountGroupExpanded,
            reduceMotion: reduceMotion,
            runningCount: accountEntries
                .where((entry) => entry.status == PluginStatus.running)
                .length,
            updateCount: accountUpdateCount,
            onToggleExpanded: () => _setGroupExpanded(
              account: true,
              expanded: !_accountGroupExpanded,
            ),
            busyIds: _busy,
            onTap: (entry) => context.push('/plugins/${entry.id}'),
            onToggle: _toggle,
            onReload: _reload,
            onUninstall: _uninstall,
          ),
          const SizedBox(height: KesongSpace.sm),
          _PluginGroupSection(
            sectionKey: const ValueKey<String>('plugins-section-source'),
            toggleKey: const ValueKey<String>('plugins-group-toggle-source'),
            account: false,
            title: '音源插件',
            subtitle: '搜索、取流和歌词，可以同时启用多个',
            icon: Icons.library_music_rounded,
            entries: sourceEntries,
            emptyText: '还没有音源插件，搜索、取流与歌词由它提供',
            expanded: _sourceGroupExpanded,
            reduceMotion: reduceMotion,
            runningCount: sourceEntries
                .where((entry) => entry.status == PluginStatus.running)
                .length,
            updateCount: sourceUpdateCount,
            onToggleExpanded: () => _setGroupExpanded(
              account: false,
              expanded: !_sourceGroupExpanded,
            ),
            busyIds: _busy,
            onTap: (entry) => context.push('/plugins/${entry.id}'),
            onToggle: _toggle,
            onReload: _reload,
            onUninstall: _uninstall,
          ),
          if (lxEntries.isNotEmpty) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            _PluginGroupSection(
              sectionKey: const ValueKey<String>('plugins-section-lx'),
              toggleKey: const ValueKey<String>('plugins-group-toggle-lx'),
              account: false,
              tone: _lxGroupTone(colors),
              title: '洛雪音源',
              subtitle: 'LX Music .js 脚本，可同时启用多个',
              icon: Icons.queue_music_rounded,
              entries: lxEntries,
              emptyText: '还没有洛雪音源',
              expanded: _lxGroupExpanded,
              reduceMotion: reduceMotion,
              runningCount: lxEntries
                  .where((entry) => entry.status == PluginStatus.running)
                  .length,
              updateCount: lxUpdateCount,
              onToggleExpanded: () => _setLxGroupExpanded(!_lxGroupExpanded),
              busyIds: _busy,
              onTap: (entry) => context.push('/plugins/${entry.id}'),
              onToggle: _toggle,
              onReload: _reload,
              onUninstall: _uninstall,
            ),
          ],
          if (effectsEntries.isNotEmpty) ...<Widget>[
            const SizedBox(height: KesongSpace.sm),
            _PluginGroupSection(
              sectionKey: const ValueKey<String>('plugins-section-effects'),
              toggleKey: const ValueKey<String>('plugins-group-toggle-effects'),
              account: false,
              tone: pluginGroupTone(colors, account: false, effectsData: true),
              title: '音效数据',
              subtitle: '只补充耳机校正与预设包，不登录、不负责任何音源',
              icon: Icons.graphic_eq_rounded,
              entries: effectsEntries,
              emptyText: '还没有音效数据插件',
              expanded: _effectsGroupExpanded,
              reduceMotion: reduceMotion,
              runningCount: effectsEntries
                  .where((entry) => entry.status == PluginStatus.running)
                  .length,
              updateCount: effectsUpdateCount,
              onToggleExpanded: () =>
                  _setEffectsGroupExpanded(!_effectsGroupExpanded),
              busyIds: _busy,
              onTap: (entry) => context.push('/plugins/${entry.id}'),
              onToggle: _toggle,
              onReload: _reload,
              onUninstall: _uninstall,
            ),
          ],
          const SizedBox(height: KesongSpace.sm),
          const Center(
            child: KesongMascotTip(
              pose: KesongMascotPose.heart,
              text: '装好插件后，搜索页会多一颗来源胶囊。',
              mascotSize: 40,
            ),
          ),
        ],
      );
    }

    return KesongLandscapeSecondaryPage(
      title: '插件',
      subtitle: '账号插件管登录与云端，音源插件管搜索与播放',
      leftWidth: 316,
      left: left,
      child: right,
    );
  }
}

class _ActionErrorCard extends StatelessWidget {
  const _ActionErrorCard({
    required this.message,
    required this.onRetry,
    required this.onDismiss,
  });

  final String message;
  final VoidCallback? onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongCard(
      padding: const EdgeInsets.all(KesongSpace.sm),
      color: colors.danger.withValues(alpha: 0.08),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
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
          if (onRetry != null)
            TextButton(
              onPressed: onRetry,
              style: TextButton.styleFrom(
                minimumSize: const Size(
                  KesongTouch.minTarget,
                  KesongTouch.minTarget,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
              child: const Text('重试'),
            ),
          IconButton(
            onPressed: onDismiss,
            tooltip: '关闭提示',
            constraints: const BoxConstraints(
              minWidth: KesongTouch.minTarget,
              minHeight: KesongTouch.minTarget,
            ),
            icon: Icon(Icons.close_rounded, size: 18, color: colors.muted),
          ),
        ],
      ),
    );
  }
}

class _PluginsLoadingSkeleton extends StatelessWidget {
  const _PluginsLoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      label: '正在加载插件列表',
      child: Column(
        children: <Widget>[
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: KesongSpace.sm),
              child: KesongCard(
                padding: const EdgeInsets.all(KesongSpace.md),
                child: Row(
                  children: <Widget>[
                    const KesongSkeleton(width: 40, height: 40, radius: 12),
                    const SizedBox(width: KesongSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          const KesongSkeleton(height: 14, width: 120),
                          const SizedBox(height: 8),
                          KesongSkeleton(height: 11, width: i == 1 ? 160 : 90),
                        ],
                      ),
                    ),
                    const SizedBox(width: KesongSpace.sm),
                    KesongSkeleton(
                      width: 46,
                      height: 26,
                      radius: KesongRadius.pill,
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: KesongSpace.xs),
          Text(
            '正在读取已安装插件…',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }
}

class _EmptyPlugins extends StatelessWidget {
  const _EmptyPlugins({required this.onInstall});

  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KesongSpace.md),
      child: KesongCard(
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.lg,
          KesongSpace.xl,
          KesongSpace.lg,
          KesongSpace.lg,
        ),
        child: Column(
          children: <Widget>[
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                shape: BoxShape.circle,
                border: Border.all(color: colors.lineSoft),
              ),
              child: Icon(
                Icons.extension_rounded,
                size: 36,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(height: KesongSpace.md),
            Text('还没有安装插件', style: theme.textTheme.titleMedium),
            const SizedBox(height: KesongSpace.xs),
            Text(
              '安装 .mplugin 文件后，新的音源会出现在搜索页，播放与歌词由插件提供。',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                height: 1.5,
              ),
            ),
            const SizedBox(height: KesongSpace.lg),
            const KesongMascotTip(
              pose: KesongMascotPose.heart,
              text: '想要新音源？先从文件、网址或插件源里挑一个插件包吧。',
              mascotSize: 48,
            ),
          ],
        ),
      ),
    );
  }
}

/// 分组标题：色块图标 + 标题 + 说明。
class _SectionHeading extends StatelessWidget {
  const _SectionHeading({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tone,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final PluginGroupTone tone;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 2, right: 2),
      child: Row(
        children: <Widget>[
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: tone.background,
              borderRadius: BorderRadius.circular(KesongRadius.sm),
            ),
            child: Icon(icon, size: 19, color: tone.foreground),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    height: 1.35,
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

/// 已安装插件的分组：账号插件与音源插件分开展示，用各自色调与说明区分。
PluginGroupTone _lxGroupTone(KesongColors colors) => PluginGroupTone(
  background: colors.sageStart.withValues(alpha: colors.isJelly ? 0.72 : 1),
  foreground: pluginSuccessTone(colors),
);

class _PluginGroupSection extends StatelessWidget {
  const _PluginGroupSection({
    required this.sectionKey,
    required this.toggleKey,
    required this.account,
    this.tone,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.entries,
    required this.emptyText,
    required this.expanded,
    required this.reduceMotion,
    required this.runningCount,
    required this.updateCount,
    required this.onToggleExpanded,
    required this.busyIds,
    required this.onTap,
    required this.onToggle,
    required this.onReload,
    required this.onUninstall,
  });

  final Key sectionKey;
  final Key toggleKey;
  final bool account;
  final PluginGroupTone? tone;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<PluginEntryState> entries;
  final String emptyText;
  final bool expanded;
  final bool reduceMotion;
  final int runningCount;
  final int updateCount;
  final VoidCallback onToggleExpanded;
  final Set<String> busyIds;
  final void Function(PluginEntryState entry) onTap;
  final void Function(PluginEntryState entry) onToggle;
  final void Function(PluginEntryState entry) onReload;
  final void Function(PluginEntryState entry) onUninstall;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Column(
      key: sectionKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _PluginGroupHeader(
          toggleKey: toggleKey,
          account: account,
          tone: tone,
          title: title,
          subtitle: subtitle,
          icon: icon,
          expanded: expanded,
          reduceMotion: reduceMotion,
          runningCount: runningCount,
          totalCount: entries.length,
          updateCount: updateCount,
          onTap: onToggleExpanded,
        ),
        _InlineAccordionPanel(
          expanded: expanded,
          reduceMotion: reduceMotion,
          padding: const EdgeInsets.only(top: KesongSpace.xs),
          child: entries.isEmpty
              ? KesongCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KesongSpace.md,
                    vertical: 14,
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(icon, size: 17, color: colors.muted),
                      const SizedBox(width: KesongSpace.xs),
                      Expanded(
                        child: Text(
                          emptyText,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : KesongCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: <Widget>[
                      for (var i = 0; i < entries.length; i++) ...<Widget>[
                        if (i > 0)
                          Divider(
                            height: 1,
                            indent: 64,
                            color: colors.lineSoft,
                          ),
                        _PluginRow(
                          entry: entries[i],
                          account: account,
                          busy: busyIds.contains(entries[i].id),
                          onTap: () => onTap(entries[i]),
                          onToggle: () => onToggle(entries[i]),
                          onReload: () => onReload(entries[i]),
                          onUninstall: () => onUninstall(entries[i]),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _PluginGroupHeader extends StatelessWidget {
  const _PluginGroupHeader({
    required this.toggleKey,
    required this.account,
    this.tone,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.expanded,
    required this.reduceMotion,
    required this.runningCount,
    required this.totalCount,
    required this.updateCount,
    required this.onTap,
  });

  final Key toggleKey;
  final bool account;
  final PluginGroupTone? tone;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool expanded;
  final bool reduceMotion;
  final int runningCount;
  final int totalCount;
  final int updateCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final groupTone = tone ?? pluginGroupTone(colors, account: account);
    final statusLabel = '运行中 $runningCount/$totalCount';
    final updateLabel = updateCount > 0 ? '可更新 $updateCount' : null;
    final semanticLabel = <String>[
      title,
      statusLabel,
      ?updateLabel,
      expanded ? '已展开，点按收起' : '已收起，点按展开',
    ].join('，');
    return KesongPressable(
      key: toggleKey,
      onTap: onTap,
      semanticLabel: semanticLabel,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
        decoration: BoxDecoration(
          color: colors.surfaceAt(0.72),
          borderRadius: BorderRadius.circular(KesongRadius.lg),
          border: Border.all(color: colors.lineSoft),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: groupTone.background,
                borderRadius: BorderRadius.circular(KesongRadius.sm),
              ),
              child: Icon(icon, size: 19, color: groupTone.foreground),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: theme.textTheme.titleMedium),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      height: 1.35,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: <Widget>[
                      _GroupMetaPill(
                        label: statusLabel,
                        background: groupTone.background,
                        foreground: groupTone.foreground,
                      ),
                      if (updateLabel != null)
                        _GroupMetaPill(
                          label: updateLabel,
                          background: colors.accentSoft,
                          foreground: colors.accentInk,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            _ExpandChevron(expanded: expanded, reduceMotion: reduceMotion),
          ],
        ),
      ),
    );
  }
}

class _GroupMetaPill extends StatelessWidget {
  const _GroupMetaPill({
    required this.label,
    required this.background,
    required this.foreground,
  });

  final String label;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall?.copyWith(
          color: foreground,
          fontWeight: FontWeight.w700,
          height: 1.15,
        ),
      ),
    );
  }
}

/// 「安装与管理」里的一行入口（从文件 / 从网址 / 插件源）。
class _InstallMethodRow extends StatelessWidget {
  const _InstallMethodRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      semanticLabel: '$title，$subtitle',
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.md,
          12,
          KesongSpace.sm,
          12,
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(KesongRadius.sm),
              ),
              child: Icon(icon, size: 19, color: colors.accentInk),
            ),
            const SizedBox(width: KesongSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      height: 1.35,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: KesongSpace.xs),
            SizedBox(width: 28, height: 28, child: Center(child: trailing)),
          ],
        ),
      ),
    );
  }
}

/// 手风琴展开箭头：展开时轻轻转半圈。
class _ExpandChevron extends StatelessWidget {
  const _ExpandChevron({required this.expanded, required this.reduceMotion});

  final bool expanded;
  final bool reduceMotion;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return AnimatedRotation(
      turns: expanded ? 0.5 : 0,
      duration: reduceMotion ? Duration.zero : KesongMotion.normal,
      curve: KesongMotion.emphasized,
      child: Icon(Icons.expand_more_rounded, size: 22, color: colors.muted),
    );
  }
}

/// 手风琴面板：收起时完全不占高度，展开时柔和长高。
class _InlineAccordionPanel extends StatelessWidget {
  const _InlineAccordionPanel({
    required this.expanded,
    required this.reduceMotion,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(
      KesongSpace.md,
      0,
      KesongSpace.md,
      KesongSpace.md,
    ),
  });

  final bool expanded;
  final bool reduceMotion;
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedSize(
        duration: reduceMotion ? Duration.zero : KesongMotion.normal,
        curve: KesongMotion.emphasized,
        alignment: Alignment.topCenter,
        child: expanded
            ? Padding(padding: padding, child: child)
            : const SizedBox(width: double.infinity),
      ),
    );
  }
}

class _PluginRow extends StatelessWidget {
  const _PluginRow({
    required this.entry,
    required this.account,
    required this.busy,
    required this.onTap,
    required this.onToggle,
    required this.onReload,
    required this.onUninstall,
  });

  final PluginEntryState entry;
  final bool account;
  final bool busy;
  final VoidCallback onTap;
  final VoidCallback onToggle;
  final VoidCallback onReload;
  final VoidCallback onUninstall;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final manifest = entry.manifest;
    final version = manifest?.version ?? entry.record.version;
    final author = manifest?.author?.trim();
    final tone = pluginGroupTone(colors, account: account);
    final roleLabel = pluginRoleLabel(manifest);
    final libraryLabel = pluginLibraryLabel(manifest, pluginId: entry.id);
    final qualityBadge = pluginQualityBadgeLabel(entry.record.qualities);
    // 分组已经说明大类；音源分组内不再显示「音源插件 / 音源补源」角色徽标，
    // 仅账号分组保留能补充信息的「账号 · 音源 / 账号插件」徽标。
    final showRoleBadge = account && roleLabel.contains('账号');
    final subtitleParts = <String>[
      'v$version',
      if (author != null && author.isNotEmpty) author,
      '来源：${entry.record.origin.label}',
    ];
    final enabledSwitch =
        entry.record.enabled ||
        entry.status == PluginStatus.running ||
        entry.status == PluginStatus.starting;

    return Row(
      children: <Widget>[
        Expanded(
          child: KesongPressable(
            onTap: onTap,
            haptic: false,
            scale: 0.99,
            semanticLabel:
                '${entry.name}，v$version'
                '${libraryLabel != null ? '，支持曲库：$libraryLabel' : ''}'
                '${qualityBadge != null ? '，最高音质：$qualityBadge' : ''}',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongSpace.md,
                10,
                KesongSpace.xs,
                10,
              ),
              child: Row(
                children: <Widget>[
                  PluginIcon(
                    manifest: manifest,
                    pluginId: entry.id,
                    size: 40,
                    iconSize: 20,
                    background: tone.background,
                    foreground: tone.foreground,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          entry.name,
                          style: theme.textTheme.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitleParts.join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (libraryLabel != null) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            '支持曲库：$libraryLabel',
                            key: ValueKey<String>(
                              'plugin-libraries-${entry.id}',
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontSize: 11.5,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: <Widget>[
                            if (showRoleBadge)
                              PluginRoleBadge(manifest: manifest),
                            if (manifest?.isLxScript == true) ...<Widget>[
                              const PluginTag(label: '洛雪兼容'),
                              // 列表行右侧有开关，窄屏只剩约 94pt，这里用短标签避免溢出；
                              // 详情页会展示完整的「未验证第三方脚本」说明。
                              const PluginTag(label: '第三方脚本', warning: true),
                            ],
                            PluginStatusBadge(entry: entry),
                            if (qualityBadge != null)
                              PluginQualityBadge(
                                key: ValueKey<String>(
                                  'plugin-quality-${entry.id}',
                                ),
                                label: qualityBadge,
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else
          Semantics(
            label: '启用或停用 ${entry.name}',
            child: Switch(
              value: enabledSwitch,
              onChanged: (_) => onToggle(),
              activeThumbColor: colors.onAccent,
              activeTrackColor: colors.accent,
            ),
          ),
        PopupMenuButton<String>(
          tooltip: '更多操作',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          icon: Icon(Icons.more_horiz_rounded, size: 20, color: colors.muted),
          onSelected: (value) {
            if (busy) return;
            if (value == 'reload') onReload();
            if (value == 'uninstall') onUninstall();
          },
          itemBuilder: (_) => const <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: 'reload',
              child: Row(
                children: <Widget>[
                  Icon(Icons.refresh_rounded, size: 18),
                  SizedBox(width: 8),
                  Text('重新加载'),
                ],
              ),
            ),
            PopupMenuItem<String>(
              value: 'uninstall',
              child: Row(
                children: <Widget>[
                  Icon(Icons.delete_outline_rounded, size: 18),
                  SizedBox(width: 8),
                  Text('卸载'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(width: 2),
      ],
    );
  }
}
