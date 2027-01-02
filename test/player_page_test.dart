import 'dart:convert';

import 'package:go_router/go_router.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/engine/player_engine.dart';
import 'package:kesong/features/player/models/lyric.dart';
import 'package:kesong/features/player/models/song_comment.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/player_page.dart';
import 'package:kesong/features/player/widgets/lyric_stage.dart';
import 'package:kesong/features/player/widgets/mini_player.dart';
import 'package:kesong/features/player/widgets/player_source_sheet.dart';
import 'package:kesong/features/plugins/capabilities/plugin_comments_adapter.dart';

import 'support/comments_fakes.dart';
import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

class _PageHarness {
  _PageHarness({
    void Function(FakeKugouClient client)? configure,
    bool loggedIn = false,
    List<CommunityResolver> resolvers = const <CommunityResolver>[],
    PluginCommentsGateway? commentsGateway,
  }) : store = MemoryKeyValueStore(),
       engine = FakePlayerEngine(),
       kugou = FakeKugouClient(),
       cacheNative = FakeCacheNative() {
    configure?.call(kugou);
    clock = PlaybackClock(nowMicros: () => now);
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        cacheNativeProvider.overrideWithValue(cacheNative),
        playbackClockProvider.overrideWithValue(clock),
        playbackRetryDelayProvider.overrideWithValue(Duration.zero),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(
          buildTestCatalog(kugou: kugou, resolvers: resolvers),
        ),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        ...pluginAccountOverrides(loggedIn: loggedIn),
        if (commentsGateway != null)
          pluginCommentsGatewayProvider.overrideWithValue(commentsGateway),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final FakePlayerEngine engine;
  final FakeKugouClient kugou;
  final FakeCacheNative cacheNative;
  late final PlaybackClock clock;
  late final ProviderContainer container;
  int now = 0;
  bool _disposed = false;

  PlayerController get controller =>
      container.read(playerControllerProvider.notifier);
  PlayerState get state => container.read(playerControllerProvider);

  Future<void> pump(
    WidgetTester tester, {
    bool autoplay = true,
    Track? track,
    List<Track>? queue,
    String origin = 'normal',
    ThemeData? theme,
    double width = 390,
    double height = 844,
    bool setPin = false,
    AudioQualityPreference? pinQuality,
  }) async {
    tester.view.physicalSize = Size(width * 3, height * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    controller; // 触发 build 与断点恢复
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final target = track ?? kTrackA;
    if (autoplay) {
      await controller.playTrack(
        target,
        queue: queue ?? <Track>[target],
        index: 0,
        origin: origin,
        setPin: setPin,
        pinQuality: pinQuality,
      );
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: theme ?? kesongLightTheme,
          home: const PlayerPage(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    container.dispose();
    clock.dispose();
  }
}

class _NullBitrateResolver implements CommunityResolver {
  _NullBitrateResolver({required this.name});

  @override
  String get id => 'null-bitrate-$name';

  @override
  final String name;

  @override
  Set<MusicSource> get supports => <MusicSource>{MusicSource.kugou};

  @override
  Future<PlayUrl> resolve(Track track) async =>
      PlayUrl(url: 'https://cdn.test/${track.ref}.mp3', format: 'mp3');
}

class _NullBitrateCappedResolver extends _NullBitrateResolver
    implements QualityCappedResolver {
  _NullBitrateCappedResolver({required super.name, this.maxQualityRank});

  @override
  final int? maxQualityRank;
}

void _cleanup(WidgetTester tester, _PageHarness h) {
  addTearDown(() async {
    // 先卸载页面停掉逐帧 Ticker，再释放容器，避免残留帧回调访问已销毁的容器。
    await tester.pumpWidget(const SizedBox.shrink());
    h.dispose();
  });
}

void main() {
  testWidgets('断点恢复后未点播时显示断点进度，不被空内核的 0 时间事件覆盖', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.store.setString(
      'kesong.player.session.v1',
      jsonEncode(<String, Object?>{
        'track': kTrackA.toJson(),
        'queue': <Object?>[kTrackA.toJson()],
        'index': 0,
        'position': 42.0,
        'rate': 1.0,
        'mode': 'order',
      }),
    );
    await h.pump(tester, autoplay: false);

    expect(h.state.track, kTrackA);
    expect(h.state.status, PlaybackStatus.idle);
    expect(find.text('0:42'), findsOneWidget);

    h.engine.emit(
      const EngineTimeEvent(position: 0, duration: 0, playing: false),
    );
    await tester.pump();
    expect(find.text('0:42'), findsOneWidget);
    expect(find.text('0:00'), findsNothing);

    await tester.tap(find.bySemanticsLabel('播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(h.state.status, PlaybackStatus.playing);
    expect(h.engine.loads.single.startAt, 42);
    expect(h.engine.seeks, <double>[42]);
  });

  testWidgets('播放页展示曲目信息、进度时间与精细控制', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('酷狗 · 高品'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
    // 播放页不显示专辑名。
    expect(find.text('魔杰座'), findsNothing);
    expect(find.text('0:00'), findsOneWidget);
    expect(find.text('3:43'), findsOneWidget);
    expect(find.text('顺序'), findsOneWidget);
    expect(find.text('队列 1'), findsOneWidget);
    expect(find.text('定时'), findsOneWidget);
    expect(find.text('1.0x'), findsOneWidget);

    h.now = 5000000;
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('0:05'), findsOneWidget);

    // 暂停后不再按真实时间推进，继续播放后再走。
    await tester.tap(find.bySemanticsLabel('暂停'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(h.state.status, PlaybackStatus.paused);
    expect(h.engine.calls, contains('pause'));
    h.now = 12000000;
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('0:05'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('播放'));
    await tester.pump(const Duration(milliseconds: 16));
    expect(h.state.status, PlaybackStatus.playing);
    h.now = 14000000;
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('0:07'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页顶部在「正在播放」旁显示队列来源标签', (tester) async {
    for (final (origin, label) in const <(String, String)>[
      ('fm', '私人FM'),
      ('daily', '每日推荐'),
      ('search', '搜索'),
      ('recent', '最近播放'),
      ('cache', '离线缓存'),
      ('liked', '我喜欢'),
      ('playlist', '歌单'),
      ('normal', '播放列表'),
    ]) {
      final h = _PageHarness();
      _cleanup(tester, h);
      await h.pump(tester, origin: origin);
      expect(find.text('正在播放'), findsOneWidget, reason: origin);
      expect(find.text(label), findsOneWidget, reason: origin);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  test('歌词行按舞台整宽居中，左右留白对称', () {
    expect(lyricRowStartX(canvasWidth: 390, rowWidth: 200), 95);
    const canvasWidth = 358.0;
    const rowWidth = 260.0;
    final x = lyricRowStartX(canvasWidth: canvasWidth, rowWidth: rowWidth);
    expect(x, closeTo((canvasWidth - rowWidth) / 2, 0.0001));
    expect(canvasWidth - x - rowWidth, closeTo(x, 0.0001));
    // 超窄舞台不出现负坐标。
    expect(lyricRowStartX(canvasWidth: 100, rowWidth: 180), 0);
  });

  testWidgets('播放页不显示专辑名，避免与歌名/歌手重复成两条一样的名字', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    final track = Track(
      id: 'qq:sameAlbum',
      source: MusicSource.qq,
      title: '就好',
      artist: '王栎鑫',
      ref: 'sameAlbum',
      album: ' 就好 ',
      duration: 228,
      quality: 'high',
    );
    await h.pump(tester, track: track);

    expect(find.text('就好'), findsOneWidget);
    expect(find.text(' 就好 '), findsNothing);
    expect(find.text('王栎鑫'), findsOneWidget);

    // 专辑名与歌名/歌手不同时也不在播放页出现（QQ 来源的专辑字段经常重复）。
    final h2 = _PageHarness();
    _cleanup(tester, h2);
    final track2 = Track(
      id: 'qq:otherAlbum',
      source: MusicSource.qq,
      title: '晴天',
      artist: '周杰伦',
      ref: 'otherAlbum',
      album: '叶惠美',
      duration: 269,
      quality: 'high',
    );
    await h2.pump(tester, track: track2);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('叶惠美'), findsNothing);
    expect(find.text('周杰伦 · 叶惠美'), findsNothing);
  });

  testWidgets('播放页封面下方显示两行歌词并随播放切换，点歌词预览进入歌词页', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    // 默认样例歌词：第 1 句 0~7s，第 2 句 7~12s；封面页直接显示当前句 + 下一句。
    expect(find.text('还记得你说家是唯一的城堡'), findsOneWidget);
    expect(find.text('随着稻香河流继续奔跑'), findsOneWidget);

    // 播到第二句：第一行换成第二句。
    h.now = 8000000;
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('还记得你说家是唯一的城堡'), findsNothing);
    expect(find.text('随着稻香河流继续奔跑'), findsOneWidget);

    // 点两行歌词预览进入歌词页。
    await tester.tap(find.bySemanticsLabel('歌词预览，点一下看完整歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LyricStage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点封面切到歌词页，轻点返回封面，拖动后点箭头才跳转，校准偏移并重置', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byType(LyricStage), findsOneWidget);
    expect(find.text('封面'), findsOneWidget);
    expect(find.text('校准'), findsOneWidget);
    expect(find.text('上下拖动预览 · 点箭头跳转 · 轻点返回封面'), findsOneWidget);
    expect(find.text('稻香'), findsNothing);
    // 读屏语义：歌词舞台只暴露当前句并作为 liveRegion 播报。
    expect(find.bySemanticsLabel(RegExp('^当前歌词：')), findsOneWidget);

    // 没有滑动时轻点歌词：返回封面，不触发跳转。
    h.engine.seeks.clear();
    await tester.tapAt(tester.getCenter(find.byType(LyricStage)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(h.engine.seeks, isEmpty);
    expect(find.byType(LyricStage), findsNothing);
    expect(find.text('稻香'), findsOneWidget);

    // 回到歌词页：滑动预览后出现箭头，松手不跳转，点箭头才跳到对应时间点。
    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.timedDrag(
      find.byType(LyricStage),
      const Offset(0, -80),
      const Duration(milliseconds: 240),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(h.engine.seeks, isEmpty);
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);

    await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
    await tester.pump();
    expect(h.engine.seeks, isNotEmpty);
    expect(h.engine.seeks.last, 6.0);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);

    // 校准弹层。
    await tester.tap(find.text('校准'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('歌词校准'), findsOneWidget);
    expect(find.text('歌词慢了就调大，歌词快了就调小'), findsOneWidget);

    await tester.tap(find.text('+0.1s'));
    await tester.pump();
    expect(h.state.lyricOffset, closeTo(0.1, 0.0001));
    expect(h.engine.lyricOffsets.last, closeTo(0.1, 0.0001));

    await tester.tap(find.text('完成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('已校准 +0.1s'), findsOneWidget);

    // 再次打开弹层重置。
    await tester.tap(find.text('校准'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('重置'));
    await tester.pump();
    expect(h.state.lyricOffset, 0);
    await tester.tap(find.text('完成'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('已校准'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无歌词与歌词加载失败展示对应状态，失败可重试', (tester) async {
    final h = _PageHarness(
      configure: (client) {
        client.onLyric = (track) async => null;
      },
    );
    _cleanup(tester, h);
    await h.pump(tester);
    // 没有歌词时封面页不显示两行歌词预览。
    expect(find.bySemanticsLabel('歌词预览，点一下看完整歌词'), findsNothing);

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('没有找到歌词'), findsOneWidget);
    expect(find.text('这首歌可能是纯音乐，或者音源暂时没有收录歌词。'), findsOneWidget);
    expect(find.byType(LyricStage), findsNothing);

    // 切到另一首歌词失败。
    h.kugou.onLyric = (track) async => throw const SourceException('歌词服务暂时不可用');
    await h.controller.playTrack(kTrackB);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('歌词没加载出来'), findsOneWidget);
    expect(find.text('歌词服务暂时不可用'), findsOneWidget);
    expect(find.text('重试歌词'), findsOneWidget);

    h.kugou.onLyric = (track) async =>
        LyricFetch(raw: sampleKrc(<String>['重试后歌词回来了']), isKrc: true);
    await tester.tap(find.text('重试歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(LyricStage), findsOneWidget);
    expect(find.text('歌词没加载出来'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('取流失败显示错误面板与诊断信息，点重试恢复播放', (tester) async {
    var fail = true;
    final h = _PageHarness(
      configure: (client) {
        client.onResolve = (track) async {
          if (fail) {
            client.trace = <String>['trackercdn v2: 2', 'getSongInfo: 需要付费'];
            throw const SourceException('这首歌需要会员，M2 接入账号后可播放');
          }
          return const PlayUrl(url: 'https://example.test/ok.mp3');
        };
      },
    );
    _cleanup(tester, h);
    await h.pump(tester);

    expect(find.text('这首歌暂时放不出来'), findsOneWidget);
    expect(find.text('这首歌需要会员，M2 接入账号后可播放'), findsOneWidget);
    expect(find.textContaining('getSongInfo: 需要付费'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    fail = false;
    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 300));

    expect(h.state.status, PlaybackStatus.playing);
    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('这首歌暂时放不出来'), findsNothing);
    expect(h.engine.loads.single.url, 'https://example.test/ok.mp3');
    expect(tester.takeException(), isNull);
  });

  testWidgets('队列里当前曲取流失败会自动跳到下一首，不弹错误面板', (tester) async {
    final h = _PageHarness(
      configure: (client) {
        client.onResolve = (track) async {
          if (track.id == kTrackA.id) {
            throw const SourceException('QQ 音乐这边要会员，放不了整首');
          }
          return PlayUrl(url: 'https://example.test/${track.ref}.mp3');
        };
      },
    );
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB]);

    expect(h.state.track, kTrackB);
    expect(h.state.status, PlaybackStatus.playing);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('周杰伦'), findsOneWidget);
    expect(find.text('这首歌暂时放不出来'), findsNothing);
    expect(find.text('正在播放'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('倍速弹层选择 1.5x 并同步到底部按钮和原生', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    await tester.tap(find.text('1.0x'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('播放倍速'), findsOneWidget);
    expect(find.text('保持原音调，不变成花栗鼠'), findsOneWidget);

    await tester.tap(find.text('1.5x'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(h.state.speed, 1.5);
    expect(h.engine.rates.last, 1.5);
    expect(find.text('1.5x'), findsOneWidget);
    expect(find.text('播放倍速'), findsNothing);
  });

  testWidgets('睡眠定时弹层：选 15 分钟后再次打开仍正确选中，可关闭', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    await tester.tap(find.bySemanticsLabel('睡眠定时'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('睡眠定时'), findsOneWidget);

    await tester.tap(find.text('15 分钟'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.sleep?.totalMinutes, 15);
    expect(h.state.sleep?.remaining, const Duration(minutes: 15));
    // 底部按钮显示剩余时间（初始 15:00，倒计时中可能已到 14:59）。
    expect(find.textContaining('15:00'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('睡眠定时'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('剩余'), findsOneWidget);
    // 再次打开仍勾选 15 分钟（修复了倒计时后选中态丢失的问题）。
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);

    await tester.tap(find.text('关闭定时'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.sleep, isNull);
    expect(find.text('定时'), findsOneWidget);
  });

  testWidgets('队列弹层展示多首歌并可切换播放，模式按钮循环切换', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB, kTrackC]);

    expect(find.text('队列 3'), findsOneWidget);
    await tester.tap(find.text('顺序'));
    await tester.pump();
    expect(h.state.mode, PlayMode.repeatAll);
    expect(find.text('循环'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('播放队列'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('播放队列'), findsOneWidget);
    expect(find.text('共 3 首 · 列表循环 · 拖动右侧把手排序'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('青花瓷'), findsOneWidget);

    await tester.tap(find.text('晴天'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 300));

    expect(h.state.track, kTrackB);
    expect(h.state.index, 1);
    expect(h.engine.loads, hasLength(2));
    expect(find.text('播放队列'), findsNothing);
    expect(find.text('晴天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('没有正在播放的歌时打开播放页显示空态', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, autoplay: false);

    expect(find.text('还没有正在播放的歌'), findsOneWidget);
    expect(find.text('去搜索页找一首喜欢的歌，点一下就能开始播放。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词舞台：拖动出现箭头不直接跳转，点箭头才跳转，轻点空白取消预览', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);
    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final stage = find.byType(LyricStage);
    h.engine.seeks.clear();

    // 拖动：箭头出现，松手后保留但还没跳转。
    final gesture = await tester.startGesture(tester.getCenter(stage));
    await gesture.moveBy(const Offset(0, -24));
    await tester.pump(const Duration(milliseconds: 16));
    await gesture.moveBy(const Offset(0, -80));
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^跳到 ')), findsOneWidget);

    await gesture.up();
    await tester.pump(const Duration(milliseconds: 80));
    expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
    expect(h.engine.seeks, isEmpty);

    // 预览态轻点空白：取消预览回到跟随，既不跳转也不返回封面。
    await tester.tapAt(tester.getTopLeft(stage) + const Offset(24, 24));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
    expect(h.engine.seeks, isEmpty);
    expect(find.byType(LyricStage), findsOneWidget);

    // 再次拖动并点箭头：跳到预览选中句的时间点，箭头收起并恢复跟随。
    await tester.timedDrag(
      stage,
      const Offset(0, -120),
      const Duration(milliseconds: 240),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(h.engine.seeks, isEmpty);

    await tester.tap(find.byIcon(Icons.arrow_forward_rounded));
    await tester.pump();
    expect(h.engine.seeks, isNotEmpty);
    expect(h.engine.seeks.last, 6.0);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);

    // 没有滑动时轻点歌词返回封面。
    await tester.tapAt(tester.getCenter(stage));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(LyricStage), findsNothing);
    expect(find.text('稻香'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词舞台兼容 LRC 整行歌词、深浅主题与减弱动效', (tester) async {
    final clock = PlaybackClock(nowMicros: () => 0);
    addTearDown(clock.dispose);
    final lrc = parseLrc('[00:00.00]第一句歌词\n[00:04.00]第二句歌词');
    final seeks = <double>[];
    for (final brightness in Brightness.values) {
      final theme = brightness == Brightness.dark
          ? kesongDarkTheme
          : kesongLightTheme;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: SizedBox(
              height: 400,
              child: LyricStage(
                lyric: lrc,
                clock: clock,
                offset: 0.2,
                reduceMotion: true,
                onSeek: seeks.add,
                onShowCover: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(LyricStage), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('播放页左右滑动切下一首与上一首，轻滑不误触', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB]);

    expect(h.state.track?.id, kTrackA.id);

    // 只挪一点点的慢拖不切歌，避免误触。
    await tester.timedDrag(
      find.text('稻香'),
      const Offset(-40, 0),
      const Duration(milliseconds: 500),
    );
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.track?.id, kTrackA.id);

    // 慢速但拖过 88px 阈值也切歌（不依赖松手瞬间的速度）。
    await tester.timedDrag(
      find.text('稻香'),
      const Offset(-140, 0),
      const Duration(milliseconds: 600),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(h.state.track?.id, kTrackB.id);
    expect(find.text('晴天'), findsOneWidget);

    await tester.fling(find.text('晴天'), const Offset(260, 0), 1400);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(h.state.track?.id, kTrackA.id);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词页也能左右滑动切歌，上滑封面进入歌词页', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB]);

    await tester.fling(find.text('稻香'), const Offset(0, -260), 1400);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsOneWidget);
    expect(find.text('封面'), findsOneWidget);

    await tester.fling(find.byType(LyricStage), const Offset(-260, 0), 1400);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(h.state.track?.id, kTrackB.id);
    expect(find.byType(LyricStage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词页左缘向右滑返回封面，不触发切歌', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB]);

    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsOneWidget);

    await tester.timedDragFrom(
      const Offset(8, 420),
      const Offset(150, 0),
      const Duration(milliseconds: 300),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(LyricStage), findsNothing);
    expect(h.state.track?.id, kTrackA.id);
    expect(find.text('稻香'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('迷你播放条提供上一首/下一首，360dp 窄屏也不溢出', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    h.controller;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 0,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: const Scaffold(body: Center(child: MiniPlayer())),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel('上一首'), findsOneWidget);
    expect(find.bySemanticsLabel('下一首'), findsOneWidget);
    expect(find.bySemanticsLabel('暂停'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('下一首'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(h.state.track?.id, kTrackB.id);
    expect(h.engine.loads.last.title, '晴天');

    await tester.tap(find.bySemanticsLabel('上一首'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(h.state.track?.id, kTrackA.id);
    expect(h.engine.loads.last.title, '稻香');
    expect(tester.takeException(), isNull);
  });

  testWidgets('迷你播放条可收起为旋转唱片，再点唱片展开', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    tester.view.physicalSize = const Size(360 * 3, 800 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    h.controller;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB, kTrackC],
      index: 0,
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: const Scaffold(body: Center(child: MiniPlayer())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.bySemanticsLabel('收起迷你播放条'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.bySemanticsLabel('收起迷你播放条'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    expect(find.bySemanticsLabel('展开迷你播放条，当前歌曲 稻香'), findsOneWidget);
    expect(find.bySemanticsLabel('上一首'), findsNothing);
    expect(find.bySemanticsLabel('下一首'), findsNothing);
    expect(h.container.read(appSettingsProvider).miniPlayerCollapsed, isTrue);
    expect(tester.takeException(), isNull);

    // 播放中 9 秒/圈缓慢旋转：隔一段时间角度应变化。
    double turns() {
      final rotation = tester.widget<RotationTransition>(
        find.descendant(
          of: find.byKey(const Key('mini-player-disc')),
          matching: find.byType(RotationTransition),
        ),
      );
      return rotation.turns.value;
    }

    final startTurns = turns();
    await tester.pump(const Duration(seconds: 2));
    final playingTurns = turns();
    expect(playingTurns, isNot(closeTo(startTurns, 1e-6)));

    // 暂停后停在当前角度，不再空转。
    await h.controller.toggle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final pausedTurns = turns();
    await tester.pump(const Duration(seconds: 2));
    expect(turns(), closeTo(pausedTurns, 1e-6));

    // 恢复播放后继续转。
    await h.controller.toggle();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final resumedTurns = turns();
    await tester.pump(const Duration(seconds: 1));
    expect(turns(), isNot(closeTo(resumedTurns, 1e-6)));

    // 缓冲时同样停在当前角度，恢复后继续转。
    h.engine.emit(const EngineBufferingEvent(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final bufferingTurns = turns();
    await tester.pump(const Duration(seconds: 2));
    expect(turns(), closeTo(bufferingTurns, 1e-6));
    h.engine.emit(const EngineBufferingEvent(false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    final recoveredTurns = turns();
    await tester.pump(const Duration(seconds: 1));
    expect(turns(), isNot(closeTo(recoveredTurns, 1e-6)));

    // 收起态切歌：封面和读屏名称跟随新曲目，唱片保持同一枚不重建。
    await h.controller.next();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    expect(find.bySemanticsLabel('展开迷你播放条，当前歌曲 晴天'), findsOneWidget);

    // 点唱片只展开迷你条，不直接改变播放状态。
    await tester.tap(find.byKey(const Key('mini-player-disc')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('mini-player-disc')), findsNothing);
    expect(find.bySemanticsLabel('上一首'), findsOneWidget);
    expect(find.bySemanticsLabel('暂停'), findsOneWidget);
    expect(h.container.read(appSettingsProvider).miniPlayerCollapsed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('迷你播放条收起偏好持久化，跨页面重建后仍保持收起', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    h.container.read(appSettingsProvider.notifier).setMiniPlayerCollapsed(true);
    await tester.pump();
    final loaded = await AppSettings.load(h.store);
    expect(loaded.miniPlayerCollapsed, isTrue);

    await h.controller.playTrack(kTrackA, queue: <Track>[kTrackA], index: 0);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: const Scaffold(body: Center(child: MiniPlayer())),
        ),
      ),
    );
    // 冷启动后直接是收起态：不需要先出现展开态再点收起。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    expect(find.bySemanticsLabel('收起迷你播放条'), findsNothing);

    // 切回展开偏好后立即恢复整条迷你条。
    h.container
        .read(appSettingsProvider.notifier)
        .setMiniPlayerCollapsed(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('mini-player-disc')), findsNothing);
    expect(find.bySemanticsLabel('上一首'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('无当前曲目时不显示收起唱片，开始播放后按偏好出现', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    h.container.read(appSettingsProvider.notifier).setMiniPlayerCollapsed(true);
    h.controller;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: const Scaffold(body: Center(child: MiniPlayer())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byKey(const Key('mini-player-disc')), findsNothing);
    expect(find.bySemanticsLabel('收起迷你播放条'), findsNothing);

    await h.controller.playTrack(kTrackB, queue: <Track>[kTrackB], index: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    expect(find.bySemanticsLabel('展开迷你播放条，当前歌曲 晴天'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('开启减弱动态效果时收起唱片保持静止', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    h.container.read(appSettingsProvider.notifier).setReduceMotion(true);
    h.container.read(appSettingsProvider.notifier).setMiniPlayerCollapsed(true);
    await h.controller.playTrack(kTrackA);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: const Scaffold(body: Center(child: MiniPlayer())),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    final rotation = tester.widget<RotationTransition>(
      find.descendant(
        of: find.byKey(const Key('mini-player-disc')),
        matching: find.byType(RotationTransition),
      ),
    );
    final before = rotation.turns.value;
    await tester.pump(const Duration(seconds: 3));
    final after = tester.widget<RotationTransition>(
      find.descendant(
        of: find.byKey(const Key('mini-player-disc')),
        matching: find.byType(RotationTransition),
      ),
    );
    expect(after.turns.value, closeTo(before, 1e-6));
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词字号设置会传给歌词舞台', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    h.container
        .read(appSettingsProvider.notifier)
        .setLyricTextSize(LyricTextSize.large);
    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final stage = tester.widget<LyricStage>(find.byType(LyricStage));
    expect(stage.fontScale, closeTo(1.15, 0.0001));
    expect(tester.takeException(), isNull);
  });

  testWidgets('无封面歌曲回退品牌氛围背景，不发起网络请求也不报错', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('队列 2.0：拖拽排序、移除单曲、清空待播与歌曲更多操作', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB, kTrackC]);

    await tester.tap(find.bySemanticsLabel('播放队列'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.bySemanticsLabel('拖动排序 晴天'), findsOneWidget);
    expect(find.byIcon(Icons.drag_handle_rounded), findsNWidgets(3));
    expect(find.text('共 3 首 · 顺序播放 · 拖动右侧把手排序'), findsOneWidget);

    // 拖拽回调接对了：把队尾青花瓷挪到最前，当前曲索引跟着走。
    final list = tester.widget<ReorderableListView>(
      find.byType(ReorderableListView),
    );
    list.onReorderItem!(2, 0);
    await tester.pump();
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackC.id,
      kTrackA.id,
      kTrackB.id,
    ]);
    expect(h.state.index, 1);
    expect(h.state.track, kTrackA);

    // 非当前曲可以点 × 移出队列。
    await tester.tap(find.bySemanticsLabel('把晴天移出队列'));
    await tester.pump();
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackC.id,
      kTrackA.id,
    ]);
    expect(find.text('共 2 首 · 顺序播放 · 拖动右侧把手排序'), findsOneWidget);

    // 更多菜单：下一首播放会把已在当前曲之前的歌挪到后面，且不切歌。
    await tester.tap(find.bySemanticsLabel('青花瓷 更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    final actions = find.byKey(const Key('track-actions-sheet'));
    expect(
      find.descendant(of: actions, matching: find.text('下一首播放')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: actions, matching: find.text('喜欢')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: actions, matching: find.text('加入歌单')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: actions, matching: find.text('下载')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: actions, matching: find.text('导出歌曲')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: actions, matching: find.text('从队列移除')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: actions, matching: find.text('下一首播放')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
      kTrackC.id,
    ]);
    expect(h.state.index, 0);
    expect(h.state.track, kTrackA);
    expect(find.text('下一首播放《青花瓷》'), findsOneWidget);

    // 喜欢与离线缓存：状态变化和提示都要真实生效。
    await tester.tap(find.bySemanticsLabel('青花瓷 更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('track-actions-sheet')),
        matching: find.text('喜欢'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 未登录点喜欢：不写本地假收藏，提示启用酷狗官方插件。
    expect(find.text('请先在「我的」右上角「插件」中启用账号插件'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
    final container = ProviderScope.containerOf(
      tester.element(find.text('播放队列')),
    );

    await tester.tap(find.bySemanticsLabel('青花瓷 更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.descendant(
        of: find.byKey(const Key('track-actions-sheet')),
        matching: find.text('喜欢'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('track-actions-sheet')),
        matching: find.text('下载'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('已按高品开始下载《青花瓷》'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    final cached = container.read(cacheControllerProvider).entries[kTrackC.id];
    expect(cached, isNotNull);
    expect(cached!.downloaded, isTrue);

    // 清空待播：只留当前曲，提示清掉的数量。
    await tester.tap(find.bySemanticsLabel('清空待播'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackA.id,
    ]);
    expect(find.text('已清空 1 首待播'), findsOneWidget);
    expect(find.text('共 1 首 · 顺序播放 · 拖动右侧把手排序'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌曲更多操作：加入歌单会接着打开歌单选择面板', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB]);

    await tester.tap(find.bySemanticsLabel('播放队列'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.bySemanticsLabel('晴天 更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('track-actions-sheet')),
        matching: find.text('加入歌单'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('加入账号歌单'), findsOneWidget);
    expect(find.text('登录后同步账号歌单'), findsOneWidget);
    await tester.tap(find.text('去登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('请先在「我的」右上角「插件」中启用账号插件'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页右上角评论入口：支持评论的来源显示并替换原歌词按钮，不支持的来源留空', (tester) async {
    final gateway = FakeCommentsGateway(
      supportedSources: const <String>{'kugou'},
      onGetComments: (sort, cursor, limit) async => SongCommentPage(
        items: <SongComment>[
          sampleComment('c1', content: '第一条评论', likedCount: 22),
        ],
        total: 1,
      ),
    );
    final h = _PageHarness(commentsGateway: gateway);
    _cleanup(tester, h);
    await h.pump(tester);

    expect(find.byTooltip('显示歌词'), findsNothing);
    final entry = find.byKey(const ValueKey<String>('player-comments-entry'));
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    expect(find.text('评论'), findsOneWidget);
    expect(find.text('第一条评论'), findsOneWidget);
    expect(find.text('网易云'), findsNothing);
    expect(find.text('酷狗'), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('comments-close')),
      findsOneWidget,
    );
    expect(
      gateway.calls.where(
        (call) =>
            call.method == 'getComments' &&
            call.sort == CommentSort.hot &&
            call.limit == 20,
      ),
      isNotEmpty,
      reason: '打开评论弹层时按 20 条加载首屏',
    );
    expect(
      gateway.calls.where(
        (call) =>
            call.method == 'getComments' &&
            call.sort == CommentSort.latest &&
            call.limit == 1,
      ),
      isNotEmpty,
      reason: '播放页角标用 limit=1 静默取 total',
    );

    await tester.tap(find.byKey(const ValueKey<String>('comments-close')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
    expect(find.text('第一条评论'), findsNothing);

    // 曲目来源未声明评论能力：右上角留空，不灰显、不发请求。
    final plain = _PageHarness();
    _cleanup(tester, plain);
    await plain.pump(tester);
    expect(
      find.byKey(const ValueKey<String>('player-comments-entry')),
      findsNothing,
    );
    expect(find.byTooltip('显示歌词'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页评论数角标：有总数显示紧凑角标，0 与失败隐藏', (tester) async {
    final gateway = FakeCommentsGateway(
      supportedSources: const <String>{'kugou'},
      onGetComments: (sort, cursor, limit) async => SongCommentPage(
        items: <SongComment>[sampleComment('c1')],
        total: 70750,
      ),
    );
    final h = _PageHarness(commentsGateway: gateway);
    _cleanup(tester, h);
    await h.pump(tester);
    expect(
      find.byKey(const ValueKey<String>('player-comments-count')),
      findsNothing,
    );
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey<String>('player-comments-count')),
      findsOneWidget,
    );
    expect(find.text('7.1万'), findsOneWidget);
    expect(
      gateway.calls.where(
        (call) =>
            call.method == 'getComments' &&
            call.sort == CommentSort.latest &&
            call.limit == 1,
      ),
      hasLength(1),
    );

    final zero = FakeCommentsGateway(
      supportedSources: const <String>{'kugou'},
      onGetComments: (sort, cursor, limit) async =>
          const SongCommentPage(items: <SongComment>[], total: 0),
    );
    final zeroHarness = _PageHarness(commentsGateway: zero);
    _cleanup(tester, zeroHarness);
    await zeroHarness.pump(tester);
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey<String>('player-comments-count')),
      findsNothing,
    );

    final failing = FakeCommentsGateway(
      supportedSources: const <String>{'kugou'},
      onGetComments: (sort, cursor, limit) async =>
          throw const CommentFailure('network', 'offline'),
    );
    final failHarness = _PageHarness(commentsGateway: failing);
    _cleanup(tester, failHarness);
    await failHarness.pump(tester);
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.byKey(const ValueKey<String>('player-comments-count')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌词页局部操作行打开歌词海报并带入当前播放句', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    // 封面页没有海报入口，右上角也不再放歌词按钮；切到歌词页后才出现海报胶囊。
    expect(
      find.byKey(const ValueKey<String>('lyric-poster-entry')),
      findsNothing,
    );
    expect(find.byTooltip('显示歌词'), findsNothing);
    await tester.tap(find.bySemanticsLabel('封面，点一下切换到歌词'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      find.byKey(const ValueKey<String>('lyric-poster-entry')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey<String>('lyric-poster-entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));

    expect(find.byKey(const Key('lyric-poster-sheet')), findsOneWidget);
    expect(find.text('第 1 / 2 句'), findsOneWidget);
    expect(find.text('还记得你说家是唯一的城堡'), findsWidgets);
    expect(find.bySemanticsLabel('歌词海报预览：奶油手账'), findsOneWidget);

    await tester.tap(find.byTooltip('关闭'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('lyric-poster-sheet')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('喜欢心跳与播放键柔光动效可完整结束且不残留动画', (tester) async {
    final h = _PageHarness(loggedIn: true);
    _cleanup(tester, h);
    await h.pump(tester);

    await tester.tap(find.bySemanticsLabel('暂停'));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 260));
    expect(h.state.status, PlaybackStatus.paused);

    await tester.tap(find.bySemanticsLabel('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.bySemanticsLabel('已喜欢'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 500));
    expect(tester.takeException(), isNull);

    await tester.tap(find.bySemanticsLabel('播放'));
    await tester.pump(const Duration(milliseconds: 260));
    expect(h.state.status, PlaybackStatus.playing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('360dp 窄屏下「已喜欢」四枚操作药丸仍完整落在屏幕内', (tester) async {
    final h = _PageHarness(loggedIn: true);
    _cleanup(tester, h);
    await h.pump(tester, width: 360);

    await tester.tap(find.bySemanticsLabel('喜欢'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.bySemanticsLabel('已喜欢'), findsOneWidget);

    const screenWidth = 360.0;
    for (final label in <String>['已喜欢', '不喜欢', '加入歌单', '音效']) {
      final rect = tester.getRect(find.bySemanticsLabel(label));
      expect(
        rect.left,
        greaterThanOrEqualTo(-0.5),
        reason: '「$label」左侧越界：${rect.left}',
      );
      expect(
        rect.right,
        lessThanOrEqualTo(screenWidth + 0.5),
        reason: '「$label」超出屏幕：${rect.right}',
      );
    }
    expect(
      find.byKey(const ValueKey<String>('player-audio-effects-pill')),
      findsOneWidget,
    );
  });

  testWidgets('播放键字形居中：播放图标只做水平视觉补偿不下沉，暂停图标零偏移', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    await tester.tap(find.bySemanticsLabel('暂停'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(h.state.status, PlaybackStatus.paused);

    Offset iconOffset(IconData icon) {
      final transform = tester.widget<Transform>(
        find
            .ancestor(of: find.byIcon(icon), matching: find.byType(Transform))
            .first,
      );
      final translation = transform.transform.getTranslation();
      return Offset(translation.x, translation.y);
    }

    // 播放三角只向左补 1dp 做视觉居中，不再额外下沉。
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);
    expect(iconOffset(Icons.play_arrow_rounded), const Offset(-1, 0));

    await tester.tap(find.bySemanticsLabel('播放'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 260));
    expect(h.state.status, PlaybackStatus.playing);
    expect(iconOffset(Icons.pause_rounded), Offset.zero);
    expect(tester.takeException(), isNull);
  });

  testWidgets('果冻主题播放键高光铺满圆形按钮，奶油主题不渲染高光层', (tester) async {
    final cream = _PageHarness();
    _cleanup(tester, cream);
    await cream.pump(tester);
    expect(find.byKey(const Key('play-button-sheen')), findsNothing);

    final jelly = _PageHarness();
    _cleanup(tester, jelly);
    await jelly.pump(
      tester,
      theme: kesongThemeFor(KesongThemeStyle.jelly, Brightness.light),
    );
    final sheen = find.byKey(const Key('play-button-sheen'));
    expect(sheen, findsOneWidget);
    // 高光是整面 76dp 圆形渐变（由圆形裁切），不再是悬浮在圆内的独立小胶囊。
    expect(tester.getSize(sheen), const Size(76, 76));
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页「不喜欢」药丸：标记后可撤销，再点恢复推荐', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    // 窄屏只显示图标的药丸，靠长按提示与读屏标签表达状态。
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(find.bySemanticsLabel('不喜欢'), findsOneWidget);

    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    expect(find.byTooltip('已不喜欢'), findsOneWidget);
    expect(find.text('已标为不喜欢，登录酷狗账号后会同步到官方'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isFalse,
    );
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(find.text('已撤销，恢复推荐《稻香》'), findsOneWidget);

    // 再标一次，然后直接点「已不喜欢」药丸恢复推荐。
    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byTooltip('已不喜欢'), findsOneWidget);
    await tester.tap(find.byTooltip('已不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isFalse,
    );
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(find.text('已恢复推荐《稻香》'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页「不喜欢」撤销提示会自动消失，不会一直挂着', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester);

    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('已标为不喜欢，登录酷狗账号后会同步到官方'), findsOneWidget);
    expect(find.text('撤销'), findsOneWidget);

    // 不点「撤销」时，提示在默认时长后自动收回。
    await tester.pump(const Duration(seconds: 4));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('已标为不喜欢，登录酷狗账号后会同步到官方'), findsNothing);
    expect(find.text('撤销'), findsNothing);
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('补源没回报码率但声明最高 320K 时，播放页标为高品并提示无损不可用', (tester) async {
    final h = _PageHarness(
      configure: (client) =>
          client.onResolve = (_) async => throw const SourceException('官方失败'),
      resolvers: <CommunityResolver>[
        _NullBitrateCappedResolver(name: '煎饼搜', maxQualityRank: 2),
      ],
    );
    _cleanup(tester, h);
    final track = Track(
      id: 'kugou:hashA',
      source: MusicSource.kugou,
      title: '아니 (Not)',
      artist: 'PUNCH',
      ref: 'hashA',
      quality: 'flac',
    );
    h.container
        .read(appSettingsProvider.notifier)
        .setQualityPreference(AudioQualityPreference.lossless);
    await h.pump(tester, track: track);

    expect(find.text('酷狗 · 高品 · 煎饼搜'), findsOneWidget);
    expect(find.textContaining('无损不可用'), findsNothing);
    expect(find.text('酷狗 · 无损 · 煎饼搜解析'), findsNothing);

    // 点击音源副标题打开完整详情弹层，降级说明收进详情里。
    await tester.tap(
      find.byKey(const ValueKey<String>('player-source-summary')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('播放音源'), findsOneWidget);
    expect(find.text('原曲平台'), findsOneWidget);
    expect(find.text('实际线路'), findsOneWidget);
    expect(find.text('解析器'), findsOneWidget);
    expect(find.text('煎饼搜'), findsOneWidget);
    expect(find.text('音质偏好'), findsOneWidget);
    expect(find.text('无损优先'), findsOneWidget);
    expect(find.text('实际音质'), findsOneWidget);
    expect(find.text('高品'), findsOneWidget);
    expect(find.text('码率'), findsOneWidget);
    expect(find.text('320 kbps'), findsOneWidget);
    expect(find.text('音质说明'), findsOneWidget);
    expect(find.text('偏好无损优先，实际高品（无损不可用），已自动降级'), findsOneWidget);
    expect(find.text('取流过程'), findsOneWidget);
    expect(find.textContaining('煎饼搜解析：成功'), findsOneWidget);
  });

  test('解析器短名：去掉平台后缀与多余“解析”，离线缓存不占副标题', () {
    expect(compactResolverName('拾光音源·QQ音乐解析'), '拾光音源');
    expect(compactResolverName('拾光音源·酷狗音乐解析'), '拾光音源');
    expect(compactResolverName('煎饼搜'), '煎饼搜');
    expect(compactResolverName('自装解析'), '自装');
    expect(compactResolverName('测试音乐解析'), '测试');
    expect(compactResolverName('离线缓存'), '');
    expect(compactResolverName(null), '');
    expect(compactResolverName('  '), '');
  });

  test('取流过程展示：每个解析器只留一行摘要，折叠重复前缀与后端明细', () {
    const verbose =
        '煎饼搜解析：成功 · 米兔解析：成功 · '
        '拾光音源·酷狗音乐解析：所有后端均失败（耗时 521ms，已尝试音质：flac, 320k, 128k）\n'
        'flac 酷狗v5签名：酷狗v5：需要会员/付费（无登录态仅试听）\n'
        'flac 酷狗官方：酷狗官方：无数据\n'
        'flac HYWmusic：未配置 @hyw_key（HYW 卡密），已跳过\n'
        '320k 酷狗v5签名：酷狗v5：需要会员/付费（无登录态仅试听）\n'
        '320k 酷狗官方：酷狗官方：无数据\n'
        '128k HYWmusic：未配置 @hyw_key（HYW 卡密），已跳过\n'
        '布谷解析：布谷没找到匹配的歌曲';
    final formatted = formatResolveTraceForDisplay(verbose);
    expect(
      formatted,
      '煎饼搜解析：成功\n'
      '米兔解析：成功\n'
      '拾光音源·酷狗音乐解析：所有后端均失败\n'
      '布谷解析：没找到匹配的歌曲',
    );
    expect(formatted.contains('flac'), isFalse);
    expect(formatted.contains('酷狗官方：酷狗官方'), isFalse);
  });

  test('取流过程展示：脚本各音质失败按原因压成一行，连续冒号收干净', () {
    const trace =
        'QQ 音乐 取流失败：QQ 音乐这边要会员，放不了整首\n'
        '煎饼搜解析：成功\n'
        '布谷解析：没找到匹配的歌曲\n'
        '拾光音源·QQ音乐解析：音质 320k 链接探测不可播（HTTP 404）；'
        '音质 flac 链接探测不可播（HTTP 404）；'
        '音质 128k 链接探测不可播（HTTP 404）\n'
        'vkeys解析： ：HTTP 500';
    expect(
      formatResolveTraceForDisplay(trace),
      'QQ 音乐 取流失败：QQ 音乐这边要会员，放不了整首\n'
      '煎饼搜解析：成功\n'
      '布谷解析：没找到匹配的歌曲\n'
      '拾光音源·QQ音乐解析：音质 320k/flac/128k 不可播（HTTP 404）\n'
      'vkeys解析：HTTP 500',
    );
    expect(
      formatResolveTraceForDisplay(
        '拾光音源：音质 320k 取流超时；音质 flac 链接探测不可播（HTTP 404）；'
        '音质 128k 链接探测不可播（HTTP 404）',
      ),
      '拾光音源：音质 320k 取流超时；flac/128k 不可播（HTTP 404）',
    );
    // 单个音质失败保持原样；非「音质」分段的消息不被误改。
    expect(
      formatResolveTraceForDisplay('拾光音源：音质 128k 取流超时'),
      '拾光音源：音质 128k 取流超时',
    );
    expect(formatResolveTraceForDisplay('布谷解析：结果A；结果B'), '布谷解析：结果A；结果B');
  });

  test('取流过程展示：换行拼接的错误链路同样只留摘要并去重', () {
    const trace =
        '酷狗官方：酷狗官方：无数据\n'
        '布谷解析：布谷没找到匹配的歌曲\n'
        '128k 酷狗官方：酷狗官方：无数据\n'
        '酷狗官方：酷狗官方：无数据';
    expect(formatResolveTraceForDisplay(trace), '酷狗官方：无数据\n布谷解析：没找到匹配的歌曲');
    expect(formatResolveTraceForDisplay('  '), '');
    expect(formatResolveTraceForDisplay(null), '');
  });

  testWidgets('播放音源弹层不把脚本的后端×音质明细铺给用户', (tester) async {
    final track = Track(
      id: 'kugou:hashA',
      source: MusicSource.kugou,
      title: '晴天',
      artist: '周杰伦',
      ref: 'hashA',
      quality: 'flac',
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: kesongLightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showPlayerSourceSheet(
                context,
                track: track,
                actualSource: MusicSource.kugou,
                resolverName: '拾光音源·酷狗音乐解析',
                qualityLabel: '无损',
                bitrate: 931000,
                preference: AudioQualityPreference.lossless,
                loading: false,
                buffering: false,
                resolveNote:
                    '煎饼搜解析：成功 · 米兔解析：成功 · '
                    '拾光音源·酷狗音乐解析：所有后端均失败（耗时 521ms，已尝试音质：flac, 320k, 128k）\n'
                    'flac 酷狗官方：酷狗官方：无数据\n'
                    '320k 酷狗官方：酷狗官方：无数据',
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('取流过程'), findsOneWidget);
    expect(find.text('煎饼搜解析：成功\n米兔解析：成功\n拾光音源·酷狗音乐解析：所有后端均失败'), findsOneWidget);
    expect(find.textContaining('flac 酷狗官方'), findsNothing);
    expect(find.textContaining('酷狗官方：酷狗官方'), findsNothing);
  });

  testWidgets('播放页顶部音源信息保持精简：平台 · 音质 · 短解析器', (tester) async {
    final h = _PageHarness(
      configure: (client) =>
          client.onResolve = (_) async => throw const SourceException('官方失败'),
      resolvers: <CommunityResolver>[_NullBitrateResolver(name: '拾光音源·酷狗音乐解析')],
    );
    _cleanup(tester, h);
    final track = Track(
      id: 'kugou:hashA',
      source: MusicSource.kugou,
      title: '稻香',
      artist: '周杰伦',
      ref: 'hashA',
      quality: 'flac',
    );
    await h.pump(tester, track: track);
    expect(find.text('酷狗 · 拾光音源'), findsOneWidget);
    expect(find.textContaining('解析'), findsNothing);
    expect(find.textContaining('无损不可用'), findsNothing);
    // 点开详情仍能看到完整解析器名。
    await tester.tap(
      find.byKey(const ValueKey<String>('player-source-summary')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('拾光音源·酷狗音乐解析'), findsOneWidget);
  });

  testWidgets('补源既没码率也没声明档位时，不沿用搜索源的无损标称', (tester) async {
    final h = _PageHarness(
      configure: (client) =>
          client.onResolve = (_) async => throw const SourceException('官方失败'),
      resolvers: <CommunityResolver>[_NullBitrateResolver(name: '自装')],
    );
    _cleanup(tester, h);
    final track = Track(
      id: 'kugou:hashA',
      source: MusicSource.kugou,
      title: '아니 (Not)',
      artist: 'PUNCH',
      ref: 'hashA',
      quality: 'flac',
    );
    await h.pump(tester, track: track);

    expect(find.text('酷狗 · 自装'), findsOneWidget);
    expect(find.text('酷狗 · 无损 · 自装解析'), findsNothing);
  });

  testWidgets('歌曲更多操作面板：不喜欢当前曲会切下一首并移出队列，已不喜欢的曲可恢复推荐', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB, kTrackC]);

    await tester.tap(find.bySemanticsLabel('播放队列'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    // 正在播的第一行语义会和行本身合并，直接点这一行的「更多」图标。
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('不喜欢这首歌'), findsOneWidget);
    expect(find.text('少推类似的'), findsOneWidget);

    await tester.tap(find.text('不喜欢这首歌'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('track-actions-sheet')), findsNothing);
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    expect(find.text('已标为不喜欢，登录酷狗账号后会同步到官方'), findsOneWidget);
    expect(h.state.track, kTrackB, reason: '正在播的被不喜欢后切下一首');
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackB.id,
      kTrackC.id,
    ]);

    // 已经标过不喜欢的歌，更多操作里显示为「取消不喜欢，恢复推荐」。
    await h.container.read(dislikeControllerProvider.notifier).dislike(kTrackC);
    await tester.pump();
    // 关掉更多操作面板后回到的还是队列面板，直接点「青花瓷」的更多操作。
    await tester.tap(find.bySemanticsLabel('青花瓷 更多操作'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('取消不喜欢，恢复推荐'), findsOneWidget);
    expect(find.text('少推类似的'), findsNothing);

    await tester.tap(find.text('取消不喜欢，恢复推荐'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('track-actions-sheet')), findsNothing);
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackC),
      isFalse,
    );
    expect(find.text('已恢复推荐《青花瓷》'), findsOneWidget);
    expect(h.state.queue.map((track) => track.id).toList(), <String>[
      kTrackB.id,
      kTrackC.id,
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页创建与销毁写入导航日志', (tester) async {
    final log = KesongLog.instance;
    log.resetForTesting();
    addTearDown(log.resetForTesting);
    final h = _PageHarness();
    addTearDown(h.dispose);
    await h.pump(tester);

    final opened = log.entries
        .where(
          (entry) =>
              entry.category == 'nav' && entry.event == 'player.page.open',
        )
        .toList();
    expect(opened, hasLength(1));
    final instance = opened.single.fields['instance'];
    expect(instance, isA<int>());

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    final disposed = log.entries
        .where(
          (entry) =>
              entry.category == 'nav' && entry.event == 'player.page.dispose',
        )
        .toList();
    expect(disposed, hasLength(1));
    expect(disposed.single.fields['instance'], instance);
  });

  testWidgets('歌手行缓存状态胶囊只显示短状态不带品质，长歌手名先省略且不挤出屏幕', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    const longArtist = '这是一个特别特别长的歌手组合名字用来测试省略号';
    final track = kTrackA.copyWith(artist: longArtist);
    final entry = CacheEntry(
      id: track.id,
      track: track,
      file: '/fake/audio/fake.m4a',
      size: 4096,
      addedAt: 1767225600000,
      atime: 1767225600000,
      viaSource: 'kugou',
      kbps: 320000,
    );
    await h.store.setString(
      kCacheIndexKey,
      jsonEncode(<String, Object?>{track.id: entry.toJson()}),
    );
    h.cacheNative.putFile(track.id, 4096);
    await h.pump(tester, track: track, width: 360);
    for (var i = 0; i < 6; i += 1) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    final chip = find.byKey(const ValueKey<String>('player-cache-status-chip'));
    expect(chip, findsOneWidget);
    expect(
      find.descendant(of: chip, matching: find.text('已缓存')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: chip, matching: find.textContaining('高品')),
      findsNothing,
    );
    expect(
      find.descendant(of: chip, matching: find.textContaining('·')),
      findsNothing,
    );
    final chipRect = tester.getRect(chip);
    expect(chipRect.left, greaterThanOrEqualTo(-0.5));
    expect(chipRect.right, lessThanOrEqualTo(360.5));
    final artist = tester.widget<Text>(find.text(longArtist));
    expect(artist.maxLines, 1);
    expect(artist.overflow, TextOverflow.ellipsis);
    // 缓存管理入口还在；播放页操作排不再出现原来的缓存药丸（自动缓存/已缓存 · 品质）。
    expect(find.bySemanticsLabel('加入歌单'), findsOneWidget);
    expect(find.bySemanticsLabel('音效'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点播放页音效药丸会进入 /audio-effects', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    tester.view.physicalSize = const Size(1170, 2532);
    tester.view.devicePixelRatio = 3.0;
    h.controller;
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA],
      index: 0,
      origin: 'normal',
    );
    final router = GoRouter(
      initialLocation: '/',
      routes: <RouteBase>[
        GoRoute(path: '/', builder: (_, _) => const PlayerPage()),
        GoRoute(
          path: '/audio-effects',
          builder: (_, _) =>
              const Scaffold(body: Center(child: Text('AE_STUB'))),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: h.container,
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          routerConfig: router,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 160));
    await tester.tap(
      find.byKey(const ValueKey<String>('player-audio-effects-pill')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('AE_STUB'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放页来源标签显示搜索 · 试听 / 搜索 · 指定 / 搜索 三态，不新增信息行', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    h.container
        .read(appSettingsProvider.notifier)
        .setSearchAuditionQuality(AudioQualityPreference.lossless);
    await h.pump(tester, origin: 'search', width: 360);

    expect(find.text('搜索 · 试听'), findsOneWidget);
    expect(find.text('搜索 · 指定'), findsNothing);
    expect(find.text('正在播放'), findsOneWidget);
    // 新版本操作行放的是音效，不是旧版已离线胶囊。
    expect(
      find.byKey(const ValueKey<String>('player-audio-effects-pill')),
      findsOneWidget,
    );

    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
      origin: 'search',
      setPin: true,
      pinQuality: AudioQualityPreference.standard,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text('搜索 · 指定'), findsOneWidget);
    expect(find.text('搜索 · 试听'), findsNothing);
    expect(
      h.container.read(playerControllerProvider).playbackPreference,
      AudioQualityPreference.standard,
    );

    h.container
        .read(appSettingsProvider.notifier)
        .setSearchAuditionQuality(null);
    await h.controller.playTrack(
      kTrackA,
      queue: <Track>[kTrackA, kTrackB],
      index: 0,
      origin: 'search',
      setPin: true,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 180));
    expect(find.text('搜索'), findsOneWidget);
    expect(find.textContaining('搜索 ·'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏紧凑顶栏同样显示搜索 · 试听，不溢出', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    h.container
        .read(appSettingsProvider.notifier)
        .setSearchAuditionQuality(AudioQualityPreference.lossless);
    await h.pump(tester, origin: 'search', width: 844, height: 390);
    expect(find.text('搜索 · 试听'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('非搜索队列的歌曲更多菜单不显示搜索音质分组', (tester) async {
    final h = _PageHarness();
    _cleanup(tester, h);
    await h.pump(tester, queue: <Track>[kTrackA, kTrackB]);
    await tester.tap(find.bySemanticsLabel('播放队列'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byIcon(Icons.more_horiz_rounded).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('track-actions-sheet')), findsOneWidget);
    expect(find.byKey(const Key('track-quality-block')), findsNothing);
    expect(find.text('按高品导出'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
