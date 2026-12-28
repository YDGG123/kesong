import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/fm_controller.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/account/plugin_account_cloud.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/dislike_actions.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cloud_adapter.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

/// 插件来源的测试曲目（`source` 与来源 id 一致）。
Track _trackFor(String sourceId, String ref, String title) {
  final source = sourceId == 'qq'
      ? MusicSource.qq
      : MusicSource.fromId(sourceId);
  return Track(
    id: '$sourceId:$ref',
    source: source,
    title: title,
    artist: '周杰伦',
    ref: ref,
    album: '测试专辑',
    duration: 200,
    quality: 'flac',
  );
}

/// 网易云这类没有账号级统一「不喜欢列表」的插件来源。
Track _ntTrack(String ref, String title) => _trackFor('netease', ref, title);

Track _qqTrack(String ref, String title) => _trackFor('qq', ref, title);

ActiveAccount _activeFor(String sourceId) {
  final isNetease = sourceId == 'netease';
  final name = isNetease ? '网易云音乐' : 'QQ 音乐';
  return ActiveAccount(
    state: AccountState(
      session: AccountSession(
        token: 'plugin:$sourceId',
        userid: isNetease ? 'u-netease' : 'u-$sourceId',
        nickname: isNetease ? '云村用户' : 'QQ 用户',
      ),
      ready: true,
      accountLabel: name,
    ),
    pluginId: 'official-$sourceId',
    sourceId: sourceId,
    sourceName: name,
    shortName: isNetease ? '网易云' : 'QQ',
  );
}

class _Harness {
  _Harness({String sourceId = 'netease', MemoryKeyValueStore? store})
    : store = store ?? MemoryKeyValueStore(),
      gateway = FakeCloudGateway()..supportedSources.add(sourceId) {
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(this.store),
        playbackClockProvider.overrideWithValue(
          PlaybackClock(nowMicros: () => 0),
        ),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(FakePlayerEngine()),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(
            kugou: FakeKugouClient(),
            qq: FakeSourceClient(MusicSource.qq),
          ),
        ),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        sourceClientsProvider.overrideWithValue(
          <MusicSource, MusicSourceClient>{
            MusicSource.qq: FakeSourceClient(MusicSource.qq),
          },
        ),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(loggedIn: true, sourceId: sourceId),
        ),
        activeAccountProvider.overrideWith((ref) => _activeFor(sourceId)),
        pluginCloudLibraryActiveProvider.overrideWithValue(true),
        pluginCloudRecommendationsActiveProvider.overrideWithValue(true),
        pluginCloudMutationsActiveProvider.overrideWithValue(true),
      ],
    );
    container.listen(dislikeControllerProvider, (_, _) {});
    container.listen(cloudLibraryControllerProvider, (_, _) {});
    container.listen(fmControllerProvider, (_, _) {});
  }

  final MemoryKeyValueStore store;
  final FakeCloudGateway gateway;
  late final ProviderContainer container;

  Future<void> settle([int ms = 30]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  Future<void> loadDaily(List<Track> tracks) async {
    gateway.dailyTracks = tracks;
    await settle();
    await container
        .read(cloudLibraryControllerProvider.notifier)
        .loadDaily(force: true);
    expect(container.read(cloudLibraryControllerProvider).dailyTracks, tracks);
  }

  Future<void> dispose() async => container.dispose();
}

Future<ScaffoldMessengerState> _pumpMessenger(WidgetTester tester) async {
  late ScaffoldMessengerState messenger;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) {
            messenger = ScaffoldMessenger.of(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    ),
  );
  return messenger;
}

Future<void> _drainSnackBar(WidgetTester tester) async {
  // 先让入场动画走完（此时才开始计时自动收起），再推进到自动收起并等退场动画结束。
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(seconds: 5));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('不喜欢结果文案按场景区分', () {
    DislikeOutcome outcome({
      bool loggedIn = true,
      bool syncSupported = true,
      bool matchFailed = false,
      DislikeFeedbackScene scene = DislikeFeedbackScene.none,
      bool failed = false,
    }) {
      return DislikeOutcome(
        loggedIn: loggedIn,
        synced: false,
        matchFailed: matchFailed,
        syncSupported: syncSupported,
        accountLabel: '网易云音乐',
        scene: scene,
        sceneFeedbackFailed: failed,
      );
    }

    test('支持统一「不喜欢列表」的来源文案保持不变', () {
      expect(outcome().message, '已标为不喜欢，会少推类似的歌');
      expect(outcome(loggedIn: false).message, '已标为不喜欢，登录网易云音乐账号后会同步到官方');
      expect(
        outcome(matchFailed: true).message,
        '已标为不喜欢（网易云音乐曲库里没找到同款，仅在本机生效）',
      );
    });

    test('无统一列表的来源按场景给出提示，失败时说明仅本机生效', () {
      expect(outcome(syncSupported: false).message, '已标为不喜欢，当前账号仅在本机生效');
      expect(
        outcome(syncSupported: false, scene: DislikeFeedbackScene.fm).message,
        '已标为不喜欢，私人漫游会少推这类歌',
      );
      expect(
        outcome(
          syncSupported: false,
          scene: DislikeFeedbackScene.fm,
          failed: true,
        ).message,
        '已标为不喜欢，但私人漫游反馈没成功，仅在本机生效',
      );
      expect(
        outcome(
          syncSupported: false,
          scene: DislikeFeedbackScene.daily,
        ).message,
        '已标为不喜欢，每日推荐会少推这类歌',
      );
      expect(
        outcome(
          syncSupported: false,
          scene: DislikeFeedbackScene.daily,
          failed: true,
        ).message,
        '已标为不喜欢，但每日推荐反馈没成功，仅在本机生效',
      );
    });

    test('copyWith 只改场景字段，其他字段保持', () {
      final base = outcome(syncSupported: false, loggedIn: false);
      final next = base.copyWith(
        scene: DislikeFeedbackScene.daily,
        sceneFeedbackFailed: true,
      );
      expect(next.loggedIn, isFalse);
      expect(next.syncSupported, isFalse);
      expect(next.synced, isFalse);
      expect(next.scene, DislikeFeedbackScene.daily);
      expect(next.sceneFeedbackFailed, isTrue);
    });
  });

  group('每日推荐替换新歌并入缓存', () {
    test('新歌追加到当天日推并写缓存；同 id / 同曲不重复；非当前来源忽略', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      final b = _ntTrack('12', '晴天');
      await h.loadDaily(<Track>[a, b]);

      final c = _ntTrack('13', '七里香');
      final sameAsA = Track(
        id: 'netease:other-id',
        source: MusicSource.fromId('netease'),
        title: '稻香',
        artist: '周杰伦',
        ref: '11',
      );
      final sameIdAsB = _ntTrack('12', '晴天');
      final otherSource = kTrackA;
      await h.container
          .read(cloudLibraryControllerProvider.notifier)
          .mergeDailyReplacements(<Track>[
            c,
            sameAsA,
            sameIdAsB,
            otherSource,
            c,
          ]);

      final state = h.container.read(cloudLibraryControllerProvider);
      expect(state.dailyTracks.map((t) => t.ref).toList(), <String>[
        '11',
        '12',
        '13',
      ]);
      final cached = jsonDecode(
        (await h.store.getString('kesong.fm.daily.v1.netease'))!,
      ) as Map<String, dynamic>;
      expect(cached['date'], state.dailyDate);
      expect(
        (cached['tracks'] as List<dynamic>)
            .map((row) => (row as Map<String, dynamic>)['ref'])
            .toList(),
        <String>['11', '12', '13'],
      );
    });

    test('当天日推为空或缓存不是今天时不合并', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      h.gateway.dailyTracks = const <Track>[];
      await h.settle();
      final c = _ntTrack('13', '七里香');
      expect(
        h.container.read(cloudLibraryControllerProvider).dailyTracks,
        isEmpty,
      );
      await h.container
          .read(cloudLibraryControllerProvider.notifier)
          .mergeDailyReplacements(<Track>[c]);
      expect(
        h.container.read(cloudLibraryControllerProvider).dailyTracks,
        isEmpty,
      );

      final store = MemoryKeyValueStore();
      await store.setString(
        'kesong.fm.daily.v1.netease',
        jsonEncode(<String, Object?>{
          'date': '2000-01-01',
          'tracks': <Object?>[_ntTrack('11', '稻香').toJson()],
        }),
      );
      final stale = _Harness(store: store);
      addTearDown(stale.dispose);
      stale.gateway.failDaily = true;
      await stale.settle();
      final before = stale.container
          .read(cloudLibraryControllerProvider)
          .dailyTracks;
      expect(before, hasLength(1));
      await stale.container
          .read(cloudLibraryControllerProvider.notifier)
          .mergeDailyReplacements(<Track>[c]);
      expect(
        stale.container.read(cloudLibraryControllerProvider).dailyTracks.length,
        1,
        reason: '非今天的缓存不并入替换新歌',
      );
    });
  });

  group('每日推荐点「不喜欢」触发场景反馈', () {
    testWidgets('反馈成功：调插件并返回替换新歌、合并进当天日推、提示日推场景', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      final b = _ntTrack('12', '晴天');
      final c = _ntTrack('13', '七里香');
      await tester.runAsync(() async => h.loadDaily(<Track>[a, b]));

      h.gateway.dailyFeedbackSources.add('netease');
      h.gateway.dailyFeedbackResult = <Track>[c];
      final messenger = await _pumpMessenger(tester);

      await tester.runAsync(
        () => dislikeTrackFromUi(
          container: h.container,
          track: b,
          messenger: messenger,
        ),
      );
      await tester.pump();

      expect(h.gateway.dailyFeedbackCalls, hasLength(1));
      expect(h.gateway.dailyFeedbackCalls.single.sourceId, 'netease');
      expect(h.gateway.dailyFeedbackCalls.single.track.ref, '12');
      expect(h.container.read(dislikeControllerProvider).isDisliked(b), isTrue);
      expect(
        h.container
            .read(cloudLibraryControllerProvider)
            .dailyTracks
            .map((t) => t.ref)
            .toList(),
        <String>['11', '12', '13'],
        reason: '原始日推保留（展示层隐藏），替换新歌追加到末尾',
      );
      expect(find.text('已标为不喜欢，每日推荐会少推这类歌'), findsOneWidget);
      await _drainSnackBar(tester);
    });

    testWidgets('反馈失败不阻断本地标记，并提示仅本机生效', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      final b = _ntTrack('12', '晴天');
      await tester.runAsync(() async => h.loadDaily(<Track>[a, b]));
      h.gateway.dailyFeedbackSources.add('netease');
      h.gateway.failDailyFeedback = true;
      final messenger = await _pumpMessenger(tester);

      await tester.runAsync(
        () => dislikeTrackFromUi(
          container: h.container,
          track: b,
          messenger: messenger,
        ),
      );
      await tester.pump();

      expect(h.gateway.dailyFeedbackCalls, hasLength(1));
      expect(h.container.read(dislikeControllerProvider).isDisliked(b), isTrue);
      expect(
        h.container.read(cloudLibraryControllerProvider).dailyTracks,
        hasLength(2),
      );
      expect(find.text('已标为不喜欢，但每日推荐反馈没成功，仅在本机生效'), findsOneWidget);
      await _drainSnackBar(tester);
    });

    testWidgets('不在今天日推里的歌不触发日推反馈，只在本机生效', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      await tester.runAsync(() async => h.loadDaily(<Track>[a]));
      h.gateway.dailyFeedbackSources.add('netease');
      h.gateway.dailyFeedbackResult = <Track>[_ntTrack('99', '不该出现')];
      final other = _ntTrack('77', '另一个歌');
      final messenger = await _pumpMessenger(tester);

      await tester.runAsync(
        () => dislikeTrackFromUi(
          container: h.container,
          track: other,
          messenger: messenger,
        ),
      );
      await tester.pump();

      expect(h.gateway.dailyFeedbackCalls, isEmpty);
      expect(
        h.container.read(cloudLibraryControllerProvider).dailyTracks,
        hasLength(1),
      );
      expect(find.text('已标为不喜欢，当前账号仅在本机生效'), findsOneWidget);
      await _drainSnackBar(tester);
    });

    testWidgets('插件未实现 reportDailyFeedback：不调用，只在本机生效', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      await tester.runAsync(() async => h.loadDaily(<Track>[a]));
      final messenger = await _pumpMessenger(tester);

      await tester.runAsync(
        () => dislikeTrackFromUi(
          container: h.container,
          track: a,
          messenger: messenger,
        ),
      );
      await tester.pump();

      expect(h.gateway.dailyFeedbackCalls, isEmpty);
      expect(h.container.read(dislikeControllerProvider).isDisliked(a), isTrue);
      expect(find.text('已标为不喜欢，当前账号仅在本机生效'), findsOneWidget);
      await _drainSnackBar(tester);
    });

    testWidgets('恢复推荐只在本地恢复，不撤回云端也不移除替换新歌', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      final b = _ntTrack('12', '晴天');
      final c = _ntTrack('13', '七里香');
      await tester.runAsync(() async => h.loadDaily(<Track>[a, b]));
      h.gateway.dailyFeedbackSources.add('netease');
      h.gateway.dailyFeedbackResult = <Track>[c];
      final messenger = await _pumpMessenger(tester);

      await tester.runAsync(
        () => dislikeTrackFromUi(
          container: h.container,
          track: b,
          messenger: messenger,
        ),
      );
      await tester.pump();
      await _drainSnackBar(tester);

      await tester.runAsync(
        () => restoreDislikedFromUi(
          container: h.container,
          track: b,
          messenger: messenger,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(
        h.container.read(dislikeControllerProvider).isDisliked(b),
        isFalse,
      );
      expect(h.gateway.dailyFeedbackCalls, hasLength(1), reason: '不会重复反馈或撤回');
      expect(
        h.container
            .read(cloudLibraryControllerProvider)
            .dailyTracks
            .map((t) => t.ref)
            .toList(),
        <String>['11', '12', '13'],
      );
      expect(find.text('已恢复推荐《晴天》，仅在本机恢复显示'), findsOneWidget);
      await _drainSnackBar(tester);
    });
  });

  group('私人漫游点「不喜欢」走垃圾桶场景', () {
    test('发 garbage 反馈，提示私人漫游场景，不触发日推反馈', () async {
      final h = _Harness(sourceId: 'qq');
      addTearDown(h.dispose);
      final a = _qqTrack('m1', '一路向北');
      final b = _qqTrack('m2', '搁浅');
      await h.settle();
      h.gateway.fmTracks = <Track>[a, b];
      final fm = h.container.read(fmControllerProvider.notifier);
      fm.reportDebounce = Duration.zero;
      await fm.openChannel(
        const FmMode(
          id: 'fm',
          label: '私人漫游',
          hint: '私人 FM',
          group: 'you',
          personal: true,
        ),
      );
      await h.settle();
      expect(
        h.container.read(fmControllerProvider).active,
        isFalse,
        reason: '打开私人漫游页不再自动开播，等用户点开始收听',
      );
      expect(h.container.read(playerControllerProvider).track, isNull);
      await fm.start();
      await h.settle();
      expect(h.container.read(fmControllerProvider).active, isTrue);
      expect(h.container.read(playerControllerProvider).queueOrigin, 'fm');
      expect(h.container.read(playerControllerProvider).track?.ref, 'm1');
      final before = h.gateway.fmFeedbacks.length;

      await dislikeTrackFromUi(container: h.container, track: a);
      await h.settle(60);

      final sent = h.gateway.fmFeedbacks.sublist(before);
      expect(sent.any((f) => f.action == 'garbage' && f.garbage), isTrue);
      expect(h.gateway.dailyFeedbackCalls, isEmpty);
      expect(h.container.read(dislikeControllerProvider).isDisliked(a), isTrue);
      expect(
        h.container.read(playerControllerProvider).track?.ref,
        'm2',
        reason: '不喜欢正在播的 FM 歌后切下一首',
      );
    });

    test('单曲私人漫游点「不喜欢」时立刻切到垃圾桶返回的新歌并清掉这首歌', () async {
      final h = _Harness(sourceId: 'qq');
      addTearDown(h.dispose);
      final a = _qqTrack('m1', '一路向北');
      final b = _qqTrack('m2', '搁浅');
      final c = _qqTrack('m3', '晴天');
      await h.settle();
      // 网易云私人漫游常一次只给一首。
      h.gateway.fmTracks = <Track>[a];
      final fm = h.container.read(fmControllerProvider.notifier);
      fm.reportDebounce = Duration.zero;
      await fm.openChannel(
        const FmMode(
          id: 'fm',
          label: '私人漫游',
          hint: '网易云私人 FM',
          group: 'you',
          personal: true,
        ),
      );
      await h.settle();
      await fm.start();
      await h.settle();
      expect(
        h.container
            .read(playerControllerProvider)
            .queue
            .map((t) => t.ref)
            .toList(),
        <String>['m1'],
      );
      h.gateway.fmFeedbackTracks = <Track>[b, c];
      final beforeLogs = KesongLog.instance.entries.length;

      await dislikeTrackFromUi(container: h.container, track: a);
      await h.settle(60);

      expect(
        h.gateway.fmFeedbacks.any((f) => f.action == 'garbage' && f.garbage),
        isTrue,
      );
      final player = h.container.read(playerControllerProvider);
      expect(player.queueOrigin, 'fm');
      expect(
        player.track?.ref,
        'm2',
        reason: '队列里没有下一首时用垃圾桶返回的新歌立刻接上，不让不喜欢的歌继续播',
      );
      expect(player.queue.map((t) => t.ref).toList(), <String>[
        'm2',
        'm3',
      ], reason: '不喜欢的歌切走后从队列清掉，补位新歌接在后面');
      expect(h.container.read(dislikeControllerProvider).isDisliked(a), isTrue);
      await h.settle();
      final logs = KesongLog.instance.entries
          .skip(beforeLogs)
          .where((e) => e.event == 'fm.feedback')
          .toList();
      expect(logs, isNotEmpty);
      expect(logs.last.level, KesongLogLevel.info);
      expect(logs.last.fields['ok'], isTrue);
      expect(logs.last.fields['returned'], 2);
    });

    test('私人漫游垃圾桶反馈失败时记为失败且仍切到下一首', () async {
      final h = _Harness(sourceId: 'qq');
      addTearDown(h.dispose);
      final a = _qqTrack('m1', '一路向北');
      final b = _qqTrack('m2', '搁浅');
      await h.settle();
      h.gateway.fmTracks = <Track>[a, b];
      final fm = h.container.read(fmControllerProvider.notifier);
      fm.reportDebounce = Duration.zero;
      await fm.openChannel(
        const FmMode(
          id: 'fm',
          label: '私人漫游',
          hint: '私人 FM',
          group: 'you',
          personal: true,
        ),
      );
      await h.settle();
      await fm.start();
      await h.settle();
      h.gateway.failFmFeedback = true;
      final beforeLogs = KesongLog.instance.entries.length;

      await dislikeTrackFromUi(container: h.container, track: a);
      await h.settle(60);

      expect(h.container.read(dislikeControllerProvider).isDisliked(a), isTrue);
      expect(
        h.container.read(playerControllerProvider).track?.ref,
        'm2',
        reason: '反馈失败不影响切到队列里的下一首',
      );
      final entries = KesongLog.instance.entries.skip(beforeLogs).toList();
      final feedbackLogs = entries
          .where((e) => e.event == 'fm.feedback')
          .toList();
      expect(feedbackLogs, isNotEmpty);
      expect(feedbackLogs.first.level, KesongLogLevel.warn);
      expect(feedbackLogs.first.fields['action'], 'garbage');
      expect(feedbackLogs.first.fields['ok'], isFalse);
      expect(feedbackLogs.first.fields['returned'], 0);
      final submit = entries.firstWhere((e) => e.event == 'dislike.submit');
      expect(submit.fields['scene'], 'fm');
      expect(submit.fields['sceneFeedbackFailed'], isTrue);
      expect(submit.fields['fmFeedbackSent'], isTrue);
      expect(submit.fields['fmFeedbackOk'], isFalse);
    });
  });

  group('每日推荐补位新歌同步到正在播放队列', () {
    testWidgets('正在播放的是每日推荐队列时，补位新歌接到播放队列末尾', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      final b = _ntTrack('12', '晴天');
      final c = _ntTrack('13', '七里香');
      final q1 = _qqTrack('m1', '一路向北');
      final q2 = _qqTrack('m2', '搁浅');
      h.gateway.dailyFeedbackSources.add('netease');
      h.gateway.dailyFeedbackResult = <Track>[c];
      await tester.runAsync(() async {
        await h.container
            .read(playerControllerProvider.notifier)
            .playTrack(q1, queue: <Track>[q1, q2], index: 0, origin: 'daily');
        await h.loadDaily(<Track>[a, b]);
      });
      final messenger = await _pumpMessenger(tester);

      await tester.runAsync(
        () => dislikeTrackFromUi(
          container: h.container,
          track: b,
          messenger: messenger,
        ),
      );
      await tester.pump();

      final player = h.container.read(playerControllerProvider);
      expect(player.queueOrigin, 'daily');
      expect(player.queue.map((t) => t.ref).toList(), <String>[
        'm1',
        'm2',
        '13',
      ], reason: '补位新歌接到正在播放的日推队列末尾');
      expect(
        h.container
            .read(cloudLibraryControllerProvider)
            .dailyTracks
            .map((t) => t.ref)
            .toList(),
        <String>['11', '12', '13'],
      );
      expect(find.text('已标为不喜欢，每日推荐会少推这类歌'), findsOneWidget);
      await _drainSnackBar(tester);
      expect(tester.takeException(), isNull);
    });

    testWidgets('正在播放普通歌单时，日推补位新歌不会动播放队列', (tester) async {
      final h = _Harness();
      addTearDown(h.dispose);
      final a = _ntTrack('11', '稻香');
      final b = _ntTrack('12', '晴天');
      final q1 = _qqTrack('m1', '一路向北');
      final q2 = _qqTrack('m2', '搁浅');
      await tester.runAsync(() async {
        await h.container
            .read(playerControllerProvider.notifier)
            .playTrack(q1, queue: <Track>[q1, q2], index: 0);
        await h.loadDaily(<Track>[a, b]);
        await h.container
            .read(cloudLibraryControllerProvider.notifier)
            .mergeDailyReplacements(<Track>[b]);
        await h.container
            .read(cloudLibraryControllerProvider.notifier)
            .mergeDailyReplacements(<Track>[_ntTrack('15', '兰亭序')]);
      });
      final player = h.container.read(playerControllerProvider);
      expect(player.queueOrigin, 'normal');
      expect(player.queue.map((t) => t.ref).toList(), <String>[
        'm1',
        'm2',
      ], reason: '不是日推队列时不往正在播放队列里塞歌');
    });
  });
}
