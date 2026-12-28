import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/account/plugin_account_cloud.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/data/prefs.dart'
    show keyValueStoreProvider;
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_auth_models.dart';
import 'package:kesong/features/plugins/capabilities/plugin_cloud_adapter.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';
import 'support/plugin_test_support.dart';

const _kugouPluginId = 'official-kugou';
const _qqPluginId = 'official-qq';
const _keyId = 'test-account-sources';

Map<String, dynamic> _kugouManifest() => <String, dynamic>{
  'plugin': 1,
  'id': _kugouPluginId,
  'name': '酷狗官方',
  'version': '1.0.0',
  'main': 'index.js',
  'author': 'Kesong',
  'description': '测试用酷狗账号插件。',
  'permissions': <String>['net', 'storage', 'secrets'],
  'hosts': <String>['*.kugou.com'],
  'secrets': <String>['session'],
  'sources': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'kugou',
      'name': '酷狗音乐',
      'shortName': '酷狗',
      'color': '#2563EB',
      'requires': <String>['auth@1', 'library@1', 'mutations@1'],
    },
  ],
};

Map<String, dynamic> _qqManifest() => <String, dynamic>{
  'plugin': 1,
  'id': _qqPluginId,
  'name': 'QQ 音乐官方',
  'version': '1.1.0',
  'main': 'index.js',
  'author': 'Kesong',
  'description': '测试用 QQ 音乐账号插件。',
  'permissions': <String>['net', 'storage', 'secrets'],
  'hosts': <String>['*.qq.com'],
  'secrets': <String>['session'],
  'sources': <Map<String, dynamic>>[
    <String, dynamic>{
      'id': 'qq',
      'name': 'QQ 音乐',
      'shortName': 'QQ',
      'color': '#22C55E',
      'requires': <String>['auth@1', 'library@1', 'mutations@1'],
    },
  ],
};

PluginActivation _activationFor(String sourceId, {required bool dailyVip}) {
  return PluginActivation(
    sources: <RegisteredSource>[
      RegisteredSource(
        id: sourceId,
        capabilities: <String, RegisteredCapability>{
          'auth@1': RegisteredCapability(
            methods: <String>{
              'restoreSession',
              'logout',
              if (dailyVip) 'claimDailyVip',
            },
            constants: const <String, Object?>{},
          ),
          'library@1': RegisteredCapability(
            methods: const <String>{
              'getUserPlaylists',
              'getPlaylistTracks',
              'getLikedSongs',
            },
            constants: const <String, Object?>{},
          ),
          'mutations@1': RegisteredCapability(
            methods: const <String>{
              'likeSong',
              'addSongToPlaylist',
              'removeSongFromPlaylist',
              'createPlaylist',
              'deletePlaylist',
              'getDislikes',
              'editDislikes',
            },
            constants: const <String, Object?>{},
          ),
        },
      ),
    ],
  );
}

/// 按插件 id 分派到各自的 FakePluginRuntime，模拟同时启用两个账号插件。
class _PerPluginRuntime implements PluginRuntime {
  _PerPluginRuntime(this.runtimes);

  final Map<String, FakePluginRuntime> runtimes;

  @override
  Future<PluginActivation> activate(
    PluginRuntimeEnvironment environment, {
    required PluginHostRequestHandler onHostRequest,
    Duration timeout = const Duration(seconds: 5),
  }) {
    final runtime = runtimes[environment.pluginId];
    if (runtime == null) {
      throw const PluginException('plugin-error', '缺少测试运行时');
    }
    return runtime.activate(
      environment,
      onHostRequest: onHostRequest,
      timeout: timeout,
    );
  }

  @override
  Future<Object?> invoke({
    required String sourceId,
    required String capability,
    required String method,
    required List<Object?> args,
    Duration timeout = const Duration(seconds: 20),
  }) {
    final runtime = runtimes.values.firstWhere(
      (item) => item.activation.sources.any((source) => source.id == sourceId),
      orElse: () => throw PluginException(
        PluginErrorCodes.unsupported,
        '没有来源 $sourceId 的测试运行时',
      ),
    );
    return runtime.invoke(
      sourceId: sourceId,
      capability: capability,
      method: method,
      args: args,
      timeout: timeout,
    );
  }

  @override
  Future<void> dispose({Duration timeout = const Duration(seconds: 3)}) async {
    for (final runtime in runtimes.values) {
      await runtime.dispose(timeout: timeout);
    }
  }
}

class _UnusedTransport implements PluginHttpTransport {
  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) {
    throw StateError('测试不应发起网络请求：$method $url');
  }
}

class _Harness {
  _Harness({MemoryKeyValueStore? store, FakeCloudGateway? gateway})
    : kv = store ?? MemoryKeyValueStore(),
      gateway = gateway ?? FakeCloudGateway();

  final MemoryKeyValueStore kv;
  final FakeCloudGateway gateway;
  final MemoryPluginStorageFs fs = MemoryPluginStorageFs();
  final MemoryPluginSecrets secrets = MemoryPluginSecrets();
  late final ProviderContainer container;
  ProviderSubscription<PluginManagerState>? _sub;

  Future<void> boot({bool loginKugou = true, bool loginQq = true}) async {
    final official = PluginOfficialKey(
      keyId: _keyId,
      publicKeyBase64: await testPublicKeyBase64(kTestSigningSeed),
    );
    final runtimes = <String, FakePluginRuntime>{
      _kugouPluginId: FakePluginRuntime(
        activation: _activationFor('kugou', dailyVip: true),
        onInvoke: (call) async {
          if (call.method == 'restoreSession') {
            return <String, Object?>{
              'userId': 'u1',
              'nickname': '酷狗测试号',
              'credentials': null,
            };
          }
          return null;
        },
      ),
      _qqPluginId: FakePluginRuntime(
        activation: _activationFor('qq', dailyVip: false),
        onInvoke: (call) async {
          if (call.method == 'restoreSession') {
            return <String, Object?>{
              'userId': 'q2',
              'nickname': 'QQ测试号',
              'credentials': null,
            };
          }
          return null;
        },
      ),
    };
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(fs),
        pluginSecretsStoreProvider.overrideWithValue(secrets),
        pluginOfficialKeyProvider.overrideWithValue(official),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'ios',
            osVersion: '18.0',
            language: 'zh-Hans',
            appVersion: '1.0.3',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(
          () => _PerPluginRuntime(runtimes),
        ),
        pluginHttpTransportProvider.overrideWithValue(_UnusedTransport()),
        pluginClockProvider.overrideWithValue(() => 1766200000000),
        pluginCloudGatewayProvider.overrideWithValue(gateway),
      ],
    );
    _sub = container.listen(pluginManagerProvider, (_, _) {});
    await _install(_kugouManifest());
    await _install(_qqManifest());
    await container.read(pluginAccountManagerProvider.notifier).bootstrap();
    if (loginKugou) {
      await container
          .read(pluginAccountManagerProvider.notifier)
          .saveSession(
            'kugou',
            PluginAuthSession(userId: 'u1', nickname: '酷狗测试号'),
          );
    }
    if (loginQq) {
      await container
          .read(pluginAccountManagerProvider.notifier)
          .saveSession(
            'qq',
            PluginAuthSession(userId: 'q2', nickname: 'QQ测试号'),
          );
    }
  }

  Future<void> _install(Map<String, dynamic> manifest) async {
    final files = await signTestPluginFiles(
      samplePluginFiles(manifest: manifest),
      seed: kTestSigningSeed,
      keyId: _keyId,
    );
    final manager = container.read(pluginManagerProvider.notifier);
    final staged = await manager.stageFromBytes(packTestPlugin(files));
    await manager.installStaged(staged);
    await manager.enablePlugin(manifest['id'] as String);
    final entry = container
        .read(pluginManagerProvider)
        .entry(manifest['id'] as String)!;
    expect(entry.status, PluginStatus.running, reason: entry.error);
  }

  ActiveAccount get active => container.read(activeAccountProvider);
  List<AccountSourceOption> get options =>
      container.read(accountSourceOptionsProvider);

  Future<void> select(String sourceId) async {
    await container
        .read(activeAccountSourceSelectionProvider.notifier)
        .select(sourceId);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }

  void dispose() {
    _sub?.close();
    container.dispose();
  }
}

class _NoopAccountsNotifier extends PluginAccountsNotifier {
  @override
  PluginAccountsState build() {
    return const PluginAccountsState(bootstrapped: true);
  }

  @override
  Future<void> bootstrap() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('启动预读的上次来源首帧立即生效，并在微任务后标记恢复完成', () async {
    final store = MemoryKeyValueStore();
    final container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        initialAccountSourceProvider.overrideWithValue('netease'),
      ],
    );
    addTearDown(container.dispose);
    expect(container.read(activeAccountSourceSelectionProvider), 'netease');
    expect(container.read(activeAccountSourceRestoredProvider), isFalse);
    await Future<void>.delayed(Duration.zero);
    expect(container.read(activeAccountSourceRestoredProvider), isTrue);
  });

  test('同时启用酷狗与 QQ：列出两个来源，默认酷狗，可切换并持久化', () async {
    final h = _Harness();
    await h.boot();

    final options = h.options;
    expect(options.map((e) => e.sourceId), <String>['kugou', 'qq']);
    final kugou = options.firstWhere((e) => e.sourceId == 'kugou');
    final qq = options.firstWhere((e) => e.sourceId == 'qq');
    expect(kugou.accountLabel, '酷狗');
    expect(qq.accountLabel, 'QQ 音乐');
    expect(kugou.loggedIn, isTrue);
    expect(qq.loggedIn, isTrue);
    expect(kugou.supportsDailyVip, isTrue);
    expect(qq.supportsDailyVip, isFalse);

    var active = h.active;
    expect(active.sourceId, 'kugou');
    expect(active.sourceName, '酷狗');
    expect(active.hasMultipleSources, isTrue);
    expect(active.installedAccountNames, <String>['酷狗', 'QQ 音乐']);
    expect(active.state.displayName, '酷狗测试号');
    expect(active.supportsDailyVip, isTrue);

    await h.select('qq');
    active = h.active;
    expect(active.sourceId, 'qq');
    expect(active.sourceName, 'QQ 音乐');
    expect(active.state.displayName, 'QQ测试号');
    expect(active.supportsDailyVip, isFalse);
    expect(h.kv.values[kActiveAccountSourceKey], 'qq');

    // 重建容器后应恢复上次选择的 QQ 音乐。
    h.dispose();
    final restored = _Harness(store: h.kv);
    addTearDown(restored.dispose);
    await restored.boot();
    // 先读取一次 activeAccountProvider，触发选择器从本地恢复上次选择。
    expect(restored.active.sourceId, 'kugou');
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(restored.active.sourceId, 'qq');
    expect(restored.active.sourceName, 'QQ 音乐');
  });

  test('QQ 音乐账号未登录时也能切换过去并提示去登录', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot(loginQq: false);
    expect(h.active.sourceId, 'kugou');
    await h.select('qq');
    final active = h.active;
    expect(active.sourceId, 'qq');
    expect(active.sourceName, 'QQ 音乐');
    expect(active.pluginReady, isTrue);
    expect(active.state.isLoggedIn, isFalse);
    expect(active.state.displayName, '还没登录');
    expect(active.supportsDailyVip, isFalse);
    expect(h.options.firstWhere((e) => e.sourceId == 'qq').loggedIn, isFalse);
  });

  test('停用当前所选来源自动回退；全部停用后保留已安装账号列表', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot();
    await h.select('qq');
    expect(h.active.sourceId, 'qq');

    final manager = h.container.read(pluginManagerProvider.notifier);
    await manager.disablePlugin(_qqPluginId);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    // 用户选中的 QQ 已停用，回退到仍在运行的酷狗。
    expect(h.active.sourceId, 'kugou');
    expect(h.active.hasMultipleSources, isFalse);
    expect(h.active.installedAccountNames, <String>['酷狗', 'QQ 音乐']);

    await manager.disablePlugin(_kugouPluginId);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final active = h.active;
    expect(active.pluginReady, isFalse);
    expect(active.state.isLoggedIn, isFalse);
    expect(active.installedAccountNames, <String>['酷狗', 'QQ 音乐']);
  });

  testWidgets('账号插件都未启用时提示同时列出酷狗与 QQ 音乐账号插件', (tester) async {
    final container = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        pluginAccountManagerProvider.overrideWith(_NoopAccountsNotifier.new),
        activeAccountProvider.overrideWithValue(
          const ActiveAccount(
            state: AccountState(ready: true, accountLabel: '账号'),
            installedAccountNames: <String>['酷狗', 'QQ 音乐'],
            supportsDailyVip: false,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showActiveLoginSheet(context),
                child: const Text('登录'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('启用酷狗 / QQ 音乐账号插件'), findsOneWidget);
  });

  test('云端歌单/喜欢按当前来源隔离，切换账号后清空旧数据并加载新来源', () async {
    final gateway = FakeCloudGateway()..supportedSources.add('qq');
    gateway.playlistsBySource['kugou'] = <CloudPlaylist>[
      const CloudPlaylist(
        listid: 'like-k',
        gid: 'g_like_k',
        name: '我喜欢',
        count: 1,
        isOwn: true,
        isLike: true,
      ),
      const CloudPlaylist(
        listid: 'k-pl',
        gid: 'gk',
        name: '酷狗通勤',
        count: 1,
        isOwn: true,
      ),
    ];
    gateway.playlistsBySource['qq'] = <CloudPlaylist>[
      const CloudPlaylist(
        listid: 'like-q',
        gid: 'g_like_q',
        name: '我喜欢',
        count: 1,
        isOwn: true,
        isLike: true,
      ),
      const CloudPlaylist(
        listid: 'q-pl',
        gid: 'gq',
        name: 'QQ跑步',
        count: 1,
        isOwn: true,
      ),
    ];
    gateway.likedBySource['kugou'] = <Track>[kTrackA];
    gateway.likedBySource['qq'] = <Track>[kTrackB];

    final h = _Harness(gateway: gateway);
    addTearDown(h.dispose);
    await h.boot();
    final sub = h.container.listen(cloudLibraryControllerProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final notifier = h.container.read(cloudLibraryControllerProvider.notifier);
    await notifier.loadPlaylists(force: true);
    await notifier.loadLiked(force: true);

    var state = h.container.read(cloudLibraryControllerProvider);
    expect(state.playlists.map((e) => e.name), <String>['我喜欢', '酷狗通勤']);
    expect(state.likedTracks.single.title, kTrackA.title);
    expect(h.kv.values.containsKey(cloudListsCacheKeyFor('kugou')), isTrue);
    expect(h.kv.values.containsKey(cloudListsCacheKeyFor('qq')), isFalse);

    await h.select('qq');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    await notifier.loadPlaylists(force: true);
    await notifier.loadLiked(force: true);

    state = h.container.read(cloudLibraryControllerProvider);
    expect(state.playlists.map((e) => e.name), <String>['我喜欢', 'QQ跑步']);
    expect(state.likedTracks.single.title, kTrackB.title);
    expect(state.playlists.any((e) => e.name == '酷狗通勤'), isFalse);
    expect(
      gateway.requestedPlaylistSources,
      containsAll(<String>['kugou', 'qq']),
    );
    expect(h.kv.values.containsKey(cloudListsCacheKeyFor('qq')), isTrue);
    expect(h.kv.values.containsKey(cloudLikedCacheKeyFor('qq')), isTrue);

    await notifier.toggleLike(kTrackC);
    expect(gateway.likedMutationSources.last, 'qq');
  });

  test('歌单封面按账号缓存：优先接口封面，缺封面才兜底拉曲目，歌单有更新才补拉', () async {
    Track withCover(Track base, String cover, {int? addedAt}) => Track(
      id: base.id,
      source: base.source,
      title: base.title,
      artist: base.artist,
      ref: base.ref,
      album: base.album,
      cover: cover,
      duration: base.duration,
      quality: base.quality,
      addedAt: addedAt,
    );
    String? coverOf(List<CloudPlaylist> rows, String listid) {
      for (final row in rows) {
        if (row.listid == listid) return row.cover;
      }
      return null;
    }

    final gateway = FakeCloudGateway()..supportedSources.add('qq');
    var kugouCount = 1;
    List<CloudPlaylist> kugouCloud() => <CloudPlaylist>[
      const CloudPlaylist(
        listid: 'like-k',
        gid: 'g_like_k',
        name: '我喜欢',
        count: 1,
        isOwn: true,
        isLike: true,
      ),
      CloudPlaylist(listid: 'k-pl', gid: 'gk', name: '酷狗通勤', count: kugouCount),
    ];
    gateway.playlistsBySource['kugou'] = kugouCloud();
    gateway.playlistsBySource['qq'] = <CloudPlaylist>[
      const CloudPlaylist(
        listid: 'like-q',
        gid: 'g_like_q',
        name: '我喜欢',
        count: 1,
        isOwn: true,
        isLike: true,
      ),
      const CloudPlaylist(
        listid: 'q-pl',
        gid: 'gq',
        name: 'QQ跑步',
        count: 1,
        isOwn: true,
      ),
    ];
    gateway.tracksByList['k-pl'] = <Track>[
      withCover(kTrackA, 'https://img.test/k-old.jpg'),
    ];
    gateway.tracksByList['q-pl'] = <Track>[
      withCover(kTrackB, 'https://img.test/q.jpg'),
    ];

    final h = _Harness(gateway: gateway);
    await h.boot();
    final sub = h.container.listen(cloudLibraryControllerProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 40));

    var state = h.container.read(cloudLibraryControllerProvider);
    expect(coverOf(state.playlists, 'k-pl'), 'https://img.test/k-old.jpg');
    expect(
      gateway.playlistTrackRequests.map((e) => e.playlistId).toList(),
      <String>['k-pl'],
      reason: '「我喜欢」封面由 loadLiked 维护，不应额外拉曲目',
    );

    // 切到 QQ：只补拉 QQ 歌单封面。
    await h.select('qq');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    state = h.container.read(cloudLibraryControllerProvider);
    expect(coverOf(state.playlists, 'q-pl'), 'https://img.test/q.jpg');
    expect(
      gateway.playlistTrackRequests.map((e) => e.playlistId).toList(),
      <String>['k-pl', 'q-pl'],
    );
    final afterQqSwitch = gateway.playlistTrackRequests.length;

    // 切回酷狗：用缓存封面回显，不再请求曲目接口。
    await h.select('kugou');
    await Future<void>.delayed(const Duration(milliseconds: 40));
    state = h.container.read(cloudLibraryControllerProvider);
    expect(coverOf(state.playlists, 'k-pl'), 'https://img.test/k-old.jpg');
    expect(gateway.playlistTrackRequests.length, afterQqSwitch);

    // 歌单有更新（数量变化）：只补拉这个歌单并换上新封面。
    kugouCount = 2;
    gateway.playlistsBySource['kugou'] = kugouCloud();
    gateway.tracksByList['k-pl'] = <Track>[
      withCover(kTrackC, 'https://img.test/k-new.jpg', addedAt: 2),
      withCover(kTrackA, 'https://img.test/k-old.jpg', addedAt: 1),
    ];
    final notifier = h.container.read(cloudLibraryControllerProvider.notifier);
    await notifier.loadPlaylists(force: true);
    state = h.container.read(cloudLibraryControllerProvider);
    expect(coverOf(state.playlists, 'k-pl'), 'https://img.test/k-new.jpg');
    expect(gateway.playlistTrackRequests.length, afterQqSwitch + 1);
    expect(gateway.playlistTrackRequests.last, (
      sourceId: 'kugou',
      playlistId: 'k-pl',
    ));

    // 接口直接返回新封面且歌单没变化：不额外拉曲目，直接用接口封面。
    gateway.playlistsBySource['kugou'] = <CloudPlaylist>[
      ...kugouCloud().sublist(0, 1),
      const CloudPlaylist(
        listid: 'k-pl',
        gid: 'gk',
        name: '酷狗通勤',
        count: 2,
        cover: 'https://img.test/k-api.jpg',
      ),
    ];
    await notifier.loadPlaylists(force: true);
    state = h.container.read(cloudLibraryControllerProvider);
    expect(coverOf(state.playlists, 'k-pl'), 'https://img.test/k-api.jpg');
    expect(gateway.playlistTrackRequests.length, afterQqSwitch + 1);

    // 模拟下一次冷启动：重建容器复用本地缓存，接口已带封面，不再补拉曲目。
    sub.close();
    h.dispose();
    final h2 = _Harness(store: h.kv, gateway: gateway);
    addTearDown(h2.dispose);
    await h2.boot();
    final sub2 = h2.container.listen(cloudLibraryControllerProvider, (_, _) {});
    addTearDown(sub2.close);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    state = h2.container.read(cloudLibraryControllerProvider);
    expect(state.playlists.any((e) => e.listid == 'k-pl'), isTrue);
    expect(coverOf(state.playlists, 'k-pl'), 'https://img.test/k-api.jpg');
    expect(
      gateway.playlistTrackRequests.length,
      afterQqSwitch + 1,
      reason: '冷启动时接口自带封面直接使用，不回源拉曲目',
    );
  });

  test('缺封面歌单：冷启动复用缓存封面不重复拉，失败后冷却期内也不重试', () async {
    final gateway = FakeCloudGateway()..supportedSources.add('kugou');
    gateway.playlistsBySource['kugou'] = <CloudPlaylist>[
      const CloudPlaylist(
        listid: 'k-empty',
        gid: 'gk1',
        name: '还没封面的歌单',
        count: 1,
      ),
      const CloudPlaylist(listid: 'k-ok', gid: 'gk2', name: '有封面的歌单', count: 2),
      const CloudPlaylist(
        listid: 'k-fail',
        gid: 'gk3',
        name: '一直补不到封面的歌单',
        count: 1,
      ),
    ];
    // k-empty 先失败、曲目数变化后拿到封面；k-ok 首次能兜底拿到封面；
    // k-fail 一直拿不到封面，用来验证冷却期。
    gateway.tracksByList['k-empty'] = <Track>[];
    gateway.tracksByList['k-ok'] = <Track>[
      Track(
        id: kTrackA.id,
        source: MusicSource.fromId('kugou'),
        title: kTrackA.title,
        artist: kTrackA.artist,
        ref: kTrackA.ref,
        album: kTrackA.album,
        cover: 'https://img.test/k-cover.jpg',
        duration: kTrackA.duration,
      ),
    ];

    final h = _Harness(gateway: gateway);
    await h.boot();
    final sub = h.container.listen(cloudLibraryControllerProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 60));

    var state = h.container.read(cloudLibraryControllerProvider);
    expect(
      state.playlists.firstWhere((e) => e.listid == 'k-ok').cover,
      'https://img.test/k-cover.jpg',
    );
    expect(
      gateway.playlistTrackRequests.map((e) => e.playlistId).toList(),
      <String>['k-empty', 'k-ok', 'k-fail'],
    );

    // 第一次冷启动：k-ok 的封面来自缓存、接口仍没给封面，不重复拉；
    // k-empty 上次尝试没拿到封面且曲目数没变，冷却期内也不重复拉。
    sub.close();
    h.dispose();
    final h2 = _Harness(store: h.kv, gateway: gateway);
    addTearDown(h2.dispose);
    await h2.boot();
    final sub2 = h2.container.listen(cloudLibraryControllerProvider, (_, _) {});
    addTearDown(sub2.close);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    state = h2.container.read(cloudLibraryControllerProvider);
    expect(
      state.playlists.firstWhere((e) => e.listid == 'k-ok').cover,
      'https://img.test/k-cover.jpg',
    );
    expect(
      gateway.playlistTrackRequests.length,
      3,
      reason: '冷启动不重复拉已有缓存封面的歌单，也不重试冷却期内的失败歌单',
    );
    expect(
      h2.kv.values.containsKey(cloudCoverAttemptsCacheKeyFor('kugou')),
      isTrue,
      reason: '补封面尝试记录要持久化到本地存储',
    );

    // 曲目数变化：允许立刻重新尝试，k-empty 拿到新封面。
    gateway.playlistsBySource['kugou'] = <CloudPlaylist>[
      const CloudPlaylist(
        listid: 'k-empty',
        gid: 'gk1',
        name: '还没封面的歌单',
        count: 2,
      ),
      const CloudPlaylist(listid: 'k-ok', gid: 'gk2', name: '有封面的歌单', count: 2),
      const CloudPlaylist(
        listid: 'k-fail',
        gid: 'gk3',
        name: '一直补不到封面的歌单',
        count: 1,
      ),
    ];
    gateway.tracksByList['k-empty'] = <Track>[
      Track(
        id: kTrackC.id,
        source: MusicSource.fromId('kugou'),
        title: kTrackC.title,
        artist: kTrackC.artist,
        ref: kTrackC.ref,
        album: kTrackC.album,
        cover: 'https://img.test/k-empty-new.jpg',
        duration: kTrackC.duration,
      ),
    ];
    final notifier = h2.container.read(cloudLibraryControllerProvider.notifier);
    await notifier.loadPlaylists(force: true);
    state = h2.container.read(cloudLibraryControllerProvider);
    expect(
      state.playlists.firstWhere((e) => e.listid == 'k-empty').cover,
      'https://img.test/k-empty-new.jpg',
    );
    expect(gateway.playlistTrackRequests.length, 4);
    expect(gateway.playlistTrackRequests.last.playlistId, 'k-empty');

    // 模拟 7 天冷却期过后：把尝试时间改成 8 天前，重启后会再试一次。
    sub2.close();
    h2.dispose();
    final raw = jsonDecode(
      h2.kv.values[cloudCoverAttemptsCacheKeyFor('kugou')]!,
    ) as Map<String, dynamic>;
    final attempts = raw['attempts'] as Map<String, dynamic>;
    final expired = DateTime.now()
        .subtract(const Duration(days: 8))
        .millisecondsSinceEpoch;
    for (final entry in attempts.values) {
      (entry as Map<String, dynamic>)['at'] = expired;
    }
    h2.kv.values[cloudCoverAttemptsCacheKeyFor('kugou')] = jsonEncode(raw);
    final h3 = _Harness(store: h2.kv, gateway: gateway);
    addTearDown(h3.dispose);
    await h3.boot();
    final sub3 = h3.container.listen(cloudLibraryControllerProvider, (_, _) {});
    addTearDown(sub3.close);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(
      gateway.playlistTrackRequests.map((e) => e.playlistId).toList(),
      <String>['k-empty', 'k-ok', 'k-fail', 'k-empty', 'k-fail'],
      reason: '冷却期过后仍缺封面的歌单可以重试补封面；已有封面的不再拉',
    );
  });

  test('QQ 音乐与酷狗都支持官方“不喜欢”同步；插件没声明读写方法的平台不支持', () async {
    final supported = FakeCloudGateway()
      ..supportedSources.add('qq')
      ..dislikeSupportedSources.add('qq');
    final h = _Harness(gateway: supported);
    addTearDown(h.dispose);
    await h.boot();
    expect(h.container.read(dislikeSyncSupportedProvider), isTrue);

    await h.select('qq');
    expect(h.container.read(activeAccountProvider).sourceId, 'qq');
    expect(h.container.read(dislikeSyncSupportedProvider), isTrue);

    await h.select('kugou');
    expect(h.container.read(dislikeSyncSupportedProvider), isTrue);

    // 同样支持账号登录、但插件没声明 getDislikes/editDislikes 的 QQ：不支持。
    final noDislike = FakeCloudGateway()..supportedSources.add('qq');
    final h2 = _Harness(gateway: noDislike);
    addTearDown(h2.dispose);
    await h2.boot();
    await h2.select('qq');
    expect(h2.container.read(activeAccountProvider).sourceId, 'qq');
    expect(h2.container.read(dislikeSyncSupportedProvider), isFalse);
  });
}
