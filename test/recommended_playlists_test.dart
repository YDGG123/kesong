import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/account/recommended_playlists_cache.dart';
import 'package:kesong/features/account/recommended_playlists_controller.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/models/search_playlist.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cloud_adapter.dart';

import 'support/plugin_account_fakes.dart';

SearchPlaylist _playlist(
  MusicSource source,
  String id,
  String name, {
  String creator = '可颂电台',
  int trackCount = 12,
  int playCount = 34567,
}) {
  return SearchPlaylist(
    source: source,
    id: id,
    name: name,
    cover: 'https://img.example.com/$id.jpg',
    creator: creator,
    trackCount: trackCount,
    playCount: playCount,
    description: '$name 描述',
    data: <String, dynamic>{'type': 'official', 'rank': 1},
  );
}

class _TwoSourceAccounts extends FakePluginAccountsNotifier {
  _TwoSourceAccounts() : super(loggedIn: true, sourceId: 'qq');

  @override
  PluginAccountsState build() {
    PluginAccountRecord record(String sourceId, String userId) {
      return PluginAccountRecord(
        sourceId: sourceId,
        userId: userId,
        isMember: true,
        membershipLabel: 'VIP',
        vipType: '2',
        expireAtMs: 4102444800000,
        updatedAt: 1,
      );
    }

    return PluginAccountsState(
      bootstrapped: true,
      accounts: <String, PluginAccountRecord>{
        'qq': record('qq', 'u-qq'),
        'kugou': record('kugou', 'u-kugou'),
      },
    );
  }
}

ActiveAccount _active(
  String sourceId, {
  String? userId,
  String sourceName = 'QQ 音乐',
}) {
  return ActiveAccount(
    state: AccountState(
      session: AccountSession(
        token: 'plugin:$sourceId',
        userid: userId ?? 'u-$sourceId',
      ),
      ready: true,
      accountLabel: sourceName,
    ),
    pluginId: 'official-$sourceId',
    sourceId: sourceId,
    sourceName: sourceName,
    shortName: 'QQ',
  );
}

class _TestSource extends Notifier<String> {
  @override
  String build() => 'qq';

  void select(String sourceId) => state = sourceId;
}

final _testSourceProvider = NotifierProvider<_TestSource, String>(
  _TestSource.new,
);

Future<void> _flush() async {
  for (var i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test('SearchPlaylist 缓存序列化可往返并保留 data 透传', () {
    final original = _playlist(MusicSource.qq, 'rec-1', '深夜适合听的歌');
    final restored = SearchPlaylist.fromJson(original.toJson());
    expect(restored, isNotNull);
    expect(restored!.source, MusicSource.qq);
    expect(restored.id, 'rec-1');
    expect(restored.name, '深夜适合听的歌');
    expect(restored.cover, original.cover);
    expect(restored.creator, '可颂电台');
    expect(restored.trackCount, 12);
    expect(restored.playCount, 34567);
    expect(restored.description, '深夜适合听的歌 描述');
    expect(restored.data, <String, dynamic>{'type': 'official', 'rank': 1});
    expect(SearchPlaylist.fromJson(<String, Object?>{'id': 'x'}), isNull);
  });

  test('当前账号推荐歌单加载成功并写入当天缓存，同一天再次冷启动不重复请求', () async {
    final store = MemoryKeyValueStore();
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'rec-1', '深夜适合听的歌'),
        _playlist(MusicSource.qq, 'rec-2', '通勤路上'),
      ];
    final accounts = FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq');
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await _flush();

    expect(gateway.recommendedPlaylistCalls, 1);
    expect(gateway.recommendedPlaylistSources, <String>['qq']);
    final state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.loading, isFalse);
    expect(state.error, isNull);
    expect(state.fromCache, isFalse);
    expect(state.playlists.map((e) => e.name), <String>['深夜适合听的歌', '通勤路上']);
    expect(state.playlists.first.source, MusicSource.qq);
    expect(state.playlists.first.data['type'], 'official');

    // 模拟下一次冷启动：同一份本地存储，当天缓存命中不再请求插件。
    final gateway2 = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'rec-2', '通勤路上'),
      ];
    final container2 = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway2),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        ),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container2.dispose);
    final sub2 = container2.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub2.close);
    await _flush();

    expect(gateway2.recommendedPlaylistCalls, 0);
    final cached = container2.read(recommendedPlaylistsControllerProvider);
    expect(cached.fromCache, isTrue);
    expect(cached.cacheIsToday, isTrue);
    expect(cached.playlists.map((e) => e.name), <String>['深夜适合听的歌', '通勤路上']);
  });

  test('跟随当前账号：切换来源后只展示新账号的推荐歌单', () async {
    final store = MemoryKeyValueStore();
    final gateway = FakeCloudGateway()..recommendedPlaylistsSupported = true;
    gateway.supportedSources.addAll(<String>{'qq', 'kugou'});
    gateway.recommendedPlaylistsBySource['qq'] = <SearchPlaylist>[
      _playlist(MusicSource.qq, 'qq-rec', 'QQ 专属推荐'),
    ];
    gateway.recommendedPlaylistsBySource['kugou'] = <SearchPlaylist>[
      _playlist(MusicSource.kugou, 'kg-rec', '酷狗专属推荐'),
    ];
    final accounts = _TwoSourceAccounts();
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        activeAccountProvider.overrideWith(
          (ref) => _active(ref.watch(_testSourceProvider)),
        ),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await _flush();

    expect(
      container
          .read(recommendedPlaylistsControllerProvider)
          .playlists
          .single
          .name,
      'QQ 专属推荐',
    );
    expect(gateway.recommendedPlaylistSources, <String>['qq']);

    container.read(_testSourceProvider.notifier).select('kugou');
    await _flush();

    expect(
      container
          .read(recommendedPlaylistsControllerProvider)
          .playlists
          .single
          .name,
      '酷狗专属推荐',
    );
    expect(gateway.recommendedPlaylistSources, <String>['qq', 'kugou']);

    // 切回 QQ 时当天已缓存，不再请求，也不会残留酷狗的列表。
    container.read(_testSourceProvider.notifier).select('qq');
    await _flush();
    expect(
      container
          .read(recommendedPlaylistsControllerProvider)
          .playlists
          .single
          .name,
      'QQ 专属推荐',
    );
    expect(gateway.recommendedPlaylistCalls, 2);
  });

  test('加载失败给出错误并可重试；已有缓存时保留旧列表并提示网络问题', () async {
    final store = MemoryKeyValueStore();
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'rec-1', '深夜适合听的歌'),
      ];
    final accounts = FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq');
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await _flush();
    expect(gateway.recommendedPlaylistCalls, 1);

    // 手动刷新失败：保留已有列表，带上错误提示。
    gateway.failRecommendedPlaylists = true;
    await container
        .read(recommendedPlaylistsControllerProvider.notifier)
        .refresh();
    await _flush();
    var state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists.single.name, '深夜适合听的歌');
    expect(state.error, isNotNull);
    expect(state.fromCache, isTrue);
    expect(state.cacheIsToday, isFalse);
    expect(state.loading, isFalse);

    // 恢复后重试成功，错误清掉。
    gateway.failRecommendedPlaylists = false;
    await container
        .read(recommendedPlaylistsControllerProvider.notifier)
        .refresh();
    await _flush();
    state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists.single.name, '深夜适合听的歌');
    expect(state.error, isNull);
    expect(state.fromCache, isFalse);
    expect(gateway.recommendedPlaylistCalls, 3);
  });

  test('旧插件未实现 getRecommendedPlaylists 时不启用、不请求', () async {
    final store = MemoryKeyValueStore();
    final gateway = FakeCloudGateway();
    final accounts = FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq');
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(recommendedPlaylistsSupportedProvider), isFalse);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await _flush();

    expect(gateway.recommendedPlaylistCalls, 0);
    final state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists, isEmpty);
    expect(state.loading, isFalse);
    expect(state.error, isNull);
  });

  test('未登录时不启用推荐歌单', () async {
    final store = MemoryKeyValueStore();
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'rec-1', '深夜适合听的歌'),
      ];
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(),
        ),
        activeAccountProvider.overrideWith(
          (ref) => const ActiveAccount(
            state: AccountState(ready: true),
            pluginId: 'official-qq',
            sourceId: 'qq',
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(recommendedPlaylistsSupportedProvider), isFalse);
    await _flush();
    expect(gateway.recommendedPlaylistCalls, 0);
  });
  test('成功返回空列表也记入当天缓存，重开不再请求也不会复活旧推荐', () async {
    final store = MemoryKeyValueStore();
    // 先放一份昨天的旧缓存，模拟刷新后接口返回空。
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final date =
        '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';
    await store.setString(
      recommendedPlaylistsCacheKeyFor('qq'),
      jsonEncode(<String, Object?>{
        'date': date,
        'userId': 'u-qq',
        'items': <Object?>[
          _playlist(MusicSource.qq, 'old-rec', '昨天推荐').toJson(),
        ],
      }),
    );
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[];
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        ),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await _flush();

    expect(gateway.recommendedPlaylistCalls, 1);
    var state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists, isEmpty);
    expect(state.error, isNull);
    expect(state.loading, isFalse);

    // 同一天重开：空结果已落盘，不再请求，也不会把昨天的旧推荐显示出来。
    final gateway2 = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'unexpected', '不该出现'),
      ];
    final container2 = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway2),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        ),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container2.dispose);
    final sub2 = container2.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub2.close);
    await _flush();

    expect(gateway2.recommendedPlaylistCalls, 0);
    state = container2.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists, isEmpty);
    expect(state.fromCache, isTrue);
    expect(state.cacheIsToday, isTrue);
    expect(state.loading, isFalse);
  });

  test('昨天缓存先兜底展示并自动刷新，旧缓存不冒充今天已更新', () async {
    final store = MemoryKeyValueStore();
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    final date =
        '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';
    await store.setString(
      recommendedPlaylistsCacheKeyFor('qq'),
      jsonEncode(<String, Object?>{
        'date': date,
        'userId': 'u-qq',
        'items': <Object?>[
          _playlist(MusicSource.qq, 'old-rec', '昨天的推荐').toJson(),
        ],
      }),
    );
    final gate = Completer<void>();
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylistsGate = gate
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'today-rec', '今天的推荐'),
      ];
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        ),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);

    // 读缓存后先展示旧列表（过期兜底），随后自动请求今天的新结果。
    var sawStaleFallback = false;
    for (var i = 0; i < 8 && !sawStaleFallback; i++) {
      await Future<void>.delayed(Duration.zero);
      final current = container.read(recommendedPlaylistsControllerProvider);
      if (current.playlists.isNotEmpty &&
          current.playlists.single.name == '昨天的推荐') {
        expect(current.fromCache, isTrue);
        expect(current.cacheIsToday, isFalse);
        sawStaleFallback = true;
      }
    }
    expect(gateway.recommendedPlaylistCalls, 1);
    gate.complete();
    await _flush();

    expect(sawStaleFallback, isTrue);
    final state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists.single.name, '今天的推荐');
    expect(state.fromCache, isFalse);
    expect(state.cacheIsToday, isFalse);
  });

  test('同来源换登录用户时不展示上一用户的缓存', () async {
    final store = MemoryKeyValueStore();
    final today = DateTime.now();
    final date =
        '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}';
    await store.setString(
      recommendedPlaylistsCacheKeyFor('qq'),
      jsonEncode(<String, Object?>{
        'date': date,
        'userId': 'u-other',
        'items': <Object?>[
          _playlist(MusicSource.qq, 'other-rec', '上一用户的推荐').toJson(),
        ],
      }),
    );
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..recommendedPlaylistsSupported = true
      ..recommendedPlaylists = <SearchPlaylist>[
        _playlist(MusicSource.qq, 'mine-rec', '当前用户的推荐'),
      ];
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(loggedIn: true, sourceId: 'qq'),
        ),
        activeAccountProvider.overrideWith((ref) => _active('qq')),
      ],
    );
    addTearDown(container.dispose);
    final sub = container.listen(
      recommendedPlaylistsControllerProvider,
      (_, _) {},
    );
    addTearDown(sub.close);
    await _flush();

    expect(gateway.recommendedPlaylistCalls, 1);
    final state = container.read(recommendedPlaylistsControllerProvider);
    expect(state.playlists.single.name, '当前用户的推荐');
    expect(state.fromCache, isFalse);
  });
}
