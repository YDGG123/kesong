import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/fm_controller.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cloud_adapter.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

class _MutableActiveAccount extends Notifier<ActiveAccount> {
  _MutableActiveAccount(this.initial);

  final ActiveAccount initial;

  @override
  ActiveAccount build() => initial;

  void set(ActiveAccount next) => state = next;
}

Track _qqTrack(String mid, String title) {
  return Track(
    id: 'qq:$mid',
    source: MusicSource.qq,
    title: title,
    artist: '周杰伦',
    ref: mid,
    album: '测试专辑',
    duration: 220,
    quality: 'flac',
  );
}

const FmMode _qqGuess = FmMode(
  id: 'guess',
  label: '猜你喜欢',
  hint: '选听歌模式和音乐风格，越听越懂你',
  group: 'you',
  personal: true,
);

PluginFmOptionCatalog _guessCatalog() {
  return const PluginFmOptionCatalog(
    selectedId: '1000',
    subtitle: '还在忙？选个听歌模式陪你度过夜晚吧～',
    groups: <PluginFmOptionGroup>[
      PluginFmOptionGroup(
        id: 'mode',
        title: '听歌模式',
        layout: 'chips',
        options: <PluginFmOption>[
          PluginFmOption(
            id: '1001',
            name: '探索模式',
            hint: '探索',
            iconUrl: 'https://img.example.com/explore.png',
          ),
          PluginFmOption(
            id: '1000',
            name: '默认模式',
            hint: '默认',
            iconUrl: 'https://img.example.com/default.png',
          ),
          PluginFmOption(id: '1002', name: '熟悉模式', hint: '熟悉'),
        ],
      ),
      PluginFmOptionGroup(
        id: 'scene',
        title: '音乐风格与场景',
        layout: 'grid',
        options: <PluginFmOption>[
          PluginFmOption(
            id: '4056',
            name: '动感DJ',
            iconUrl: 'https://img.example.com/dj.png',
          ),
          PluginFmOption(id: '6091', name: '古典'),
        ],
      ),
    ],
  );
}

ActiveAccount _active(String sourceId, {bool loggedIn = true}) {
  return ActiveAccount(
    state: AccountState(
      session: loggedIn
          ? AccountSession(
              token: 'plugin:$sourceId',
              userid: sourceId == 'qq' ? 'u-qq' : 'u1',
              nickname: sourceId == 'qq' ? 'QQ 用户' : '小萌',
            )
          : AccountSession.empty,
      ready: true,
      accountLabel: sourceId == 'qq' ? 'QQ 音乐' : '酷狗',
    ),
    pluginId: sourceId == 'qq' ? 'official-qq' : 'official-kugou',
    sourceId: sourceId,
    sourceName: sourceId == 'qq' ? 'QQ 音乐' : '酷狗',
    shortName: sourceId == 'qq' ? 'QQ' : '酷狗',
    supportsDailyVip: sourceId != 'qq',
  );
}

class _Harness {
  _Harness({
    ActiveAccount? active,
    bool loggedIn = true,
    MemoryKeyValueStore? storeOverride,
  }) : store = storeOverride ?? MemoryKeyValueStore(),
       engine = FakePlayerEngine(),
       kugou = FakeKugouClient(),
       qq = FakeSourceClient(MusicSource.qq),
       kuwo = FakeSourceClient(MusicSource.kuwo),
       gateway = FakeCloudGateway()
         ..supportedSources.addAll(<String>['qq', 'kugou']) {
    final current = active ?? _active('qq', loggedIn: loggedIn);
    activeState = NotifierProvider<_MutableActiveAccount, ActiveAccount>(
      () => _MutableActiveAccount(current),
    );
    container = ProviderContainer(
      overrides: <Override>[
        keyValueStoreProvider.overrideWithValue(store),
        playbackClockProvider.overrideWithValue(
          PlaybackClock(nowMicros: () => 0),
        ),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(kugou: kugou, qq: qq, kuwo: kuwo),
        ),
        ...pluginAccountOverrides(
          loggedIn: loggedIn,
          gateway: gateway,
          accountsNotifier: () => FakePluginAccountsNotifier(
            loggedIn: loggedIn,
            sourceId: current.sourceId,
          ),
          activeAccountOverride: activeAccountProvider.overrideWith(
            (ref) => ref.watch(activeState),
          ),
        ),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  final FakeKugouClient kugou;
  final FakeSourceClient qq;
  final FakeSourceClient kuwo;
  final FakeCloudGateway gateway;
  late final NotifierProvider<_MutableActiveAccount, ActiveAccount> activeState;
  late final ProviderContainer container;

  FmController get fm => container.read(fmControllerProvider.notifier);
  FmState get state => container.read(fmControllerProvider);
  PlayerController get player =>
      container.read(playerControllerProvider.notifier);

  void switchActive(ActiveAccount next) {
    container.read(activeState.notifier).set(next);
  }

  Future<void> flush() async {
    for (var i = 0; i < 6; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  void dispose() => container.dispose();
}

void main() {
  test('QQ 打开猜你喜欢直达电台，切歌反馈带 qq/guess 并续下一批', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
      _qqTrack('m3', '歌三'),
      _qqTrack('m4', '歌四'),
      _qqTrack('m5', '歌五'),
    ];
    h.gateway.fmFeedbackTracks = <Track>[_qqTrack('m6', '续批歌')];
    h.fm.reportDebounce = Duration.zero;

    await h.fm.openChannel(
      const FmMode(
        id: 'guess',
        label: '猜你喜欢',
        hint: '个性化推荐电台，越听越懂你',
        group: 'you',
        personal: true,
      ),
    );
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.mode.id, 'guess');
    expect(h.state.loaded, 5);
    expect(h.gateway.fmRequestedSources, <String>['qq']);
    expect(h.gateway.fmRequestedChannels, <String>['guess']);
    expect(h.container.read(playerControllerProvider).queueOrigin, 'fm');
    expect(h.container.read(playerControllerProvider).queue, hasLength(5));

    // 切到第二首后剩余 3 首，触发补队列并带上当前来源与频道回传。
    await h.player.next();
    await h.flush();
    expect(h.gateway.fmFeedbacks, isNotEmpty);
    final feedback = h.gateway.fmFeedbacks.last;
    expect(feedback.action, 'play');
    expect(feedback.mode, 'guess');
    expect(h.gateway.fmRequestedSources, containsAll(<String>['qq', 'qq']));
    expect(h.gateway.fmRequestedChannels, containsAll(<String>['guess']));
    expect(h.container.read(playerControllerProvider).queue, hasLength(6));
    expect(
      h.gateway.fmRequestedSources.where((s) => s == 'qq').length,
      greaterThanOrEqualTo(2),
    );
  });

  test('QQ 猜你喜欢先展示模式与风格目录并默认选中默认模式，不自动开播', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.gateway.fmOptions = _guessCatalog();
    h.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
      _qqTrack('m3', '歌三'),
      _qqTrack('m4', '歌四'),
    ];

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.state.mode.id, 'guess');
    expect(h.state.active, isFalse);
    expect(h.state.optionsLoading, isFalse);
    expect(h.state.optionsError, isNull);
    expect(h.state.hasOptions, isTrue);
    expect(h.state.optionId, '1000');
    expect(h.state.selectedOption?.name, '默认模式');
    expect(h.state.options.groups.map((g) => g.title), <String>[
      '听歌模式',
      '音乐风格与场景',
    ]);
    expect(h.gateway.fmOptionChannels, <String>['guess']);
    expect(h.gateway.fmTrackRequests, isEmpty);

    // 点一个音乐风格：直接开播，并带上对应的 poolId。
    await h.fm.selectOption('4056');
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.optionId, '4056');
    expect(h.state.selectedOption?.name, '动感DJ');
    expect(h.state.loaded, 4);
    expect(h.gateway.fmTrackRequests, hasLength(1));
    expect(h.gateway.fmTrackRequests.single.channelId, 'guess');
    expect(h.gateway.fmTrackRequests.single.optionId, '4056');
    expect(h.container.read(playerControllerProvider).queueOrigin, 'fm');

    // 再点当前已开播的同一项不会重开一批。
    await h.fm.selectOption('4056');
    await h.flush();
    expect(h.gateway.fmTrackRequests, hasLength(1));
  });

  test('QQ 猜你喜欢切歌反馈沿用当前模式/风格，播放中换玩法按新池子重开', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.gateway.fmOptions = _guessCatalog();
    h.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
      _qqTrack('m3', '歌三'),
      _qqTrack('m4', '歌四'),
      _qqTrack('m5', '歌五'),
    ];
    h.gateway.fmFeedbackTracks = <Track>[_qqTrack('m6', '续批歌')];
    h.fm.reportDebounce = Duration.zero;

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    await h.fm.selectOption('4056');
    await h.flush();
    expect(h.gateway.fmTrackRequests.single.optionId, '4056');

    // 切到第二首后剩余 3 首，触发回传续批；反馈里应带上当前风格 4056。
    await h.player.next();
    await h.flush();
    expect(h.gateway.fmFeedbacks, isNotEmpty);
    expect(h.gateway.fmFeedbacks.last.mode, 'guess');
    expect(h.gateway.fmFeedbacks.last.optionId, '4056');
    expect(h.container.read(playerControllerProvider).queue, hasLength(6));

    // 播放中切到探索模式：重新领一批（真实服务端会换一个池子），后续请求改用 1001。
    h.gateway.fmTracks = <Track>[
      _qqTrack('n1', '新歌一'),
      _qqTrack('n2', '新歌二'),
      _qqTrack('n3', '新歌三'),
      _qqTrack('n4', '新歌四'),
      _qqTrack('n5', '新歌五'),
    ];
    await h.fm.selectOption('1001');
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.optionId, '1001');
    expect(h.gateway.fmTrackRequests, hasLength(2));
    expect(h.gateway.fmTrackRequests.last.optionId, '1001');
    expect(h.container.read(playerControllerProvider).queue, hasLength(5));

    // 选中不存在的选项直接忽略，不改变状态也不发请求。
    await h.fm.selectOption('not-exist');
    await h.flush();
    expect(h.state.optionId, '1001');
    expect(h.gateway.fmTrackRequests, hasLength(2));
  });

  test('QQ 猜你喜欢目录加载失败先按默认频道开播，重试成功后恢复选项且不打断播放', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.gateway.failFmOptions = true;
    h.gateway.fmTracks = <Track>[_qqTrack('m1', '歌一'), _qqTrack('m2', '歌二')];

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.hasOptions, isFalse);
    expect(h.state.optionsError, isNotNull);
    expect(h.state.optionId, '');
    expect(h.gateway.fmTrackRequests.single.optionId, '');
    final queueBefore = h.container.read(playerControllerProvider).queue;

    h.gateway.failFmOptions = false;
    h.gateway.fmOptions = _guessCatalog();
    await h.fm.reloadOptions();
    await h.flush();
    expect(h.state.optionsError, isNull);
    expect(h.state.hasOptions, isTrue);
    expect(h.state.optionId, '1000');
    expect(h.state.active, isTrue);
    expect(h.container.read(playerControllerProvider).queue, queueBefore);
    expect(h.gateway.fmTrackRequests, hasLength(1));
  });

  test('旧插件不支持 getFmOptions 时 QQ 猜你喜欢保持直接开播', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.gateway.fmTracks = <Track>[_qqTrack('m1', '歌一'), _qqTrack('m2', '歌二')];
    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.hasOptions, isFalse);
    expect(h.state.optionsError, isNull);
    expect(h.gateway.fmTrackRequests.single.optionId, '');
  });

  test('QQ 电台不会覆盖酷狗 FM 频道偏好，切回酷狗会停下并恢复默认私人 FM', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.store.setString('kesong.fm.mode.v1', 'small');
    h.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
      _qqTrack('m3', '歌三'),
      _qqTrack('m4', '歌四'),
      _qqTrack('m5', '歌五'),
    ];

    // 等初始已保存的酷狗频道偏好加载完成。
    h.state;
    await h.flush();
    expect(h.state.mode.id, 'small');

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.mode.id, 'guess');
    expect(await h.store.getString('kesong.fm.mode.v1'), 'small');

    h.switchActive(_active('kugou'));
    await h.flush();
    expect(h.state.active, isFalse);
    expect(h.state.mode.id, 'normal');
    final feedbackBefore = h.gateway.fmFeedbacks.length;
    await h.player.next();
    await h.flush();
    expect(h.gateway.fmFeedbacks.length, feedbackBefore);
  });

  test('未登录 QQ 音乐时开电台提示登录对应账号', () async {
    final h = _Harness(active: _active('qq', loggedIn: false), loggedIn: false);
    addTearDown(h.dispose);
    await h.fm.openChannel(
      const FmMode(
        id: 'guess',
        label: '猜你喜欢',
        hint: '个性化推荐电台，越听越懂你',
        group: 'you',
        personal: true,
      ),
    );
    expect(h.state.active, isFalse);
    expect(h.state.error, '登录QQ 音乐账号后才能使用私人电台');
    expect(h.gateway.fmRequestedSources, isEmpty);
  });

  test('目录首次超时自动静默重试成功，不弹错误也不触发降级开播', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.fm.optionsRetryDelay = Duration.zero;
    h.gateway.failFmOptionsTimes = 1;
    h.gateway.fmOptions = _guessCatalog();

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.gateway.fmOptionChannels, <String>['guess', 'guess']);
    expect(h.state.optionsError, isNull);
    expect(h.state.hasOptions, isTrue);
    expect(h.state.optionId, '1000');
    expect(h.state.active, isFalse);
    expect(h.gateway.fmTrackRequests, isEmpty);
  });

  test('目录连续两次超时走默认频道兜底，optionsError 不带底层网络报错文案', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.fm.optionsRetryDelay = Duration.zero;
    h.gateway.failFmOptionsTimes = 5;
    h.gateway.fmTracks = <Track>[_qqTrack('m1', '歌一')];

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.gateway.fmOptionChannels, hasLength(2));
    expect(h.state.optionsError, isNotNull);
    expect(h.state.optionsError, isNot(contains('网络')));
    expect(h.state.optionsError, isNot(contains('超时')));
    expect(h.state.active, isTrue);
  });

  test('目录缓存持久化后再次进入先上屏，后台刷新失败仍可用且记住上次所选风格', () async {
    final sharedStore = MemoryKeyValueStore();
    final first = _Harness(storeOverride: sharedStore);
    first.fm.optionsRetryDelay = Duration.zero;
    first.gateway.fmOptions = _guessCatalog();
    first.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
    ];

    await first.fm.openChannel(_qqGuess);
    await first.flush();
    await first.fm.selectOption('4056');
    await first.flush();
    expect(first.state.optionId, '4056');
    expect(
      sharedStore.values.containsKey('kesong.fm.options.v1.qq.guess'),
      isTrue,
    );
    first.dispose();

    // 只保留选项缓存，清掉播放/FM 会话，避免模拟重启后被冷启动续播接管。
    await sharedStore.remove('kesong.player.session.v1');
    await sharedStore.remove('kesong.fm.session.v1');

    // 模拟重启后再次进入：本次网络请求全部失败，但本地缓存先展示且可正常选。
    final second = _Harness(storeOverride: sharedStore);
    addTearDown(second.dispose);
    second.fm.optionsRetryDelay = Duration.zero;
    second.gateway.failFmOptionsTimes = 5;

    await second.fm.openChannel(_qqGuess);
    expect(second.state.hasOptions, isTrue);
    expect(second.state.optionId, '4056');
    expect(second.state.optionsLoading, isFalse);
    await second.flush();
    expect(second.state.hasOptions, isTrue);
    expect(second.state.optionId, '4056');
    expect(second.state.optionsError, isNull);
    expect(second.state.active, isFalse);

    // 用缓存目录正常点播，不受刷新失败影响。
    second.gateway.failFmTracksTimes = 0;
    await second.fm.selectOption('1001');
    await second.flush();
    expect(second.state.active, isTrue);
    expect(second.state.optionId, '1001');
  });

  test('曲目首次请求超时时静默重试一次即可正常开播', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.fm.tracksRetryDelay = Duration.zero;
    h.gateway.failFmTracksTimes = 1;
    h.gateway.fmTracks = <Track>[_qqTrack('m1', '歌一'), _qqTrack('m2', '歌二')];

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.gateway.fmTrackRequests, hasLength(2));
    expect(h.state.active, isTrue);
    expect(h.state.loaded, 2);
    expect(h.state.error, isNull);
    expect(h.state.note, isNull);
  });

  test('曲目连续失败提示不含原始报错，回到前台自动补拉并遵守节流间隔', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    h.fm.tracksRetryDelay = Duration.zero;
    h.gateway.failFmTracksTimes = 2;
    h.gateway.fmTracks = <Track>[_qqTrack('m1', '歌一'), _qqTrack('m2', '歌二')];

    await h.fm.openChannel(_qqGuess);
    await h.flush();
    expect(h.state.active, isFalse);
    expect(h.state.error, isNotNull);
    expect(h.state.error, isNot(contains('网络连接失败')));
    expect(h.state.error, isNot(contains('PluginException')));
    expect(h.gateway.fmTrackRequests, hasLength(2));

    // 回到前台时网络已恢复：自动重新拉取并开播。
    await h.fm.onAppResumed();
    await h.flush();
    expect(h.state.active, isTrue);
    expect(h.state.loaded, 2);
    final requestsAfterResume = h.gateway.fmTrackRequests.length;

    // 节流窗口内的重复 resumed 不会重复发起失败补拉请求。
    h.fm.tracksRetryDelay = Duration.zero;
    await h.fm.onAppResumed();
    await h.flush();
    expect(h.gateway.fmTrackRequests, hasLength(requestsAfterResume));
  });

  test('QQ 猜你喜欢冷启动恢复：续播原队列并按原频道/风格继续补歌', () async {
    final sharedStore = MemoryKeyValueStore();
    final first = _Harness(storeOverride: sharedStore);
    first.fm.reportDebounce = Duration.zero;
    first.gateway.fmOptions = _guessCatalog();
    first.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
      _qqTrack('m3', '歌三'),
      _qqTrack('m4', '歌四'),
      _qqTrack('m5', '歌五'),
    ];
    await first.fm.openChannel(_qqGuess);
    await first.flush();
    await first.fm.selectOption('4056');
    await first.flush();
    expect(first.container.read(playerControllerProvider).queueOrigin, 'fm');
    expect(first.state.active, isTrue);
    final savedSession = sharedStore.values['kesong.fm.session.v1'];
    expect(savedSession, isNotNull);
    expect(savedSession, contains('"sourceId":"qq"'));
    expect(savedSession, contains('"optionId":"4056"'));
    final savedPlayer = sharedStore.values['kesong.player.session.v1'];
    expect(savedPlayer, contains('"queueOrigin":"fm"'));
    first.dispose();

    // 模拟杀后台后冷启动：账号来源仍是 QQ，新一批推荐换了一批歌。
    final second = _Harness(storeOverride: sharedStore);
    addTearDown(second.dispose);
    second.fm.reportDebounce = Duration.zero;
    second.gateway.fmTracks = <Track>[_qqTrack('x1', '初始歌一')];
    second.gateway.fmFeedbackTracks = <Track>[
      _qqTrack('n1', '新歌一'),
      _qqTrack('n2', '新歌二'),
      _qqTrack('n3', '新歌三'),
    ];
    // 冷启动时先构建 FM 控制器，再让播放器异步恢复会话。
    second.fm;
    await second.flush();
    await second.flush();

    final restored = second.container.read(playerControllerProvider);
    expect(restored.track?.id, 'qq:m1');
    expect(restored.queue, hasLength(5));
    expect(restored.queueOrigin, 'fm');
    expect(restored.status, PlaybackStatus.idle);
    expect(second.state.active, isTrue);
    expect(second.state.mode.id, 'guess');
    expect(second.state.optionId, '4056');
    expect(second.state.loaded, 5);

    // 继续播放并切到下一首：剩余 3 首，按原账号/频道/风格回传续批并补进队列。
    await second.player.next();
    await second.flush();
    await second.flush();
    expect(second.container.read(playerControllerProvider).queue, hasLength(8));
    expect(second.gateway.fmFeedbacks, isNotEmpty);
    final feedback = second.gateway.fmFeedbacks.last;
    expect(feedback.action, 'play');
    expect(feedback.mode, 'guess');
    expect(feedback.optionId, '4056');
    expect(second.gateway.fmFeedbackTracks.map((t) => t.id), <String>[
      'qq:n1',
      'qq:n2',
      'qq:n3',
    ]);
    expect(second.container.read(playerControllerProvider).queue.length, 8);
    expect(second.state.active, isTrue);
    expect(second.state.loaded, 8);
  });

  test('QQ 猜你喜欢冷启动恢复：恢复广播里只剩最后一首也会自动补歌', () async {
    final sharedStore = MemoryKeyValueStore();
    final first = _Harness(storeOverride: sharedStore);
    first.gateway.fmOptions = _guessCatalog();
    first.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
    ];
    await first.fm.openChannel(_qqGuess);
    await first.flush();
    await first.fm.selectOption('4056');
    await first.flush();
    await first.player.next();
    await first.flush();
    expect(first.container.read(playerControllerProvider).index, 1);
    first.dispose();

    final second = _Harness(storeOverride: sharedStore);
    addTearDown(second.dispose);
    second.gateway.fmTracks = <Track>[
      _qqTrack('n1', '续一'),
      _qqTrack('n2', '续二'),
    ];
    second.fm;
    await second.flush();
    await second.flush();

    final player = second.container.read(playerControllerProvider);
    expect(player.track?.id, 'qq:m2');
    expect(player.index, 1);
    expect(player.queueOrigin, 'fm');
    expect(second.state.active, isTrue);
    expect(second.state.optionId, '4056');
    expect(player.queue, hasLength(4));
    expect(second.gateway.fmTrackRequests.single.channelId, 'guess');
    expect(second.gateway.fmTrackRequests.single.optionId, '4056');
  });

  test('酷狗私人 FM 冷启动恢复：恢复后接回原频道继续补队列', () async {
    final sharedStore = MemoryKeyValueStore();
    final first = _Harness(
      storeOverride: sharedStore,
      active: _active('kugou'),
    );
    first.gateway.fmTracks = <Track>[kTrackA, kTrackB];
    await first.fm.selectMode(FmMode.small);
    await first.fm.start();
    await first.flush();
    expect(first.container.read(playerControllerProvider).queueOrigin, 'fm');
    expect(first.state.mode.id, 'small');
    first.dispose();

    final second = _Harness(
      storeOverride: sharedStore,
      active: _active('kugou'),
    );
    addTearDown(second.dispose);
    second.gateway.fmTracks = <Track>[kTrackC];
    second.fm;
    await second.flush();
    await second.flush();

    final player = second.container.read(playerControllerProvider);
    expect(player.track?.id, kTrackA.id);
    expect(player.queueOrigin, 'fm');
    expect(second.state.active, isTrue);
    expect(second.state.mode.id, 'small');
    // 恢复的队列不足 4 首，恢复后立即补一批，继续接着放。
    expect(player.queue, hasLength(3));
    expect(second.gateway.fmTrackRequests, isNotEmpty);
    expect(second.gateway.fmTrackRequests.last.channelId, 'small');
    expect(second.gateway.fmRequestedSources, contains('kugou'));
  });

  test('QQ 电台会话不会在切到酷狗账号时被恢复，也不会借用酷狗补歌', () async {
    final sharedStore = MemoryKeyValueStore();
    final first = _Harness(storeOverride: sharedStore);
    first.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
    ];
    await first.fm.openChannel(_qqGuess);
    await first.flush();
    first.dispose();

    final second = _Harness(
      storeOverride: sharedStore,
      active: _active('kugou'),
    );
    addTearDown(second.dispose);
    second.fm;
    await second.flush();
    await second.flush();

    // 播放器仍恢复出旧的 FM 队列，但当前账号是酷狗，不能按 QQ 频道接管补歌。
    expect(second.container.read(playerControllerProvider).queueOrigin, 'fm');
    expect(second.state.active, isFalse);
    await second.player.next();
    await second.flush();
    expect(second.gateway.fmTrackRequests, isEmpty);
    expect(second.gateway.fmRequestedSources, isEmpty);
  });

  test('普通歌单会话冷启动不会被旧的电台上下文误接管', () async {
    final sharedStore = MemoryKeyValueStore();
    final first = _Harness(storeOverride: sharedStore);
    first.gateway.fmTracks = <Track>[
      _qqTrack('m1', '歌一'),
      _qqTrack('m2', '歌二'),
    ];
    await first.fm.openChannel(_qqGuess);
    await first.flush();
    // 之后改播普通歌单：队列来源变回 normal，FM 会话自动退出。
    await first.player.playTrack(
      _qqTrack('p1', '列表歌一'),
      queue: <Track>[_qqTrack('p1', '列表歌一'), _qqTrack('p2', '列表歌二')],
      index: 0,
    );
    await first.flush();
    expect(
      first.container.read(playerControllerProvider).queueOrigin,
      'normal',
    );
    expect(first.state.active, isFalse);
    first.dispose();

    final second = _Harness(storeOverride: sharedStore);
    addTearDown(second.dispose);
    second.fm;
    await second.flush();
    await second.flush();
    expect(
      second.container.read(playerControllerProvider).queueOrigin,
      'normal',
    );
    expect(second.state.active, isFalse);
    await second.player.next();
    await second.flush();
    expect(second.gateway.fmTrackRequests, isEmpty);
  });
}
