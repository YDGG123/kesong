import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/cover_art.dart';
import '../player/widgets/mini_player.dart';
import '../player/widgets/player_sheets.dart';
import 'cache_controller.dart';
import 'download_queue_controller.dart';
import 'models/cache_limit.dart';
import 'models/cache_models.dart';
import 'models/download_queue_models.dart';
import 'widgets/audio_export_sheet.dart';
import 'widgets/download_queue_panel.dart';

enum _CacheFilter {
  all('全部'),
  downloaded('已下载'),
  cached('已缓存');

  const _CacheFilter(this.label);
  final String label;
}

enum _EntryAction { export, delete }

/// 下载与缓存管理：自动缓存和已下载分开统计，下载保留的歌曲清缓存不删。
class CachePage extends ConsumerStatefulWidget {
  const CachePage({super.key});

  @override
  ConsumerState<CachePage> createState() => _CachePageState();
}

class _CachePageState extends ConsumerState<CachePage> {
  _CacheFilter _filter = _CacheFilter.all;
  bool _selecting = false;
  final Set<String> _selected = <String>{};

  List<CacheEntry> _entriesFor(CacheState cache) {
    return switch (_filter) {
      _CacheFilter.all => cache.sortedEntries.toList(),
      _CacheFilter.downloaded =>
        cache.downloadedEntries.toList()
          ..sort((a, b) => b.atime.compareTo(a.atime)),
      _CacheFilter.cached =>
        cache.autoCacheEntries.toList()
          ..sort((a, b) => b.atime.compareTo(a.atime)),
    };
  }

  String _progressTitle(String id, CacheState cache, DownloadQueueState queue) {
    final cached = cache.entries[id]?.track.title;
    if (cached != null && cached.isNotEmpty) return cached;
    for (final job in queue.jobs) {
      if (job.id == id) return job.track.title;
    }
    return _titleFromId(id);
  }

  Future<void> _play(List<CacheEntry> entries, int index) async {
    if (index < 0 || index >= entries.length) return;
    final queue = <Track>[for (final entry in entries) entry.track];
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(
          entries[index].track,
          queue: queue,
          index: index,
          origin: 'cache',
        );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _setFilter(_CacheFilter filter) {
    if (_filter == filter) return;
    setState(() {
      _filter = filter;
      _selected.clear();
    });
  }

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      if (!_selecting) _selected.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _enterSelection(String id) {
    setState(() {
      _selecting = true;
      _selected.add(id);
    });
  }

  void _toggleSelectAll(List<CacheEntry> visible) {
    final visibleIds = visible.map((entry) => entry.id).toSet();
    setState(() {
      if (visibleIds.isNotEmpty && _selected.containsAll(visibleIds)) {
        _selected.removeAll(visibleIds);
      } else {
        _selected.addAll(visibleIds);
      }
    });
  }

  Future<void> _onEntryTap(CacheEntry entry, List<CacheEntry> visible) async {
    if (_selecting) {
      _toggleSelected(entry.id);
      return;
    }
    final index = visible.indexWhere((item) => item.id == entry.id);
    if (index >= 0) await _play(visible, index);
  }

  Future<void> _confirmClearAuto(CacheState cache) async {
    final downloadedCount = cache.downloadedCount;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空自动缓存？'),
        content: Text(
          downloadedCount > 0
              ? '会删掉本机自动缓存的 ${cache.autoCacheCount} 首歌'
                    '（约 ${formatCacheBytes(cache.autoCacheBytes)}）；'
                    '已下载保留的 $downloadedCount 首歌不会受影响，'
                    '之后联网听歌时会重新自动缓存。'
              : '会删掉本机自动缓存的 ${cache.autoCacheCount} 首歌'
                    '（约 ${formatCacheBytes(cache.autoCacheBytes)}）。'
                    '以后联网听歌时会重新自动缓存，收藏和歌单不受影响。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空缓存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ok = await ref
        .read(cacheControllerProvider.notifier)
        .clearAutoCache();
    if (!mounted) return;
    _toast(
      ok
          ? downloadedCount > 0
                ? '已清空自动缓存，保留 $downloadedCount 首已下载'
                : '已清空自动缓存'
          : '清空缓存失败，请稍后再试',
    );
  }

  Future<void> _deleteEntry(CacheEntry entry) async {
    if (entry.downloaded) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('删除已下载歌曲？'),
          content: Text(
            '会从本机删除《${entry.track.title}》的下载文件，'
            '清缓存也不会保留它了；需要时可以重新下载。',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await ref.read(cacheControllerProvider.notifier).remove(entry.id);
    if (!mounted) return;
    setState(() => _selected.remove(entry.id));
    _toast(
      entry.downloaded
          ? '已删除《${entry.track.title}》的下载'
          : '已删除「${entry.track.title}」的离线缓存',
    );
  }

  Future<void> _deleteAllDownloads(CacheState cache) async {
    final entries = cache.downloadedEntries.toList(growable: false);
    if (entries.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除全部已下载歌曲？'),
        content: Text(
          '会从本机删除全部 ${entries.length} 首已下载歌曲'
          '（约 ${formatCacheBytes(cache.downloadedBytes)}），'
          '自动缓存不受影响；需要时可以重新下载。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('全部删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(cacheControllerProvider.notifier).removeMany([
      for (final entry in entries) entry.id,
    ]);
    if (!mounted) return;
    setState(() => _selected.clear());
    _toast('已删除全部 ${entries.length} 首已下载歌曲');
  }

  Future<void> _deleteSelected(CacheState cache) async {
    final entries = <CacheEntry>[
      for (final id in _selected)
        if (cache.entries[id] != null) cache.entries[id]!,
    ];
    if (entries.isEmpty) return;
    final downloaded = entries.where((entry) => entry.downloaded).length;
    final autoCount = entries.length - downloaded;
    final title = downloaded > 0 && autoCount == 0
        ? '删除选中的 $downloaded 首已下载歌曲？'
        : downloaded == 0
        ? '删除选中的 $autoCount 首自动缓存？'
        : '删除选中的 ${entries.length} 首歌曲？';
    final content = downloaded > 0 && autoCount > 0
        ? '会从本机删除选中的 $downloaded 首已下载歌曲'
              '（清缓存也不会保留它们了）和 $autoCount 首自动缓存；'
              '需要时可以重新下载。'
        : downloaded > 0
        ? '会从本机删除选中的 $downloaded 首已下载歌曲，'
              '需要时可以重新下载。'
        : '会删除选中的 $autoCount 首自动缓存，以后联网听歌会重新缓存。';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(cacheControllerProvider.notifier).removeMany([
      for (final entry in entries) entry.id,
    ]);
    if (!mounted) return;
    setState(() {
      _selected.clear();
      _selecting = false;
    });
    final parts = <String>[];
    if (downloaded > 0) parts.add('$downloaded 首已下载');
    if (autoCount > 0) parts.add('$autoCount 首自动缓存');
    _toast('已删除${parts.join('和')}');
  }

  Future<void> _exportEntries(
    List<CacheEntry> entries, {
    bool exitSelection = false,
  }) async {
    if (entries.isEmpty) return;
    if (exitSelection && _selecting) {
      setState(() {
        _selecting = false;
        _selected.clear();
      });
    }
    await showAudioExportFlow(context, [
      for (final entry in entries) entry.track,
    ]);
  }

  Future<void> _showEntryMenu(CacheEntry entry) async {
    final action = await showKesongSheet<_EntryAction>(
      context: context,
      builder: (_) => _EntryActionSheet(entry: entry),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _EntryAction.export:
        await _exportEntries(<CacheEntry>[entry]);
      case _EntryAction.delete:
        await _deleteEntry(entry);
    }
  }

  Future<void> _showCacheLimitSheet(CacheState cache) async {
    final before = ref.read(cacheLimitBytesProvider);
    final picked = await showKesongSheet<int>(
      context: context,
      builder: (_) => _CacheLimitSheet(
        selectedBytes: before,
        autoCacheBytes: cache.autoCacheBytes,
      ),
    );
    if (!mounted || picked == null || picked == before) return;
    ref.read(appSettingsProvider.notifier).setCacheLimitBytes(picked);
    _toast(
      picked < cache.autoCacheBytes
          ? '自动缓存上限已调整为 ${formatCacheBytes(picked)}，超出部分会自动清理'
          : '自动缓存上限已调整为 ${formatCacheBytes(picked)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final cache = ref.watch(cacheControllerProvider);
    final queue = ref.watch(downloadQueueProvider);
    final limit = ref.watch(cacheLimitBytesProvider);
    final hasPlayer = ref.watch(
      playerControllerProvider.select((state) => state.hasTrack),
    );
    final visible = _entriesFor(cache);
    final visibleIds = visible.map((entry) => entry.id).toSet();
    final selectedVisible = _selected.intersection(visibleIds).length;
    final allSelected =
        visible.isNotEmpty && visibleIds.every(_selected.contains);
    // 队列里的任务由下载队列面板展示进度和重试；这里只列自动缓存/单曲下载。
    final queueIds = <String>{for (final job in queue.jobs) job.id};
    final active = cache.progress.entries
        .where((item) => item.value.isActive && !queueIds.contains(item.key))
        .toList();
    final failed = cache.progress.entries
        .where((item) => item.value.isError && !queueIds.contains(item.key))
        .toList();
    final hasAutoWork = cache.progress.entries.any(
      (item) => cache.entries[item.key]?.downloaded != true,
    );

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        ref,
        colors: colors,
        theme: theme,
        cache: cache,
        limitBytes: limit,
        visible: visible,
        selectedVisible: selectedVisible,
        allSelected: allSelected,
        queue: queue,
        active: active,
        failed: failed,
        hasAutoWork: hasAutoWork,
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
                  title: '下载与缓存',
                  subtitle: cache.ready
                      ? '已下载 ${cache.downloadedCount} 首 · '
                            '自动缓存 ${cache.autoCacheCount} 首'
                      : '正在核对本地缓存…',
                  trailing:
                      cache.ready &&
                          cache.available &&
                          !_selecting &&
                          (cache.autoCacheCount > 0 || hasAutoWork)
                      ? TextButton(
                          key: const Key('cache-clear-button'),
                          onPressed: () => _confirmClearAuto(cache),
                          child: const Text('清空缓存'),
                        )
                      : null,
                ),
              ),
              Expanded(
                child: !cache.ready
                    ? const _CacheSkeleton()
                    : !cache.available
                    ? KesongStateView(
                        icon: Icons.sd_storage_rounded,
                        mascot: KesongMascotPose.sleep,
                        title: '这台设备还没接入下载与缓存',
                        message: cache.error ?? '缓存内核没准备好，重新检查或重启 App 再试。',
                        actionLabel: '重新检查',
                        actionIcon: Icons.refresh_rounded,
                        onAction: () {
                          ref.invalidate(cacheControllerProvider);
                        },
                      )
                    : ListView(
                        padding: EdgeInsets.fromLTRB(
                          KesongGutter.page,
                          KesongSpace.md,
                          KesongGutter.page,
                          hasPlayer
                              ? (_selecting ? 286 : 214)
                              : (_selecting ? 148 : 120),
                        ),
                        children: <Widget>[
                          _StorageHero(cache: cache, limitBytes: limit),
                          const SizedBox(height: KesongSpace.sm),
                          _CacheLimitRow(
                            limitBytes: limit,
                            onTap: () => _showCacheLimitSheet(cache),
                          ),
                          if (cache.error != null) ...<Widget>[
                            const SizedBox(height: KesongSpace.sm),
                            _NoticeBar(
                              message: cache.error!,
                              icon: Icons.warning_amber_rounded,
                            ),
                          ],
                          if (queue.length > 0) ...<Widget>[
                            const SizedBox(height: KesongSpace.lg),
                            const DownloadQueuePanel(),
                          ],
                          if (active.isNotEmpty) ...<Widget>[
                            const SizedBox(height: KesongSpace.lg),
                            Text('正在下载与缓存', style: theme.textTheme.titleMedium),
                            const SizedBox(height: KesongSpace.xs),
                            for (final item in active)
                              _ProgressRow(
                                id: item.key,
                                progress: item.value,
                                title: _progressTitle(item.key, cache, queue),
                              ),
                          ],
                          if (failed.isNotEmpty) ...<Widget>[
                            const SizedBox(height: KesongSpace.lg),
                            Text('没能完成', style: theme.textTheme.titleMedium),
                            const SizedBox(height: KesongSpace.xs),
                            for (final item in failed)
                              _FailedRow(
                                title: _progressTitle(item.key, cache, queue),
                                progress: item.value,
                                onRetry:
                                    ref
                                        .read(cacheControllerProvider.notifier)
                                        .canRetryFailed(item.key)
                                    ? () => unawaited(
                                        ref
                                            .read(
                                              cacheControllerProvider.notifier,
                                            )
                                            .retryFailed(item.key),
                                      )
                                    : null,
                                onDismiss: () => ref
                                    .read(cacheControllerProvider.notifier)
                                    .dismissProgress(item.key),
                              ),
                          ],
                          const SizedBox(height: KesongSpace.lg),
                          _FilterTabs(
                            selected: _filter,
                            allCount: cache.count,
                            downloadedCount: cache.downloadedCount,
                            cachedCount: cache.autoCacheCount,
                            onSelect: _setFilter,
                          ),
                          const SizedBox(height: KesongSpace.xs),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 4),
                                  child: Text(
                                    switch (_filter) {
                                      _CacheFilter.all => '点歌即可离线播放',
                                      _CacheFilter.downloaded =>
                                        '清缓存也不会删，可随时导出',
                                      _CacheFilter.cached => '边听边自动缓存，超上限会淘汰',
                                    },
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.muted,
                                    ),
                                  ),
                                ),
                              ),
                              if (_filter == _CacheFilter.downloaded &&
                                  cache.downloadedCount > 0 &&
                                  !_selecting)
                                TextButton(
                                  key: const Key('cache-delete-all-downloads'),
                                  onPressed: () => _deleteAllDownloads(cache),
                                  style: TextButton.styleFrom(
                                    foregroundColor: colors.danger,
                                    minimumSize: const Size(
                                      KesongTouch.minTarget,
                                      KesongTouch.minTarget,
                                    ),
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                    ),
                                  ),
                                  child: const Text('全部删除'),
                                ),
                              TextButton(
                                key: const Key('cache-select-toggle'),
                                onPressed: !_selecting && visible.isEmpty
                                    ? null
                                    : _toggleSelecting,
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(
                                    KesongTouch.minTarget,
                                    KesongTouch.minTarget,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                ),
                                child: Text(_selecting ? '完成' : '多选'),
                              ),
                            ],
                          ),
                          const SizedBox(height: KesongSpace.xs),
                          if (visible.isEmpty)
                            KesongCard(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: KesongStateView(
                                compact: true,
                                icon: switch (_filter) {
                                  _CacheFilter.downloaded =>
                                    Icons.download_outlined,
                                  _CacheFilter.cached =>
                                    Icons.offline_pin_outlined,
                                  _CacheFilter.all =>
                                    Icons.cloud_download_outlined,
                                },
                                title: switch (_filter) {
                                  _CacheFilter.downloaded => '还没有下载歌曲',
                                  _CacheFilter.cached => '没有自动缓存',
                                  _CacheFilter.all => '还没有歌曲',
                                },
                                message: switch (_filter) {
                                  _CacheFilter.downloaded =>
                                    '在歌曲更多菜单点「下载」，或导出时也会自动保留一份；清缓存也不会删。',
                                  _CacheFilter.cached =>
                                    '播放歌曲时会在后台自动缓存到这里；已下载的歌曲不参与自动清理。',
                                  _CacheFilter.all =>
                                    '播放任意一首歌时会在后台自动缓存；想长期保留可以在歌曲更多菜单点「下载」。',
                                },
                              ),
                            )
                          else
                            Column(
                              children: <Widget>[
                                for (final entry in visible)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: _CachedRow(
                                      entry: entry,
                                      selecting: _selecting,
                                      selected: _selected.contains(entry.id),
                                      onTap: () => _onEntryTap(entry, visible),
                                      onLongPress: _selecting
                                          ? null
                                          : () => _enterSelection(entry.id),
                                      onMenu: _selecting
                                          ? null
                                          : () => _showEntryMenu(entry),
                                    ),
                                  ),
                              ],
                            ),
                          const SizedBox(height: KesongSpace.sm),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KesongSpace.xs,
                            ),
                            child: Text(
                              '超出自动缓存上限时只淘汰最久没听的非收藏自动缓存；已下载歌曲单独保留，不占上限。'
                              '点上方「自动缓存上限」可调整容量，点歌曲右侧「···」可导出或删除。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _selecting
          ? Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (hasPlayer)
                  const Padding(
                    padding: EdgeInsets.only(bottom: 6),
                    child: MiniPlayer(),
                  ),
                _SelectionBar(
                  selectedCount: selectedVisible,
                  allSelected: allSelected,
                  onToggleAll: visible.isEmpty
                      ? null
                      : () => _toggleSelectAll(visible),
                  onExport: selectedVisible == 0
                      ? null
                      : () => _exportEntries(<CacheEntry>[
                          for (final entry in visible)
                            if (_selected.contains(entry.id)) entry,
                        ], exitSelection: true),
                  onDelete: selectedVisible == 0
                      ? null
                      : () => _deleteSelected(cache),
                ),
              ],
            )
          : hasPlayer
          ? const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: MiniPlayer(),
              ),
            )
          : null,
    );
  }

  Widget _buildLandscape(
    BuildContext context,
    WidgetRef ref, {
    required KesongColors colors,
    required ThemeData theme,
    required CacheState cache,
    required int limitBytes,
    required List<CacheEntry> visible,
    required int selectedVisible,
    required bool allSelected,
    required DownloadQueueState queue,
    required List<MapEntry<String, CacheProgress>> active,
    required List<MapEntry<String, CacheProgress>> failed,
    required bool hasAutoWork,
  }) {
    final subtitle = cache.ready
        ? '已下载 ${cache.downloadedCount} 首 · 自动缓存 ${cache.autoCacheCount} 首'
        : '正在核对本地缓存…';

    final left = ListView(
      key: const ValueKey<String>('cache-landscape-summary'),
      padding: const EdgeInsets.only(bottom: 4),
      children: <Widget>[
        _StorageHero(cache: cache, limitBytes: limitBytes),
        const SizedBox(height: KesongSpace.xs),
        _CacheLimitRow(
          limitBytes: limitBytes,
          onTap: () => _showCacheLimitSheet(cache),
        ),
        if (cache.error != null) ...<Widget>[
          const SizedBox(height: KesongSpace.xs),
          _NoticeBar(message: cache.error!, icon: Icons.warning_amber_rounded),
        ],
        if (queue.length > 0) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          const DownloadQueuePanel(),
        ],
        if (active.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Text(
            '正在下载与缓存',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: KesongSpace.xxs),
          for (final item in active)
            _ProgressRow(
              id: item.key,
              progress: item.value,
              title: _progressTitle(item.key, cache, queue),
            ),
        ],
        if (failed.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Text(
            '没能完成',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: KesongSpace.xxs),
          for (final item in failed)
            _FailedRow(
              title: _progressTitle(item.key, cache, queue),
              progress: item.value,
              onRetry:
                  ref
                      .read(cacheControllerProvider.notifier)
                      .canRetryFailed(item.key)
                  ? () => unawaited(
                      ref
                          .read(cacheControllerProvider.notifier)
                          .retryFailed(item.key),
                    )
                  : null,
              onDismiss: () => ref
                  .read(cacheControllerProvider.notifier)
                  .dismissProgress(item.key),
            ),
        ],
      ],
    );

    Widget right;
    if (!cache.ready) {
      right = const _CacheSkeleton();
    } else if (!cache.available) {
      right = KesongLandscapeStatePane(
        child: KesongStateView(
          compact: true,
          icon: Icons.sd_storage_rounded,
          mascot: KesongMascotPose.sleep,
          title: '这台设备还没接入下载与缓存',
          message: cache.error ?? '缓存内核没准备好，重新检查或重启 App 再试。',
          actionLabel: '重新检查',
          actionIcon: Icons.refresh_rounded,
          onAction: () {
            ref.invalidate(cacheControllerProvider);
          },
        ),
      );
    } else {
      final hint = switch (_filter) {
        _CacheFilter.all => '点歌即可离线播放',
        _CacheFilter.downloaded => '清缓存也不会删，可随时导出',
        _CacheFilter.cached => '边听边自动缓存，超上限会淘汰',
      };
      final emptyState = switch (_filter) {
        _CacheFilter.downloaded => (
          Icons.download_outlined,
          '还没有下载歌曲',
          '在歌曲更多菜单点「下载」，或导出时也会自动保留一份；清缓存也不会删。',
        ),
        _CacheFilter.cached => (
          Icons.offline_pin_outlined,
          '没有自动缓存',
          '播放歌曲时会在后台自动缓存到这里；已下载的歌曲不参与自动清理。',
        ),
        _CacheFilter.all => (
          Icons.cloud_download_outlined,
          '还没有歌曲',
          '播放任意一首歌时会在后台自动缓存；想长期保留可以在歌曲更多菜单点「下载」。',
        ),
      };
      right = Column(
        children: <Widget>[
          _FilterTabs(
            selected: _filter,
            allCount: cache.count,
            downloadedCount: cache.downloadedCount,
            cachedCount: cache.autoCacheCount,
            onSelect: _setFilter,
          ),
          const SizedBox(height: KesongSpace.xxs),
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    fontSize: 11,
                  ),
                ),
              ),
              if (_filter == _CacheFilter.downloaded &&
                  cache.downloadedCount > 0 &&
                  !_selecting)
                TextButton(
                  key: const Key('cache-delete-all-downloads'),
                  onPressed: () => _deleteAllDownloads(cache),
                  style: TextButton.styleFrom(
                    foregroundColor: colors.danger,
                    minimumSize: const Size(
                      KesongTouch.minTarget,
                      KesongTouch.minTarget,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: const Text('全部删除'),
                ),
              TextButton(
                key: const Key('cache-select-toggle'),
                onPressed: !_selecting && visible.isEmpty
                    ? null
                    : _toggleSelecting,
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    KesongTouch.minTarget,
                    KesongTouch.minTarget,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: Text(_selecting ? '完成' : '多选'),
              ),
            ],
          ),
          Expanded(
            child: visible.isEmpty
                ? KesongLandscapeStatePane(
                    child: KesongStateView(
                      compact: true,
                      icon: emptyState.$1,
                      title: emptyState.$2,
                      message: emptyState.$3,
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey<String>('cache-landscape-list'),
                    padding: const EdgeInsets.only(bottom: 4),
                    itemCount: visible.length + 1,
                    itemBuilder: (context, index) {
                      if (index == visible.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: KesongSpace.xs),
                          child: Text(
                            '超出自动缓存上限时只淘汰最久没听的非收藏自动缓存；已下载歌曲单独保留，不占上限。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontSize: 10.5,
                              height: 1.45,
                            ),
                          ),
                        );
                      }
                      final entry = visible[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: _CachedRow(
                          entry: entry,
                          selecting: _selecting,
                          selected: _selected.contains(entry.id),
                          onTap: () => _onEntryTap(entry, visible),
                          onLongPress: _selecting
                              ? null
                              : () => _enterSelection(entry.id),
                          onMenu: _selecting
                              ? null
                              : () => _showEntryMenu(entry),
                        ),
                      );
                    },
                  ),
          ),
          if (_selecting)
            Padding(
              padding: const EdgeInsets.only(top: KesongSpace.xs),
              child: _SelectionBar(
                selectedCount: selectedVisible,
                allSelected: allSelected,
                onToggleAll: visible.isEmpty
                    ? null
                    : () => _toggleSelectAll(visible),
                onExport: selectedVisible == 0
                    ? null
                    : () => _exportEntries(<CacheEntry>[
                        for (final entry in visible)
                          if (_selected.contains(entry.id)) entry,
                      ], exitSelection: true),
                onDelete: selectedVisible == 0
                    ? null
                    : () => _deleteSelected(cache),
              ),
            ),
        ],
      );
    }

    return KesongLandscapeSecondaryPage(
      title: '下载与缓存',
      subtitle: subtitle,
      actions: <Widget>[
        if (cache.ready &&
            cache.available &&
            !_selecting &&
            (cache.autoCacheCount > 0 || hasAutoWork))
          KesongLandscapeActionPill(
            key: const Key('cache-clear-button'),
            label: '清空缓存',
            icon: Icons.cleaning_services_rounded,
            tone: KesongLandscapeActionTone.danger,
            onTap: () => _confirmClearAuto(cache),
          ),
      ],
      leftWidth: 246,
      left: left,
      child: right,
    );
  }

  static String _titleFromId(String id) {
    final colon = id.indexOf(':');
    return colon >= 0 && colon < id.length - 1 ? id.substring(colon + 1) : id;
  }
}

class _CacheLimitRow extends StatelessWidget {
  const _CacheLimitRow({required this.limitBytes, required this.onTap});

  final int limitBytes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final label = formatCacheBytes(limitBytes);
    return KesongPressable(
      key: const Key('cache-limit-row'),
      onTap: onTap,
      scale: 0.985,
      semanticLabel: '自动缓存上限，$label，点按调整',
      child: KesongCard(
        padding: const EdgeInsets.symmetric(
          horizontal: KesongSpace.md,
          vertical: 12,
        ),
        radius: KesongRadius.lg,
        shadow: false,
        child: Row(
          children: <Widget>[
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(KesongRadius.sm),
              ),
              child: Icon(
                Icons.tune_rounded,
                size: 18,
                color: colors.accentInk,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('自动缓存上限', style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    '点按调整容量，超出时先清最久没听的非收藏缓存',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: theme.textTheme.titleSmall?.copyWith(
                color: colors.accentInk,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 20, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class _CacheLimitSheet extends StatelessWidget {
  const _CacheLimitSheet({
    required this.selectedBytes,
    required this.autoCacheBytes,
  });

  final int selectedBytes;
  final int autoCacheBytes;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      key: const Key('cache-limit-sheet'),
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.sm,
        KesongSpace.xl,
        KesongSpace.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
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
            Text('自动缓存上限', style: theme.textTheme.titleLarge),
            const SizedBox(height: KesongSpace.xs),
            Text(
              '当前自动缓存 ${formatCacheBytes(autoCacheBytes)}。只限制边听边缓存的自动缓存，'
              '已下载歌曲不占上限也不会被清理；调低上限后，超出部分会从最久没听的非收藏缓存开始清理。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: KesongSpace.md),
            for (final bytes in kCacheLimitOptionsBytes) ...<Widget>[
              _CacheLimitOption(
                bytes: bytes,
                selected: bytes == selectedBytes,
                onTap: () => Navigator.of(context).pop(bytes),
              ),
              if (bytes != kCacheLimitOptionsBytes.last)
                const SizedBox(height: KesongSpace.xs),
            ],
          ],
        ),
      ),
    );
  }
}

class _CacheLimitOption extends StatelessWidget {
  const _CacheLimitOption({
    required this.bytes,
    required this.selected,
    required this.onTap,
  });

  final int bytes;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final gb = bytes ~/ (1024 * 1024 * 1024);
    final label = '$gb GB';
    return KesongPressable(
      key: ValueKey<String>('cache-limit-option-${gb}gb'),
      onTap: onTap,
      scale: 0.98,
      semanticLabel: '$label 自动缓存上限${selected ? '，当前选中' : ''}',
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surfaceSoft,
          borderRadius: BorderRadius.circular(KesongRadius.md),
          border: Border.all(
            color: selected
                ? colors.accentInk.withValues(alpha: 0.35)
                : colors.lineSoft,
          ),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Row(
                children: <Widget>[
                  Text(
                    label,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: selected ? colors.accentInk : colors.ink,
                    ),
                  ),
                  if (bytes == kDefaultCacheLimitBytes) ...<Widget>[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: colors.surfaceAt(0.72),
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                        border: Border.all(color: colors.lineSoft),
                      ),
                      child: Text(
                        '默认',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.muted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 21,
              color: selected ? colors.accentInk : colors.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _StorageHero extends StatelessWidget {
  const _StorageHero({required this.cache, required this.limitBytes});

  final CacheState cache;
  final int limitBytes;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final used = cache.autoCacheBytes;
    final fraction = limitBytes > 0
        ? (used / limitBytes).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final percent = (fraction * 100).round();
    final remaining = math.max(0, limitBytes - used);
    return Container(
      padding: const EdgeInsets.all(KesongSpace.lg),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(KesongRadius.xl),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            colors.accentSoft,
            colors.surfaceOver(colors.coolStart, 0.68),
          ],
        ),
        border: Border.all(color: colors.lineSoft),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              SizedBox(
                width: 82,
                height: 82,
                child: Stack(
                  alignment: Alignment.center,
                  children: <Widget>[
                    SizedBox.expand(
                      child: CircularProgressIndicator(
                        value: fraction,
                        strokeWidth: 7,
                        strokeCap: StrokeCap.round,
                        backgroundColor: colors.surfaceAt(0.72),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          colors.accentInk,
                        ),
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          '$percent%',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.accentInk,
                            fontFeatures: const <FontFeature>[
                              FontFeature.tabularFigures(),
                            ],
                          ),
                        ),
                        Text(
                          '自动缓存',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.muted,
                            fontSize: 10,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: KesongSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      formatCacheBytes(used),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '上限 ${formatCacheBytes(limitBytes)} · '
                      '还能再存 ${formatCacheBytes(remaining)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xs),
                    Text(
                      '超上限只清自动缓存，账号喜欢优先保留；已下载不参与淘汰。',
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
          const SizedBox(height: KesongSpace.sm),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              _Badge(
                icon: Icons.download_done_rounded,
                label: '已下载 ${cache.downloadedCount} 首',
                color: colors.accentInk,
              ),
              _Badge(
                icon: Icons.offline_pin_rounded,
                label: '已缓存 ${cache.autoCacheCount} 首',
                color: colors.coolInk,
              ),
              _Badge(
                icon: Icons.sd_storage_rounded,
                label: '总占用 ${formatCacheBytes(cache.totalBytes)}',
                color: colors.inkSoft,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.icon, required this.label, required this.color});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(
        color: colors.surfaceAt(0.78),
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _FilterTabs extends StatelessWidget {
  const _FilterTabs({
    required this.selected,
    required this.allCount,
    required this.downloadedCount,
    required this.cachedCount,
    required this.onSelect,
  });

  final _CacheFilter selected;
  final int allCount;
  final int downloadedCount;
  final int cachedCount;
  final ValueChanged<_CacheFilter> onSelect;

  int _countFor(_CacheFilter filter) => switch (filter) {
    _CacheFilter.all => allCount,
    _CacheFilter.downloaded => downloadedCount,
    _CacheFilter.cached => cachedCount,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Row(
      children: <Widget>[
        for (var i = 0; i < _CacheFilter.values.length; i++)
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(
                right: i == _CacheFilter.values.length - 1 ? 0 : KesongSpace.xs,
              ),
              child: Builder(
                builder: (context) {
                  final filter = _CacheFilter.values[i];
                  final active = filter == selected;
                  return KesongPressable(
                    key: Key('cache-filter-${filter.name}'),
                    onTap: () => onSelect(filter),
                    haptic: false,
                    scale: 0.96,
                    child: AnimatedContainer(
                      duration: KesongMotion.fast,
                      height: KesongTouch.minTarget,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: active ? colors.accentSoft : colors.surfaceSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                        border: Border.all(
                          color: active
                              ? colors.accent.withValues(alpha: 0.45)
                              : colors.lineSoft,
                        ),
                      ),
                      child: Text(
                        '${filter.label} ${_countFor(filter)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: active ? colors.accentInk : colors.inkSoft,
                          fontWeight: active
                              ? FontWeight.w700
                              : FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _ProgressRow extends StatelessWidget {
  const _ProgressRow({required this.id, required this.progress, this.title});
  final String id;
  final CacheProgress progress;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final queued = progress.state == 'queued';
    final fraction = progress.fraction;
    final detail = progress.total > 0
        ? '${formatCacheBytes(progress.received)} / ${formatCacheBytes(progress.total)}'
        : (queued ? '排队中，等前面的缓存完成' : '正在连接音源…');
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.xs),
      child: KesongCard(
        padding: const EdgeInsets.all(KesongSpace.sm),
        radius: KesongRadius.md,
        shadow: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  queued ? Icons.schedule_rounded : Icons.downloading_rounded,
                  size: 18,
                  color: colors.accentInk,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title ?? _cleanId(id),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Text(
                  fraction == null ? '' : '${(fraction * 100).round()}%',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(KesongRadius.pill),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 6,
                backgroundColor: colors.surfaceSoft,
                valueColor: AlwaysStoppedAnimation<Color>(colors.accent),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              detail,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }

  static String _cleanId(String id) {
    final colon = id.indexOf(':');
    return colon >= 0 && colon < id.length - 1 ? id.substring(colon + 1) : id;
  }
}

class _FailedRow extends StatelessWidget {
  const _FailedRow({
    required this.title,
    required this.progress,
    this.onRetry,
    required this.onDismiss,
  });
  final String title;
  final CacheProgress progress;
  final VoidCallback? onRetry;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.xs),
      child: KesongCard(
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.sm,
          10,
          KesongSpace.xs,
          10,
        ),
        radius: KesongRadius.md,
        shadow: false,
        child: Row(
          children: <Widget>[
            Icon(Icons.error_outline_rounded, size: 18, color: colors.danger),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    progress.message ?? '缓存失败，下次播放时会再试',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.danger,
                    ),
                  ),
                ],
              ),
            ),
            if (onRetry != null)
              IconButton(
                tooltip: '重试缓存',
                onPressed: onRetry,
                icon: Icon(
                  Icons.refresh_rounded,
                  size: 20,
                  color: colors.accentInk,
                ),
              ),
            IconButton(
              tooltip: '忽略这条失败记录',
              onPressed: onDismiss,
              icon: Icon(Icons.close_rounded, size: 19, color: colors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _NoticeBar extends StatelessWidget {
  const _NoticeBar({required this.message, required this.icon});
  final String message;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.sm,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.md),
      ),
      child: Row(
        children: <Widget>[
          Icon(icon, size: 18, color: colors.accentInk),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
        ],
      ),
    );
  }
}

class _CachedRow extends StatelessWidget {
  const _CachedRow({
    required this.entry,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onMenu,
    this.onLongPress,
  });

  final CacheEntry entry;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final track = entry.track;
    final downloaded = entry.downloaded;
    return KesongCard(
      padding: const EdgeInsets.fromLTRB(8, 9, 4, 9),
      radius: KesongRadius.md,
      shadow: false,
      child: Row(
        children: <Widget>[
          Expanded(
            child: KesongPressable(
              key: Key('cache-entry-${entry.id}'),
              haptic: false,
              scale: 0.99,
              onTap: onTap,
              onLongPress: onLongPress,
              semanticLabel: '${track.title}，${downloaded ? '已下载' : '自动缓存'}',
              child: Row(
                children: <Widget>[
                  if (selecting) ...<Widget>[
                    const SizedBox(width: 4),
                    Icon(
                      selected
                          ? Icons.check_circle_rounded
                          : Icons.radio_button_unchecked_rounded,
                      size: 22,
                      color: selected ? colors.accentInk : colors.muted,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Stack(
                    clipBehavior: Clip.none,
                    children: <Widget>[
                      KesongCoverArt(
                        cover: track.cover,
                        localPath: entry.coverPath,
                        size: 50,
                        radius: 13,
                      ),
                      Positioned(
                        right: -3,
                        bottom: -3,
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: downloaded
                                ? colors.accentInk
                                : colors.coolInk,
                            shape: BoxShape.circle,
                            border: Border.all(color: colors.surface, width: 2),
                          ),
                          child: Icon(
                            downloaded
                                ? Icons.download_done_rounded
                                : Icons.offline_pin_rounded,
                            size: 12,
                            color: colors.onAccent,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: <Widget>[
                            if (downloaded)
                              _MiniTag(
                                icon: Icons.download_done_rounded,
                                label: '已下载',
                                color: colors.accentInk,
                                background: colors.accentSoft,
                              ),
                            _MiniTag(
                              icon: Icons.high_quality_rounded,
                              label: entry.qualityLabel,
                              color: colors.coolInk,
                              background: colors.coolStart.withValues(
                                alpha: 0.45,
                              ),
                            ),
                            _MiniTag(
                              icon: Icons.sd_storage_rounded,
                              label: formatCacheBytes(entry.size),
                              color: colors.inkSoft,
                              background: colors.surfaceSoft,
                            ),
                            if ((entry.lrc ?? '').isNotEmpty)
                              _MiniTag(
                                icon: Icons.lyrics_rounded,
                                label: '离线歌词',
                                color: colors.accentInk,
                                background: colors.accentSoft,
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
          if (!selecting)
            Tooltip(
              message: '更多',
              child: Semantics(
                button: true,
                label: '${track.title}更多操作',
                child: KesongPressable(
                  key: Key('cache-entry-menu-${entry.id}'),
                  haptic: false,
                  scale: 0.9,
                  onTap: onMenu,
                  child: SizedBox(
                    width: 40,
                    height: 44,
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: 21,
                      color: colors.muted,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.selectedCount,
    required this.allSelected,
    required this.onToggleAll,
    required this.onExport,
    required this.onDelete,
  });

  final int selectedCount;
  final bool allSelected;
  final VoidCallback? onToggleAll;
  final VoidCallback? onExport;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Container(
      decoration: BoxDecoration(
        color: colors.surfaceSolid,
        border: Border(top: BorderSide(color: colors.lineSoft, width: 1)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 18,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            KesongSpace.md,
            KesongSpace.xs,
            KesongSpace.md,
            KesongSpace.xs,
          ),
          child: Row(
            children: <Widget>[
              // 窄屏大字体时计数可省略，避免把右侧操作挤出屏幕。
              Expanded(
                child: Text(
                  '已选 $selectedCount 首',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: KesongSpace.xs),
              TextButton(
                key: const Key('cache-select-all'),
                onPressed: onToggleAll,
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    KesongTouch.minTarget,
                    KesongTouch.minTarget,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
                child: Text(allSelected ? '取消全选' : '全选'),
              ),
              const SizedBox(width: 4),
              _BarAction(
                actionKey: const Key('cache-selection-export'),
                icon: Icons.file_upload_outlined,
                label: '导出',
                enabled: onExport != null,
                onTap: onExport,
              ),
              const SizedBox(width: 8),
              _BarAction(
                actionKey: const Key('cache-selection-delete'),
                icon: Icons.delete_outline_rounded,
                label: '删除',
                enabled: onDelete != null,
                onTap: onDelete,
                danger: true,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BarAction extends StatelessWidget {
  const _BarAction({
    required this.actionKey,
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.danger = false,
  });

  final Key actionKey;
  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final ink = !enabled
        ? colors.muted.withValues(alpha: 0.5)
        : danger
        ? colors.danger
        : colors.accentInk;
    final background = !enabled
        ? colors.surfaceSoft
        : danger
        ? colors.danger.withValues(alpha: 0.1)
        : colors.accentSoft;
    return KesongPressable(
      key: actionKey,
      onTap: enabled ? onTap : null,
      haptic: false,
      scale: 0.95,
      semanticLabel: label,
      child: Container(
        height: KesongTouch.minTarget,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(KesongRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 17, color: ink),
            const SizedBox(width: 5),
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                color: ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EntryActionSheet extends StatelessWidget {
  const _EntryActionSheet({required this.entry});

  final CacheEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final track = entry.track;
    return Padding(
      key: const Key('cache-entry-action-sheet'),
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.sm,
        KesongSpace.xl,
        KesongSpace.md,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 38,
              height: 4.5,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
            ),
            const SizedBox(height: KesongSpace.md),
            Row(
              children: <Widget>[
                KesongCoverArt(
                  cover: track.cover,
                  localPath: entry.coverPath,
                  size: 44,
                  radius: 12,
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${track.artist} · ${entry.qualityLabel} · '
                        '${formatCacheBytes(entry.size)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: KesongSpace.lg),
            _MenuActionTile(
              actionKey: const Key('cache-entry-export-action'),
              icon: Icons.file_upload_outlined,
              label: '导出歌曲',
              subtitle: '保留原始音频，可保存到本地或分享',
              onTap: () => Navigator.of(context).pop(_EntryAction.export),
            ),
            const SizedBox(height: KesongSpace.xs),
            _MenuActionTile(
              actionKey: const Key('cache-entry-delete-action'),
              icon: Icons.delete_outline_rounded,
              label: entry.downloaded ? '删除下载' : '删除自动缓存',
              subtitle: entry.downloaded
                  ? '从本机删除已下载文件，需要时可以重新下载'
                  : '下次联网听歌时会重新自动缓存',
              danger: true,
              onTap: () => Navigator.of(context).pop(_EntryAction.delete),
            ),
          ],
        ),
      ),
    );
  }
}

class _MenuActionTile extends StatelessWidget {
  const _MenuActionTile({
    required this.actionKey,
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.onTap,
    this.danger = false,
  });

  final Key actionKey;
  final IconData icon;
  final String label;
  final String subtitle;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final ink = danger ? colors.danger : colors.ink;
    return KesongPressable(
      key: actionKey,
      onTap: onTap,
      haptic: false,
      scale: 0.98,
      semanticLabel: label,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: danger
              ? colors.danger.withValues(alpha: 0.08)
              : colors.surfaceSoft,
          borderRadius: BorderRadius.circular(KesongRadius.md),
          border: Border.all(
            color: danger
                ? colors.danger.withValues(alpha: 0.2)
                : colors.lineSoft,
          ),
        ),
        child: Row(
          children: <Widget>[
            Icon(icon, size: 21, color: ink),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    label,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: ink,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  const _MiniTag({
    required this.icon,
    required this.label,
    required this.color,
    required this.background,
  });

  final IconData icon;
  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 3),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// 缓存索引核对期间的骨架屏：顶部容量概览 + 筛选条 + 歌曲占位。
class _CacheSkeleton extends StatelessWidget {
  const _CacheSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const ValueKey<String>('cache-loading-skeleton'),
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(
        KesongGutter.page,
        KesongSpace.md,
        KesongGutter.page,
        KesongSpace.xxl,
      ),
      children: <Widget>[
        const KesongSkeleton(height: 166, radius: KesongRadius.xl),
        const SizedBox(height: KesongSpace.lg),
        Row(
          children: <Widget>[
            for (var i = 0; i < 3; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: KesongSpace.xs),
              const Expanded(
                child: KesongSkeleton(
                  height: KesongTouch.minTarget,
                  radius: KesongRadius.pill,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: KesongSpace.md),
        for (var i = 0; i < 5; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: KesongCard(
              padding: const EdgeInsets.fromLTRB(8, 9, 4, 9),
              radius: KesongRadius.md,
              shadow: false,
              child: Row(
                children: <Widget>[
                  const KesongSkeleton(width: 50, height: 50, radius: 13),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: const <Widget>[
                        KesongSkeleton(width: 132, height: 14),
                        SizedBox(height: 6),
                        KesongSkeleton(width: 84, height: 11),
                      ],
                    ),
                  ),
                  const SizedBox(width: KesongSpace.xs),
                  const KesongSkeleton(width: 44, height: 44, radius: 22),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
