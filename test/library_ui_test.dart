import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:go_router/go_router.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/app.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/announcement/announcement_controller.dart';
import 'package:kesong/features/announcement/announcement_models.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/library/cache_controller.dart';
import 'package:kesong/features/library/data/audio_export.dart';
import 'package:kesong/features/library/data/cache_native.dart';
import 'package:kesong/features/library/download_queue_controller.dart';
import 'package:kesong/features/library/library_controller.dart';
import 'package:kesong/features/library/models/cache_models.dart';
import 'package:kesong/features/library/models/download_queue_models.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/data/source_registry.dart';
import 'package:kesong/features/player/dislike_controller.dart';
import 'package:kesong/features/player/models/disliked_track.dart';
import 'package:kesong/features/settings/disliked_page.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/player/player_page.dart';
import 'package:kesong/features/player/widgets/mini_player.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/auth/plugin_auth_models.dart';
import 'package:kesong/features/plugins/manager/plugin_channel_config.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart';
import 'package:kesong/features/plugins/manager/plugin_sources.dart';
import 'package:kesong/features/plugins/manager/plugin_update_notice.dart';

import 'image_test_helpers.dart';
import 'support/announcement_fakes.dart';
import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';

String _safeName(String key) => key.replaceAll(RegExp(r'[:/\\?%*|"<>]'), '_');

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

CacheEntry _cacheEntry(
  Track track, {
  int size = 1024 * 1024,
  int atime = 100,
  int? kbps = 128,
  String? lrc = '[00:00.00]离线歌词',
  String? coverPath,
  bool downloaded = false,
}) {
  return CacheEntry(
    id: track.id,
    track: track,
    file: '/fake/audio/${_safeName(track.id)}.m4a',
    size: size,
    addedAt: atime,
    atime: atime,
    viaSource: track.source.id,
    viaRef: track.ref,
    viaResolver: '测试解析',
    coverPath: coverPath,
    kbps: kbps,
    duration: track.duration,
    lrc: lrc,
    lyricV: lrc == null ? null : 2,
    bitrate: 128000,
    downloaded: downloaded,
  );
}

class _UiHarness {
  _UiHarness({
    int? cacheLimit,
    bool loggedIn = false,
    bool? pluginRunning,
    FakeCloudGateway? gateway,
    PluginAccountsNotifier Function()? accountsNotifier,
    Override? activeAccountOverride,
    this.extraOverrides = const <Override>[],
  }) : loggedIn = loggedIn,
       pluginRunning = pluginRunning ?? loggedIn,
       api = gateway ?? FakeCloudGateway() {
    api.playlists
      ..clear()
      ..addAll(<CloudPlaylist>[
        const CloudPlaylist(
          listid: '1',
          gid: 'g1',
          name: '我喜欢的音乐',
          count: 2,
          isOwn: true,
          isLike: true,
        ),
        const CloudPlaylist(
          listid: '2',
          gid: 'g2',
          name: '通勤',
          count: 2,
          isOwn: true,
        ),
        const CloudPlaylist(
          listid: '3',
          gid: 'g3',
          name: '雨天',
          count: 1,
          isOwn: false,
        ),
      ]);
    api.likedTracks.addAll(<Track>[
      _withFile(kTrackA, 'file-A'),
      _withFile(kTrackB, 'file-B'),
    ]);
    api.tracksByList['2'] = <Track>[
      Track(
        id: 'kugou:commute1',
        source: MusicSource.kugou,
        title: '夜曲',
        artist: '周杰伦',
        ref: 'commute1',
        duration: 226,
      ),
      Track(
        id: 'kugou:commute2',
        source: MusicSource.kugou,
        title: '七里香',
        artist: '周杰伦',
        ref: 'commute2',
        duration: 299,
      ),
    ];
    api.tracksByList['3'] = <Track>[kTrackA];
    catalog = buildTestCatalog(
      kugou: kugou,
      qq: FakeSourceClient(MusicSource.qq),
      kuwo: FakeSourceClient(MusicSource.kuwo),
    );
    container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        cacheNativeProvider.overrideWithValue(native),
        if (cacheLimit != null)
          cacheLimitBytesProvider.overrideWithValue(cacheLimit),
        playerEngineProvider.overrideWithValue(engine),
        musicCatalogProvider.overrideWithValue(catalog),
        sourceRegistryProvider.overrideWithValue(testSourceDescriptors()),
        ...pluginAccountOverrides(
          loggedIn: loggedIn,
          gateway: api,
          pluginRunning: pluginRunning,
          accountsNotifier: accountsNotifier,
          activeAccountOverride: activeAccountOverride,
        ),
        ...extraOverrides,
      ],
    );
  }

  final bool loggedIn;
  final bool pluginRunning;
  final List<Override> extraOverrides;
  final MemoryKeyValueStore store = MemoryKeyValueStore();
  final FakeCacheNative native = FakeCacheNative();
  final FakePlayerEngine engine = FakePlayerEngine();
  final FakeKugouClient kugou = FakeKugouClient();
  final FakeCloudGateway api;
  late final MusicCatalogLike catalog;
  late final ProviderContainer container;

  Future<void> seedRecents(List<Track> recents) async {
    await store.setString(
      kLibraryStorageKey,
      jsonEncode(<String, Object?>{
        'recents': recents.map((t) => t.toJson()).toList(),
      }),
    );
  }

  Future<void> seedCache(List<CacheEntry> entries) async {
    await store.setString(
      kCacheIndexKey,
      jsonEncode(<String, Object?>{
        for (final entry in entries) entry.id: entry.toJson(),
      }),
    );
    for (final entry in entries) {
      native.putFile(entry.id, entry.size);
    }
  }

  Future<void> seedDislikes(List<DislikedTrack> items) async {
    await store.setString(
      kDislikeStoreKey,
      jsonEncode(<String, Object?>{
        'items': <Object?>[for (final item in items) item.toJson()],
      }),
    );
  }

  Future<void> pump(
    WidgetTester tester, {
    Size logicalSize = const Size(390, 844),
  }) async {
    tester.view.physicalSize = Size(
      logicalSize.width * 3,
      logicalSize.height * 3,
    );
    tester.view.devicePixelRatio = 3.0;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const KesongApp()),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> goLibrary(WidgetTester tester) async {
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
  }

  Future<void> back(WidgetTester tester) async {
    await tester.tap(find.byTooltip('返回'));
    await tester.pumpAndSettle();
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }
}

class _TwoAccountNotifier extends PluginAccountsNotifier {
  @override
  PluginAccountsState build() {
    return const PluginAccountsState(
      bootstrapped: true,
      accounts: <String, PluginAccountRecord>{
        'kugou': PluginAccountRecord(
          sourceId: 'kugou',
          userId: 'u1',
          nickname: '小萌',
          avatarUrl: '',
          isMember: true,
          membershipLabel: '豪华 VIP',
          vipType: '2',
          expireAtMs: 4102444800000,
          updatedAt: 1,
        ),
        'qq': PluginAccountRecord(
          sourceId: 'qq',
          userId: 'q2',
          nickname: 'QQ小号',
          avatarUrl: '',
          isMember: true,
          membershipLabel: 'QQ 音乐 VIP',
          vipType: '1',
          expireAtMs: 4102444800000,
          updatedAt: 1,
        ),
      },
    );
  }

  @override
  Future<void> bootstrap() async {}
}

typedef MusicCatalogLike = MusicCatalog;

class _LoginSheetAccountsNotifier extends FakePluginAccountsNotifier {
  _LoginSheetAccountsNotifier() : super(loggedIn: false);

  @override
  Future<List<PluginLoginMethod>> loginMethods(
    String pluginId,
    String sourceId,
  ) async {
    return const <PluginLoginMethod>[
      PluginLoginMethod(id: 'sms', label: '短信登录', kind: 'sms'),
    ];
  }

  @override
  Future<void> cancelLogin(String pluginId, String sourceId) async {}
}

class _FakeAudioExportService implements AudioExportService {
  final List<List<AudioExportFile>> calls = <List<AudioExportFile>>[];
  int failuresRemaining = 0;
  String errorMessage = '存储空间不足';

  @override
  Future<AudioExportReceipt> exportFiles(List<AudioExportFile> files) async {
    calls.add(List<AudioExportFile>.of(files));
    if (failuresRemaining > 0) {
      failuresRemaining -= 1;
      throw AudioExportException(errorMessage);
    }
    return AudioExportReceipt(count: files.length, directory: '音乐/可颂音乐');
  }
}

Future<void> _openDownloadsPage(WidgetTester tester, _UiHarness h) async {
  await h.goLibrary(tester);
  await h.scrollTo(tester, find.byKey(const Key('library-downloads-overview')));
  await tester.tap(find.byKey(const Key('library-downloads-overview')));
  await tester.pumpAndSettle();
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  String? reason,
  int maxTicks = 100,
}) async {
  for (var i = 0; i < maxTicks; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (condition()) return;
  }
  fail(reason ?? '等待界面状态超时');
}

Future<void> _openCacheEntryMenu(
  WidgetTester tester,
  _UiHarness h,
  String id,
) async {
  final finder = find.byKey(Key('cache-entry-menu-$id'));
  await h.scrollTo(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('我的页未登录：账号歌单与喜欢占主位，移除本地收藏和本地歌单入口', (tester) async {
    final h = _UiHarness();
    await h.seedRecents(<Track>[kTrackB, kTrackA]);
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('账号歌单、下载与最近播放'), findsOneWidget);
    expect(find.text('本地收藏'), findsNothing);
    expect(find.text('本地歌单'), findsNothing);
    expect(find.text('我喜欢'), findsOneWidget);
    expect(find.text('启用账号插件后同步收藏与歌单'), findsOneWidget);

    expect(find.text('账号歌单'), findsOneWidget);
    expect(find.text('启用账号插件后同步歌单'), findsOneWidget);
    await h.scrollTo(tester, find.text('启用账号插件'));
    expect(find.text('启用账号插件'), findsOneWidget);

    await h.scrollTo(
      tester,
      find.byKey(const Key('library-downloads-overview')),
    );
    expect(find.text('下载与缓存'), findsOneWidget);
    expect(find.text('已下载 0 · 已缓存 1 · 占用 1.0MB'), findsOneWidget);
    expect(find.text('接着听'), findsOneWidget);

    await tester.tap(find.text('接着听'));
    await tester.pumpAndSettle();
    expect(find.text('本机最近听了 2 首 · 最多保留 60 首'), findsOneWidget);
    await h.back(tester);

    await tester.tap(find.byKey(const Key('library-downloads-overview')));
    await tester.pumpAndSettle();
    expect(find.text('已下载 0 首 · 自动缓存 1 首'), findsOneWidget);
    expect(find.text('已缓存 1'), findsOneWidget);
    await h.back(tester);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('请先在「我的」右上角「插件」中启用账号插件'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('本地音乐入口默认在我的页「本机内容」组，底栏仍为两项', (tester) async {
    final h = _UiHarness();
    await h.pump(tester);

    expect(find.text('发现'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(find.text('本地'), findsNothing);

    await h.goLibrary(tester);
    await h.scrollTo(tester, find.text('本机内容'));
    expect(find.text('本机内容'), findsOneWidget);
    expect(find.text('存在这台手机上的歌 · 不占云端'), findsOneWidget);
    await h.scrollTo(tester, find.byKey(const Key('local-music-entry')));
    expect(find.byKey(const Key('local-music-entry')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('开启底栏本地音乐：三 Tab 可切换、本机内容组不再重复入口', (tester) async {
    final h = _UiHarness(
      extraOverrides: [
        initialAppSettingsProvider.overrideWithValue(
          const AppSettings(bottomNavLocalMusic: true),
        ),
      ],
    );
    await h.pump(tester);

    expect(find.text('发现'), findsOneWidget);
    expect(find.text('本地'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);

    await tester.tap(find.text('本地'));
    await tester.pump();
    // 本地页首次进入会异步扫描，等状态落定（测试环境无原生通道，很快落到错误/空态）。
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('本地音乐'), findsWidgets);
    // 一级 Tab 页头不带返回按钮
    expect(find.byTooltip('返回'), findsNothing);

    await h.goLibrary(tester);
    await h.scrollTo(tester, find.text('本机内容'));
    expect(find.text('本地音乐已放进底栏 · 这里不再重复'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byKey(const Key('library-downloads-overview')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byKey(const Key('local-music-entry')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页切换底栏本地音乐开关：立即生效且返回栈保留', (tester) async {
    final h = _UiHarness();
    await h.pump(tester);
    await h.goLibrary(tester);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    final switchFinder = find.byKey(
      const ValueKey<String>('settings-bottom-nav-local-music-switch'),
    );
    await h.scrollTo(tester, switchFinder);
    await tester.tap(switchFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(h.container.read(appSettingsProvider).bottomNavLocalMusic, isTrue);

    await h.back(tester);
    expect(find.text('我的音乐'), findsOneWidget);
    expect(find.text('本地'), findsOneWidget);
    await h.scrollTo(tester, find.text('本机内容'));
    expect(find.text('本地音乐已放进底栏 · 这里不再重复'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏开启底栏本地音乐：Rail 同步为三项', (tester) async {
    final h = _UiHarness(
      extraOverrides: [
        initialAppSettingsProvider.overrideWithValue(
          const AppSettings(bottomNavLocalMusic: true),
        ),
      ],
    );
    await h.pump(tester, logicalSize: const Size(844, 390));

    expect(find.text('发现'), findsWidgets);
    expect(find.text('本地'), findsWidgets);
    expect(find.text('我的'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页右上角有独立插件入口，插件更新只亮插件红点并可进入插件页', (tester) async {
    final h = _UiHarness(
      extraOverrides: [
        defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        pluginUpdateNoticeProvider.overrideWithValue(
          <PluginSourceUpdateCandidate>[
            PluginSourceUpdateCandidate(
              config: const PluginSourceConfig(
                url: 'https://example.com/official/index-dev.json',
                name: '可颂官方插件（开发版）',
                addedAt: 1,
              ),
              entry: PluginSourceEntry(
                id: 'kesong-kugou',
                version: '1.0.7',
                url: 'https://example.com/kesong-kugou-1.0.7.mplugin',
                sha256: 'a' * 64,
              ),
              pluginName: '酷狗音乐',
              installedVersion: '1.0.6',
            ),
          ],
        ),
      ],
    );
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(
      find.byKey(const Key('library-plugin-update-banner')),
      findsOneWidget,
    );
    expect(find.text('插件 酷狗音乐 1.0.7 可更新'), findsOneWidget);
    expect(find.byKey(const Key('library-plugins-entry')), findsOneWidget);
    expect(find.byKey(const Key('library-plugins-entry-dot')), findsOneWidget);
    expect(find.byKey(const Key('settings-update-dot')), findsNothing);
    expect(find.byKey(const Key('library-update-banner')), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const Key('library-plugins-entry'))).dx,
      lessThan(tester.getTopLeft(find.byTooltip('设置与外观')).dx),
    );

    await tester.tap(find.byKey(const Key('library-plugins-entry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('账号插件管登录与云端，音源插件管搜索与播放'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('重要公告未读：我的页顶部显示轻提醒与设置红点，× 只忽略顶部条不清未读，设置页显示未读胶囊', (tester) async {
    final state = AnnouncementState(
      phase: AnnouncementPhase.ready,
      items: <Announcement>[
        Announcement(
          id: 'a1',
          level: AnnouncementLevel.important,
          title: 'QQ 音乐补源线路调整',
          body: '原补源线路近期不稳定，已替换为「QQ 音乐补源」插件。',
          publishedAt: DateTime(2026, 12, 31, 10, 24),
          expireAt: DateTime(2027, 1, 14),
        ),
        Announcement(
          id: 'a2',
          level: AnnouncementLevel.info,
          title: '开发版体验小贴士',
          body: '开发版只读取开发通道的更新和插件源。',
          publishedAt: DateTime(2026, 12, 30, 18),
        ),
      ],
    );
    final h = _UiHarness(
      extraOverrides: [
        defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        announcementControllerProvider.overrideWith(
          () => FakeAnnouncementController(state),
        ),
      ],
    );
    await h.pump(tester);
    expect(find.byKey(const Key('nav-update-dot')), findsOneWidget);

    await h.goLibrary(tester);
    expect(
      find.byKey(const Key('library-announcement-banner')),
      findsOneWidget,
    );
    expect(find.text('QQ 音乐补源线路调整'), findsOneWidget);
    expect(find.textContaining('来自可颂音乐'), findsOneWidget);
    expect(find.byKey(const Key('settings-update-dot')), findsOneWidget);
    expect(find.byKey(const Key('library-update-banner')), findsNothing);
    expect(find.byKey(const Key('library-plugin-update-banner')), findsNothing);

    // × 只忽略顶部条：红点与未读数保留
    await tester.tap(find.byKey(const Key('library-announcement-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-announcement-banner')), findsNothing);
    expect(find.byKey(const Key('settings-update-dot')), findsOneWidget);
    expect(find.byKey(const Key('nav-update-dot')), findsOneWidget);

    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();
    final row = find.byKey(
      const ValueKey<String>('settings-announcements-row'),
    );
    await h.scrollTo(tester, row);
    expect(row, findsOneWidget);
    expect(
      find.byKey(const Key('settings-announcements-unread')),
      findsOneWidget,
    );
    expect(find.text('2 条未读'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('从我的页重要提醒进入：聚焦公告点「知道了」直接关闭弹层；看其他公告时只收起卡片', (tester) async {
    final state = AnnouncementState(
      phase: AnnouncementPhase.ready,
      items: <Announcement>[
        Announcement(
          id: 'a1',
          level: AnnouncementLevel.important,
          title: 'QQ 音乐补源线路调整',
          body: '原补源线路近期不稳定，已替换为「QQ 音乐补源」插件。',
          publishedAt: DateTime(2026, 12, 31, 10, 24),
          expireAt: DateTime(2027, 1, 14),
        ),
        Announcement(
          id: 'a2',
          level: AnnouncementLevel.info,
          title: '开发版体验小贴士',
          body: '开发版只读取开发通道的更新和插件源。',
          publishedAt: DateTime(2026, 12, 30, 18),
        ),
      ],
    );
    final controller = FakeAnnouncementController(state);
    final h = _UiHarness(
      extraOverrides: [
        defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        announcementControllerProvider.overrideWith(() => controller),
      ],
    );
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.byKey(const Key('library-announcement-banner')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('announcement-sheet')), findsOneWidget);
    expect(find.text('知道了'), findsOneWidget);
    expect(controller.state.isRead('a1'), isTrue);

    // 展开聚焦条目之外的其他公告：知道了只收起卡片，弹层保留
    final sheet = find.byKey(const Key('announcement-sheet'));
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('开发版体验小贴士')),
    );
    await tester.pumpAndSettle();
    expect(find.text('知道了'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('announcement-sheet')), findsOneWidget);
    expect(find.text('知道了'), findsNothing);

    // 再展开聚焦条目并点知道了：直接关闭弹层
    await tester.tap(
      find.descendant(of: sheet, matching: find.text('QQ 音乐补源线路调整')),
    );
    await tester.pumpAndSettle();
    expect(find.text('知道了'), findsOneWidget);
    await tester.tap(find.text('知道了'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('announcement-sheet')), findsNothing);
    expect(find.byKey(const Key('library-announcement-banner')), findsNothing);
    expect(find.byKey(const Key('nav-update-dot')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('顶部槽位只有一条：重要公告优先于插件更新，忽略公告后插件更新条顶上来', (tester) async {
    final state = AnnouncementState(
      phase: AnnouncementPhase.ready,
      items: <Announcement>[
        Announcement(
          id: 'a1',
          level: AnnouncementLevel.important,
          title: 'QQ 音乐补源线路调整',
          body: '原补源线路近期不稳定。',
          publishedAt: DateTime(2026, 12, 31, 10, 24),
          expireAt: DateTime(2027, 1, 14),
        ),
      ],
    );
    final h = _UiHarness(
      extraOverrides: [
        defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        pluginUpdateNoticeProvider.overrideWithValue(
          <PluginSourceUpdateCandidate>[
            PluginSourceUpdateCandidate(
              config: const PluginSourceConfig(
                url: 'https://example.com/official/index-dev.json',
                name: '可颂官方插件（开发版）',
                addedAt: 1,
              ),
              entry: PluginSourceEntry(
                id: 'kesong-kugou',
                version: '1.0.7',
                url: 'https://example.com/kesong-kugou-1.0.7.mplugin',
                sha256: 'a' * 64,
              ),
              pluginName: '酷狗音乐',
              installedVersion: '1.0.6',
            ),
          ],
        ),
        announcementControllerProvider.overrideWith(
          () => FakeAnnouncementController(state),
        ),
      ],
    );
    await h.pump(tester);
    await h.goLibrary(tester);
    expect(
      find.byKey(const Key('library-announcement-banner')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('library-plugin-update-banner')), findsNothing);

    await tester.tap(find.byKey(const Key('library-announcement-dismiss')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('library-announcement-banner')), findsNothing);
    expect(
      find.byKey(const Key('library-plugin-update-banner')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('账号插件停用：我的页不展示账号数据和缓存，提示去启用插件', (tester) async {
    final h = _UiHarness(loggedIn: true, pluginRunning: false);
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.text('小萌'), findsNothing);
    expect(find.textContaining('豪华 VIP'), findsNothing);
    expect(find.text('我喜欢的音乐'), findsNothing);
    expect(find.text('通勤'), findsNothing);
    expect(find.textContaining('账号收藏'), findsNothing);
    expect(find.text('账号插件未启用'), findsOneWidget);
    expect(find.text('启用账号插件'), findsOneWidget);
    expect(find.text('去启用'), findsWidgets);
    expect(find.text('启用账号插件后同步收藏与歌单'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('同时启用酷狗与 QQ：账号卡可切换来源，QQ 不显示每日概念版 VIP', (tester) async {
    final gateway = FakeCloudGateway()..supportedSources.add('qq');
    gateway.playlistsBySource['qq'] = const <CloudPlaylist>[
      CloudPlaylist(
        listid: 'q-like',
        gid: 'gq_like',
        name: '我喜欢',
        count: 0,
        isOwn: true,
        isLike: true,
      ),
      CloudPlaylist(
        listid: 'q1',
        gid: 'gq1',
        name: 'QQ跑步',
        count: 1,
        isOwn: true,
      ),
    ];
    const sources = <AccountSourceOption>[
      AccountSourceOption(
        sourceId: 'kugou',
        pluginId: 'official-kugou',
        name: '酷狗音乐',
        shortName: '酷狗',
        loggedIn: true,
        running: true,
        supportsDailyVip: true,
      ),
      AccountSourceOption(
        sourceId: 'qq',
        pluginId: 'official-qq',
        name: 'QQ 音乐',
        shortName: 'QQ',
        loggedIn: true,
        running: true,
        supportsDailyVip: false,
      ),
    ];
    final h = _UiHarness(
      loggedIn: true,
      gateway: gateway,
      accountsNotifier: _TwoAccountNotifier.new,
      activeAccountOverride: activeAccountProvider.overrideWith((ref) {
        final selected =
            ref.watch(activeAccountSourceSelectionProvider) ?? 'kugou';
        if (selected == 'qq') {
          return const ActiveAccount(
            state: AccountState(
              session: AccountSession(
                token: 'plugin:qq',
                userid: 'q2',
                nickname: 'QQ小号',
              ),
              ready: true,
              vip: VipInfo(
                vipType: 1,
                expireAt: 4102444800000,
                label: 'QQ 音乐 VIP',
                concept: false,
              ),
              accountLabel: 'QQ 音乐',
            ),
            pluginId: 'official-qq',
            sourceId: 'qq',
            sourceName: 'QQ 音乐',
            shortName: 'QQ',
            sources: sources,
            installedAccountNames: <String>['酷狗', 'QQ 音乐'],
            supportsDailyVip: false,
          );
        }
        return const ActiveAccount(
          state: AccountState(
            session: AccountSession(
              token: 'plugin:kugou',
              userid: 'u1',
              nickname: '小萌',
            ),
            ready: true,
            vip: VipInfo(
              vipType: 2,
              expireAt: 4102444800000,
              label: '豪华 VIP',
              concept: true,
            ),
          ),
          pluginId: 'official-kugou',
          sources: sources,
          installedAccountNames: <String>['酷狗', 'QQ 音乐'],
        );
      }),
    );
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.text('当前账号'), findsOneWidget);
    expect(find.text('已登录 2 个平台'), findsOneWidget);
    // 底部不再重复放「管理」入口，账号切换只保留顶部「当前账号」胶囊。
    expect(
      find.byKey(const ValueKey<String>('account-manage-platforms')),
      findsNothing,
    );
    // 平台不再内联挤在账号卡里，点「当前账号」胶囊才展开账号与平台列表。
    expect(
      find.byKey(const ValueKey<String>('account-source-kugou')),
      findsNothing,
    );
    expect(find.text('小萌'), findsOneWidget);
    expect(find.text('领取今日概念版 VIP'), findsOneWidget);
    expect(find.text('酷狗账号同步'), findsOneWidget);

    await tester.tap(
      find.byKey(const ValueKey<String>('account-current-source-button')),
    );
    await tester.pumpAndSettle();
    expect(find.text('账号与平台'), findsOneWidget);
    expect(find.text('同一时间只启用一个音源'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('account-source-kugou')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('account-source-qq')),
      findsOneWidget,
    );

    // 点另一个来源先弹确认窗，取消不切换。
    await tester.tap(find.byKey(const ValueKey<String>('account-source-qq')));
    await tester.pumpAndSettle();
    expect(find.text('切换到QQ 音乐账号？'), findsOneWidget);
    expect(find.textContaining('酷狗账号的登录状态会保留'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('account-switch-cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.text('小萌'), findsOneWidget);
    expect(find.text('QQ小号'), findsNothing);

    // 重新打开面板，确认后切换。
    await tester.tap(
      find.byKey(const ValueKey<String>('account-current-source-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('account-source-qq')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('account-switch-confirm')),
    );
    await tester.pumpAndSettle();

    expect(find.text('当前账号'), findsOneWidget);
    expect(find.text('QQ 音乐'), findsWidgets);

    expect(find.text('QQ小号'), findsOneWidget);
    expect(find.textContaining('QQ 音乐 VIP · 有效期至'), findsOneWidget);
    expect(find.text('QQ 音乐账号同步'), findsOneWidget);
    // QQ 音乐插件没有每日概念版 VIP 领取能力，按钮应隐藏。
    expect(find.text('领取今日概念版 VIP'), findsNothing);
    await h.scrollTo(tester, find.text('QQ跑步'));
    expect(find.text('QQ跑步'), findsOneWidget);
    expect(find.text('通勤'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('账号列表面板：三个来源在窄屏全部可见、选中态清楚且不溢出', (tester) async {
    const sources = <AccountSourceOption>[
      AccountSourceOption(
        sourceId: 'kugou',
        pluginId: 'official-kugou',
        name: '酷狗音乐',
        shortName: '酷狗',
        loggedIn: true,
        running: true,
        supportsDailyVip: true,
      ),
      AccountSourceOption(
        sourceId: 'qq',
        pluginId: 'official-qq',
        name: 'QQ 音乐',
        shortName: 'QQ',
        loggedIn: true,
        running: true,
      ),
      AccountSourceOption(
        sourceId: 'netease',
        pluginId: 'official-netease',
        name: '网易云音乐',
        shortName: '网易云',
        loggedIn: false,
        running: true,
      ),
    ];
    final h = _UiHarness(
      loggedIn: true,
      accountsNotifier: _TwoAccountNotifier.new,
      activeAccountOverride: activeAccountProvider.overrideWith((ref) {
        return const ActiveAccount(
          state: AccountState(
            session: AccountSession(
              token: 'plugin:kugou',
              userid: 'u1',
              nickname: '小萌',
            ),
            ready: true,
            vip: VipInfo(
              vipType: 2,
              expireAt: 4102444800000,
              label: '豪华 VIP',
              concept: true,
            ),
          ),
          pluginId: 'official-kugou',
          sources: sources,
          installedAccountNames: <String>['酷狗', 'QQ 音乐', '网易云音乐'],
        );
      }),
    );
    await h.pump(tester, logicalSize: const Size(320, 720));
    await h.goLibrary(tester);

    expect(find.text('当前账号'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('account-current-source-button')),
    );
    await tester.pumpAndSettle();

    expect(find.text('账号与平台'), findsOneWidget);
    final kugou = find.byKey(const ValueKey<String>('account-source-kugou'));
    final qq = find.byKey(const ValueKey<String>('account-source-qq'));
    final netease = find.byKey(
      const ValueKey<String>('account-source-netease'),
    );
    expect(kugou, findsOneWidget);
    expect(qq, findsOneWidget);
    expect(netease, findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('account-add-platform')),
      findsOneWidget,
    );
    // 每个来源显示对应平台图标，并在一屏内完整可见，不再横向裁切。
    for (final pair in <String, String>{
      'account-source-kugou': 'assets/branding/accounts/kugou.webp',
      'account-source-qq': 'assets/branding/accounts/qq.webp',
      'account-source-netease': 'assets/branding/accounts/netease.webp',
    }.entries) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey<String>(pair.key)),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Image && assetNameOf(widget.image) == pair.value,
          ),
        ),
        findsOneWidget,
      );
    }
    expect(find.text('当前'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
    expect(tester.getRect(netease).right, lessThanOrEqualTo(320));
    expect(tester.takeException(), isNull);

    // 未登录来源同样要确认，且文案提示需要重新登录；取消后停留在当前账号。
    await tester.tap(netease);
    await tester.pumpAndSettle();
    expect(find.text('切换到网易云音乐账号？'), findsOneWidget);
    expect(find.textContaining('网易云音乐账号还没登录'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('account-switch-cancel')),
    );
    await tester.pumpAndSettle();
    expect(find.text('小萌'), findsOneWidget);
    expect(find.text('当前账号'), findsOneWidget);
  });

  testWidgets('我的页已登录：账号喜欢 hero、账号歌单网格与新建账号歌单', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.text('小萌'), findsOneWidget);
    expect(find.textContaining('豪华 VIP'), findsOneWidget);
    expect(find.text('我喜欢的音乐'), findsOneWidget);
    expect(find.textContaining('账号收藏 · 2 首'), findsOneWidget);
    expect(find.text('酷狗账号同步'), findsOneWidget);
    expect(find.text('账号歌单'), findsOneWidget);
    expect(find.text('我的 1 张 · 收藏 1 张'), findsOneWidget);
    // 「我喜欢」只作为置顶 hero，不重复出现在歌单网格。
    expect(
      find.descendant(of: find.byType(GridView), matching: find.text('我喜欢的音乐')),
      findsNothing,
    );

    await h.scrollTo(tester, find.text('雨天'));
    expect(find.text('通勤'), findsOneWidget);
    expect(find.text('2 首 · 我的歌单'), findsOneWidget);
    expect(find.text('1 首 · 收藏歌单'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我喜欢的音乐'));
    await tester.pumpAndSettle();
    expect(find.text('我喜欢的歌 · 2 首'), findsOneWidget);
    expect(find.text('排序：收藏顺序'), findsOneWidget);
    await tester.tap(find.text('排序：收藏顺序'));
    await tester.pumpAndSettle();
    expect(find.text('歌单排序'), findsOneWidget);
    await tester.tap(find.text('歌名'));
    await tester.pumpAndSettle();
    expect(find.text('排序：歌名'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    await h.back(tester);

    await h.scrollTo(tester, find.text('新建'));
    await tester.tap(find.text('新建'));
    await tester.pumpAndSettle();
    expect(find.text('新建账号歌单'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '夜跑');
    await tester.tap(find.widgetWithText(TextButton, '创建'));
    await tester.pumpAndSettle();
    expect(h.api.createdNames, <String>['夜跑']);
    expect(find.text('夜跑'), findsOneWidget);
    expect(find.text('这张歌单还是空的'), findsOneWidget);
    await h.back(tester);

    await h.scrollTo(tester, find.text('夜跑'));
    expect(find.text('我的 2 张 · 收藏 1 张'), findsOneWidget);

    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1200));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('播放我喜欢'));
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'https://example.test/hashA.mp3');
    expect(find.text('正在播放「我喜欢的音乐」'), findsOneWidget);
  });

  testWidgets('我的页账号歌单可展开收起，状态会记住并在下次启动保持', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.pump(tester);
    await h.goLibrary(tester);

    final toggle = find.byKey(
      const ValueKey<String>('account-playlists-toggle'),
    );
    await h.scrollTo(tester, toggle);
    expect(find.text('收起'), findsOneWidget);
    expect(find.text('我的 1 张 · 收藏 1 张'), findsOneWidget);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('展开'), findsOneWidget);
    expect(find.text('雨天'), findsNothing);
    expect(find.text('通勤'), findsNothing);
    expect(
      h.store.values[kAppSettingsKey],
      contains('"accountPlaylistsExpanded":false'),
    );

    // 用落盘后的设置模拟下次冷启动：仍是收起状态，点展开后正常显示歌单。
    final saved = await AppSettings.load(h.store);
    expect(saved.accountPlaylistsExpanded, isFalse);
    final h2 = _UiHarness(
      loggedIn: true,
      extraOverrides: [initialAppSettingsProvider.overrideWithValue(saved)],
    );
    await h2.pump(tester);
    await h2.goLibrary(tester);
    await h2.scrollTo(tester, toggle);
    expect(find.text('展开'), findsOneWidget);
    expect(find.text('雨天'), findsNothing);

    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.text('收起'), findsOneWidget);
    await h2.scrollTo(tester, find.text('雨天'));
    expect(find.text('雨天'), findsOneWidget);
  });

  testWidgets('横屏我的页账号歌单也能收起展开', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.pump(tester, logicalSize: const Size(926, 428));
    await h.goLibrary(tester);

    final toggle = find.byKey(
      const ValueKey<String>('account-playlists-toggle'),
    );
    await h.scrollTo(tester, toggle);
    expect(find.byKey(const Key('land-library-grid')), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('land-library-grid')), findsNothing);
    expect(find.text('展开'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('land-library-grid')), findsOneWidget);
  });

  testWidgets('横屏账号列表面板走右侧抽屉：三个来源完整可见且不被遮挡', (tester) async {
    const sources = <AccountSourceOption>[
      AccountSourceOption(
        sourceId: 'kugou',
        pluginId: 'official-kugou',
        name: '酷狗音乐',
        shortName: '酷狗',
        loggedIn: true,
        running: true,
        supportsDailyVip: true,
      ),
      AccountSourceOption(
        sourceId: 'qq',
        pluginId: 'official-qq',
        name: 'QQ 音乐',
        shortName: 'QQ',
        loggedIn: true,
        running: true,
      ),
      AccountSourceOption(
        sourceId: 'netease',
        pluginId: 'official-netease',
        name: '网易云音乐',
        shortName: '网易云',
        loggedIn: false,
        running: true,
      ),
    ];
    final h = _UiHarness(
      loggedIn: true,
      accountsNotifier: _TwoAccountNotifier.new,
      activeAccountOverride: activeAccountProvider.overrideWith((ref) {
        return const ActiveAccount(
          state: AccountState(
            session: AccountSession(
              token: 'plugin:kugou',
              userid: 'u1',
              nickname: '小萌',
            ),
            ready: true,
          ),
          pluginId: 'official-kugou',
          sources: sources,
          installedAccountNames: <String>['酷狗', 'QQ 音乐', '网易云音乐'],
        );
      }),
    );
    await h.pump(tester, logicalSize: const Size(926, 428));
    await h.goLibrary(tester);

    final entry = find.byKey(
      const ValueKey<String>('account-current-source-button'),
    );
    await h.scrollTo(tester, entry);
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('当前账号'), findsOneWidget);
    final drawer = find.byKey(const Key('kesong-sheet-landscape-drawer'));
    expect(drawer, findsOneWidget);
    expect(find.byKey(const Key('kesong-sheet-landscape-frame')), findsNothing);
    final drawerRect = tester.getRect(drawer);
    expect(drawerRect.right, lessThanOrEqualTo(926));
    expect(drawerRect.bottom, lessThanOrEqualTo(428));
    for (final key in const <String>[
      'account-source-kugou',
      'account-source-qq',
      'account-source-netease',
      'account-add-platform',
    ]) {
      final row = find.byKey(ValueKey<String>(key));
      expect(row, findsOneWidget);
      final rect = tester.getRect(row);
      expect(rect.left, greaterThanOrEqualTo(drawerRect.left));
      expect(rect.right, lessThanOrEqualTo(drawerRect.right + 0.5));
      expect(rect.bottom, lessThanOrEqualTo(428));
    }
    expect(find.text('账号与平台'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页登录弹层打开时隐藏迷你播放条，关闭后恢复', (tester) async {
    final h = _UiHarness(
      loggedIn: false,
      pluginRunning: true,
      accountsNotifier: _LoginSheetAccountsNotifier.new,
    );
    await h.pump(tester);
    await h.goLibrary(tester);
    expect(find.byType(MiniPlayer), findsOneWidget);

    await tester.tap(find.text('去登录').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey<String>('plugin-login-sheet')),
      findsOneWidget,
    );
    // 登录弹层挂在 Tab 分支导航器上，弹层打开时迷你播放条必须暂时隐藏。
    expect(find.byType(MiniPlayer), findsNothing);

    await tester.tap(find.byKey(const ValueKey<String>('plugin-login-cancel')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey<String>('plugin-login-sheet')),
      findsNothing,
    );
    expect(find.byType(MiniPlayer), findsOneWidget);
  });

  testWidgets('迷你播放条收起态在竖屏壳层与二级页都靠右下，点唱片只展开', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.seedRecents(<Track>[kTrackB, kTrackA]);
    await h.pump(tester);
    await h.container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA, queue: <Track>[kTrackA, kTrackB], index: 0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // 竖屏主壳层：收起后整条让位，只在右下留唱片，位置距右 14。
    await tester.tap(find.bySemanticsLabel('收起迷你播放条'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    final shellDisc = tester.getRect(find.byKey(const Key('mini-player-disc')));
    expect(shellDisc.width, closeTo(64, 0.01));
    expect(shellDisc.right, closeTo(390 - 14, 1.5));
    expect(tester.takeException(), isNull);

    // 切到我的页并进入最近播放二级页，仍保持收起。
    await tester.tap(find.text('我的'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await tester.scrollUntilVisible(
      find.text('接着听'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.text('接着听'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('本机最近听了 2 首 · 最多保留 60 首'), findsOneWidget);
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    final pageDisc = tester.getRect(find.byKey(const Key('mini-player-disc')));
    expect(pageDisc.right, closeTo(390 - 14, 1.5));
    expect(pageDisc.bottom, lessThanOrEqualTo(844));
    expect(find.bySemanticsLabel('上一首'), findsNothing);
    expect(tester.takeException(), isNull);

    // 完整播放页打开时唱片暂时隐藏，返回后恢复且不覆盖收起偏好。
    GoRouter.of(tester.element(find.text('本机最近听了 2 首 · 最多保留 60 首')))
        .push('/player');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsOneWidget);
    expect(find.byKey(const Key('mini-player-disc')), findsNothing);
    expect(h.container.read(appSettingsProvider).miniPlayerCollapsed, isTrue);

    GoRouter.of(tester.element(find.byType(PlayerPage))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(PlayerPage), findsNothing);
    expect(find.byKey(const Key('mini-player-disc')), findsOneWidget);
    expect(h.container.read(appSettingsProvider).miniPlayerCollapsed, isTrue);

    // 点唱片只展开迷你条，不直接打开播放页，也不改变播放状态。
    await tester.tap(find.byKey(const Key('mini-player-disc')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byKey(const Key('mini-player-disc')), findsNothing);
    expect(find.bySemanticsLabel('上一首'), findsOneWidget);
    expect(find.text('本机最近听了 2 首 · 最多保留 60 首'), findsOneWidget);
    expect(h.container.read(appSettingsProvider).miniPlayerCollapsed, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('最近播放页：加入账号歌单、继续播放、清空确认与空态', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.seedRecents(<Track>[kTrackB, kTrackA]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await h.scrollTo(tester, find.text('接着听'));
    await tester.tap(find.text('接着听'));
    await tester.pumpAndSettle();
    expect(find.text('本机最近听了 2 首 · 最多保留 60 首'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);

    await tester.tap(find.byTooltip('加入歌单').first);
    await tester.pumpAndSettle();
    expect(find.text('加入账号歌单'), findsOneWidget);
    await tester.tap(find.text('通勤'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已把 1 首加入「通勤」'), findsOneWidget);
    expect(h.api.addListIds, <String>['2']);
    expect(h.api.tracksByList['2']!.last.ref, 'hashB');
    expect(
      h.container.read(cloudLibraryControllerProvider).ownPlaylists.first.count,
      3,
    );

    await tester.tap(find.text('继续播放'));
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'https://example.test/hashB.mp3');
    expect(find.byType(MiniPlayer), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    expect(find.text('清空最近播放？'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsWidgets);

    await tester.tap(find.widgetWithText(TextButton, '清空'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '清空').last);
    await tester.pumpAndSettle();
    expect(find.text('还没有播放记录'), findsOneWidget);
    expect(find.text('听过的歌会自动排在这里'), findsOneWidget);
    expect(h.container.read(libraryControllerProvider).recents, isEmpty);
  });

  testWidgets('缓存页展示容量环、标签，点歌离线起播，删除条目后回到空态', (tester) async {
    final h = _UiHarness(cacheLimit: 10 * 1024 * 1024);
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await h.scrollTo(
      tester,
      find.byKey(const Key('library-downloads-overview')),
    );
    await tester.tap(find.byKey(const Key('library-downloads-overview')));
    await tester.pumpAndSettle();

    expect(find.text('下载与缓存'), findsOneWidget);
    expect(find.text('已下载 0 首 · 自动缓存 1 首'), findsOneWidget);
    expect(find.text('10%'), findsOneWidget);
    expect(find.text('上限 10.0MB · 还能再存 9.0MB'), findsOneWidget);
    expect(find.text('已下载 0 首'), findsOneWidget);
    expect(find.text('已缓存 1 首'), findsOneWidget);
    expect(find.text('总占用 1.0MB'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('标准'), findsOneWidget);
    expect(find.text('离线歌词'), findsOneWidget);

    // 默认无损优先，离线缓存只有标准档：先尝试在线升级，没网时回退缓存播放。
    h.kugou.onResolve = (track) async => throw const SourceException('当前没网');
    await tester.tap(find.text('稻香'));
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'file:///fake/audio/kugou_hashA.m4a');
    expect(h.container.read(playerControllerProvider).resolverName, '离线缓存');
    expect(find.byType(MiniPlayer), findsOneWidget);
    await tester.pumpAndSettle();
    expect(h.engine.loads.last.url, 'file:///fake/audio/kugou_hashA.m4a');
    expect(h.container.read(playerControllerProvider).resolverName, '离线缓存');
    expect(find.byType(MiniPlayer), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-entry-menu-kugou:hashA')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('cache-entry-delete-action')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已删除「稻香」的离线缓存'), findsOneWidget);
    expect(find.text('还没有歌曲'), findsOneWidget);
    expect(find.text('已下载 0 首 · 自动缓存 0 首'), findsOneWidget);
    expect(h.native.files, isEmpty);
  });

  testWidgets('缓存页清空需要确认：取消保留，确认后清空并提示', (tester) async {
    final h = _UiHarness(cacheLimit: 10 * 1024 * 1024);
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await h.scrollTo(
      tester,
      find.byKey(const Key('library-downloads-overview')),
    );
    await tester.tap(find.byKey(const Key('library-downloads-overview')));
    await tester.pumpAndSettle();
    // 账号未登录时缓存页仍正常。
    expect(find.text('已下载 0 首'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-clear-button')));
    await tester.pumpAndSettle();
    expect(find.text('清空自动缓存？'), findsOneWidget);
    expect(find.textContaining('约 1.0MB'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('稻香'), findsOneWidget);
    expect(h.native.cleared, isFalse);

    await tester.tap(find.byKey(const Key('cache-clear-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '清空缓存').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已清空自动缓存'), findsOneWidget);
    expect(find.text('还没有歌曲'), findsOneWidget);
    expect(h.native.cleared, isTrue);
    expect(h.native.files, isEmpty);
  });

  testWidgets('缓存页显示正在缓存与失败记录，可忽略失败', (tester) async {
    final h = _UiHarness();
    h.native.onFail = (url, key) => url.contains('/fail/');
    await h.pump(tester);

    final controller = h.container.read(cacheControllerProvider.notifier);
    final failTrack = Track(
      id: 'kugou:FAIL',
      source: MusicSource.kugou,
      title: '失败歌',
      artist: '歌手',
      ref: 'FAIL',
      duration: 100,
    );
    await controller.cachePlayback(
      track: failTrack,
      url: const PlayUrl(url: 'https://cdn.test/fail/x.mp3'),
      via: failTrack,
    );

    final gate = Completer<void>();
    h.native.gate = gate;
    final activeTrack = Track(
      id: 'kugou:D1',
      source: MusicSource.kugou,
      title: '正在下的歌',
      artist: '歌手',
      ref: 'D1',
      duration: 100,
    );
    unawaited(
      controller.cachePlayback(
        track: activeTrack,
        url: const PlayUrl(url: 'https://cdn.test/active.mp3'),
        via: activeTrack,
      ),
    );
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 10));
      if (h.container
              .read(cacheControllerProvider)
              .progress[activeTrack.id]
              ?.state ==
          'downloading') {
        break;
      }
    }
    h.native.emitProgress(activeTrack.id, 512 * 1024, 1024 * 1024);
    await tester.pump();

    await h.goLibrary(tester);
    await h.scrollTo(
      tester,
      find.byKey(const Key('library-downloads-overview')),
    );
    await tester.tap(find.byKey(const Key('library-downloads-overview')));
    await tester.pumpAndSettle();
    expect(find.text('正在下载与缓存'), findsOneWidget);
    expect(find.text('D1'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    expect(find.text('512KB / 1.0MB'), findsOneWidget);
    expect(find.text('没能完成'), findsOneWidget);
    expect(find.text('FAIL'), findsOneWidget);
    expect(find.text('模拟下载失败'), findsOneWidget);
    expect(find.byTooltip('重试缓存'), findsOneWidget);

    await tester.tap(find.byTooltip('忽略这条失败记录'));
    await tester.pumpAndSettle();
    expect(find.text('没能完成'), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('正在下载与缓存'), findsNothing);
    expect(find.text('正在下的歌'), findsOneWidget);
  });

  testWidgets('缓存页失败记录点重试后按原参数重新缓存成功', (tester) async {
    final h = _UiHarness();
    h.native.onFail = (url, key) => url.contains('/retry/');
    await h.pump(tester);

    final controller = h.container.read(cacheControllerProvider.notifier);
    final retryTrack = Track(
      id: 'kugou:RETRY',
      source: MusicSource.kugou,
      title: '重试歌',
      artist: '歌手',
      ref: 'RETRY',
      duration: 100,
    );
    await controller.cachePlayback(
      track: retryTrack,
      url: const PlayUrl(url: 'https://cdn.test/retry/x.mp3'),
      via: retryTrack,
    );
    await h.goLibrary(tester);
    await h.scrollTo(
      tester,
      find.byKey(const Key('library-downloads-overview')),
    );
    await tester.tap(find.byKey(const Key('library-downloads-overview')));
    await tester.pumpAndSettle();
    expect(find.text('没能完成'), findsOneWidget);
    expect(find.byTooltip('重试缓存'), findsOneWidget);

    h.native.onFail = null;
    await tester.tap(find.byTooltip('重试缓存'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      h.container.read(cacheControllerProvider).entries[retryTrack.id],
      isNotNull,
    );
    expect(find.text('没能完成'), findsNothing);
    expect(
      h.native.cacheCalls
          .where((call) => call.startsWith('${retryTrack.id}|'))
          .length,
      2,
    );
  });

  testWidgets('原生缓存不可用时缓存页给出说明和重新检查', (tester) async {
    final h = _UiHarness();
    h.native
      ..available = false
      ..unavailableMessage = '安卓端离线缓存还在路上';
    await h.pump(tester);
    await h.goLibrary(tester);
    await h.scrollTo(
      tester,
      find.byKey(const Key('library-downloads-overview')),
    );
    await tester.tap(find.byKey(const Key('library-downloads-overview')));
    await tester.pumpAndSettle();
    expect(find.text('这台设备还没接入下载与缓存'), findsOneWidget);
    expect(find.text('安卓端离线缓存还在路上'), findsOneWidget);
    expect(find.text('重新检查'), findsOneWidget);

    await tester.tap(find.text('重新检查'));
    await tester.pumpAndSettle();
    expect(find.text('这台设备还没接入下载与缓存'), findsOneWidget);
  });

  testWidgets('播放页操作药丸：账号喜欢/取消、加入账号歌单、音效入口与缓存状态胶囊', (tester) async {
    final h = _UiHarness(loggedIn: true);
    h.api.likedTracks
      ..clear()
      ..add(_withFile(kTrackB, 'file-B'));
    h.native.onSize = (url, key) => 8 * 1024 * 1024;
    await h.pump(tester);

    await h.container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('正在播放'), findsOneWidget);
    expect(find.text('喜欢'), findsOneWidget);
    expect(find.text('加入歌单'), findsWidgets);
    expect(find.text('音效'), findsOneWidget);
    // 原缓存药丸折叠为歌手行状态胶囊：只显示短状态，不拼品质。
    final cacheChip = find.byKey(
      const ValueKey<String>('player-cache-status-chip'),
    );
    expect(cacheChip, findsOneWidget);
    expect(
      find.descendant(of: cacheChip, matching: find.text('已缓存')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: cacheChip, matching: find.textContaining('高品')),
      findsNothing,
    );
    expect(
      find.descendant(of: cacheChip, matching: find.textContaining('·')),
      findsNothing,
    );

    await tester.tap(find.text('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.text('已喜欢'), findsOneWidget);
    expect(find.text('已加入「我喜欢」'), findsOneWidget);
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
      isTrue,
    );
    expect(h.api.addListIds, <String>['1']);

    await tester.tap(find.text('已喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('已取消喜欢'), findsOneWidget);
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
      isFalse,
    );
    expect(h.api.removedFileIds.single, startsWith('file-new-'));

    await tester.tap(find.text('加入歌单').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('加入账号歌单'), findsOneWidget);
    expect(find.text('稻香 · 周杰伦'), findsOneWidget);
    await tester.tap(find.text('通勤'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已把 1 首加入「通勤」'), findsOneWidget);
    expect(h.api.addListIds.last, '2');
    expect(
      h.container.read(cloudLibraryControllerProvider).ownPlaylists.first.count,
      3,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('player-cache-status-chip')),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('下载与缓存'), findsOneWidget);
    expect(find.text('已下载 0 首 · 自动缓存 1 首'), findsOneWidget);
  });

  testWidgets('播放页不喜欢与喜欢互斥：已喜欢时点不喜欢先取消喜欢，点喜欢会恢复推荐', (tester) async {
    final h = _UiHarness(loggedIn: true);
    h.api.likedTracks
      ..clear()
      ..add(_withFile(kTrackA, 'file-A'));
    await h.pump(tester);
    await h.container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('已喜欢'), findsOneWidget, reason: '账号里已喜欢稻香');
    expect(find.byTooltip('不喜欢'), findsOneWidget);

    // 已喜欢的歌点「不喜欢」：先取消喜欢（云端），再写官方不喜欢黑名单。
    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackA),
      isFalse,
    );
    expect(h.api.removedFileIds, <String>['file-A']);
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    expect(find.byTooltip('已不喜欢'), findsOneWidget);
    expect(find.text('喜欢'), findsOneWidget, reason: '喜欢药丸回到未喜欢态');
    expect(find.text('已标为不喜欢，会少推类似的歌'), findsOneWidget);

    // 再点「喜欢」：清除不喜欢，恢复推荐。
    await tester.tap(find.text('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isFalse,
    );
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(find.text('已喜欢'), findsOneWidget);

    // 不喜欢 → 喜欢：同样把不喜欢清掉。
    await tester.tap(find.byTooltip('不喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isTrue,
    );
    await tester.tap(find.text('喜欢'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      h.container.read(dislikeControllerProvider).isDisliked(kTrackA),
      isFalse,
    );
    expect(find.byTooltip('不喜欢'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets('下载与缓存页：清空自动缓存保留已下载，单曲删除下载需确认', (tester) async {
    final h = _UiHarness();
    await h.seedCache(<CacheEntry>[
      _cacheEntry(kTrackA, downloaded: true),
      _cacheEntry(kTrackB),
    ]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);

    expect(find.text('已下载 1 首 · 自动缓存 1 首'), findsOneWidget);
    expect(find.text('全部 2'), findsOneWidget);
    expect(find.text('已下载 1'), findsOneWidget);
    expect(find.text('已缓存 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-clear-button')));
    await tester.pumpAndSettle();
    expect(find.text('清空自动缓存？'), findsOneWidget);
    expect(find.textContaining('已下载保留的 1 首歌不会受影响'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '清空缓存').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('已清空自动缓存，保留 1 首已下载'), findsOneWidget);
    expect(h.native.clearKeepCalls.last, <String>[kTrackA.id]);
    expect(find.text('晴天'), findsNothing);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('已下载 1 首 · 自动缓存 0 首'), findsOneWidget);
    expect(find.text('全部 1'), findsOneWidget);
    expect(find.text('已缓存 0'), findsOneWidget);

    await _openCacheEntryMenu(tester, h, kTrackA.id);
    expect(find.byKey(const Key('cache-entry-action-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const Key('cache-entry-delete-action')));
    await tester.pumpAndSettle();
    expect(find.text('删除已下载歌曲？'), findsOneWidget);
    expect(find.textContaining('清缓存也不会保留它了'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('稻香'), findsOneWidget);
    expect(
      h.container.read(cacheControllerProvider).entries.containsKey(kTrackA.id),
      isTrue,
    );

    await _openCacheEntryMenu(tester, h, kTrackA.id);
    await tester.tap(find.byKey(const Key('cache-entry-delete-action')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已删除《稻香》的下载'), findsOneWidget);
    expect(find.text('还没有歌曲'), findsOneWidget);
    expect(find.text('已下载 0 首 · 自动缓存 0 首'), findsOneWidget);
    expect(h.native.files, isEmpty);
    expect(h.native.deletedKeys, contains(_safeName(kTrackA.id)));
  });

  testWidgets('下载与缓存页：筛选后全部删除仅删已下载，自动缓存不受影响', (tester) async {
    final h = _UiHarness();
    await h.seedCache(<CacheEntry>[
      _cacheEntry(kTrackA, downloaded: true),
      _cacheEntry(kTrackB, downloaded: true),
      _cacheEntry(kTrackC),
    ]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);

    expect(find.text('全部 3'), findsOneWidget);
    expect(find.text('已下载 2'), findsOneWidget);
    expect(find.text('已缓存 1'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-filter-downloaded')));
    await tester.pumpAndSettle();
    expect(find.text('清缓存也不会删，可随时导出'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('青花瓷'), findsNothing);

    await tester.tap(find.byKey(const Key('cache-delete-all-downloads')));
    await tester.pumpAndSettle();
    expect(find.text('删除全部已下载歌曲？'), findsOneWidget);
    expect(find.textContaining('全部 2 首已下载歌曲'), findsOneWidget);
    expect(find.textContaining('自动缓存不受影响'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '全部删除').last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('已删除全部 2 首已下载歌曲'), findsOneWidget);
    expect(find.text('还没有下载歌曲'), findsOneWidget);
    expect(find.text('已下载 0 首 · 自动缓存 1 首'), findsOneWidget);
    expect(find.text('全部 1'), findsOneWidget);
    expect(find.text('已下载 0'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-filter-all')));
    await tester.pumpAndSettle();
    expect(find.text('青花瓷'), findsOneWidget);
    expect(find.text('稻香'), findsNothing);
    expect(find.text('晴天'), findsNothing);
    expect(
      h.container.read(cacheControllerProvider).entries.keys.toList(),
      <String>[kTrackC.id],
    );
  });

  testWidgets('下载与缓存页：多选混合删除已下载与自动缓存需确认，完成后退出选择', (tester) async {
    final h = _UiHarness();
    await h.seedCache(<CacheEntry>[
      _cacheEntry(kTrackA, downloaded: true),
      _cacheEntry(kTrackB),
    ]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);

    await tester.tap(find.byKey(const Key('cache-select-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('完成'), findsOneWidget);
    await h.scrollTo(tester, find.byKey(const Key('cache-entry-kugou:hashA')));
    await tester.tap(find.byKey(const Key('cache-entry-kugou:hashA')));
    await tester.pump();
    await h.scrollTo(tester, find.byKey(const Key('cache-entry-kugou:hashB')));
    await tester.tap(find.byKey(const Key('cache-entry-kugou:hashB')));
    await tester.pump();
    expect(find.text('已选 2 首'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-selection-delete')));
    await tester.pumpAndSettle();
    expect(find.text('删除选中的 2 首歌曲？'), findsOneWidget);
    expect(find.textContaining('1 首已下载歌曲'), findsOneWidget);
    expect(find.textContaining('1 首自动缓存'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 首'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-selection-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已删除1 首已下载和1 首自动缓存'), findsOneWidget);
    expect(find.text('已选 2 首'), findsNothing);
    expect(find.text('还没有歌曲'), findsOneWidget);
    expect(h.native.files, isEmpty);
  });

  testWidgets('下载与缓存页：导出可复用达标缓存并转为已下载，不重新取流', (tester) async {
    final service = _FakeAudioExportService();
    final h = _UiHarness(
      extraOverrides: [audioExportServiceProvider.overrideWithValue(service)],
    );
    var resolves = 0;
    h.kugou.onResolve = (track) async {
      resolves += 1;
      return const PlayUrl(url: 'https://example.test/should-not.mp3');
    };
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA, downloaded: true)]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);
    await _openCacheEntryMenu(tester, h, kTrackA.id);

    await tester.tap(find.byKey(const Key('cache-entry-export-action')));
    await tester.pumpAndSettle();
    expect(find.text('导出原始音频，不转码、不压缩'), findsOneWidget);
    expect(find.textContaining('当前缓存标准，低于所选音质'), findsOneWidget);

    await tester.tap(find.byKey(const Key('audio-export-quality-standard')));
    await tester.pumpAndSettle();
    expect(find.textContaining('已有标准缓存'), findsOneWidget);
    expect(find.textContaining('可直接导出'), findsOneWidget);

    await tester.tap(find.byKey(const Key('audio-export-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(resolves, 0);
    expect(service.calls, hasLength(1));
    expect(service.calls.single.single.name, '周杰伦 - 稻香.m4a');
    expect(service.calls.single.single.path, '/fake/audio/kugou_hashA.m4a');
    expect(find.text('已导出《稻香》，已保存到「音乐/可颂音乐」'), findsOneWidget);
    expect(
      h.container.read(cacheControllerProvider).entries[kTrackA.id]!.downloaded,
      isTrue,
    );
  });

  testWidgets('下载与缓存页：导出服务失败给出重试并可再次导出', (tester) async {
    final service = _FakeAudioExportService()..failuresRemaining = 1;
    final h = _UiHarness(
      extraOverrides: [audioExportServiceProvider.overrideWithValue(service)],
    );
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA, downloaded: true)]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);
    await _openCacheEntryMenu(tester, h, kTrackA.id);
    await tester.tap(find.byKey(const Key('cache-entry-export-action')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audio-export-quality-standard')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('audio-export-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(service.calls, hasLength(1));
    expect(find.text('导出失败：存储空间不足'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(service.calls, hasLength(2));
    expect(service.calls.last.single.name, '周杰伦 - 稻香.m4a');
    expect(find.textContaining('已导出《稻香》'), findsOneWidget);
  });

  testWidgets('下载与缓存页：多选批量导出，降级音质给出提示并保留下载', (tester) async {
    final service = _FakeAudioExportService();
    final h = _UiHarness(
      extraOverrides: [audioExportServiceProvider.overrideWithValue(service)],
    );
    h.native.onSize = (url, key) => 2 * 1024 * 1024;
    h.kugou.onResolve = (track) async => const PlayUrl(
      url: 'https://example.test/std.mp3',
      format: 'mp3',
      bitrate: 128000,
    );
    await h.seedCache(<CacheEntry>[
      _cacheEntry(kTrackA, downloaded: true),
      _cacheEntry(kTrackB),
    ]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);

    await tester.tap(find.byKey(const Key('cache-select-toggle')));
    await tester.pumpAndSettle();
    await h.scrollTo(tester, find.byKey(const Key('cache-entry-kugou:hashA')));
    await tester.tap(find.byKey(const Key('cache-entry-kugou:hashA')));
    await tester.pump();
    await h.scrollTo(tester, find.byKey(const Key('cache-entry-kugou:hashB')));
    await tester.tap(find.byKey(const Key('cache-entry-kugou:hashB')));
    await tester.pump();
    expect(find.text('已选 2 首'), findsOneWidget);

    await tester.tap(find.byKey(const Key('cache-selection-export')));
    await tester.pumpAndSettle();
    expect(find.text('导出 2 首歌曲'), findsOneWidget);
    expect(find.textContaining('《稻香》《晴天》'), findsOneWidget);
    expect(find.textContaining('共 2 首'), findsOneWidget);

    await tester.tap(find.byKey(const Key('audio-export-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    expect(service.calls, hasLength(1));
    expect(service.calls.single.map((file) => file.name).toList(), <String>[
      '周杰伦 - 稻香.m4a',
      '周杰伦 - 晴天.m4a',
    ]);
    expect(find.textContaining('已导出 2 首'), findsOneWidget);
    expect(find.textContaining('2 首未达到所选音质'), findsOneWidget);
    final cache = h.container.read(cacheControllerProvider);
    expect(cache.entries[kTrackA.id]!.downloaded, isTrue);
    expect(cache.entries[kTrackB.id]!.downloaded, isTrue);
    expect(cache.downloadedCount, 2);
    expect(cache.entries[kTrackA.id]!.bitrate, 128000);
  });

  testWidgets('我的页顶栏下载入口：有下载任务时显示进度环，结束后隐藏', (tester) async {
    final h = _UiHarness();
    final gate = Completer<void>();
    h.native.gate = gate;
    await h.pump(tester);
    await h.goLibrary(tester);

    expect(find.byKey(const Key('library-downloads-entry')), findsOneWidget);
    expect(find.byKey(const Key('library-downloads-progress')), findsNothing);

    final pending = h.container
        .read(cacheControllerProvider.notifier)
        .cachePlayback(
          track: kTrackB,
          url: const PlayUrl(url: 'https://example.test/ring.mp3'),
          via: kTrackB,
        );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const Key('library-downloads-progress')), findsOneWidget);

    gate.complete();
    await pending;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('library-downloads-progress')), findsNothing);
  });

  testWidgets('下载与缓存页可调整自动缓存上限并落盘', (tester) async {
    final h = _UiHarness();
    await h.seedCache(<CacheEntry>[_cacheEntry(kTrackA)]);
    await h.pump(tester);
    await _openDownloadsPage(tester, h);

    final row = find.byKey(const Key('cache-limit-row'));
    await h.scrollTo(tester, row);
    expect(find.text('自动缓存上限'), findsOneWidget);
    expect(find.text('2.00GB'), findsOneWidget);

    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cache-limit-sheet')), findsOneWidget);
    expect(find.text('默认'), findsOneWidget);
    for (final gb in <int>[1, 2, 4, 8, 16, 32]) {
      expect(
        find.byKey(ValueKey<String>('cache-limit-option-${gb}gb')),
        findsOneWidget,
      );
    }

    await tester.tap(
      find.byKey(const ValueKey<String>('cache-limit-option-8gb')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cache-limit-sheet')), findsNothing);
    expect(find.text('8.00GB'), findsOneWidget);
    expect(h.container.read(cacheLimitBytesProvider), 8 * 1024 * 1024 * 1024);
    expect(
      h.store.values[kAppSettingsKey],
      contains('"cacheLimitBytes":8589934592'),
    );
  });

  testWidgets('下载与缓存页在 360dp 大字体琉璃深色下：触控目标够大且多选栏不溢出', (tester) async {
    final h = _UiHarness(cacheLimit: 10 * 1024 * 1024);
    h.store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
      'themeMode': 'dark',
      'themeStyle': 'jelly',
    });
    await h.seedCache(<CacheEntry>[
      _cacheEntry(kTrackA, downloaded: true, size: 3 * 1024 * 1024),
      _cacheEntry(kTrackB, size: 2 * 1024 * 1024),
    ]);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await h.pump(tester, logicalSize: const Size(360, 800));
    await _openDownloadsPage(tester, h);

    expect(find.text('下载与缓存'), findsOneWidget);
    for (final key in <String>[
      'cache-filter-all',
      'cache-select-toggle',
      'cache-clear-button',
    ]) {
      final size = tester.getSize(find.byKey(Key(key)));
      expect(size.height, greaterThanOrEqualTo(44), reason: key);
    }

    await tester.tap(find.byKey(const Key('cache-select-toggle')));
    await tester.pumpAndSettle();
    for (final key in <String>[
      'cache-select-all',
      'cache-selection-export',
      'cache-selection-delete',
    ]) {
      final size = tester.getSize(find.byKey(Key(key)));
      expect(size.height, greaterThanOrEqualTo(44), reason: key);
      expect(size.width, greaterThanOrEqualTo(44), reason: key);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('加入歌单弹层在账号歌单加载中显示骨架，加载完成后正常列出歌单', (tester) async {
    final h = _UiHarness(loggedIn: true);
    final gate = Completer<void>();
    h.api.playlistsGate = gate;
    await h.pump(tester);

    await h.container
        .read(playerControllerProvider.notifier)
        .playTrack(kTrackA);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(MiniPlayer));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    await tester.tap(find.text('加入歌单').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('加入账号歌单'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('playlist-pick-skeleton')),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);

    gate.complete();
    // 播放状态下迷你播放条有循环动效，用显式 pump 等弹层刷新。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(
      find.byKey(const ValueKey<String>('playlist-pick-skeleton')),
      findsNothing,
    );
    expect(find.text('通勤'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('每日推荐进入即自动补拉：加载中显示骨架屏，完成后展示歌曲与 44pt 管理入口', (tester) async {
    final h = _UiHarness(loggedIn: true);
    final gate = Completer<void>();
    h.api
      ..dailyGate = gate
      ..dailyTracks = <Track>[kTrackA, kTrackB];
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await h.pump(tester, logicalSize: const Size(360, 800));
    expect(h.api.fetchDailyCalls, 0);

    // 进入每日推荐页时自动按天补拉，不需要手点刷新。
    GoRouter.of(tester.element(find.byType(Scaffold).first)).push('/daily');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.api.fetchDailyCalls, greaterThanOrEqualTo(1));

    expect(
      find.byKey(const ValueKey<String>('daily-loading-skeleton')),
      findsOneWidget,
    );
    expect(find.byType(CircularProgressIndicator), findsNothing);

    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('每日推荐'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);

    await h.container.read(dislikeControllerProvider.notifier).dislike(kTrackA);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('已隐藏 1 首不喜欢的歌'), findsOneWidget);
    final manage = tester.getSize(
      find.byKey(const ValueKey<String>('daily-manage-dislikes')),
    );
    expect(manage.height, greaterThanOrEqualTo(44));
    expect(manage.width, greaterThanOrEqualTo(44));
    expect(tester.takeException(), isNull);
  });

  testWidgets('收藏歌单详情：短歌单一屏不满也能下拉刷新，刷新中保留歌曲且窄屏大字体不溢出', (tester) async {
    final h = _UiHarness(loggedIn: true);
    h.store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
      'themeMode': 'dark',
      'themeStyle': 'jelly',
    });
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await h.pump(tester, logicalSize: const Size(360, 800));
    await h.goLibrary(tester);
    await h.scrollTo(tester, find.text('雨天'));
    await tester.tap(find.text('雨天'));
    await tester.pumpAndSettle();

    expect(find.text('收藏歌单 · 1 首'), findsOneWidget);
    expect(find.text('稻香'), findsOneWidget);
    final callsBefore = h.api.fetchTracksCalls;

    await tester.drag(find.byType(ListView), const Offset(0, 320));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    // 刷新过程中不清空列表。
    expect(find.text('稻香'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(h.api.fetchTracksCalls, greaterThan(callsBefore));
    expect(find.text('稻香'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页竖屏：不喜欢的歌入口紧跟我喜欢，未登录也显示本机数量并可进入管理页', (tester) async {
    final h = _UiHarness();
    await h.seedDislikes(const <DislikedTrack>[
      DislikedTrack(
        sourceId: 'kugou',
        ref: '',
        title: '夜曲',
        artist: '周杰伦',
        at: 10,
        synced: false,
      ),
    ]);
    await h.pump(tester);
    await h.goLibrary(tester);

    final entry = find.byKey(const Key('library-dislikes-entry'));
    expect(entry, findsOneWidget);
    expect(
      find.descendant(of: entry, matching: find.text('不喜欢的歌')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: entry, matching: find.text('仅保存在本机 · 不上传')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: entry, matching: find.text('1 首')),
      findsOneWidget,
    );
    // 位于「我喜欢」下方，而不是设置页里。
    expect(
      tester.getTopLeft(entry).dy,
      greaterThan(tester.getTopLeft(find.text('我喜欢')).dy),
    );

    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(DislikedPage), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我的页竖屏：不喜欢的歌文案与数量只跟随当前平台账号，切到 QQ 不串酷狗列表', (tester) async {
    final gateway = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..dislikeSupportedSources.add('qq');
    const sources = <AccountSourceOption>[
      AccountSourceOption(
        sourceId: 'kugou',
        pluginId: 'official-kugou',
        name: '酷狗音乐',
        shortName: '酷狗',
        loggedIn: true,
        running: true,
        supportsDailyVip: true,
      ),
      AccountSourceOption(
        sourceId: 'qq',
        pluginId: 'official-qq',
        name: 'QQ 音乐',
        shortName: 'QQ',
        loggedIn: true,
        running: true,
        supportsDailyVip: false,
      ),
    ];
    final h = _UiHarness(
      loggedIn: true,
      gateway: gateway,
      accountsNotifier: _TwoAccountNotifier.new,
      activeAccountOverride: activeAccountProvider.overrideWith((ref) {
        final selected =
            ref.watch(activeAccountSourceSelectionProvider) ?? 'kugou';
        if (selected == 'qq') {
          return const ActiveAccount(
            state: AccountState(
              session: AccountSession(
                token: 'plugin:qq',
                userid: 'q2',
                nickname: 'QQ小号',
              ),
              ready: true,
              vip: VipInfo(
                vipType: 1,
                expireAt: 4102444800000,
                label: 'QQ 音乐 VIP',
                concept: false,
              ),
              accountLabel: 'QQ 音乐',
            ),
            pluginId: 'official-qq',
            sourceId: 'qq',
            sourceName: 'QQ 音乐',
            shortName: 'QQ',
            sources: sources,
            installedAccountNames: <String>['酷狗', 'QQ 音乐'],
            supportsDailyVip: false,
          );
        }
        return const ActiveAccount(
          state: AccountState(
            session: AccountSession(
              token: 'plugin:kugou',
              userid: 'u1',
              nickname: '小萌',
            ),
            ready: true,
            vip: VipInfo(
              vipType: 2,
              expireAt: 4102444800000,
              label: '豪华 VIP',
              concept: true,
            ),
          ),
          pluginId: 'official-kugou',
          sources: sources,
          installedAccountNames: <String>['酷狗', 'QQ 音乐'],
        );
      }),
    );
    await h.seedDislikes(const <DislikedTrack>[
      DislikedTrack(
        sourceId: 'kugou',
        ref: '',
        title: '夜曲',
        artist: '周杰伦',
        at: 3,
        synced: false,
      ),
      DislikedTrack(
        sourceId: 'kugou',
        ref: '',
        title: '七里香',
        artist: '周杰伦',
        at: 2,
        synced: false,
      ),
      DislikedTrack(
        sourceId: 'qq',
        ref: '',
        title: '晴天',
        artist: '周杰伦',
        at: 1,
        synced: false,
      ),
    ]);
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.pumpAndSettle();

    final entry = find.byKey(const Key('library-dislikes-entry'));
    expect(
      find.descendant(of: entry, matching: find.text('酷狗账号 · 已同步')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: entry, matching: find.text('2 首')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('account-current-source-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('account-source-qq')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('account-switch-confirm')));
    await tester.pumpAndSettle();
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: entry, matching: find.text('QQ 音乐账号 · 已同步')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: entry, matching: find.text('1 首')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: entry, matching: find.text('酷狗账号 · 已同步')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页播放分组不再出现不喜欢的歌旧入口，我的页仍可进入管理页', (tester) async {
    final h = _UiHarness();
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('settings-sticky-header')), findsOneWidget);
    expect(find.text('不喜欢的歌'), findsNothing);
    expect(find.byIcon(Icons.thumb_down_outlined), findsNothing);

    await h.back(tester);
    final entry = find.byKey(const Key('library-dislikes-entry'));
    expect(entry, findsOneWidget);
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(find.byType(DislikedPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('设置页播放分组：仅 Wi-Fi 下载开关可切换并反映到设置状态', (tester) async {
    final h = _UiHarness();
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.tap(find.byTooltip('设置与外观'));
    await tester.pumpAndSettle();

    final switchKey = find.byKey(const Key('settings-download-wifi-switch'));
    await h.scrollTo(tester, switchKey);
    expect(find.text('仅 Wi-Fi 下载'), findsOneWidget);
    expect(h.container.read(appSettingsProvider).downloadWifiOnly, isFalse);
    final switchFinder = find.descendant(
      of: switchKey,
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(switchFinder);
    await tester.pumpAndSettle();
    expect(switchFinder, findsOneWidget);

    await tester.tap(switchFinder);
    await tester.pump();
    expect(h.container.read(appSettingsProvider).downloadWifiOnly, isTrue);
    expect(tester.widget<Switch>(switchFinder).value, isTrue);

    await tester.tap(switchFinder);
    await tester.pump();
    expect(h.container.read(appSettingsProvider).downloadWifiOnly, isFalse);
    expect(tester.widget<Switch>(switchFinder).value, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我喜欢的音乐：下载全部弹层可选音质与仅 Wi-Fi，入队后等待 Wi-Fi，连上后继续完成', (tester) async {
    final h = _UiHarness(loggedIn: true);
    h.native
      ..freeBytes = 1024
      ..networkTypeValue = DownloadNetworkType.mobile;
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我喜欢的音乐'));
    await tester.pumpAndSettle();

    expect(find.text('我喜欢的歌 · 2 首'), findsOneWidget);
    expect(find.byKey(const Key('playlist-download-all')), findsOneWidget);
    expect(find.byKey(const Key('playlist-select-toggle')), findsOneWidget);

    await tester.tap(find.byKey(const Key('playlist-download-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-batch-sheet')), findsOneWidget);
    expect(find.text('下载《我喜欢的音乐》'), findsOneWidget);
    expect(find.text('共 2 首 · 本次下载 2 首'), findsOneWidget);
    expect(find.byKey(const Key('download-batch-space')), findsOneWidget);
    expect(find.textContaining('空间可能不够'), findsOneWidget);

    await tester.tap(find.byKey(const Key('download-quality-standard')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-wifi-only-switch')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-batch-confirm')));
    await tester.pumpAndSettle();

    expect(find.text('已加入下载队列 2 首'), findsOneWidget);
    expect(h.container.read(appSettingsProvider).downloadWifiOnly, isTrue);
    final queue = h.container.read(downloadQueueProvider);
    expect(queue.jobs.map((job) => job.id), <String>[kTrackA.id, kTrackB.id]);
    expect(
      queue.jobs.every((job) => job.status == DownloadJobStatus.waitingWifi),
      isTrue,
    );
    expect(
      queue.jobs.every(
        (job) => job.preference == AudioQualityPreference.standard,
      ),
      isTrue,
    );
    expect(h.native.cacheCalls, isEmpty);
    expect(h.container.read(cacheControllerProvider).entries, isEmpty);

    await tester.tap(find.text('查看队列'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-queue-panel')), findsOneWidget);
    expect(find.byKey(const Key('download-queue-wifi-banner')), findsOneWidget);
    expect(find.text('等待 Wi-Fi · 标准省流'), findsNWidgets(2));
    expect(find.byKey(const Key('download-queue-resume')), findsOneWidget);

    h.native.networkTypeValue = DownloadNetworkType.wifi;
    await tester.tap(find.byKey(const Key('download-queue-resume')));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          h.container.read(downloadQueueProvider).jobs.isEmpty &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackA.id]
                  ?.downloaded ==
              true &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackB.id]
                  ?.downloaded ==
              true,
      reason: '连上 Wi-Fi 后队列没有下载完成',
    );
    await tester.pumpAndSettle();
    final cache = h.container.read(cacheControllerProvider);
    expect(cache.entries[kTrackA.id]!.qualityLabel, '标准');
    expect(cache.entries[kTrackB.id]!.qualityLabel, '标准');
    expect(find.byKey(const Key('download-queue-panel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('我喜欢的音乐多选：只下载勾选的歌，完成后退出多选', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.pump(tester);
    await h.goLibrary(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('我喜欢的音乐'));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const Key('playlist-select-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('已选 0 首'), findsWidgets);
    expect(
      find.byKey(const Key('playlist-selection-download')),
      findsOneWidget,
    );

    await tester.tap(find.text('晴天'));
    await tester.pump();
    expect(find.text('已选 1 首'), findsWidgets);
    await tester.tap(find.byKey(const Key('playlist-selection-download')));
    await tester.pumpAndSettle();
    expect(find.text('共 1 首 · 本次下载 1 首'), findsOneWidget);
    await tester.tap(find.byKey(const Key('download-batch-confirm')));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          h.container.read(downloadQueueProvider).jobs.isEmpty &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackB.id]
                  ?.downloaded ==
              true,
      reason: '多选下载没有完成',
    );
    await tester.pumpAndSettle();

    final cache = h.container.read(cacheControllerProvider);
    expect(cache.entries[kTrackB.id]!.downloaded, isTrue);
    expect(cache.entries[kTrackA.id], isNull);
    expect(h.native.cacheCalls.single.split('|').first, kTrackB.id);
    // 下载成功回到普通模式，不再停留在多选操作条。
    expect(find.byKey(const Key('playlist-selection-download')), findsNothing);
    expect(find.byKey(const Key('playlist-download-all')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('缓存页下载队列面板：显示进度、暂停继续、失败重试与移除失败', (tester) async {
    final h = _UiHarness();
    await h.pump(tester);
    await _openDownloadsPage(tester, h);
    final queue = h.container.read(downloadQueueProvider.notifier);
    expect(find.byKey(const Key('download-queue-panel')), findsNothing);

    h.native.gate = Completer<void>();
    await queue.enqueueTracks(<Track>[
      kTrackA,
      kTrackB,
    ], preference: AudioQualityPreference.high);
    await _pumpUntil(
      tester,
      () => h.container.read(downloadQueueProvider).activeJob?.id == kTrackA.id,
      reason: '队列没有进入第一首下载中',
    );
    await tester.ensureVisible(find.byKey(const Key('download-queue-panel')));
    await tester.pump();
    expect(find.byKey(const Key('download-queue-panel')), findsOneWidget);
    expect(find.byKey(const Key('download-queue-pause')), findsOneWidget);
    expect(find.text('准备下载 · 高品优先'), findsOneWidget);

    h.native.emitProgress(kTrackA.id, 512 * 1024, 1024 * 1024);
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('下载中 50% · 高品优先'), findsOneWidget);
    expect(find.byKey(Key('download-job-${kTrackA.id}')), findsOneWidget);
    expect(find.byKey(Key('download-job-${kTrackB.id}')), findsOneWidget);
    expect(find.text('排队中 · 高品优先'), findsOneWidget);

    await tester.tap(find.byKey(const Key('download-queue-pause')));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          h.container.read(downloadQueueProvider).paused &&
          h.container.read(cacheControllerProvider).progress.isEmpty,
      reason: '点击暂停后没有停住当前下载',
    );
    await tester.pump();
    expect(
      find.byKey(const Key('download-queue-paused-banner')),
      findsOneWidget,
    );
    expect(find.text('已暂停 · 高品优先'), findsNWidgets(2));
    expect(find.byKey(const Key('download-queue-pause')), findsNothing);
    expect(find.byKey(const Key('download-queue-resume')), findsOneWidget);

    h.native.gate = null;
    await tester.tap(find.byKey(const Key('download-queue-resume')));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          h.container.read(downloadQueueProvider).jobs.isEmpty &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackA.id]
                  ?.downloaded ==
              true &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackB.id]
                  ?.downloaded ==
              true,
      reason: '点击继续后队列没有完成',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-queue-panel')), findsNothing);

    // 失败后单条重试。
    // 单曲在缓存中不存在：先换成新歌避免命中已下载。
    final retryTrack = Track(
      id: 'kugou:retry1',
      source: MusicSource.kugou,
      title: '夜曲',
      artist: '周杰伦',
      ref: 'retry1',
      duration: 226,
    );
    h.native.onFail = (url, key) => key == retryTrack.id;
    await queue.enqueueTracks(<Track>[
      retryTrack,
    ], preference: AudioQualityPreference.lossless);
    await _pumpUntil(
      tester,
      () => h.container.read(downloadQueueProvider).failedCount == 1,
      reason: '失败任务没有进入队列面板',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('download-queue-panel')));
    await tester.pump();
    expect(find.text('1 首失败，可以重试或移除'), findsOneWidget);
    expect(find.text('模拟下载失败'), findsOneWidget);
    expect(
      h.container.read(downloadQueueProvider).jobs.single.preference,
      AudioQualityPreference.lossless,
    );
    expect(
      find.byKey(Key('download-job-retry-${retryTrack.id}')),
      findsOneWidget,
    );

    h.native.onFail = null;
    await tester.tap(find.byKey(Key('download-job-retry-${retryTrack.id}')));
    await tester.pump();
    await _pumpUntil(
      tester,
      () =>
          h.container.read(downloadQueueProvider).jobs.isEmpty &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[retryTrack.id]
                  ?.downloaded ==
              true,
      reason: '单条重试没有完成下载',
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-queue-panel')), findsNothing);

    // 再次失败：整批移除失败记录并清掉缓存页错误提示。
    final failTrack = Track(
      id: 'kugou:fail1',
      source: MusicSource.kugou,
      title: '青花瓷',
      artist: '周杰伦',
      ref: 'fail1',
      duration: 239,
    );
    h.native.onFail = (url, key) => key == failTrack.id;
    await queue.enqueueTracks(<Track>[
      failTrack,
    ], preference: AudioQualityPreference.high);
    await _pumpUntil(
      tester,
      () => h.container.read(downloadQueueProvider).failedCount == 1,
      reason: '第二个失败任务没有进入队列',
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('download-queue-panel')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-queue-clear-failed')));
    await tester.pumpAndSettle();
    expect(h.container.read(downloadQueueProvider).jobs, isEmpty);
    expect(
      h.container.read(cacheControllerProvider).progress[failTrack.id],
      isNull,
    );
    expect(find.byKey(const Key('download-queue-panel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('横屏账号歌单：下载全部、多选全选与下载所选可用且不溢出', (tester) async {
    final h = _UiHarness(loggedIn: true);
    await h.pump(tester, logicalSize: const Size(926, 428));
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    router.push('/playlist', extra: h.api.playlists.first);
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('playlist-landscape-download-all')),
      findsOneWidget,
    );
    expect(find.byKey(const Key('playlist-landscape-select')), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('playlist-landscape-select')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('playlist-select-all')), findsOneWidget);
    expect(
      find.byKey(const Key('playlist-landscape-download-selected')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(find.byKey(const Key('playlist-select-all')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 首'), findsWidgets);
    await tester.tap(
      find.byKey(const Key('playlist-landscape-download-selected')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('download-batch-sheet')), findsOneWidget);
    expect(find.text('共 2 首 · 本次下载 2 首'), findsOneWidget);
    await tester.ensureVisible(find.byKey(const Key('download-batch-confirm')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('download-batch-confirm')));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          h.container.read(downloadQueueProvider).jobs.isEmpty &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackA.id]
                  ?.downloaded ==
              true &&
          h.container
                  .read(cacheControllerProvider)
                  .entries[kTrackB.id]
                  ?.downloaded ==
              true,
      reason: '横屏下载所选没有完成',
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('playlist-landscape-download-all')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
