import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/non_vip_official_policy.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

const _officialFlac = PlayUrl(
  url: 'https://official.test/qq-full.flac',
  format: 'flac',
  bitrate: 1000000,
);
const _resolverFlac = PlayUrl(
  url: 'https://cdn.test/resolver-full.flac',
  format: 'flac',
  bitrate: 900000,
);
const _resolverHigh = PlayUrl(
  url: 'https://cdn.test/resolver-high.mp3',
  format: 'mp3',
  bitrate: 320000,
);
const _resolverPartial = PlayUrl(
  url: 'https://cdn.test/resolver-preview.mp3',
  format: 'mp3',
  bitrate: 128000,
  partial: true,
);
const _officialHigh = PlayUrl(
  url: 'https://official.test/qq-high.mp3',
  format: 'mp3',
  bitrate: 320000,
);

Track _qqTrack({String ref = 'qq-1', bool vip = false}) => Track(
  id: 'qq:$ref',
  source: MusicSource.qq,
  title: '稻香',
  artist: '周杰伦',
  ref: ref,
  duration: 223,
  vip: vip,
);

class _TestResolver implements CommunityResolver, CancellableResolver {
  _TestResolver(this.id, {required this.supports, required this.onResolve});

  @override
  final String id;
  @override
  final Set<MusicSource> supports;
  final Future<PlayUrl> Function(Track track) onResolve;
  int calls = 0;
  bool cancelled = false;

  @override
  String get name => id;

  @override
  Future<PlayUrl> resolve(Track track) {
    calls++;
    return onResolve(track);
  }

  @override
  void cancelPending() {
    cancelled = true;
  }
}

class _MutableAccounts extends FakePluginAccountsNotifier {
  _MutableAccounts({required super.sourceId, required this.member})
    : super(loggedIn: true);

  bool? member;
  int refreshCalls = 0;

  @override
  PluginAccountsState build() {
    return PluginAccountsState(
      bootstrapped: true,
      accounts: <String, PluginAccountRecord>{
        sourceId: PluginAccountRecord(
          sourceId: sourceId,
          userId: 'u-$sourceId',
          updatedAt: 0,
          isMember: member,
          vipType: member == null ? null : (member! ? '2' : '0'),
          membershipLabel: member == null
              ? null
              : (member! ? '豪华 VIP' : '普通用户'),
          expireAtMs: 4102444800000,
        ),
      },
    );
  }

  void setMember(bool? value) {
    member = value;
    state = build();
  }

  @override
  Future<void> bootstrap() async {}

  @override
  Future<PluginAccountRecord?> refresh(String sourceId) async {
    refreshCalls++;
    return state.accounts[sourceId];
  }
}

class _ControllerHarness {
  _ControllerHarness({
    required String sourceId,
    required bool? member,
    required FakeSourceClient client,
    List<CommunityResolver> resolvers = const <CommunityResolver>[],
    NonVipOfficialSkipMode? mode,
    Duration deferGrace = const Duration(milliseconds: 30),
  }) : accounts = _MutableAccounts(sourceId: sourceId, member: member),
       engine = FakePlayerEngine(),
       clock = PlaybackClock(nowMicros: () => 0) {
    final catalog = MusicCatalog(
      clients: <MusicSource, MusicSourceClient>{client.source: client},
      resolvers: resolvers,
      raceTimeout: const Duration(seconds: 2),
      nonVipOfficialDeferGrace: deferGrace,
      enableCrossPlatform: false,
    );
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        pluginAccountManagerProvider.overrideWith(() => accounts),
        musicCatalogProvider.overrideWithValue(catalog),
        activeAccountProvider.overrideWith(
          (ref) => ActiveAccount(
            state: const AccountState(ready: true),
            pluginId: sourceId,
            sourceId: sourceId,
          ),
        ),
        if (mode != null)
          nonVipOfficialSkipModeProvider.overrideWithValue(mode),
      ],
    );
  }

  final _MutableAccounts accounts;
  final FakePlayerEngine engine;
  final PlaybackClock clock;
  late final ProviderContainer container;

  PlayerController get controller =>
      container.read(playerControllerProvider.notifier);

  Future<void> boot() async {
    controller;
    await flush();
  }

  Future<void> flush() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void dispose() => container.dispose();
}

void main() {
  group('MusicCatalog 非会员官方后置（3 秒保留期）', () {
    test('默认保留期为 3 秒', () {
      final catalog = MusicCatalog(
        clients: const <MusicSource, MusicSourceClient>{},
      );
      expect(catalog.nonVipOfficialDeferGrace, const Duration(seconds: 3));
    });

    test('补源先出完整流时不调用当前账号官方，并保留跳过说明', () async {
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => _resolverFlac,
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        officialLastFor: (_) => true,
      );

      expect(result.url.url, _resolverFlac.url);
      expect(officialCalls, 0);
      expect(resolver.calls, 1);
      expect(result.trace.any((line) => line.contains('先走补源')), isTrue);
    });

    test('补源全部提前失败时立即走当前账号官方兜底', () async {
      final events = <String>[];
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          events.add('official');
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          events.add('resolver');
          throw const SourceException('补源线路失败');
        },
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        officialLastFor: (_) => true,
      );

      expect(result.url.url, _officialFlac.url);
      expect(events, <String>['resolver', 'official']);
      expect(resolver.calls, 1);
      expect(result.trace.any((line) => line.contains('先走补源')), isTrue);
    });

    test('补源只拿到试听片段不算成功，立即走官方兜底', () async {
      final events = <String>[];
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          events.add('official');
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          events.add('resolver');
          return _resolverPartial;
        },
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        officialLastFor: (_) => true,
      );

      expect(result.url.url, _officialFlac.url);
      expect(events, <String>['resolver', 'official']);
    });

    test('没有可用补源时官方直接兜底', () async {
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        officialLastFor: (_) => true,
      );

      expect(result.url.url, _officialFlac.url);
      expect(officialCalls, 1);
    });

    test('补源在保留期内完成时不启动官方', () async {
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return _resolverFlac;
        },
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        nonVipOfficialDeferGrace: const Duration(milliseconds: 120),
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        officialLastFor: (_) => true,
      );

      expect(result.url.url, _resolverFlac.url);
      expect(officialCalls, 0);
    });

    test('补源超过保留期时官方启动并参与竞速，补源更高品仍可胜出', () async {
      final events = <({String name, int atMs})>[];
      final watch = Stopwatch()..start();
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          events.add((name: 'official', atMs: watch.elapsedMilliseconds));
          await Future<void>.delayed(const Duration(milliseconds: 10));
          return _officialHigh;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          events.add((name: 'resolver', atMs: watch.elapsedMilliseconds));
          await Future<void>.delayed(const Duration(milliseconds: 160));
          return _resolverFlac;
        },
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        nonVipOfficialDeferGrace: const Duration(milliseconds: 30),
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        preference: AudioQualityPreference.lossless,
        officialLastFor: (_) => true,
      );

      expect(events.map((event) => event.name).toList(), <String>[
        'resolver',
        'official',
      ]);
      expect(events[1].atMs, greaterThanOrEqualTo(25));
      expect(result.url.url, _resolverFlac.url);
    });

    test('补源挂起时到保留期启动官方，官方达标立即开播并取消慢补源', () async {
      final pending = Completer<PlayUrl>();
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) => pending.future,
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        raceTimeout: const Duration(seconds: 2),
        nonVipOfficialDeferGrace: const Duration(milliseconds: 25),
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        preference: AudioQualityPreference.lossless,
        officialLastFor: (_) => true,
      );

      expect(result.url.url, _officialFlac.url);
      expect(officialCalls, 1);
      expect(resolver.cancelled, isTrue);
    });

    test('跨账号酷狗 VIP 官方线路不因当前账号官方后置而受影响', () async {
      var qqOfficialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          qqOfficialCalls++;
          return _officialFlac;
        },
      );
      final kugou = FakeKugouClient(
        onSearch: (_) async => SearchResult(tracks: <Track>[kTrackA], total: 1),
        onResolve: (_) async => const PlayUrl(
          url: 'https://kugou.test/vip-320.mp3',
          format: 'mp3',
          bitrate: 320000,
        ),
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.qq: qq,
          MusicSource.kugou: kugou,
        },
        enableCrossPlatform: false,
      );

      final result = await catalog.resolve(
        _qqTrack(),
        preference: AudioQualityPreference.high,
        officialLastFor: (track) => track.source == MusicSource.qq,
        enableCrossSourceLossless: true,
      );

      expect(result.url.url, 'https://kugou.test/vip-320.mp3');
      expect(qqOfficialCalls, 0);
    });

    test('官方兜底失败才回告重检，试听片段不触发刷新', () async {
      var failedNotified = 0;
      var officialMode = 'partial';
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          if (officialMode == 'error') throw const SourceException('官方失败');
          return _resolverPartial;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => throw const SourceException('补源失败'),
      );
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{MusicSource.qq: qq},
        resolvers: <CommunityResolver>[resolver],
        enableCrossPlatform: false,
      );

      final partial = await catalog.resolve(
        _qqTrack(),
        officialLastFor: (_) => true,
        onPreferredOfficialFailed: (_) => failedNotified++,
      );
      expect(partial.url.partial, isTrue);
      expect(failedNotified, 0);

      officialMode = 'error';
      await expectLater(
        catalog.resolve(
          _qqTrack(),
          officialLastFor: (_) => true,
          onPreferredOfficialFailed: (_) => failedNotified++,
        ),
        throwsA(isA<SourceException>()),
      );
      expect(failedNotified, 1);
    });
  });

  group('非会员策略只按本地账号资料判定，不主动刷新', () {
    test('本地非会员首播即后置 VIP 曲目，且不触发账号刷新', () async {
      var officialCalls = 0;
      var resolverCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          resolverCalls++;
          return _resolverHigh;
        },
      );
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: false,
        client: qq,
        resolvers: <CommunityResolver>[resolver],
      );
      addTearDown(h.dispose);
      await h.boot();

      await h.controller.playTrack(_qqTrack(ref: 'first', vip: true));
      await h.flush();

      expect(officialCalls, 0);
      expect(resolverCalls, 1);
      expect(h.accounts.refreshCalls, 0);
      expect(h.engine.loads.last.url, _resolverHigh.url);

      officialCalls = 0;
      resolverCalls = 0;
      await h.controller.playTrack(_qqTrack(ref: 'second', vip: true));
      await h.flush();
      expect(officialCalls, 0);
      expect(resolverCalls, 1);
      expect(h.accounts.refreshCalls, 0);
    });

    test('默认方案 B 只后置 VIP 曲目，免费曲目官方照常参与', () async {
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => _resolverFlac,
      );
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: false,
        client: qq,
        resolvers: <CommunityResolver>[resolver],
      );
      addTearDown(h.dispose);
      await h.boot();

      await h.controller.playTrack(_qqTrack(ref: 'free', vip: false));
      await h.flush();
      expect(officialCalls, 1);
      expect(h.accounts.refreshCalls, 0);
    });

    test('方案 A 下非会员当前账号的免费曲目也会后置官方', () async {
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => _resolverFlac,
      );
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: false,
        client: qq,
        resolvers: <CommunityResolver>[resolver],
        mode: NonVipOfficialSkipMode.allOfficialTracks,
      );
      addTearDown(h.dispose);
      await h.boot();

      await h.controller.playTrack(_qqTrack(ref: 'free', vip: false));
      await h.flush();
      expect(officialCalls, 0);
      expect(h.accounts.refreshCalls, 0);
    });

    test('会员账号保持官方优先，不额外刷新账号', () async {
      var officialCalls = 0;
      var resolverCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async {
          resolverCalls++;
          return _resolverHigh;
        },
      );
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: true,
        client: qq,
        resolvers: <CommunityResolver>[resolver],
      );
      addTearDown(h.dispose);
      await h.boot();

      await h.controller.playTrack(_qqTrack(ref: 'vip', vip: true));
      await h.flush();
      expect(officialCalls, 1);
      expect(resolverCalls, 0);
      expect(h.accounts.refreshCalls, 0);
    });

    test('会员状态未知时不后置官方，也不主动刷新', () async {
      var officialCalls = 0;
      final qq = FakeSourceClient(
        MusicSource.qq,
        onResolve: (_) async {
          officialCalls++;
          return _officialFlac;
        },
      );
      final resolver = _TestResolver(
        '补源A',
        supports: <MusicSource>{MusicSource.qq},
        onResolve: (_) async => _resolverHigh,
      );
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: null,
        client: qq,
        resolvers: <CommunityResolver>[resolver],
      );
      addTearDown(h.dispose);
      await h.boot();

      await h.controller.playTrack(_qqTrack(ref: 'vip', vip: true));
      await h.flush();
      expect(officialCalls, 1);
      expect(h.accounts.refreshCalls, 0);
    });

    test('账号资料更新后策略即时切换，不需要额外探测请求', () async {
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: false,
        client: FakeSourceClient(MusicSource.qq),
      );
      addTearDown(h.dispose);
      await h.boot();

      Track vipTrack() => _qqTrack(vip: true);
      expect(
        h.container.read(nonVipOfficialLastForTrackProvider)(vipTrack()),
        isTrue,
      );

      h.accounts.setMember(true);
      expect(
        h.container.read(nonVipOfficialLastForTrackProvider)(vipTrack()),
        isFalse,
      );

      h.accounts.setMember(false);
      expect(
        h.container.read(nonVipOfficialLastForTrackProvider)(vipTrack()),
        isTrue,
      );
      expect(h.accounts.refreshCalls, 0);
    });

    test('只影响当前 active 账号来源，其他来源歌曲不受影响', () async {
      final h = _ControllerHarness(
        sourceId: 'qq',
        member: false,
        client: FakeSourceClient(MusicSource.qq),
      );
      addTearDown(h.dispose);
      await h.boot();
      final policy = h.container.read(nonVipOfficialLastForTrackProvider);

      expect(policy(_qqTrack(vip: true)), isTrue);
      expect(policy(_qqTrack(vip: false)), isFalse);
      expect(policy(kTrackA), isFalse);
    });
  });
}
