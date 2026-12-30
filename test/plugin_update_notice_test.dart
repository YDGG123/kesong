import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/plugins/manager/plugin_channel_config.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart';
import 'package:kesong/features/plugins/manager/plugin_sources.dart';
import 'package:kesong/features/plugins/manager/plugin_update_notice.dart';
import 'package:kesong/features/update/update_config.dart';
import 'package:kesong/features/update/update_controller.dart';

class _FakeSourcesNotifier extends PluginSourcesNotifier {
  int refreshCalls = 0;
  bool failRefresh = false;

  @override
  PluginSourcesState build() => const PluginSourcesState(bootstrapped: true);

  @override
  Future<void> bootstrap() async {}

  @override
  Future<void> refreshAll() async {
    refreshCalls += 1;
    if (failRefresh) throw StateError('network down');
  }
}

class _FakeManagerNotifier extends PluginManagerNotifier {
  @override
  PluginManagerState build() => const PluginManagerState(bootstrapped: true);

  @override
  Future<void> bootstrap() async {}
}

class _UpdatesNotifier extends Notifier<List<PluginSourceUpdateCandidate>> {
  @override
  List<PluginSourceUpdateCandidate> build() =>
      const <PluginSourceUpdateCandidate>[];

  void set(List<PluginSourceUpdateCandidate> value) => state = value;
}

final _testUpdatesProvider =
    NotifierProvider<_UpdatesNotifier, List<PluginSourceUpdateCandidate>>(
      _UpdatesNotifier.new,
    );

PluginSourceUpdateCandidate _candidate(
  String version, {
  String id = 'kesong-kugou',
  String name = '酷狗音乐',
}) {
  return PluginSourceUpdateCandidate(
    config: const PluginSourceConfig(
      url: 'https://example.com/official/index.json',
      name: '官方源',
      addedAt: 1,
    ),
    entry: PluginSourceEntry(
      id: id,
      version: version,
      url: 'https://example.com/$id-$version.mplugin',
      sha256: 'a' * 64,
    ),
    pluginName: name,
    installedVersion: '1.0.6',
  );
}

void main() {
  group('默认官方插件源按渠道配置', () {
    test('测试构建走正式通道配置，名称与地址一致', () {
      final kv = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(kv)],
      );
      addTearDown(container.dispose);
      expect(
        kDefaultOfficialPluginSourceUrl,
        kIsDevUpdateChannel
            ? kDevPluginSourceIndexUrl
            : kReleasePluginSourceIndexUrl,
      );
      expect(
        container.read(defaultOfficialPluginSourceUrlProvider),
        kDefaultOfficialPluginSourceUrl,
      );
      expect(
        kDefaultOfficialPluginSourceName,
        kIsDevUpdateChannel ? '可颂音乐官方插件（开发版）' : '可颂音乐官方插件',
      );
    });
  });

  group('插件启动更新检查', () {
    late MemoryKeyValueStore kv;
    late int now;
    late List<PluginSourceUpdateCandidate> updates;
    late _FakeSourcesNotifier sources;
    late ProviderContainer container;

    ProviderContainer build({
      bool enabled = true,
      Duration interval = const Duration(hours: 12),
    }) {
      final c = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          pluginClockProvider.overrideWithValue(() => now),
          updateAutoCheckEnabledProvider.overrideWithValue(enabled),
          updateAutoCheckIntervalProvider.overrideWithValue(interval),
          pluginManagerProvider.overrideWith(_FakeManagerNotifier.new),
          pluginSourcesProvider.overrideWith(_FakeSourcesNotifier.new),
          pluginAvailableUpdatesProvider.overrideWith(
            (ref) => ref.watch(_testUpdatesProvider),
          ),
        ],
      );
      c.listen(pluginUpdateNoticeControllerProvider, (_, _) {});
      c.listen(pluginAvailableUpdatesProvider, (_, _) {});
      c.read(_testUpdatesProvider.notifier).set(updates);
      return c;
    }

    setUp(() {
      kv = MemoryKeyValueStore();
      now = 1000000;
      updates = <PluginSourceUpdateCandidate>[];
      container = build();
      sources = container.read(
        pluginSourcesProvider.notifier,
      ) as _FakeSourcesNotifier;
    });

    tearDown(() => container.dispose());

    void setUpdates(List<PluginSourceUpdateCandidate> value) {
      updates = value;
      container.read(_testUpdatesProvider.notifier).set(value);
    }

    test('首次到点启动检查会刷新插件源并记录检查时间；未到期不重复请求', () async {
      final ctrl = container.read(
        pluginUpdateNoticeControllerProvider.notifier,
      );
      await ctrl.autoCheckIfDue(coldStart: true);
      expect(sources.refreshCalls, 1);
      expect(
        container.read(pluginUpdateNoticeControllerProvider).lastCheckedAt,
        now,
      );
      expect(kv.values[kPluginUpdateNoticeMetaKey], contains('lastCheckedAt'));

      now += 10 * 60 * 1000;
      await ctrl.autoCheckIfDue();
      expect(sources.refreshCalls, 1, reason: '正式间隔 12 小时内不重复请求');

      now += 12 * 60 * 60 * 1000;
      await ctrl.autoCheckIfDue();
      expect(sources.refreshCalls, 2);
    });

    test('冷启动有未处理更新时即使未到间隔也会补查一次', () async {
      final ctrl = container.read(
        pluginUpdateNoticeControllerProvider.notifier,
      );
      await ctrl.autoCheckIfDue(coldStart: true);
      expect(sources.refreshCalls, 1);

      setUpdates(<PluginSourceUpdateCandidate>[_candidate('1.0.7')]);
      now += 60 * 1000;
      await ctrl.autoCheckIfDue(coldStart: false);
      expect(sources.refreshCalls, 1);

      await ctrl.autoCheckIfDue(coldStart: true);
      expect(sources.refreshCalls, 2, reason: '冷启动有未处理提醒时忽略节流补查');
      expect(container.read(pluginUpdateNoticeProvider), hasLength(1));
    });

    test('关闭自动检查时不请求插件源', () async {
      container.dispose();
      container = build(enabled: false);
      sources = container.read(
        pluginSourcesProvider.notifier,
      ) as _FakeSourcesNotifier;
      await container
          .read(pluginUpdateNoticeControllerProvider.notifier)
          .autoCheckIfDue(coldStart: true);
      expect(sources.refreshCalls, 0);
    });

    test('刷新失败静默并照常记录检查时间，已有盘内更新仍可提示', () async {
      setUpdates(<PluginSourceUpdateCandidate>[_candidate('1.0.7')]);
      sources.failRefresh = true;
      final ctrl = container.read(
        pluginUpdateNoticeControllerProvider.notifier,
      );
      await ctrl.autoCheckIfDue(coldStart: true);
      expect(sources.refreshCalls, 1);
      expect(
        container.read(pluginUpdateNoticeControllerProvider).lastCheckedAt,
        now,
      );
      expect(container.read(pluginUpdateNoticeProvider), hasLength(1));
    });

    test('忽略当前版本集合后不再提示，出现更高版本会重新提示并跨重启保留忽略', () async {
      setUpdates(<PluginSourceUpdateCandidate>[
        _candidate('1.0.7'),
        _candidate('1.0.7', id: 'kesong-qq', name: 'QQ 音乐'),
      ]);
      final ctrl = container.read(
        pluginUpdateNoticeControllerProvider.notifier,
      );
      expect(container.read(pluginUpdateNoticeProvider), hasLength(2));
      await ctrl.dismiss();
      expect(container.read(pluginUpdateNoticeProvider), isEmpty);
      expect(
        container.read(pluginUpdateNoticeControllerProvider).dismissedKey,
        'kesong-kugou@1.0.7,kesong-qq@1.0.7',
      );

      // 重启：新的容器使用同一份 KV，仍应保持忽略。
      container.dispose();
      container = build();
      await container
          .read(pluginUpdateNoticeControllerProvider.notifier)
          .bootstrap();
      expect(container.read(pluginUpdateNoticeProvider), isEmpty);

      // 出现新版本：忽略标识变化，重新提示。
      updates = <PluginSourceUpdateCandidate>[_candidate('1.0.8')];
      final newer = build();
      addTearDown(newer.dispose);
      await newer
          .read(pluginUpdateNoticeControllerProvider.notifier)
          .bootstrap();
      expect(newer.read(pluginUpdateNoticeProvider), hasLength(1));
    });
  });
}
