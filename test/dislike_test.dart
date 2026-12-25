import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/models/disliked_track.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

Track _withFile(Track track, String fileid) {
  return Track(
    id: track.id,
    source: track.source,
    title: track.title,
    artist: track.artist,
    ref: track.ref,
    album: track.album,
    cover: track.cover,
    duration: track.duration,
    quality: track.quality,
    vip: track.vip,
    cloudAudioId: track.cloudAudioId,
    cloudFileid: fileid,
    alts: track.alts,
  );
}

class _SeededAccountNotifier extends Notifier<ActiveAccount> {
  _SeededAccountNotifier(this.initial);

  final ActiveAccount initial;

  @override
  ActiveAccount build() => initial;

  void set(ActiveAccount value) => state = value;
}

final _testAccountProvider =
    NotifierProvider<_SeededAccountNotifier, ActiveAccount>(
      () => _SeededAccountNotifier(
        const ActiveAccount(state: AccountState(ready: true)),
      ),
    );

ActiveAccount _activeFor(
  String sourceId, {
  required bool loggedIn,
  bool pluginRunning = true,
}) {
  final name = switch (sourceId) {
    'qq' => 'QQ 音乐',
    'kuwo' => '酷我',
    'kugou' => '酷狗',
    _ => sourceId,
  };
  final short = switch (sourceId) {
    'qq' => 'QQ',
    'kuwo' => '酷我',
    'kugou' => '酷狗',
    _ => sourceId,
  };
  return ActiveAccount(
    state: loggedIn
        ? AccountState(
            session: AccountSession(
              token: 'plugin:$sourceId',
              userid: sourceId == 'qq' ? 'u-qq' : 'u-$sourceId',
              nickname: '$name 用户',
            ),
            ready: true,
            accountLabel: name,
          )
        : AccountState(ready: true, accountLabel: name),
    pluginId: pluginRunning ? 'official-$sourceId' : null,
    sourceId: sourceId,
    sourceName: name,
    shortName: short,
  );
}

class _DislikeHarness {
  _DislikeHarness({
    bool loggedIn = false,
    String sourceId = 'kugou',
    bool? pluginRunning,
    MemoryKeyValueStore? store,
    FakeCloudGateway? api,
    FakeKugouClient? kugou,
    FakeSourceClient? qq,
  }) : store = store ?? MemoryKeyValueStore(),
       api = api ?? FakeCloudGateway(),
       kugou = kugou ?? FakeKugouClient(),
       qq = qq ?? FakeSourceClient(MusicSource.qq) {
    final initial = _activeFor(
      sourceId,
      loggedIn: loggedIn,
      pluginRunning: pluginRunning ?? loggedIn,
    );
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        playerEngineProvider.overrideWithValue(FakePlayerEngine()),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(kugou: this.kugou, qq: this.qq),
        ),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        sourceClientsProvider.overrideWithValue(
          <MusicSource, MusicSourceClient>{
            MusicSource.kugou: this.kugou,
            MusicSource.qq: this.qq,
          },
        ),
        playbackClockProvider.overrideWithValue(
          PlaybackClock(nowMicros: () => 0),
        ),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        _testAccountProvider.overrideWith(
          () => _SeededAccountNotifier(initial),
        ),
        ...pluginAccountOverrides(
          loggedIn: loggedIn,
          gateway: this.api,
          activeAccountOverride: activeAccountProvider.overrideWith(
            (ref) => ref.watch(_testAccountProvider),
          ),
        ),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final FakeCloudGateway api;
  final FakeKugouClient kugou;
  final FakeSourceClient qq;
  late final ProviderContainer container;

  /// 模拟用户切换当前账号来源（如从 QQ 音乐切到酷狗）。
  void switchAccount({
    required String sourceId,
    required bool loggedIn,
    bool pluginRunning = true,
  }) {
    container
        .read(_testAccountProvider.notifier)
        .set(
          _activeFor(
            sourceId,
            loggedIn: loggedIn,
            pluginRunning: pluginRunning,
          ),
        );
  }

  DislikeController get controller =>
      container.read(dislikeControllerProvider.notifier);
  DislikeState get state => container.read(dislikeControllerProvider);

  Future<void> settle([int ms = 40]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  /// 启动账号与不喜欢控制器：已登录时 build 会自动拉一次官方列表。
  Future<void> boot() async {
    container.listen(dislikeControllerProvider, (_, _) {});
    await settle();
  }

  Future<void> dispose() async => container.dispose();
}

DislikedTrack _entry({
  String ref = '',
  String title = '稻香',
  String artist = '周杰伦',
  int at = 1,
  String mixsongid = '',
  bool synced = false,
}) {
  return DislikedTrack(
    ref: ref,
    title: title,
    artist: artist,
    at: at,
    mixsongid: mixsongid,
    synced: synced,
  );
}

Future<void> _seedLocal(MemoryKeyValueStore store, List<DislikedTrack> rows) {
  return store.setString(
    kDislikeStoreKey,
    jsonEncode(<String, Object?>{
      'items': rows.map((item) => item.toJson()).toList(),
    }),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('不喜欢条目模型', () {
    test('JSON 往返保持字段，损坏或空条目被忽略', () {
      const entry = DislikedTrack(
        ref: 'HASHA',
        title: '稻香',
        artist: '周杰伦',
        at: 1700000000000,
        mixsongid: '1001',
        synced: true,
      );
      final restored = DislikedTrack.fromJson(
        jsonDecode(jsonEncode(entry.toJson())),
      );
      expect(restored, isNotNull);
      expect(restored!.ref, 'hasha', reason: 'ref 统一存小写');
      expect(restored.title, '稻香');
      expect(restored.artist, '周杰伦');
      expect(restored.at, 1700000000000);
      expect(restored.mixsongid, '1001');
      expect(restored.synced, isTrue);
      expect(restored.displayName, '稻香 - 周杰伦');
      expect(restored.officialName, '周杰伦 - 稻香');

      expect(DislikedTrack.fromJson('bad'), isNull);
      expect(DislikedTrack.fromJson(<String, Object?>{}), isNull);
      expect(DislikedTrack.fromJson(<String, Object?>{'title': '  '}), isNull);
      final loose = DislikedTrack.fromJson(<String, Object?>{'title': '晴天'});
      expect(loose!.at, 0);
      expect(loose.synced, isFalse);
    });

    test('官方条目「歌手 - 歌名」按第一个分隔符拆分，时间秒转毫秒', () {
      final official = DislikedTrack.fromOfficial(
        ref: 'ABC',
        name: '周杰伦 - 说好的 - 幸福呢',
        mixsongid: ' 9001 ',
        atSeconds: '1700000000',
      );
      expect(official.ref, 'abc');
      expect(official.artist, '周杰伦');
      expect(official.title, '说好的 - 幸福呢');
      expect(official.mixsongid, '9001');
      expect(official.at, 1700000000000);
      expect(official.synced, isTrue);

      final noDash = DislikedTrack.fromOfficial(ref: 'x', name: '只有歌名');
      expect(noDash.artist, '');
      expect(noDash.title, '只有歌名');
      expect(noDash.at, 0);
    });

    test('匹配：酷狗同源按 hash 不分大小写，跨源按歌名 + 歌手', () {
      final entry = _entry(ref: 'hasha', synced: true);
      final upper = Track(
        id: 'kugou:HASHA',
        source: MusicSource.kugou,
        title: '完全不同的显示名',
        artist: '别人',
        ref: 'HASHA',
      );
      expect(entry.matches(upper), isTrue);

      expect(entry.matches(kQqTrackA), isTrue, reason: 'QQ 的稻香同歌名同歌手');
      expect(
        entry.matches(
          Track(
            id: 'kuwo:live',
            source: MusicSource.kuwo,
            title: '稻香 (Live)',
            artist: '周杰伦',
            ref: 'live',
          ),
        ),
        isTrue,
        reason: '括号备注不影响匹配',
      );
      expect(entry.matches(kTrackB), isFalse);
      expect(
        entry.matches(
          Track(
            id: 'qq:other',
            source: MusicSource.qq,
            title: '稻香',
            artist: '某翻唱',
            ref: 'other',
          ),
        ),
        isFalse,
      );

      // 没有酷狗 hash 的本地条目（跨源没匹配到），靠歌名 + 歌手匹配。
      final localOnly = _entry(ref: '', title: '专属歌曲', artist: '某歌手');
      expect(
        localOnly.matches(
          Track(
            id: 'qq:z',
            source: MusicSource.qq,
            title: '专属歌曲',
            artist: '某歌手',
            ref: 'z',
          ),
        ),
        isTrue,
      );
      expect(
        localOnly.sameEntry(_entry(ref: '', title: '专属歌曲', artist: '某歌手')),
        isTrue,
      );
      expect(
        entry.sameEntry(_entry(ref: 'hasha', title: '别的', artist: '')),
        isTrue,
      );
    });
  });

  group('不喜欢控制器（未登录）', () {
    test('本地生效、跨源匹配、落盘并在重启后恢复', () async {
      final store = MemoryKeyValueStore();
      final h = _DislikeHarness(store: store);
      addTearDown(h.dispose);
      await h.boot();

      final outcome = await h.controller.dislike(kQqTrackA);
      expect(outcome.loggedIn, isFalse);
      expect(outcome.synced, isFalse);
      expect(outcome.matchFailed, isFalse);
      expect(outcome.message, contains('登录酷狗账号后会同步'));
      expect(h.state.isDisliked(kQqTrackA), isTrue);
      expect(h.state.isDisliked(kTrackA), isTrue, reason: '同歌名同歌手都算不喜欢');
      expect(h.state.isDisliked(kTrackB), isFalse);
      expect(h.api.edits, isEmpty);
      expect(h.api.fetchCalls, 0);

      final saved = await store.getString(kDislikeStoreKey);
      expect(saved, isNotNull);
      final savedItems =
          ((jsonDecode(saved!) as Map<String, dynamic>)['items']
              as List<dynamic>);
      expect(savedItems, hasLength(1));
      expect((savedItems.single as Map<String, dynamic>)['title'], '稻香');
      expect((savedItems.single as Map<String, dynamic>)['synced'], isFalse);

      // 重复标同一首不会产生两条。
      await h.controller.dislike(
        Track(
          id: 'qq:dup',
          source: MusicSource.qq,
          title: '稻香',
          artist: '周杰伦',
          ref: 'dup',
        ),
      );
      expect(h.state.items, hasLength(1));

      // 重启后从本地恢复。
      final again = _DislikeHarness(store: store);
      addTearDown(again.dispose);
      await again.boot();
      expect(again.state.items, hasLength(1));
      expect(again.state.isDisliked(kTrackA), isTrue);
    });

    test('本地数据损坏当作空列表；裸数组格式也兼容', () async {
      final broken = _DislikeHarness();
      addTearDown(broken.dispose);
      await broken.store.setString(kDislikeStoreKey, '{不是 json');
      await broken.boot();
      expect(broken.state.items, isEmpty);
      await broken.controller.dislike(kTrackA);
      expect(broken.state.isDisliked(kTrackA), isTrue);

      final legacyStore = MemoryKeyValueStore();
      await legacyStore.setString(
        kDislikeStoreKey,
        jsonEncode(<Object?>[
          _entry(ref: 'hashb', title: '晴天', at: 9).toJson(),
          '坏条目',
        ]),
      );
      final legacy = _DislikeHarness(store: legacyStore);
      addTearDown(legacy.dispose);
      await legacy.boot();
      expect(legacy.state.items.map((e) => e.ref).toList(), <String>['hashb']);
    });

    test('超过上限按时间淘汰最旧的，最多保留 500 条', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        for (var i = 1; i <= kDislikeLimit; i++)
          _entry(ref: 'h$i', title: '歌$i', artist: '歌手', at: i),
      ]);
      final h = _DislikeHarness(store: store);
      addTearDown(h.dispose);
      await h.boot();
      expect(h.state.items, hasLength(kDislikeLimit));

      await h.controller.dislike(kTrackA);
      expect(h.state.items, hasLength(kDislikeLimit));
      expect(h.state.isDisliked(kTrackA), isTrue);
      expect(
        h.state.items.any((item) => item.ref == 'h1'),
        isFalse,
        reason: '最旧的被淘汰',
      );
      expect(h.state.items.any((item) => item.ref == 'h2'), isTrue);
    });

    test('undislike 与按条目恢复推荐都会移除并落盘', () async {
      final store = MemoryKeyValueStore();
      final h = _DislikeHarness(store: store);
      addTearDown(h.dispose);
      await h.boot();
      await h.controller.dislike(kTrackA);
      await h.controller.dislike(kQqTrackA); // 同一首，不重复
      await h.controller.dislike(kTrackB);
      expect(h.state.items, hasLength(2));

      await h.controller.undislike(kQqTrackA);
      expect(h.state.isDisliked(kTrackA), isFalse);
      expect(h.state.isDisliked(kTrackB), isTrue);
      expect(h.state.items, hasLength(1));
      expect(h.state.isDisliked(kQqTrackA), isFalse);

      final entry = h.state.items.single;
      await h.controller.undislikeEntry(entry);
      expect(h.state.items, isEmpty);
      expect(await store.getString(kDislikeStoreKey), contains('"items":[]'));
      // 再删一次不报错。
      await h.controller.undislikeEntry(entry);
      await h.controller.undislike(kTrackB);
    });
  });

  group('不喜欢控制器（已登录同步官方）', () {
    test('酷狗曲目：写官方黑名单成功才更新本地并标记 synced', () async {
      final store = MemoryKeyValueStore();
      final h = _DislikeHarness(loggedIn: true, store: store);
      addTearDown(h.dispose);
      await h.boot();
      expect(h.api.fetchCalls, greaterThanOrEqualTo(1));
      expect(h.state.syncError, isNull);

      final outcome = await h.controller.dislike(kTrackA);
      expect(outcome.loggedIn, isTrue);
      expect(outcome.synced, isTrue);
      expect(outcome.matchFailed, isFalse);
      expect(outcome.message, contains('会少推类似的歌'));
      expect(h.api.edits, hasLength(1));
      final edit = h.api.edits.single;
      expect(edit.add, isTrue);
      expect(edit.items.single.hash.toLowerCase(), 'hasha');
      expect(edit.items.single.name, '周杰伦 - 稻香');
      expect(edit.items.single.mixsongid, '1001');

      final entry = h.state.items.single;
      expect(entry.ref, 'hasha');
      expect(entry.title, '稻香');
      expect(entry.artist, '周杰伦');
      expect(entry.synced, isTrue);
      expect(entry.mixsongid, '1001');
      expect(h.state.isDisliked(kQqTrackA), isTrue);
      expect(
        await store.getString(kDislikeStoreKey),
        contains('"synced":true'),
      );
    });

    test('官方写入失败：抛错且本地状态不变，不假装成功', () async {
      final store = MemoryKeyValueStore();
      final h = _DislikeHarness(loggedIn: true, store: store);
      addTearDown(h.dispose);
      await h.boot();
      h.api.failEdit = true;

      await expectLater(
        h.controller.dislike(kTrackA),
        throwsA(isA<AccountHttpException>()),
      );
      expect(h.state.items, isEmpty);
      expect(h.state.isDisliked(kTrackA), isFalse);
      expect(h.state.isBusy(kTrackA), isFalse);
      expect(await store.getString(kDislikeStoreKey), isNot(contains('稻香')));

      // 失败后重试成功可以正常写入。
      h.api.failEdit = false;
      final outcome = await h.controller.dislike(kTrackA);
      expect(outcome.synced, isTrue);
      expect(h.state.isDisliked(kTrackA), isTrue);
    });

    test('跨源曲目：搜到酷狗同款就用酷狗 hash 写黑名单', () async {
      final h = _DislikeHarness(loggedIn: true);
      addTearDown(h.dispose);
      h.kugou.onSearch = (keyword) async =>
          SearchResult(tracks: <Track>[kTrackB, kTrackC, kTrackA], total: 3);
      await h.boot();

      final outcome = await h.controller.dislike(kQqTrackA);
      expect(outcome.synced, isTrue);
      expect(outcome.matchFailed, isFalse);
      final edit = h.api.edits.single;
      expect(edit.add, isTrue);
      expect(edit.items.single.hash, 'hashA');
      expect(edit.items.single.name, '周杰伦 - 稻香');
      expect(edit.items.single.mixsongid, '1001');
      final entry = h.state.items.single;
      expect(entry.ref, 'hasha');
      expect(entry.title, '稻香');
      expect(entry.synced, isTrue);
    });

    test('跨源曲目在酷狗搜不到同款：只在本机生效并提示 matchFailed', () async {
      final h = _DislikeHarness(loggedIn: true);
      addTearDown(h.dispose);
      h.kugou.onSearch = (_) async =>
          SearchResult(tracks: <Track>[kTrackA, kTrackB], total: 2);
      await h.boot();

      final foreign = Track(
        id: 'qq:foreign',
        source: MusicSource.qq,
        title: '没有这首歌',
        artist: '某个歌手',
        ref: 'foreign',
      );
      final outcome = await h.controller.dislike(foreign);
      expect(outcome.loggedIn, isTrue);
      expect(outcome.synced, isFalse);
      expect(outcome.matchFailed, isTrue);
      expect(outcome.message, contains('仅在本机生效'));
      expect(h.api.edits, isEmpty);
      final entry = h.state.items.single;
      expect(entry.ref, '');
      expect(entry.synced, isFalse);
      expect(h.state.isDisliked(foreign), isTrue);
    });

    test('已喜欢的歌点不喜欢：先取消喜欢再写黑名单；取消失败就不继续', () async {
      final api = FakeCloudGateway()
        ..playlists = <CloudPlaylist>[
          const CloudPlaylist(
            listid: '1',
            gid: 'g1',
            name: '我喜欢的音乐',
            count: 1,
            isOwn: true,
            isLike: true,
          ),
        ]
        ..liked = <Track>[_withFile(kTrackA, 'file-A')];
      final h = _DislikeHarness(loggedIn: true, api: api);
      addTearDown(h.dispose);
      h.container.listen(cloudLibraryControllerProvider, (_, _) {});
      await h.boot();
      await h.settle(80);
      expect(
        h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
        isTrue,
      );

      // 先模拟取消喜欢失败：不能继续写黑名单。
      api.failRemove = true;
      await expectLater(
        h.controller.dislike(kTrackA),
        throwsA(isA<AccountHttpException>()),
      );
      expect(h.state.isDisliked(kTrackA), isFalse);
      expect(api.edits, isEmpty);
      expect(
        h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
        isTrue,
      );

      api.failRemove = false;
      final outcome = await h.controller.dislike(kTrackA);
      expect(outcome.synced, isTrue);
      expect(api.removedFileIds, <String>['file-A']);
      expect(api.edits.single.add, isTrue);
      expect(
        h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
        isFalse,
      );
      expect(h.state.isDisliked(kTrackA), isTrue);
    });

    test('取消不喜欢会删官方黑名单；删官方失败时保持原状态', () async {
      final store = MemoryKeyValueStore();
      final h = _DislikeHarness(loggedIn: true, store: store);
      addTearDown(h.dispose);
      await h.boot();
      await h.controller.dislike(kTrackB);
      expect(h.api.edits, hasLength(1));

      h.api.failEdit = true;
      await expectLater(
        h.controller.undislike(kTrackB),
        throwsA(isA<AccountHttpException>()),
      );
      expect(h.state.isDisliked(kTrackB), isTrue);
      expect(h.state.items, hasLength(1));
      expect(h.api.edits, hasLength(1), reason: '失败请求没有记入成功列表');

      h.api.failEdit = false;
      await h.controller.undislike(kTrackB);
      expect(h.state.items, isEmpty);
      expect(h.api.edits, hasLength(2));
      final removal = h.api.edits.last;
      expect(removal.add, isFalse);
      expect(removal.items.single.hash, 'hashb');
      expect(removal.items.single.name, '周杰伦 - 晴天');
      expect(removal.items.single.mixsongid, '1002');
    });

    test('仅本地的条目（没匹配到酷狗）恢复时不调官方接口', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        _entry(ref: '', title: '只在本地', artist: '某人', at: 5),
      ]);
      final h = _DislikeHarness(loggedIn: true, store: store);
      addTearDown(h.dispose);
      await h.boot();
      expect(
        h.state.isDisliked(
          Track(
            id: 'qq:local-only',
            source: MusicSource.qq,
            title: '只在本地',
            artist: '某人',
            ref: 'x',
          ),
        ),
        isTrue,
      );

      await h.controller.undislikeEntry(h.state.items.single);
      expect(h.state.items, isEmpty);
      expect(h.api.edits, isEmpty);
    });

    test('清空：先删官方全部已同步条目，失败不清本地，成功清空', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        _entry(ref: '', title: '只在本地', artist: '某人', at: 1),
      ]);
      final api = FakeCloudGateway()
        ..remote = <DislikedTrack>[
          _entry(
            ref: 'hasha',
            title: '稻香',
            artist: '周杰伦',
            at: 2,
            synced: true,
            mixsongid: '1001',
          ),
        ];
      final h = _DislikeHarness(loggedIn: true, store: store, api: api);
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(60);
      expect(h.state.items, hasLength(2));

      h.api.failEdit = true;
      await expectLater(
        h.controller.clearAll(),
        throwsA(isA<AccountHttpException>()),
      );
      expect(h.state.items, hasLength(2));

      h.api.failEdit = false;
      await h.controller.clearAll();
      expect(h.state.items, isEmpty);
      expect(h.api.edits, hasLength(1));
      expect(h.api.edits.single.add, isFalse);
      expect(
        h.api.edits.single.items.map((item) => item.hash).toList(),
        <String>['hasha'],
      );
      expect(await store.getString(kDislikeStoreKey), contains('"items":[]'));
    });

    test('登录后拉取官方列表合并：官方为准、未同步本地条目补传、无 hash 的留本地', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        // 已同步但官方已删 → 以官方为准丢弃。
        _entry(ref: 'hasha', title: '稻香', artist: '周杰伦', at: 5, synced: true),
        // 未同步且有 hash → 保留并补传。
        _entry(
          ref: 'hashc',
          title: '青花瓷',
          artist: '周杰伦',
          at: 6,
          mixsongid: '1003',
        ),
        // 未同步且没有 hash → 只留本地。
        _entry(ref: '', title: '只在本地', artist: '某人', at: 7),
        // 官方已有同款 → 用官方条目，不重复补传。
        _entry(ref: 'hashb', title: '晴天（本地旧名）', artist: '周杰伦', at: 8),
      ]);
      final api = FakeCloudGateway()
        ..remote = <DislikedTrack>[
          _entry(
            ref: 'hashb',
            title: '晴天',
            artist: '周杰伦',
            at: 1000,
            synced: true,
            mixsongid: '1002',
          ),
          _entry(
            ref: 'hashd',
            title: '夜曲',
            artist: '周杰伦',
            at: 2000,
            synced: true,
            mixsongid: '1004',
          ),
        ];
      final h = _DislikeHarness(loggedIn: true, store: store, api: api);
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(60);

      final refs = h.state.items.map((item) => item.ref).toList();
      expect(refs, containsAll(<String>['hashb', 'hashc', 'hashd', '']));
      expect(refs, isNot(contains('hasha')));
      expect(h.state.items, hasLength(4));
      final b = h.state.items.firstWhere((item) => item.ref == 'hashb');
      expect(b.title, '晴天', reason: '官方条目优先');
      expect(b.at, 1000);
      final c = h.state.items.firstWhere((item) => item.ref == 'hashc');
      expect(c.synced, isTrue, reason: '补传成功后标记已同步');
      expect(c.mixsongid, '1003');

      expect(api.edits, hasLength(1));
      expect(api.edits.single.add, isTrue);
      expect(api.edits.single.items.map((item) => item.hash).toList(), <String>[
        'hashc',
      ]);
      expect(api.edits.single.items.single.name, '周杰伦 - 青花瓷');
      expect(h.state.syncing, isFalse);
      expect(h.state.syncError, isNull);
      final saved = await store.getString(kDislikeStoreKey);
      expect(saved, contains('"ref":"hashc"'));
      expect(saved, contains('"synced":true'));
    });

    test('拉取官方列表失败：保留本地条目并暴露同步错误，可重试恢复', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        _entry(
          ref: 'hashc',
          title: '青花瓷',
          artist: '周杰伦',
          at: 6,
          mixsongid: '1003',
        ),
      ]);
      final h = _DislikeHarness(loggedIn: true, store: store);
      addTearDown(h.dispose);
      h.api.failFetch = true;
      await h.boot();
      await h.settle(60);

      expect(h.state.items, hasLength(1));
      expect(h.state.isDisliked(kTrackC), isTrue);
      expect(h.state.syncing, isFalse);
      expect(h.state.syncError, contains('读取官方不喜欢失败'));
      expect(h.api.edits, isEmpty);

      h.api.failFetch = false;
      await h.controller.refreshFromAccount();
      expect(h.state.syncError, isNull);
      expect(h.state.items.single.synced, isTrue);
      expect(h.api.edits, hasLength(1));
    });

    test('拉取官方列表期间刚标的不喜欢不会被旧快照覆盖（竞态）', () async {
      final h = _DislikeHarness(loggedIn: true);
      addTearDown(h.dispose);
      await h.boot();

      h.api.fetchGate = Completer<void>();
      final refresh = h.controller.refreshFromAccount();
      await h.settle(10);
      expect(h.state.syncing, isTrue);

      // 拉取请求还没回来时，用户标了不喜欢并已写入官方。
      final outcome = await h.controller.dislike(kTrackA);
      expect(outcome.synced, isTrue);
      expect(h.api.edits, hasLength(1));

      // 官方响应（旧快照）不含刚写入的《稻香》。
      h.api.remote = <DislikedTrack>[
        _entry(
          ref: 'hashz',
          title: '窗外的泪光',
          artist: '浅浅微醺',
          at: 9,
          mixsongid: '9001',
          synced: true,
        ),
      ];
      h.api.fetchGate!.complete();
      await refresh;

      expect(h.state.syncing, isFalse);
      expect(h.state.isDisliked(kTrackA), isTrue, reason: '刚标的不喜欢不能被丢弃');
      expect(h.state.items, hasLength(2));
      expect(h.state.items.any((item) => item.title == '窗外的泪光'), isTrue);

      // 下次同步时官方列表为准：不在官方列表里的 synced 条目（别的设备已恢复）会被清掉。
      h.api.fetchGate = null;
      h.api.remote = <DislikedTrack>[
        _entry(
          ref: 'hasha',
          title: '稻香',
          artist: '周杰伦',
          at: 1,
          mixsongid: '1001',
          synced: true,
        ),
      ];
      await h.controller.refreshFromAccount();
      expect(h.state.items, hasLength(1));
      expect(h.state.isDisliked(kTrackA), isTrue);
      expect(h.state.items.any((item) => item.title == '窗外的泪光'), isFalse);
    });

    test('退出登录后不再调官方接口，本地已同步条目仍生效', () async {
      final h = _DislikeHarness(loggedIn: true);
      addTearDown(h.dispose);
      await h.boot();
      await h.controller.dislike(kTrackA);
      expect(h.api.edits, hasLength(1));

      // 未登录的控制器状态：只做本地删除。
      final local = _DislikeHarness(store: h.store);
      addTearDown(local.dispose);
      await local.boot();
      expect(local.state.isDisliked(kTrackA), isTrue);
      await local.controller.undislike(kTrackA);
      expect(local.state.items, isEmpty);
      expect(h.api.edits, hasLength(1), reason: '未登录时不会发删除请求');
    });
  });

  group('不喜欢按平台隔离与 QQ 音乐同步', () {
    Track qqTrack({
      String ref = 'midA',
      String title = '稻香',
      String artist = '周杰伦',
      Map<String, Object?> data = const <String, Object?>{},
    }) {
      return Track(
        id: 'qq:$ref',
        source: MusicSource.qq,
        title: title,
        artist: artist,
        ref: ref,
        data: data,
      );
    }

    FakeCloudGateway qqGateway() {
      return FakeCloudGateway()
        ..supportedSources.addAll(<String>['kugou', 'qq'])
        ..dislikeSupportedSources.addAll(<String>['kugou', 'qq']);
    }

    test('官方条目标识：优先 dislikeRef，其次 QQ 数字歌曲 id，最后回退 track.ref', () {
      expect(
        trackOfficialDislikeRef(
          qqTrack(
            data: <String, Object?>{
              'qqSongId': 106585340,
              'dislikeRef': ' 999 ',
            },
          ),
        ),
        '999',
      );
      expect(
        trackOfficialDislikeRef(
          qqTrack(data: <String, Object?>{'qqSongId': 106585340}),
        ),
        '106585340',
      );
      expect(
        trackOfficialDislikeRef(qqTrack(ref: 'midA')),
        'midA',
        reason: 'QQ 没有数字 id 时回退 mid（原始大小写），匹配不到官方条目',
      );
      expect(trackOfficialDislikeRef(kTrackA), 'hashA');

      // 旧数据没有 src 时保持空串，交给控制器迁移认领。
      final legacy = DislikedTrack.fromJson(<String, Object?>{
        'ref': 'hashA',
        'title': '稻香',
        'artist': '周杰伦',
        'at': 1,
      });
      expect(legacy!.sourceId, isEmpty);
      final scoped = DislikedTrack.fromJson(<String, Object?>{
        'src': 'qq',
        'ref': '106585340',
        'title': '稻香',
        'artist': '周杰伦',
        'at': 1,
        'synced': true,
      });
      expect(scoped!.sourceId, 'qq');
      expect(scoped.synced, isTrue);

      // QQ 条目同源按数字 id 优先匹配；不同 id 但同歌名同歌手仍算同一首。
      final entry = DislikedTrack(
        sourceId: 'qq',
        ref: '106585340',
        title: '别的标题',
        artist: '别人',
        at: 1,
        synced: true,
      );
      expect(
        entry.matches(qqTrack(data: <String, Object?>{'qqSongId': 106585340})),
        isTrue,
      );
      expect(
        entry.matches(
          qqTrack(
            title: '稻香',
            artist: '周杰伦',
            data: <String, Object?>{'qqSongId': 1},
          ),
        ),
        isFalse,
        reason: '同源 id 不同且标题歌手也不同，不算同一首',
      );
    });

    test('QQ 账号：同源曲目按数字歌曲 id 写入 QQ 官方黑名单，不碰酷狗', () async {
      final store = MemoryKeyValueStore();
      final api = qqGateway();
      final h = _DislikeHarness(
        store: store,
        api: api,
        sourceId: 'qq',
        loggedIn: true,
      );
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(60);
      expect(api.requestedDislikeSources, <String>['qq']);
      expect(h.api.edits, isEmpty);

      final track = qqTrack(data: <String, Object?>{'qqSongId': 106585340});
      final outcome = await h.controller.dislike(track);
      expect(outcome.synced, isTrue);
      expect(outcome.matchFailed, isFalse);
      expect(outcome.message, '已标为不喜欢，会少推类似的歌');
      expect(h.state.items, hasLength(1));
      expect(h.state.items.single.sourceId, 'qq');
      expect(h.state.items.single.ref, '106585340');
      expect(h.state.isDisliked(track), isTrue);
      expect(api.edits, hasLength(1));
      final edit = api.edits.single;
      expect(edit.sourceId, 'qq');
      expect(edit.add, isTrue);
      expect(edit.items.single.hash, '106585340');
      expect(edit.items.single.name, '周杰伦 - 稻香');

      final saved = await store.getString(kDislikeStoreKey);
      expect(saved, contains('"src":"qq"'));
      expect(saved, contains('"ref":"106585340"'));

      // 列表页恢复推荐：只发 QQ 平台的取消写入。
      await h.controller.undislikeEntry(h.state.items.single);
      expect(api.edits, hasLength(2));
      expect(api.edits.last.sourceId, 'qq');
      expect(api.edits.last.add, isFalse);
      expect(api.edits.last.items.single.hash, '106585340');
      expect(h.state.items, isEmpty);
    });

    test('QQ 账号 + 酷狗来源歌曲：按 QQ 曲库匹配同款后写 QQ 数字 id，匹配不到只在本机生效', () async {
      final api = qqGateway();
      final searches = <String>[];
      final qqClient = FakeSourceClient(
        MusicSource.qq,
        onSearch: (keyword) async {
          searches.add(keyword);
          return SearchResult(
            tracks: <Track>[
              qqTrack(
                ref: 'midX',
                title: '夜曲',
                artist: '周杰伦',
                data: <String, Object?>{'qqSongId': 97773},
              ),
            ],
            total: 1,
          );
        },
      );
      final h = _DislikeHarness(
        api: api,
        sourceId: 'qq',
        loggedIn: true,
        qq: qqClient,
      );
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(60);

      // 酷狗来源的一首歌（《夜曲》），当前用的是 QQ 账号。
      final kugouYequ = Track(
        id: 'kugou:hashY',
        source: MusicSource.kugou,
        title: '夜曲',
        artist: '周杰伦',
        ref: 'hashY',
      );
      final outcome = await h.controller.dislike(kugouYequ);
      expect(outcome.synced, isTrue);
      expect(searches.single, contains('夜曲'));
      expect(api.edits.single.sourceId, 'qq');
      expect(api.edits.single.items.single.hash, '97773');
      expect(api.edits.single.items.single.name, '周杰伦 - 夜曲');
      expect(h.state.items.single.ref, '97773');
      expect(h.state.items.single.sourceId, 'qq');

      // 曲库里找不到同款：只在本机生效，提示带当前平台名。
      final missing = Track(
        id: 'kugou:hashZ',
        source: MusicSource.kugou,
        title: '完全找不到的歌',
        artist: '无名',
        ref: 'hashZ',
      );
      final missOutcome = await h.controller.dislike(missing);
      expect(missOutcome.synced, isFalse);
      expect(missOutcome.matchFailed, isTrue);
      expect(missOutcome.message, '已标为不喜欢（QQ 音乐曲库里没找到同款，仅在本机生效）');
      expect(api.edits, hasLength(1), reason: '匹配不到不写官方');
      expect(h.state.items.any((item) => item.title == '完全找不到的歌'), isTrue);
    });

    test('两个平台列表严格隔离：只拉当前平台、只写当前平台，切账号看到各自的列表', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        const DislikedTrack(
          sourceId: 'qq',
          ref: '106585341',
          title: '晴天',
          artist: '周杰伦',
          at: 3000,
        ),
        const DislikedTrack(
          sourceId: 'kugou',
          ref: 'hashb',
          title: '晴天',
          artist: '周杰伦',
          at: 2000,
        ),
        // 旧数据（无 src）：未同步的纯本地条目归当前账号来源（这里先开 QQ）。
        const DislikedTrack(
          sourceId: '',
          ref: '',
          title: '七里香',
          artist: '周杰伦',
          at: 1000,
        ),
        // 旧数据（无 src）：已同步过的官方条目归属酷狗。
        const DislikedTrack(
          sourceId: '',
          ref: 'hashold',
          title: '东风破',
          artist: '周杰伦',
          at: 500,
          synced: true,
        ),
      ]);
      final api = qqGateway();
      api.remoteDislikesBySource['qq'] = <DislikedTrack>[
        const DislikedTrack(
          ref: '106585399',
          title: '夜曲',
          artist: '周杰伦',
          at: 9000,
        ),
      ];
      api.remoteDislikesBySource['kugou'] = <DislikedTrack>[
        const DislikedTrack(
          ref: 'hashk',
          title: '青花瓷',
          artist: '周杰伦',
          at: 8000,
        ),
      ];
      final h = _DislikeHarness(
        store: store,
        api: api,
        sourceId: 'qq',
        loggedIn: true,
      );
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(80);

      // 当前是 QQ 账号：只拉到 QQ 官方列表，旧数据认领为 QQ，酷狗条目不可见。
      expect(api.requestedDislikeSources, <String>['qq']);
      expect(h.state.items.every((item) => item.sourceId == 'qq'), isTrue);
      final titles = h.state.items.map((item) => item.title).toList();
      expect(titles, containsAll(<String>['晴天', '夜曲', '七里香']));
      expect(titles, isNot(contains('青花瓷')));
      expect(titles, isNot(contains('东风破')), reason: '旧官方条目归酷狗不串到 QQ');
      expect(api.edits, hasLength(1), reason: 'QQ 未同步条目补传到 QQ');
      expect(api.edits.single.sourceId, 'qq');
      expect(api.edits.single.items.single.hash, '106585341');

      // 在 QQ 账号下新标一首：只写 QQ 云端，酷狗本地条目原样保留。
      await h.controller.dislike(
        qqTrack(
          ref: 'midNew',
          title: '告白气球',
          artist: '周杰伦',
          data: <String, Object?>{'qqSongId': 106585400},
        ),
      );
      expect(api.edits, hasLength(2));
      expect(api.edits.last.sourceId, 'qq');
      expect(api.edits.last.items.single.hash, '106585400');
      expect(h.state.items.any((item) => item.title == '告白气球'), isTrue);

      // 切到酷狗账号：只看到酷狗的列表，并只拉酷狗官方列表。
      h.switchAccount(sourceId: 'kugou', loggedIn: true);
      await h.settle(80);
      expect(api.requestedDislikeSources, <String>['qq', 'kugou']);
      expect(h.state.items.every((item) => item.sourceId == 'kugou'), isTrue);
      expect(
        h.state.items.map((item) => item.title).toList(),
        containsAll(<String>['晴天', '青花瓷']),
      );
      expect(h.state.items.any((item) => item.title == '告白气球'), isFalse);
      expect(h.state.items.any((item) => item.title == '七里香'), isFalse);
      expect(
        h.state.items.any((item) => item.title == '东风破'),
        isFalse,
        reason: '旧酷狗官方条目不会因为切账号出现，官方列表里没有会被清掉',
      );

      // 在酷狗账号下操作只写酷狗云端，QQ 的云端写入次数不变。
      final editsBefore = api.edits.length;
      final qqEditCount = api.edits
          .where((edit) => edit.sourceId == 'qq')
          .length;
      final kugouNew = Track(
        id: 'kugou:hashQ',
        source: MusicSource.kugou,
        title: '龙卷风',
        artist: '周杰伦',
        ref: 'hashQ',
      );
      final kugouOutcome = await h.controller.dislike(kugouNew);
      expect(kugouOutcome.synced, isTrue);
      expect(api.edits, hasLength(editsBefore + 1));
      expect(api.edits.last.sourceId, 'kugou');
      expect(api.edits.last.items.single.hash, 'hashQ');
      expect(
        api.edits.where((edit) => edit.sourceId == 'qq').length,
        qqEditCount,
        reason: '酷狗账号下的操作不会写到 QQ',
      );
      expect(h.state.items.any((item) => item.title == '龙卷风'), isTrue);

      // 切回 QQ：官方列表按 QQ 自己的快照（含 QQ 的晴天和刚标的告白气球）合并。
      api.remoteDislikesBySource['qq'] = <DislikedTrack>[
        const DislikedTrack(
          ref: '106585399',
          title: '夜曲',
          artist: '周杰伦',
          at: 9000,
          synced: true,
        ),
        const DislikedTrack(
          ref: '106585341',
          title: '晴天',
          artist: '周杰伦',
          at: 3000,
          synced: true,
        ),
        const DislikedTrack(
          ref: '106585400',
          title: '告白气球',
          artist: '周杰伦',
          at: 9500,
          synced: true,
        ),
      ];
      h.switchAccount(sourceId: 'qq', loggedIn: true);
      await h.settle(80);
      expect(h.state.items.any((item) => item.title == '告白气球'), isTrue);
      expect(h.state.items.any((item) => item.title == '青花瓷'), isFalse);
      expect(
        h.state.items.any((item) => item.title == '龙卷风'),
        isFalse,
        reason: '酷狗账号下新标的歌不串到 QQ',
      );

      // 落盘里两个来源都在，旧条目已带上 src。
      final saved =
          (jsonDecode((await store.getString(kDislikeStoreKey))!)
                  as Map<String, dynamic>)['items']
              as List<dynamic>;
      final srcCounts = <String, int>{};
      for (final row in saved) {
        final src = (row as Map<String, dynamic>)['src'] as String;
        srcCounts[src] = (srcCounts[src] ?? 0) + 1;
      }
      expect(srcCounts['qq'], greaterThanOrEqualTo(3));
      expect(srcCounts['kugou'], greaterThanOrEqualTo(1));
      expect(srcCounts.containsKey(''), isFalse, reason: '没有未归属的旧条目');
    });

    test('后续新增平台同样隔离：不支持的平台只写本机，看不到也不影响已有平台', () async {
      final store = MemoryKeyValueStore();
      await _seedLocal(store, <DislikedTrack>[
        const DislikedTrack(
          sourceId: 'qq',
          ref: '106585341',
          title: '晴天',
          artist: '周杰伦',
          at: 3000,
          synced: true,
        ),
      ]);
      final api = qqGateway(); // 未声明支持 kuwo
      api.remoteDislikesBySource['qq'] = <DislikedTrack>[
        const DislikedTrack(
          ref: '106585341',
          title: '晴天',
          artist: '周杰伦',
          at: 3000,
          synced: true,
        ),
      ];
      final h = _DislikeHarness(
        store: store,
        api: api,
        sourceId: 'kuwo',
        loggedIn: true,
      );
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(60);
      expect(h.state.items, isEmpty, reason: '看不到 QQ 的列表');
      expect(api.fetchCalls, 0);

      final outcome = await h.controller.dislike(
        Track(
          id: 'kuwo:abc',
          source: MusicSource.kuwo,
          title: '夸我',
          artist: '某歌手',
          ref: 'abc',
        ),
      );
      expect(outcome.syncSupported, isFalse);
      expect(outcome.synced, isFalse);
      expect(outcome.message, '已标为不喜欢，当前账号仅在本机生效');
      expect(api.edits, isEmpty);
      expect(h.state.items.single.sourceId, 'kuwo');

      // 切回 QQ 账号：QQ 的列表完好，酷我的条目不串过去。
      h.switchAccount(sourceId: 'qq', loggedIn: true);
      await h.settle(80);
      expect(h.state.items.map((item) => item.ref).toList(), <String>[
        '106585341',
      ]);
      expect(api.requestedDislikeSources, <String>['qq']);
    });

    test('QQ 账号未登录：提示登录后会同步到官方，不调用官方接口也不写其他平台', () async {
      final api = qqGateway();
      final h = _DislikeHarness(
        api: api,
        sourceId: 'qq',
        loggedIn: false,
        pluginRunning: true,
      );
      addTearDown(h.dispose);
      await h.boot();
      await h.settle(60);
      expect(h.state.items, isEmpty);
      expect(api.fetchCalls, 0);

      final outcome = await h.controller.dislike(
        qqTrack(data: <String, Object?>{'qqSongId': 106585340}),
      );
      expect(outcome.loggedIn, isFalse);
      expect(outcome.syncSupported, isTrue);
      expect(outcome.message, '已标为不喜欢，登录QQ 音乐账号后会同步到官方');
      expect(api.edits, isEmpty);
      expect(h.state.items.single.sourceId, 'qq');
      expect(h.state.items.single.synced, isFalse);
    });
  });
}
