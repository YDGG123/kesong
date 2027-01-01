import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/app_info.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/announcement/announcement_config.dart';
import 'package:kesong/features/announcement/announcement_controller.dart';
import 'package:kesong/features/announcement/announcement_format.dart';
import 'package:kesong/features/announcement/announcement_models.dart';
import 'package:kesong/features/announcement/announcement_network.dart';
import 'package:kesong/features/library/library_page.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_storage_fs.dart';
import 'package:kesong/features/settings/settings_page.dart';
import 'package:kesong/features/update/update_bridge.dart';
import 'package:kesong/features/update/update_config.dart';
import 'package:kesong/features/update/update_controller.dart';

import 'support/announcement_fakes.dart';

class _FakeBridge implements UpdateBridge {
  _FakeBridge(this.version);

  AppVersion version;

  @override
  Future<AppVersion> currentVersion() async => version;

  @override
  Future<String?> currentAbi() async => null;

  @override
  Future<void> shareFile(String path, {String? name}) async {}

  @override
  Future<void> installApk(String path) async {}

  @override
  Future<void> openInstallPermissionSettings() async {}
}

class _RecordingHost extends KesongPluginHost {
  final List<String> opened = <String>[];

  @override
  Future<bool> openUrl(String url) async {
    opened.add(url);
    return true;
  }
}

Map<String, Object?> _item({
  String id = 'a1',
  String level = 'important',
  String title = 'QQ 音乐补源线路调整',
  String body = '原补源线路近期不稳定，已替换为「QQ 音乐补源」插件。\n更新后回到歌曲页重新播放即可。',
  String publishedAt = '2026-12-31T10:24:00+08:00',
  String? expireAt = '2027-01-14T00:00:00+08:00',
  String? minVersion,
  String? maxVersion,
  Object? action,
}) {
  return <String, Object?>{
    'id': id,
    'level': level,
    'title': title,
    'body': body,
    'publishedAt': publishedAt,
    'expireAt': ?expireAt,
    'minVersion': ?minVersion,
    'maxVersion': ?maxVersion,
    'action': ?action,
  };
}

String _feed(List<Map<String, Object?>> items, {int version = 1}) {
  return jsonEncode(<String, Object?>{
    'version': version,
    'announcements': items,
  });
}

final Uri _primaryUri = Uri.parse('https://example.com/announcements.json');
final Uri _backupUri = Uri.parse(
  'https://example.com/backup/announcements.json',
);

ProviderContainer _makeContainer({
  required FakeAnnouncementNetwork network,
  required MemoryKeyValueStore store,
  required DateTime Function() clock,
  List<Uri>? uris,
  AppVersion version = const AppVersion(version: '1.0.15', build: 112),
  bool autoEnabled = true,
  Duration interval = const Duration(hours: 12),
}) {
  final container = ProviderContainer(
    retry: (_, _) => null,
    overrides: [
      keyValueStoreProvider.overrideWithValue(store),
      announcementNetworkProvider.overrideWithValue(network),
      announcementUrisProvider.overrideWithValue(
        uris ?? <Uri>[_primaryUri, _backupUri],
      ),
      announcementClockProvider.overrideWithValue(clock),
      updateBridgeProvider.overrideWithValue(_FakeBridge(version)),
      announcementAutoCheckEnabledProvider.overrideWithValue(autoEnabled),
      announcementAutoCheckIntervalProvider.overrideWithValue(interval),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  final baseNow = DateTime(2026, 12, 31, 12);

  group('公告清单解析与校验', () {
    test('解析完整字段并按发布时间倒序过滤可见公告', () {
      final feed = parseAnnouncementFeed(
        _feed(<Map<String, Object?>>[
          _item(
            id: 'old',
            level: 'info',
            publishedAt: '2026-12-26T09:00:00+08:00',
          ),
          _item(
            id: 'new',
            action: <String, Object?>{'label': '查看插件', 'type': 'plugins'},
          ),
          _item(id: 'future', publishedAt: '2027-01-01T00:00:00+08:00'),
          _item(id: 'expired', expireAt: '2026-12-31T12:00:00+08:00'),
        ]),
      );
      expect(feed.announcements, hasLength(4));
      final active = activeAnnouncements(
        feed,
        now: baseNow,
        current: const AppVersion(version: '1.0.15', build: 112),
      );
      expect(active.map((item) => item.id), <String>['new', 'old']);
      expect(active.first.level, AnnouncementLevel.important);
      expect(active.first.action?.type, AnnouncementActionType.plugins);
      expect(active.first.action?.label, '查看插件');
      expect(active.last.level, AnnouncementLevel.info);
    });

    test('版本定向：minVersion / maxVersion 闭区间并兼容 v 前缀', () {
      final feed = parseAnnouncementFeed(
        _feed(<Map<String, Object?>>[
          _item(
            id: 'only-new',
            minVersion: '1.0.16',
            publishedAt: '2026-12-01T00:00:00+08:00',
          ),
          _item(
            id: 'only-old',
            maxVersion: '1.0.14',
            publishedAt: '2026-12-01T00:00:00+08:00',
          ),
          _item(
            id: 'in-range',
            minVersion: 'v1.0.0',
            maxVersion: '1.0.15',
            publishedAt: '2026-12-01T00:00:00+08:00',
          ),
        ]),
      );
      final active = activeAnnouncements(
        feed,
        now: baseNow,
        current: const AppVersion(version: '1.0.15', build: 112),
      );
      expect(active.map((item) => item.id), <String>['in-range']);

      final oldApp = activeAnnouncements(
        feed,
        now: baseNow,
        current: const AppVersion(version: '1.0.14', build: 1),
      );
      expect(oldApp.map((item) => item.id), contains('only-old'));
      expect(oldApp.map((item) => item.id), contains('in-range'));
      expect(oldApp.map((item) => item.id), isNot(contains('only-new')));

      final olderApp = activeAnnouncements(
        feed,
        now: baseNow,
        current: const AppVersion(version: '0.9.9', build: 1),
      );
      expect(olderApp.map((item) => item.id), <String>['only-old']);
    });

    test('非法根结构与版本抛错；坏条目只跳过单条；重复 id 只保留第一条', () {
      expect(
        () => parseAnnouncementFeed('not json'),
        throwsA(isA<AnnouncementParseException>()),
      );
      expect(
        () =>
            parseAnnouncementFeed(jsonEncode(<String, Object?>{'version': 2})),
        throwsA(isA<AnnouncementParseException>()),
      );
      expect(
        () =>
            parseAnnouncementFeed(jsonEncode(<String, Object?>{'version': 1})),
        throwsA(isA<AnnouncementParseException>()),
      );
      final feed = parseAnnouncementFeed(
        _feed(<Map<String, Object?>>[
          _item(id: 'ok', title: '第一条'),
          <String, Object?>{'id': 'no-title', 'body': 'x'},
          _item(id: 'ok', title: '重复 id'),
          _item(id: 'ok2', publishedAt: 'bad-date'),
        ]),
      );
      expect(feed.announcements.map((item) => item.id), <String>['ok']);
      expect(feed.announcements.single.title, '第一条');
    });

    test('动作白名单：内置类型保留，未知类型丢弃，url 只允许 https 官方域名', () {
      expect(parseOfficialActionUrl('https://ydgg123.cv/news'), isNotNull);
      expect(parseOfficialActionUrl('https://www.ydgg123.cv/'), isNotNull);
      expect(
        parseOfficialActionUrl('https://github.com/YDGG123/kesong/releases'),
        isNotNull,
      );
      expect(
        parseOfficialActionUrl('https://gitee.com/DsgGyida/kesong'),
        isNotNull,
      );
      expect(parseOfficialActionUrl('http://ydgg123.cv/'), isNull);
      expect(parseOfficialActionUrl('https://evil.example.com/'), isNull);
      expect(parseOfficialActionUrl('https://github.com/other/repo'), isNull);
      expect(parseOfficialActionUrl('javascript:alert(1)'), isNull);
      expect(parseOfficialActionUrl(''), isNull);

      final feed = parseAnnouncementFeed(
        _feed(<Map<String, Object?>>[
          _item(
            id: 'u1',
            action: <String, Object?>{
              'label': '打开官网',
              'type': 'url',
              'url': 'http://ydgg123.cv/',
            },
          ),
          _item(
            id: 'u2',
            action: <String, Object?>{
              'label': '打开官网',
              'type': 'url',
              'url': 'https://ydgg123.cv/',
            },
          ),
          _item(
            id: 'u3',
            action: <String, Object?>{'label': '未知', 'type': 'javascript'},
          ),
          _item(
            id: 'u4',
            action: <String, Object?>{'label': '去更新', 'type': 'update'},
          ),
        ]),
      );
      final byId = <String, Announcement>{
        for (final item in feed.announcements) item.id: item,
      };
      expect(byId['u1']!.action, isNull);
      expect(byId['u2']!.action?.url?.host, 'ydgg123.cv');
      expect(byId['u3']!.action, isNull);
      expect(byId['u4']!.action?.type, AnnouncementActionType.update);
    });

    test('超长标题与正文会截断到安全长度', () {
      final feed = parseAnnouncementFeed(
        _feed(<Map<String, Object?>>[
          _item(id: 'long', title: '标' * 200, body: '文' * 5000),
        ]),
      );
      expect(feed.announcements.single.title.length, 80);
      expect(feed.announcements.single.body.length, 4000);
    });
  });

  group('时间文案', () {
    test('顶部条、列表相对时间与缓存日期', () {
      final now = DateTime(2026, 12, 31, 12);
      expect(
        formatAnnouncementBannerTime(DateTime(2026, 12, 31, 10, 24), now: now),
        '12 月 31 日 10:24',
      );
      expect(
        formatAnnouncementBannerTime(DateTime(2025, 12, 31, 8, 5), now: now),
        '2025 年 12 月 31 日 08:05',
      );
      expect(
        formatAnnouncementListTime(DateTime(2026, 12, 31, 10, 24), now: now),
        '今天 10:24',
      );
      expect(
        formatAnnouncementListTime(DateTime(2026, 12, 30, 18), now: now),
        '昨天 18:00',
      );
      expect(
        formatAnnouncementListTime(DateTime(2026, 12, 28, 9), now: now),
        '12 月 28 日',
      );
      expect(
        formatAnnouncementListTime(DateTime(2025, 12, 28, 9), now: now),
        '2025 年 12 月 28 日',
      );
      expect(
        formatAnnouncementCacheDate(DateTime(2026, 12, 30), now: now),
        '12 月 30 日',
      );
    });
  });

  group('本地状态与缓存编解码', () {
    test('已读/忽略状态宽松解析，损坏时回退为空', () {
      expect(AnnouncementMeta.decode(null).read, isEmpty);
      expect(AnnouncementMeta.decode('{broken').read, isEmpty);
      expect(AnnouncementMeta.decode('[]').read, isEmpty);
      final meta = AnnouncementMeta.decode(
        jsonEncode(<String, Object?>{
          'read': <String, Object?>{'a': 100, 'b': '200', 'bad': 'x'},
          'dismissed': <String, Object?>{'c': 300},
          'lastCheckedAtMs': 123456,
        }),
      );
      expect(meta.read, <String, int>{'a': 100, 'b': 200});
      expect(meta.dismissed, <String, int>{'c': 300});
      expect(meta.lastCheckedAt?.millisecondsSinceEpoch, 123456);
    });

    test('已读/忽略集合超过 200 条时按时间淘汰最旧记录', () {
      final source = <String, int>{for (var i = 0; i < 205; i++) 'id-$i': i};
      final pruned = AnnouncementMeta.pruneMap(source);
      expect(pruned, hasLength(200));
      expect(pruned.containsKey('id-0'), isFalse);
      expect(pruned.containsKey('id-4'), isFalse);
      expect(pruned.containsKey('id-5'), isTrue);
      expect(pruned.containsKey('id-204'), isTrue);
      expect(
        AnnouncementMeta.pruneMap(source, limit: 3).keys,
        containsAll(<String>['id-204', 'id-203', 'id-202']),
      );
    });

    test('清单缓存编解码与非法缓存', () {
      final cache = AnnouncementCache(
        raw: '{"version":1,"announcements":[]}',
        fetchedAt: DateTime(2026, 12, 30, 9),
      );
      final decoded = AnnouncementCache.decode(cache.encode());
      expect(decoded.raw, cache.raw);
      expect(decoded.fetchedAt, cache.fetchedAt);
      expect(() => AnnouncementCache.decode('bad'), throwsFormatException);
      expect(() => AnnouncementCache.decode('{}'), throwsFormatException);
    });
  });

  group('公告控制器', () {
    test('主地址失败自动回退到备用地址并写入缓存', () async {
      final store = MemoryKeyValueStore();
      final network = FakeAnnouncementNetwork()
        ..responses[_backupUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'b1'),
        ]);
      final container = _makeContainer(
        network: network,
        store: store,
        clock: () => baseNow,
      );
      await container.read(announcementControllerProvider.notifier).refresh();
      final state = container.read(announcementControllerProvider);
      expect(network.fetchCalls, 2);
      expect(network.fetchUris, <Uri>[_primaryUri, _backupUri]);
      expect(state.phase, AnnouncementPhase.ready);
      expect(state.items.single.id, 'b1');
      expect(state.unreadCount, 1);
      expect(state.bannerItem?.id, 'b1');
      expect(state.offline, isFalse);
      expect(store.values[kAnnouncementCacheKey], isNotNull);
    });

    test('刷新失败保留缓存并标记离线；重启后可从缓存直接展示', () async {
      final store = MemoryKeyValueStore();
      DateTime clock() => baseNow;
      final network = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'b1'),
          _item(id: 'i1', level: 'info', title: '开发版体验小贴士'),
        ]);
      final first = _makeContainer(
        network: network,
        store: store,
        clock: clock,
        uris: <Uri>[_primaryUri],
      );
      await first.read(announcementControllerProvider.notifier).refresh();
      expect(first.read(announcementControllerProvider).items, hasLength(2));

      network.error = const AnnouncementException('网络连接失败');
      await first.read(announcementControllerProvider.notifier).refresh();
      var state = first.read(announcementControllerProvider);
      expect(state.phase, AnnouncementPhase.ready);
      expect(state.items, hasLength(2));
      expect(state.offline, isTrue);
      expect(state.fetchedAt, baseNow);

      final restarted = _makeContainer(
        network: FakeAnnouncementNetwork()
          ..error = const AnnouncementException('离线'),
        store: store,
        clock: clock,
        uris: <Uri>[_primaryUri],
      );
      final notifier = restarted.read(announcementControllerProvider.notifier);
      await notifier.bootstrap();
      state = restarted.read(announcementControllerProvider);
      expect(state.phase, AnnouncementPhase.ready);
      expect(state.fromCache, isTrue);
      expect(state.items, hasLength(2));
      expect(state.offline, isFalse);

      await notifier.refresh();
      state = restarted.read(announcementControllerProvider);
      expect(state.items, hasLength(2));
      expect(state.offline, isTrue);
    });

    test('首次拉取失败且无缓存进入错误态，重试成功恢复', () async {
      final store = MemoryKeyValueStore();
      final network = FakeAnnouncementNetwork()
        ..error = const AnnouncementException('网络连接失败');
      final container = _makeContainer(
        network: network,
        store: store,
        clock: () => baseNow,
        uris: <Uri>[_primaryUri],
      );
      final notifier = container.read(announcementControllerProvider.notifier);
      await notifier.refresh();
      var state = container.read(announcementControllerProvider);
      expect(state.phase, AnnouncementPhase.error);
      expect(state.items, isEmpty);
      expect(state.error, isNotNull);

      network.error = null;
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1'),
      ]);
      await notifier.refresh();
      state = container.read(announcementControllerProvider);
      expect(state.phase, AnnouncementPhase.ready);
      expect(state.items.single.id, 'b1');
      expect(state.error, isNull);
    });

    test('清单为空或全部过期时返回空列表而非错误', () async {
      final store = MemoryKeyValueStore();
      final network = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'expired', expireAt: '2026-12-30T00:00:00+08:00'),
        ]);
      final container = _makeContainer(
        network: network,
        store: store,
        clock: () => baseNow,
        uris: <Uri>[_primaryUri],
      );
      await container.read(announcementControllerProvider.notifier).refresh();
      final state = container.read(announcementControllerProvider);
      expect(state.phase, AnnouncementPhase.ready);
      expect(state.items, isEmpty);
      expect(state.hasUnread, isFalse);
      expect(state.bannerItem, isNull);
    });

    test('自动检查按间隔节流，关闭开关时完全不请求', () async {
      var now = baseNow;
      final store = MemoryKeyValueStore();
      final network = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'b1'),
        ]);
      final handler = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          announcementNetworkProvider.overrideWithValue(network),
          announcementUrisProvider.overrideWithValue(<Uri>[_primaryUri]),
          announcementClockProvider.overrideWithValue(() => now),
          updateBridgeProvider.overrideWithValue(
            _FakeBridge(const AppVersion(version: '1.0.15', build: 112)),
          ),
          announcementAutoCheckEnabledProvider.overrideWithValue(true),
          announcementAutoCheckIntervalProvider.overrideWithValue(
            const Duration(hours: 12),
          ),
        ],
      );
      addTearDown(handler.dispose);
      final notifier = handler.read(announcementControllerProvider.notifier);
      await notifier.autoCheckIfDue(coldStart: true);
      expect(network.fetchCalls, 1);
      await notifier.autoCheckIfDue();
      expect(network.fetchCalls, 1);

      now = now.add(const Duration(hours: 11));
      await notifier.autoCheckIfDue();
      expect(network.fetchCalls, 1);

      now = now.add(const Duration(hours: 1));
      await notifier.autoCheckIfDue();
      expect(network.fetchCalls, 2);

      final disabledNetwork = FakeAnnouncementNetwork();
      final disabled = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          announcementNetworkProvider.overrideWithValue(disabledNetwork),
          announcementUrisProvider.overrideWithValue(<Uri>[_primaryUri]),
          announcementAutoCheckEnabledProvider.overrideWithValue(false),
        ],
      );
      addTearDown(disabled.dispose);
      await disabled
          .read(announcementControllerProvider.notifier)
          .autoCheckIfDue();
      expect(disabledNetwork.fetchCalls, 0);
    });

    test('前台停留跨过过期时间：回到前台自动检查先收起到期公告，节流内不重复请求', () async {
      var now = baseNow;
      final network = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'short', expireAt: '2026-12-31T13:00:00+08:00'),
        ]);
      final container = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          announcementNetworkProvider.overrideWithValue(network),
          announcementUrisProvider.overrideWithValue(<Uri>[_primaryUri]),
          announcementClockProvider.overrideWithValue(() => now),
          updateBridgeProvider.overrideWithValue(
            _FakeBridge(const AppVersion(version: '1.0.15', build: 112)),
          ),
          announcementAutoCheckEnabledProvider.overrideWithValue(true),
          announcementAutoCheckIntervalProvider.overrideWithValue(
            const Duration(hours: 12),
          ),
        ],
      );
      addTearDown(container.dispose);
      final notifier = container.read(announcementControllerProvider.notifier);
      await notifier.autoCheckIfDue(coldStart: true);
      expect(
        container.read(announcementControllerProvider).items,
        hasLength(1),
      );
      expect(network.fetchCalls, 1);

      now = now.add(const Duration(hours: 2));
      await notifier.autoCheckIfDue();
      final state = container.read(announcementControllerProvider);
      expect(state.items, isEmpty);
      expect(state.bannerItem, isNull);
      expect(network.fetchCalls, 1);
    });

    test('并发 refresh 合并为一次请求', () async {
      final network = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'b1'),
        ])
        ..gate = Completer<void>();
      final container = _makeContainer(
        network: network,
        store: MemoryKeyValueStore(),
        clock: () => baseNow,
        uris: <Uri>[_primaryUri],
      );
      final notifier = container.read(announcementControllerProvider.notifier);
      final first = notifier.refresh();
      final second = notifier.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(network.fetchCalls, 1);
      network.gate!.complete();
      network.gate = null;
      await Future.wait(<Future<void>>[first, second]);
      expect(
        container.read(announcementControllerProvider).items,
        hasLength(1),
      );
    });

    test('已读、全部已读与忽略顶部条：忽略不算已读，重启仍保留状态', () async {
      final store = MemoryKeyValueStore();
      final network = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'b1'),
          _item(
            id: 'b2',
            level: 'info',
            title: '开发版体验小贴士',
            publishedAt: '2026-12-30T18:00:00+08:00',
          ),
        ]);
      final container = _makeContainer(
        network: network,
        store: store,
        clock: () => baseNow,
        uris: <Uri>[_primaryUri],
      );
      final notifier = container.read(announcementControllerProvider.notifier);
      await notifier.refresh();

      await notifier.dismissBanner('b1');
      var state = container.read(announcementControllerProvider);
      expect(state.bannerItem, isNull);
      expect(state.unreadCount, 2);
      expect(state.isRead('b1'), isFalse);

      await notifier.markRead('b2');
      state = container.read(announcementControllerProvider);
      expect(state.unreadCount, 1);
      expect(state.isRead('b2'), isTrue);

      await notifier.markAllRead();
      state = container.read(announcementControllerProvider);
      expect(state.unreadCount, 0);
      expect(state.readIds, containsAll(<String>['b1', 'b2']));

      final restarted = _makeContainer(
        network: network,
        store: store,
        clock: () => baseNow,
        uris: <Uri>[_primaryUri],
      );
      await restarted.read(announcementControllerProvider.notifier).bootstrap();
      final restored = restarted.read(announcementControllerProvider);
      expect(restored.readIds, containsAll(<String>['b1', 'b2']));
      expect(restored.dismissedBannerIds, contains('b1'));
    });

    test('顶部条只取最新一条未读且未被忽略的重要公告', () async {
      final state = AnnouncementState(
        phase: AnnouncementPhase.ready,
        items: <Announcement>[
          Announcement(
            id: 'read-important',
            level: AnnouncementLevel.important,
            title: '已读重要',
            body: 'x',
            publishedAt: DateTime(2026, 12, 31, 11),
          ),
          Announcement(
            id: 'dismissed-important',
            level: AnnouncementLevel.important,
            title: '被忽略重要',
            body: 'x',
            publishedAt: DateTime(2026, 12, 31, 10),
          ),
          Announcement(
            id: 'info',
            level: AnnouncementLevel.info,
            title: '普通',
            body: 'x',
            publishedAt: DateTime(2026, 12, 31, 9),
          ),
          Announcement(
            id: 'target',
            level: AnnouncementLevel.important,
            title: '目标重要',
            body: 'x',
            publishedAt: DateTime(2026, 12, 31, 8),
          ),
        ],
        readIds: const <String>{'read-important'},
        dismissedBannerIds: const <String>{'dismissed-important'},
      );
      expect(state.unreadCount, 3);
      expect(state.bannerItem?.id, 'target');
    });
  });

  group('我的页顶部槽位优先级', () {
    test('App 更新条 → 重要公告 → 插件更新 → 无', () {
      expect(
        resolveLibraryTopBanner(
          updateVersion: '2.1.0',
          hasAnnouncement: true,
          hasPluginUpdate: true,
        ),
        LibraryTopBannerKind.update,
      );
      expect(
        resolveLibraryTopBanner(
          updateVersion: null,
          hasAnnouncement: true,
          hasPluginUpdate: true,
        ),
        LibraryTopBannerKind.announcement,
      );
      expect(
        resolveLibraryTopBanner(
          updateVersion: null,
          hasAnnouncement: false,
          hasPluginUpdate: true,
        ),
        LibraryTopBannerKind.plugin,
      );
      expect(
        resolveLibraryTopBanner(
          updateVersion: null,
          hasAnnouncement: false,
          hasPluginUpdate: false,
        ),
        LibraryTopBannerKind.none,
      );
    });
  });

  group('设置页入口与公告弹层', () {
    late MemoryKeyValueStore store;
    late FakeAnnouncementNetwork network;
    late _RecordingHost host;
    DateTime now = baseNow;

    setUp(() {
      store = MemoryKeyValueStore();
      network = FakeAnnouncementNetwork();
      host = _RecordingHost();
      now = baseNow;
    });

    Future<void> pumpSettings(
      WidgetTester tester, {
      Size size = const Size(412, 915),
      bool useRealController = true,
    }) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = size * 3;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final router = GoRouter(
        initialLocation: '/settings',
        routes: [
          GoRoute(path: '/settings', builder: (_, _) => const SettingsPage()),
          GoRoute(
            path: '/plugins',
            builder: (_, _) =>
                const Scaffold(body: Center(child: Text('插件页占位'))),
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          retry: (_, _) => null,
          overrides: [
            keyValueStoreProvider.overrideWithValue(store),
            announcementNetworkProvider.overrideWithValue(network),
            announcementUrisProvider.overrideWithValue(<Uri>[_primaryUri]),
            announcementClockProvider.overrideWithValue(() => now),
            announcementAutoCheckEnabledProvider.overrideWithValue(false),
            updateAutoCheckEnabledProvider.overrideWithValue(false),
            updateBridgeProvider.overrideWithValue(
              _FakeBridge(const AppVersion(version: '1.0.15', build: 112)),
            ),
            pluginHostProvider.overrideWithValue(host),
          ],
          child: MaterialApp.router(
            theme: kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
            routerConfig: router,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
    }

    Future<void> revealAnnouncementRow(WidgetTester tester) async {
      final row = find.byKey(const Key('settings-announcements-row'));
      await tester.scrollUntilVisible(
        row,
        260,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pump();
    }

    Future<void> openAnnouncementSheetFromSettings(WidgetTester tester) async {
      await revealAnnouncementRow(tester);
      await tester.tap(find.byKey(const Key('settings-announcements-row')));
      await tester.pumpAndSettle();
    }

    testWidgets('设置 › 关于第一行是公告；未读显示胶囊，展开即已读，全部已读后胶囊消失', (tester) async {
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(
          id: 'b1',
          action: <String, Object?>{'label': '查看插件', 'type': 'plugins'},
        ),
        _item(
          id: 'b2',
          level: 'info',
          title: '开发版体验小贴士',
          publishedAt: '2026-12-30T18:00:00+08:00',
        ),
      ]);
      await pumpSettings(tester);
      await revealAnnouncementRow(tester);
      expect(
        find.byKey(const Key('settings-announcements-row')),
        findsOneWidget,
      );
      expect(find.text('公告'), findsOneWidget);
      expect(find.text('官方通知与更新'), findsOneWidget);
      // 公告排在官网上面
      expect(
        tester
            .getTopLeft(find.byKey(const Key('settings-announcements-row')))
            .dy,
        lessThan(
          tester
              .getTopLeft(
                find.byKey(const ValueKey<String>('settings-website-row')),
              )
              .dy,
        ),
      );

      await tester.tap(find.byKey(const Key('settings-announcements-row')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-sheet')), findsOneWidget);
      final sheet = find.byKey(const Key('announcement-sheet'));
      expect(
        find.descendant(of: sheet, matching: find.text('QQ 音乐补源线路调整')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('开发版体验小贴士')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('2 条未读')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('announcement-unread-dot-b1')),
        findsOneWidget,
      );

      // 点卡片展开：显示完整正文与动作，同时标记已读
      await tester.tap(
        find.descendant(of: sheet, matching: find.text('QQ 音乐补源线路调整')),
      );
      await tester.pumpAndSettle();
      expect(find.text('知道了'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('announcement-action-b1')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: sheet, matching: find.text('1 条未读')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('announcement-unread-dot-b1')),
        findsNothing,
      );

      // 全部已读：未读胶囊与未读圆点消失，全部已读按钮置灰
      await tester.tap(find.byKey(const Key('announcement-read-all')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-unread-pill')), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('announcement-unread-dot-b2')),
        findsNothing,
      );

      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();
      await revealAnnouncementRow(tester);
      expect(
        find.byKey(const Key('settings-announcements-unread')),
        findsNothing,
      );
    });

    testWidgets('从设置列表点「知道了」只收起当前卡片，弹层保留可继续看其他公告', (tester) async {
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1'),
        _item(
          id: 'b2',
          level: 'info',
          title: '开发版体验小贴士',
          publishedAt: '2026-12-30T18:00:00+08:00',
        ),
      ]);
      await pumpSettings(tester);
      await openAnnouncementSheetFromSettings(tester);
      final sheet = find.byKey(const Key('announcement-sheet'));

      await tester.tap(
        find.descendant(of: sheet, matching: find.text('QQ 音乐补源线路调整')),
      );
      await tester.pumpAndSettle();
      expect(find.text('知道了'), findsOneWidget);

      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-sheet')), findsOneWidget);
      expect(find.text('知道了'), findsNothing);
      expect(find.text('开发版体验小贴士'), findsOneWidget);

      // 展开另一条再点「知道了」：同样只收起卡片，不关弹层
      await tester.tap(find.text('开发版体验小贴士'));
      await tester.pumpAndSettle();
      expect(find.text('知道了'), findsOneWidget);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-sheet')), findsOneWidget);
      expect(find.text('知道了'), findsNothing);
    });

    testWidgets('展开公告后点动作按钮：关闭弹层并跳到插件页', (tester) async {
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(
          id: 'b1',
          action: <String, Object?>{'label': '查看插件', 'type': 'plugins'},
        ),
      ]);
      await pumpSettings(tester);
      await openAnnouncementSheetFromSettings(tester);
      await tester.tap(find.text('QQ 音乐补源线路调整'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('announcement-action-b1')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-sheet')), findsNothing);
      expect(find.text('插件页占位'), findsOneWidget);
    });

    testWidgets('url 动作先弹出外部链接确认，确认后打开官方地址', (tester) async {
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(
          id: 'b1',
          level: 'info',
          action: <String, Object?>{
            'label': '查看详情',
            'type': 'url',
            'url': 'https://ydgg123.cv/news',
          },
        ),
      ]);
      await pumpSettings(tester);
      await openAnnouncementSheetFromSettings(tester);
      await tester.tap(find.text('QQ 音乐补源线路调整'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('announcement-action-b1')),
      );
      await tester.pumpAndSettle();
      expect(find.text('打开外部链接？'), findsOneWidget);
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(host.opened, <String>['https://ydgg123.cv/news']);
    });

    testWidgets('首次拉取失败无缓存：酥酥 sad + 重试；重试成功显示公告', (tester) async {
      network.error = const AnnouncementException('网络连接失败');
      await pumpSettings(tester);
      await openAnnouncementSheetFromSettings(tester);
      expect(find.byKey(const Key('announcement-error')), findsOneWidget);
      expect(find.text('公告没加载出来'), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);

      network.error = null;
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1'),
      ]);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-error')), findsNothing);
      expect(find.text('QQ 音乐补源线路调整'), findsOneWidget);
    });

    testWidgets('没有公告时显示轻松空态，不显示重试', (tester) async {
      network.responses[_primaryUri.toString()] = _feed(
        <Map<String, Object?>>[],
      );
      await pumpSettings(tester);
      await openAnnouncementSheetFromSettings(tester);
      expect(find.byKey(const Key('announcement-empty')), findsOneWidget);
      expect(find.text('暂时没有公告'), findsOneWidget);
      expect(find.text('重试'), findsNothing);
    });

    testWidgets('离线有缓存：直接显示缓存列表并提示缓存日期，点重试可恢复', (tester) async {
      final online = FakeAnnouncementNetwork()
        ..responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
          _item(id: 'b1'),
        ]);
      final seed = ProviderContainer(
        retry: (_, _) => null,
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          announcementNetworkProvider.overrideWithValue(online),
          announcementUrisProvider.overrideWithValue(<Uri>[_primaryUri]),
          announcementClockProvider.overrideWithValue(() => now),
          updateBridgeProvider.overrideWithValue(
            _FakeBridge(const AppVersion(version: '1.0.15', build: 112)),
          ),
        ],
      );
      await seed.read(announcementControllerProvider.notifier).refresh();
      seed.dispose();

      network.error = const AnnouncementException('网络连接失败');
      await pumpSettings(tester);
      await openAnnouncementSheetFromSettings(tester);
      expect(find.text('QQ 音乐补源线路调整'), findsOneWidget);
      expect(find.byKey(const Key('announcement-offline-bar')), findsOneWidget);
      expect(find.textContaining('当前离线'), findsOneWidget);
      expect(find.textContaining('12 月 31 日缓存的内容'), findsOneWidget);

      network.error = null;
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1'),
        _item(
          id: 'b2',
          level: 'info',
          title: '网络恢复后的新公告',
          publishedAt: '2026-12-30T18:00:00+08:00',
        ),
      ]);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-offline-bar')), findsNothing);
      expect(find.text('网络恢复后的新公告'), findsOneWidget);
    });

    testWidgets('冷启动无缓存：300ms 后才出现骨架，返回后展示列表', (tester) async {
      network.gate = Completer<void>();
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1'),
      ]);
      await pumpSettings(tester);
      await revealAnnouncementRow(tester);
      await tester.tap(find.byKey(const Key('settings-announcements-row')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(find.byKey(const Key('announcement-skeleton')), findsNothing);

      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('announcement-skeleton')), findsOneWidget);

      network.gate!.complete();
      network.gate = null;
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('announcement-skeleton')), findsNothing);
      expect(find.text('QQ 音乐补源线路调整'), findsOneWidget);
    });

    testWidgets('横屏：设置 › 关于仍从公告行进入，弹层变成右侧 394pt 抽屉', (tester) async {
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1'),
      ]);
      await pumpSettings(tester, size: const Size(926, 428));
      await tester.tap(
        find.byKey(const ValueKey<String>('settings-landscape-nav-about')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('settings-announcements-row')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('settings-announcements-row')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('kesong-sheet-landscape-drawer')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('announcement-sheet')), findsOneWidget);
      expect(find.text('QQ 音乐补源线路调整'), findsOneWidget);
    });

    testWidgets('360dp 窄屏 + 1.3 倍字体下，设置公告行、弹层与顶部条都不溢出', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      network.responses[_primaryUri.toString()] = _feed(<Map<String, Object?>>[
        _item(id: 'b1', title: '一个很长很长很长的重要公告标题用来检查窄屏换行与省略'),
      ]);
      await pumpSettings(tester, size: const Size(360, 800));
      await openAnnouncementSheetFromSettings(tester);
      expect(find.textContaining('一个很长'), findsOneWidget);
      await tester.tap(find.textContaining('一个很长'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  test('配置默认指向正式/开发公告清单，且支持多地址解析', () {
    expect(
      kReleaseAnnouncementUrlsRaw,
      contains('kesong/raw/main/announcements.json'),
    );
    expect(
      kReleaseAnnouncementUrlsRaw,
      contains(
        'raw.githubusercontent.com/YDGG123/kesong/main/announcements.json',
      ),
    );
    expect(
      kDevAnnouncementUrlsRaw,
      contains('kesong-dev/raw/master/announcements-dev.json'),
    );
    final uris = parseUpdateManifestUris(kReleaseAnnouncementUrlsRaw);
    expect(uris, hasLength(2));
    expect(uris.first.host, 'gitee.com');
    expect(uris.last.host, 'raw.githubusercontent.com');
  });
}
