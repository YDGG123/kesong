import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/artifacts/artifact_downloader.dart';
import '../models/plugin_manifest.dart';
import 'plugin_channel_config.dart';
import 'plugin_manager.dart';
import 'plugin_source_index.dart';

/// 来自插件源的可用更新候选。
class PluginSourceUpdateCandidate {
  const PluginSourceUpdateCandidate({
    required this.config,
    required this.entry,
    required this.pluginName,
    required this.installedVersion,
  });

  final PluginSourceConfig config;
  final PluginSourceEntry entry;
  final String pluginName;
  final String installedVersion;
}

@immutable
class PluginSourcesState {
  const PluginSourcesState({
    this.bootstrapped = false,
    this.sources = const <PluginSourceConfig>[],
    this.indexes = const <String, PluginSourceIndex>{},
    this.refreshing = const <String>{},
  });

  final bool bootstrapped;
  final List<PluginSourceConfig> sources;
  final Map<String, PluginSourceIndex> indexes;
  final Set<String> refreshing;

  PluginSourceConfig? configFor(String url) {
    for (final source in sources) {
      if (source.url == url) return source;
    }
    return null;
  }

  PluginSourceIndex? indexFor(String url) => indexes[url];

  /// 汇总各插件源里版本高于已安装版本的条目（同 id 取最高版本，平手先到先得）。
  List<PluginSourceUpdateCandidate> availableUpdates(
    List<PluginEntryState> entries,
  ) {
    final installed = <String, PluginEntryState>{
      for (final entry in entries) entry.id: entry,
    };
    final byId = <String, PluginSourceUpdateCandidate>{};
    for (final config in sources) {
      if (isStaleOfficialPluginSourceForCurrentChannel(config.url)) continue;
      final index = indexes[config.url];
      if (index == null) continue;
      for (final entry in index.plugins.values) {
        final current = installed[entry.id];
        if (current == null) continue;
        if (comparePluginVersions(entry.version, current.record.version) <= 0) {
          continue;
        }
        final existing = byId[entry.id];
        if (existing == null ||
            comparePluginVersions(entry.version, existing.entry.version) > 0) {
          byId[entry.id] = PluginSourceUpdateCandidate(
            config: config,
            entry: entry,
            pluginName: current.name,
            installedVersion: current.record.version,
          );
        }
      }
    }
    final list = byId.values.toList()
      ..sort((a, b) => a.pluginName.compareTo(b.pluginName));
    return list;
  }
}

/// 插件源管理：加载配置与缓存索引、添加/移除源、30 分钟自动刷新、手动刷新。
class PluginSourcesNotifier extends Notifier<PluginSourcesState> {
  static const Duration autoRefreshInterval = Duration(minutes: 30);
  static const int maxIndexBytes = 512 * 1024;

  bool _bootstrapped = false;

  PluginSourceStore get _store => ref.read(pluginSourceStoreProvider);
  int get _now => ref.read(pluginClockProvider)();

  @override
  PluginSourcesState build() => const PluginSourcesState();

  Future<void> bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    var sources = await _store.load();
    final defaultUrl = ref.read(defaultOfficialPluginSourceUrlProvider);
    if (defaultUrl != null) {
      // 升级覆盖安装 / 切换正式与开发渠道时，清掉旧渠道残留的官方源，
      // 只保留当前渠道官方源和用户自己添加的其他插件源。
      final cleaned = sources
          .where(
            (source) => !isStaleOfficialPluginSource(source.url, defaultUrl),
          )
          .toList();
      var changed = cleaned.length != sources.length;
      if (!cleaned.any((source) => source.url == defaultUrl)) {
        cleaned.add(
          PluginSourceConfig(
            url: defaultUrl,
            name: kDefaultOfficialPluginSourceName,
            addedAt: _now,
          ),
        );
        changed = true;
      }
      if (changed) {
        sources = cleaned;
        try {
          await _store.save(sources);
        } catch (_) {
          // 旧渠道源清理写盘失败不阻塞启动，内存状态仍按当前渠道过滤。
        }
      } else {
        sources = cleaned;
      }
    }
    final indexes = await _store.loadIndexes();
    final validUrls = sources.map((s) => s.url).toSet();
    final hadStaleIndex = indexes.keys.any((url) => !validUrls.contains(url));
    indexes.removeWhere((url, _) => !validUrls.contains(url));
    if (hadStaleIndex) {
      try {
        await _store.saveIndexes(indexes);
      } catch (_) {
        // 索引缓存清理失败不影响当前内存状态。
      }
    }
    state = PluginSourcesState(
      bootstrapped: true,
      sources: List<PluginSourceConfig>.unmodifiable(sources),
      indexes: Map<String, PluginSourceIndex>.unmodifiable(indexes),
    );
  }

  /// 进入插件页时调用：只刷新从未拉取或距上次尝试超过 30 分钟的源。
  Future<void> autoRefresh() async {
    await bootstrap();
    final now = _now;
    final stale = <String>[
      for (final source in state.sources)
        if (source.lastFetchedAt == null ||
            now - source.lastFetchedAt! >= autoRefreshInterval.inMilliseconds)
          source.url,
    ];
    for (final url in stale) {
      await refresh(url);
    }
  }

  Future<void> refreshAll() async {
    await bootstrap();
    for (final url in state.sources.map((s) => s.url).toList()) {
      await refresh(url);
    }
  }

  /// 拉取并校验一个插件源；返回错误消息（成功为 null）。不抛网络/格式异常。
  Future<String?> refresh(String url, {bool silent = false}) async {
    if (state.refreshing.contains(url)) return null;
    state = PluginSourcesState(
      bootstrapped: state.bootstrapped,
      sources: state.sources,
      indexes: state.indexes,
      refreshing: Set<String>.unmodifiable(<String>{...state.refreshing, url}),
    );
    String? error;
    PluginSourceIndex? index;
    try {
      final uri = parsePluginSourceUrl(url);
      final downloader = ref.read(pluginArtifactDownloaderProvider);
      final text = await downloader.fetchText(
        uri,
        maxBytes: maxIndexBytes,
        allowUri: (u) => u.scheme == 'https' && u.host.isNotEmpty,
      );
      index = parsePluginSourceIndex(text, sourceUrl: url);
    } on PluginSourceException catch (e) {
      error = e.message;
    } on ArtifactDownloadException catch (e) {
      error = e.message;
    } catch (_) {
      error = '刷新插件源失败，请稍后重试';
    }
    final fetchedAt = _now;
    final sources = await _store.markFetch(
      url,
      sourceName: index?.name,
      fetchedAt: fetchedAt,
      error: error,
    );
    final indexes = <String, PluginSourceIndex>{...state.indexes};
    if (index != null) {
      indexes[url] = index;
      await _store.saveIndexes(indexes);
    }
    state = PluginSourcesState(
      bootstrapped: state.bootstrapped,
      sources: List<PluginSourceConfig>.unmodifiable(sources),
      indexes: Map<String, PluginSourceIndex>.unmodifiable(indexes),
      refreshing: Set<String>.unmodifiable(
        state.refreshing.where((item) => item != url).toSet(),
      ),
    );
    return error;
  }

  /// 添加插件源并立即拉取一次；地址不合法/重复/属于另一渠道官方源时抛 [PluginSourceException]。
  Future<String?> addSource(String rawUrl) async {
    await bootstrap();
    final normalized = parsePluginSourceUrl(rawUrl).toString();
    if (isStaleOfficialPluginSourceForCurrentChannel(normalized)) {
      throw const PluginSourceException('当前版本不能使用其他通道的官方插件源');
    }
    final next = await _store.add(normalized);
    state = PluginSourcesState(
      bootstrapped: state.bootstrapped,
      sources: List<PluginSourceConfig>.unmodifiable(next),
      indexes: state.indexes,
      refreshing: state.refreshing,
    );
    return refresh(next.last.url);
  }

  Future<void> removeSource(String url) async {
    await bootstrap();
    if (url == ref.read(defaultOfficialPluginSourceUrlProvider)) return;
    final next = await _store.remove(url);
    final indexes = <String, PluginSourceIndex>{...state.indexes}..remove(url);
    await _store.saveIndexes(indexes);
    state = PluginSourcesState(
      bootstrapped: state.bootstrapped,
      sources: List<PluginSourceConfig>.unmodifiable(next),
      indexes: Map<String, PluginSourceIndex>.unmodifiable(indexes),
      refreshing: Set<String>.unmodifiable(
        state.refreshing.where((item) => item != url).toSet(),
      ),
    );
  }
}

final pluginSourcesProvider =
    NotifierProvider<PluginSourcesNotifier, PluginSourcesState>(
      PluginSourcesNotifier.new,
    );
