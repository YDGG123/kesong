import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/app.dart';
import 'package:kesong/features/account/account_controller.dart';
import 'package:kesong/features/account/data/account_repository.dart';
import 'package:kesong/features/account/data/account_http.dart';
import 'package:kesong/features/account/data/kugou_account_api.dart';
import 'package:kesong/features/account/data/secure_session_store.dart';
import 'package:kesong/features/account/login_sheet.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/player/data/device_identity.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/player/player_controller.dart';

import 'support/fakes.dart';

const _png1x1 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M/wHwAF/gL+Xw1vAAAAAElFTkSuQmCC';

class _UiHttp extends AccountHttp {
  @override
  Future<AccountHttpResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    return AccountHttpResponse(
      status: 200,
      text: '{"status":1,"data":{}}',
      bytes: '{"status":1,"data":{}}'.codeUnits,
      headers: const <String, String>{},
    );
  }
}

class _UiApi extends KugouAccountApi {
  _UiApi()
    : super(
        http: _UiHttp(),
        store: MemoryKeyValueStore(),
        now: () => DateTime(2026, 12, 16),
      );

  final List<String> calls = <String>[];
  String? smsLoginError;

  @override
  Future<LoginResult> loginBySms(
    String mobile,
    String code, {
    String? selectedUserId,
  }) async {
    calls.add('loginBySms:$mobile:$code');
    final error = smsLoginError;
    if (error != null) throw AccountHttpException(error);
    return const LoginResult(
      token: 'tok-sms',
      userid: 'u-sms',
      nickname: '短信用户',
    );
  }

  @override
  Future<QrTicket> createQr() async {
    calls.add('createQr');
    return const QrTicket(key: 'k', image: _png1x1);
  }

  @override
  Future<QrPollResult> pollQr(String key) async {
    calls.add('pollQr');
    return const QrPollResult(status: QrStatus.waiting);
  }

  @override
  Future<void> sendSmsCode(String mobile) async {
    calls.add('sendSms:$mobile');
  }

  @override
  Future<DeviceIdentity> registerDevice(String token, String userid) async {
    return const DeviceIdentity(mid: 'mid', dfid: 'dfid-reg', registered: true);
  }

  @override
  Future<RefreshedSession> refreshToken(String token, String userid) async {
    return RefreshedSession(token: token, userid: userid);
  }

  @override
  Future<VipInfo> fetchVipInfo(String token, String userid) async {
    return const VipInfo(vipType: 2, expireAt: 4102444800000, label: '豪华 VIP');
  }

  @override
  Future<UserProfile> fetchUserInfo(String token, String userid) async {
    return const UserProfile(nickname: '小萌', avatar: '');
  }

  @override
  Future<List<CloudPlaylist>> fetchCloudPlaylists(
    String token,
    String userid,
  ) async {
    return const <CloudPlaylist>[
      CloudPlaylist(
        listid: '1',
        gid: 'g1',
        name: '我喜欢的音乐',
        count: 2,
        isOwn: true,
        isLike: true,
      ),
      CloudPlaylist(listid: '2', gid: 'g2', name: '通勤', count: 1, isOwn: true),
    ];
  }

  @override
  Future<List<Track>> fetchCloudTracks(
    String token,
    String userid,
    CloudPlaylist list, {
    int page = 1,
    int pageSize = 300,
  }) async {
    return <Track>[
      _track('c1', '夜曲', '周杰伦', 226),
      _track('c2', '稻香', '周杰伦', 223),
    ];
  }

  List<Track> dailyTracks = <Track>[_track('d1', '晴天', '周杰伦', 269)];

  @override
  Future<List<Track>> fetchDailyRecommend(String token, String userid) async {
    return List<Track>.of(dailyTracks);
  }

  @override
  Future<List<Track>> fetchStyleCard(
    String token,
    String userid,
    int cardId,
  ) async {
    calls.add('style:$cardId');
    return <Track>[_track('card$cardId', '官方频道 $cardId', '酷狗', 180)];
  }

  @override
  Future<List<Track>> fetchPersonalFm(
    String token,
    String userid, {
    String action = 'login',
    String? feedbackHash,
    double feedbackPlaytime = 0,
    bool feedbackOverplay = false,
    bool feedbackGarbage = false,
    int? feedbackSongId,
    int remain = 0,
    String mode = 'normal',
  }) async {
    calls.add('fm:$mode');
    return <Track>[
      _track('fm-a', 'FM 第一首', '歌手甲', 200),
      _track('fm-b', 'FM 第二首', '歌手乙', 200),
    ];
  }

  @override
  Future<DailyVipResult> claimDailyVip(String token, String userid) async {
    return const DailyVipResult(
      upgraded: true,
      message: '领取并升级成功，获得 1 天概念版 VIP',
    );
  }
}

Track _track(String id, String title, String artist, int seconds) {
  return Track(
    id: 'kugou:$id',
    source: MusicSource.kugou,
    title: title,
    artist: artist,
    ref: id,
    duration: seconds.toDouble(),
  );
}

class _UiBridge implements AccountNativeBridge {
  @override
  Future<Map<String, String>?> riskVerify(String txAppId) async => null;
  @override
  Future<LoginResult?> loginWeb() async => null;
}

class _Harness {
  _Harness({bool loggedIn = false})
    : store = MemoryKeyValueStore(),
      secure = MemorySecureSessionStore(),
      engine = FakePlayerEngine(),
      api = _UiApi() {
    if (loggedIn) {
      secure.session = const AccountSession(
        token: 'tok',
        userid: 'u1',
        nickname: '阿萌',
      );
      store.setString(
        AccountRepository.loginIdentityKey,
        AccountRepository.loginIdentityConcept,
      );
    }
  }

  final MemoryKeyValueStore store;
  final MemorySecureSessionStore secure;
  final FakePlayerEngine engine;
  final _UiApi api;
}

Future<_Harness> _pump(
  WidgetTester tester, {
  _Harness? harness,
  bool settle = true,
}) async {
  final app = harness ?? _Harness();
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  final kugou = FakeKugouClient();
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(app.store),
        cacheNativeProvider.overrideWithValue(FakeCacheNative()),
        playerEngineProvider.overrideWithValue(app.engine),
        kugouClientProvider.overrideWithValue(kugou),
        musicCatalogProvider.overrideWithValue(buildTestCatalog(kugou: kugou)),
        secureSessionStoreProvider.overrideWithValue(app.secure),
        accountNativeBridgeProvider.overrideWithValue(_UiBridge()),
        kugouAccountApiProvider.overrideWithValue(app.api),
      ],
      child: const MoeApp(),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
  }
  return app;
}

Future<void> _openLibrary(WidgetTester tester) async {
  await tester.tap(find.text('我的'));
  await tester.pumpAndSettle();
}

Future<void> _openHome(WidgetTester tester) async {
  await tester.tap(find.text('发现'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('我的页未登录态：账号卡、功能入口与账号歌单提示齐全', (tester) async {
    await _pump(tester);
    await _openLibrary(tester);

    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('还没登录'), findsOneWidget);
    expect(find.text('去登录'), findsWidgets);
    // 发现入口只留在发现首页，我的页不重复。
    expect(find.text('每日推荐'), findsNothing);
    expect(find.text('私人 FM'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('登录后同步账号歌单'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('登录后同步账号歌单'), findsOneWidget);
    expect(find.text('账号歌单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('登录弹层：概念版扫码二维码、切手机号表单、不再提供原版网页登录', (tester) async {
    final app = await _pump(tester, settle: false);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.tap(find.text('去登录').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('登录酷狗'), findsOneWidget);
    expect(find.text('扫码登录'), findsOneWidget);
    expect(find.text('手机号登录'), findsOneWidget);
    expect(find.textContaining('按酷狗概念版登录'), findsOneWidget);
    expect(find.text('用酷狗官方网页登录'), findsNothing);
    expect(app.api.calls, contains('createQr'));

    await tester.tap(find.text('手机号登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('11 位手机号'), findsOneWidget);
    expect(find.text('短信验证码'), findsWidgets);
    expect(find.text('发验证码'), findsOneWidget);
    expect(find.text('登录'), findsWidgets);

    // 手机号没填够 11 位时发验证码按钮不触发请求。
    await tester.tap(find.text('发验证码'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(app.api.calls.where((c) => c.startsWith('sendSms')), isEmpty);

    await tester.tap(find.text('扫码登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('扫码登录最稳'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('登录弹层手机号表单：登录失败提示只显示一份，继续改验证码不抖动', (tester) async {
    final harness = _Harness();
    harness.api.smsLoginError = '登录失败：errcode=20020';
    await _pump(tester, settle: false, harness: harness);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('去登录').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('手机号登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final fields = find.descendant(
      of: find.byType(LoginSheet),
      matching: find.byType(TextField),
    );
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.at(0), '15767890899');
    await tester.pump();
    await tester.tap(find.text('发验证码'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(harness.api.calls, contains('sendSms:15767890899'));

    await tester.enterText(fields.at(1), '890987');
    await tester.pump();
    await tester.tap(find.text('登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(harness.api.calls, contains('loginBySms:15767890899:890987'));
    // 错误文案只在表单里出现一次（之前内外各渲染一份）。
    expect(find.text('登录失败：errcode=20020'), findsOneWidget);
    // 继续改验证码：不抛异常，布局不出现两份错误。
    await tester.enterText(fields.at(1), '');
    await tester.pump();
    await tester.enterText(fields.at(1), '890987');
    await tester.pump();
    expect(find.text('登录失败：errcode=20020'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页已登录：昵称、VIP 与账号歌单，不重复发现入口', (tester) async {
    await _pump(tester, harness: _Harness(loggedIn: true));
    await tester.pump(const Duration(milliseconds: 300));
    await _openLibrary(tester);

    expect(find.text('小萌'), findsOneWidget);
    expect(find.text('还没登录'), findsNothing);
    expect(find.textContaining('豪华 VIP'), findsOneWidget);
    expect(find.text('领取今日概念版 VIP'), findsOneWidget);
    expect(find.text('每日推荐'), findsNothing);
    expect(find.text('私人 FM'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('我喜欢的音乐'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, -160));
    await tester.pumpAndSettle();
    expect(find.text('我喜欢的音乐'), findsOneWidget);
    expect(find.text('通勤'), findsOneWidget);

    // 点歌单进入详情：按收藏顺序排列、歌曲列表和播放全部。
    await tester.tap(find.text('我喜欢的音乐'));
    await tester.pumpAndSettle();
    expect(find.text('排序：收藏顺序'), findsOneWidget);
    expect(find.text('播放全部'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('账号歌单'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('账号歌单'), findsOneWidget);
    expect(find.text('云端歌单'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('我的音乐'),
      -240,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('我的音乐'), findsOneWidget);
  });

  testWidgets('每日推荐页：展示今日歌单并可返回', (tester) async {
    await _pump(tester, harness: _Harness(loggedIn: true));
    await tester.pump(const Duration(milliseconds: 300));
    await _openHome(tester);

    await tester.tap(find.text('每日推荐'));
    await tester.pumpAndSettle();
    expect(find.textContaining('今天为你挑了'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('播放全部'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('私人 FM 页：未登录先引导登录；登录后选频道不偷偷开播，点开始才播', (tester) async {
    await _pump(tester);
    await _openHome(tester);
    await tester.tap(find.text('私人 FM'));
    await tester.pumpAndSettle();
    // 未登录点入口会先拉起登录弹层。
    expect(find.text('登录酷狗'), findsOneWidget);
    expect(find.text('扫码登录'), findsOneWidget);

    // 已登录场景重新挂载。
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    final harness = _Harness(loggedIn: true);
    await _pump(tester, harness: harness);
    await tester.pump(const Duration(milliseconds: 300));
    await _openHome(tester);
    await tester.tap(find.text('私人 FM'));
    await tester.pumpAndSettle();
    expect(find.text('选一个频道，再点开始收听'), findsOneWidget);
    expect(find.text('智能红心'), findsOneWidget);
    expect(find.text('小众'), findsOneWidget);
    expect(find.text('经典'), findsOneWidget);
    expect(find.text('FM 是怎么工作的'), findsOneWidget);

    await tester.tap(find.text('经典'));
    await tester.pumpAndSettle();
    expect(find.textContaining('官方经典怀旧榜'), findsWidgets);
    // 只选频道不应发开播请求。
    expect(harness.api.calls.where((c) => c.startsWith('style:')), isEmpty);

    await tester.tap(find.text('开始收听'));
    await tester.pumpAndSettle();
    expect(harness.api.calls, contains('style:2'));
    expect(find.textContaining('正在为你连续播'), findsOneWidget);
    expect(find.text('换一批'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('每日推荐隐藏不喜欢的歌：部分隐藏有提示，全部隐藏可去管理页恢复', (tester) async {
    final harness = _Harness(loggedIn: true);
    final sunny = _track('d1', '晴天', '周杰伦', 269);
    final nocturne = _track('d2', '夜曲', '周杰伦', 226);
    harness.api.dailyTracks = <Track>[sunny, nocturne];
    await _pump(tester, harness: harness);
    await tester.pump(const Duration(milliseconds: 300));
    await _openHome(tester);
    await tester.tap(find.text('每日推荐'));
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);

    final container = ProviderScope.containerOf(
      tester.element(find.text('播放全部')),
      listen: false,
    );
    await container.read(dislikeControllerProvider.notifier).dislike(sunny);
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsNothing);
    expect(find.text('夜曲'), findsOneWidget);
    expect(find.text('已隐藏 1 首不喜欢的歌'), findsOneWidget);
    expect(find.text('管理'), findsOneWidget);

    await container.read(dislikeControllerProvider.notifier).dislike(nocturne);
    await tester.pumpAndSettle();
    expect(find.text('今天的歌都被标了不喜欢'), findsOneWidget);
    expect(find.text('管理不喜欢的歌'), findsOneWidget);
    await tester.tap(find.text('管理不喜欢的歌'));
    await tester.pumpAndSettle();
    expect(find.text('不喜欢的歌'), findsOneWidget);
    expect(find.text('共 2 首 · 已同步酷狗账号'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('把晴天恢复推荐'));
    await tester.pumpAndSettle();
    expect(find.text('已恢复推荐《晴天》'), findsOneWidget);
    expect(find.text('共 1 首 · 已同步酷狗账号'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('夜曲'), findsNothing);
    expect(find.text('已隐藏 1 首不喜欢的歌'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页「推荐 · 不喜欢的歌」：显示数量，管理页清空需确认，空态回连设置', (tester) async {
    final harness = _Harness(loggedIn: true);
    final sunny = _track('d1', '晴天', '周杰伦', 269);
    final nocturne = _track('d2', '夜曲', '周杰伦', 226);
    await _pump(tester, harness: harness);
    await tester.pump(const Duration(milliseconds: 300));
    final container = ProviderScope.containerOf(
      tester.element(find.text('每日推荐').first),
      listen: false,
    );
    await container.read(dislikeControllerProvider.notifier).dislike(sunny);
    await container.read(dislikeControllerProvider.notifier).dislike(nocturne);
    await tester.pumpAndSettle();

    await _openLibrary(tester);
    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('不喜欢的歌'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('推荐'), findsOneWidget);
    expect(find.text('不想被推荐的歌，随时可以恢复推荐'), findsOneWidget);
    expect(find.text('2 首'), findsOneWidget);

    await tester.tap(find.text('不喜欢的歌'));
    await tester.pumpAndSettle();
    expect(find.text('共 2 首 · 已同步酷狗账号'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);
    expect(
      find.text('这里的增删会同步到酷狗账号的「不喜欢」；恢复推荐后，这些歌会重新出现在私人 FM 与每日推荐里。'),
      findsOneWidget,
    );

    // 清空要先确认：点取消不清。
    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空不喜欢的歌？'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('共 2 首 · 已同步酷狗账号'), findsOneWidget);

    await tester.tap(find.text('清空'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('清空')),
    );
    await tester.pumpAndSettle();
    expect(find.text('已清空，这些歌会重新参与推荐'), findsOneWidget);
    expect(find.text('还没有不喜欢的歌'), findsOneWidget);
    expect(find.text('去听几首歌'), findsOneWidget);

    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
    expect(find.text('不喜欢的歌'), findsOneWidget);
    expect(find.text('2 首'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
