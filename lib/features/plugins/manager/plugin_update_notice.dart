import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/key_value_store.dart';
import '../../update/update_controller.dart';
import 'plugin_manager.dart';
import 'plugin_source_index.dart';
import 'plugin_sources.dart';

/// 插件更新提醒的本地元信息键：上次检查时间、已忽略的插件版本集合。
const String kPluginUpdateNoticeMetaKey = 'kesong.plugins.update_notice.v1';

/// 当前所有插件源里可更新的插件（同一插件取最高版本）。
final pluginAvailableUpdatesProvider =
    Provider<List<PluginSourceUpdateCandidate>>((ref) {
      final entries = ref.watch(pluginManagerProvider).entries;
      final sources = ref.watch(pluginSourcesProvider);
      return sources.availableUpdates(entries);
    });

/// 用插件 id + 新版本拼出提醒标识，版本集合变化后会重新提示。
String pluginNoticeUpdatesKey(List<PluginSourceUpdateCandidate> updates) {
  final parts = <String>[
    for (final item in updates) '${item.entry.id}@${item.entry.version}',
  ]..sort();
  return parts.join(',');
}

@immutable
class PluginUpdateNoticeState {
  const PluginUpdateNoticeState({
    this.bootstrapped = false,
    this.lastCheckedAt,
    this.dismissedKey,
  });

  final bool bootstrapped;
  final int? lastCheckedAt;
  final String? dismissedKey;

  PluginUpdateNoticeState copyWith({
    bool? bootstrapped,
    int? lastCheckedAt,
    String? dismissedKey,
  }) {
    return PluginUpdateNoticeState(
      bootstrapped: bootstrapped ?? this.bootstrapped,
      lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
      dismissedKey: dismissedKey ?? this.dismissedKey,
    );
  }
}

/// 启动/回前台时的插件更新检查，行为对齐 App 本体自动检查：
/// 按渠道间隔节流（开发 30 分钟、正式 12 小时），冷启动有未处理提醒时补查一次；
/// 失败静默；忽略某个版本集合后不再显示，直到有新版本出现。
class PluginUpdateNoticeController extends Notifier<PluginUpdateNoticeState> {
  bool _bootstrapped = false;
  bool _inFlight = false;

  @override
  PluginUpdateNoticeState build() => const PluginUpdateNoticeState();

  KeyValueStore get _store => ref.read(keyValueStoreProvider);

  Future<void> bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    int? lastCheckedAt;
    String? dismissedKey;
    try {
      final raw = await _store.getString(kPluginUpdateNoticeMetaKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final last = decoded['lastCheckedAt'];
          if (last is num && last >= 0) lastCheckedAt = last.round();
          final key = decoded['dismissedKey'];
          if (key is String && key.trim().isNotEmpty) {
            dismissedKey = key.trim();
          }
        }
      }
    } catch (_) {}
    if (!ref.mounted) return;
    state = PluginUpdateNoticeState(
      bootstrapped: true,
      lastCheckedAt: lastCheckedAt,
      dismissedKey: dismissedKey,
    );
  }

  Future<void> _save() async {
    try {
      await _store.setString(
        kPluginUpdateNoticeMetaKey,
        jsonEncode(<String, Object?>{
          'lastCheckedAt': ?state.lastCheckedAt,
          'dismissedKey': ?state.dismissedKey,
        }),
      );
    } catch (_) {}
  }

  Future<void> autoCheckIfDue({bool coldStart = false}) async {
    if (!ref.read(updateAutoCheckEnabledProvider)) return;
    if (_inFlight) return;
    await bootstrap();
    if (!ref.mounted || _inFlight) return;
    await ref.read(pluginManagerProvider.notifier).bootstrap();
    await ref.read(pluginSourcesProvider.notifier).bootstrap();
    if (!ref.mounted || _inFlight) return;

    final nowMs = ref.read(pluginClockProvider)();
    final intervalMs = ref.read(updateAutoCheckIntervalProvider).inMilliseconds;
    final last = state.lastCheckedAt;
    final elapsedEnough = last == null || nowMs - last >= intervalMs;
    final pendingUpdates = ref.read(pluginAvailableUpdatesProvider);
    final pendingKey = pendingUpdates.isEmpty
        ? ''
        : pluginNoticeUpdatesKey(pendingUpdates);
    final hasPending =
        pendingKey.isNotEmpty && pendingKey != state.dismissedKey;
    if (!elapsedEnough && !(coldStart && hasPending)) return;

    _inFlight = true;
    try {
      try {
        await ref.read(pluginSourcesProvider.notifier).refreshAll();
      } catch (_) {
        // 刷新失败保持旧索引与旧提醒，不打断用户。
      }
      if (!ref.mounted) return;
      state = state.copyWith(
        bootstrapped: true,
        lastCheckedAt: ref.read(pluginClockProvider)(),
      );
      await _save();
    } finally {
      _inFlight = false;
    }
  }

  /// 忽略当前可更新的插件版本集合；出现更高版本后会重新提示。
  Future<void> dismiss() async {
    await bootstrap();
    if (!ref.mounted) return;
    final updates = ref.read(pluginAvailableUpdatesProvider);
    if (updates.isEmpty) return;
    final key = pluginNoticeUpdatesKey(updates);
    if (state.dismissedKey == key) return;
    state = state.copyWith(dismissedKey: key);
    await _save();
  }
}

final pluginUpdateNoticeControllerProvider =
    NotifierProvider<PluginUpdateNoticeController, PluginUpdateNoticeState>(
      PluginUpdateNoticeController.new,
    );

/// 当前应该展示的插件更新提醒（已忽略的版本集合返回空）。
final pluginUpdateNoticeProvider = Provider<List<PluginSourceUpdateCandidate>>((
  ref,
) {
  final updates = ref.watch(pluginAvailableUpdatesProvider);
  if (updates.isEmpty) return const <PluginSourceUpdateCandidate>[];
  final dismissedKey = ref.watch(
    pluginUpdateNoticeControllerProvider.select((state) => state.dismissedKey),
  );
  if (dismissedKey != null && dismissedKey == pluginNoticeUpdatesKey(updates)) {
    return const <PluginSourceUpdateCandidate>[];
  }
  return updates;
});
