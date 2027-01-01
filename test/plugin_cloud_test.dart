import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/account/models/account_models.dart';
import 'package:kesong/features/account/active_account.dart';
import 'package:kesong/features/account/cloud_library_controller.dart';
import 'package:kesong/features/account/plugin_account_cloud.dart';
import 'package:kesong/features/player/models/source_descriptor.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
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
import 'package:kesong/features/player/data/source_registry.dart';

import 'support/fakes.dart';
import 'support/plugin_account_fakes.dart';
import 'support/plugin_test_support.dart';

const _kGuessEntry = PluginRecommendationEntry(
  id: 'guess',
  name: '猜你喜欢',
  hint: '选听歌模式和音乐风格，越听越懂你',
  icon: 'heart',
  personal: true,
);

const _kNeteaseFmEntry = PluginRecommendationEntry(
  id: 'private',
  name: '私人漫游',
  hint: '按口味连续推荐',
  icon: 'radio',
  personal: true,
);

const _pluginId = 'official-kugou';
const _keyId = 'test-official-kugou';

Map<String, dynamic> _kugouManifest() {
  return <String, dynamic>{
    'plugin': 1,
    'id': _pluginId,
    'name': '酷狗官方',
    'version': '1.0.0',
    'main': 'index.js',
    'author': 'Kesong',
    'description': '测试用官方酷狗插件。',
    'permissions': <String>['net', 'storage', 'secrets'],
    'hosts': <String>['*.kugou.com'],
    'secrets': <String>['session', 'credentials'],
    'sources': <Map<String, dynamic>>[
      <String, dynamic>{
        'id': 'kugou',
        'name': '酷狗音乐',
        'shortName': '酷狗',
        'color': '#2563EB',
        'requires': <String>[
          'auth@1',
          'search@1',
          'playback.audio@1',
          'lyrics@1',
          'library@1',
          'recommendations@1',
          'mutations@1',
        ],
      },
    ],
  };
}

PluginActivation _kugouActivation() => const PluginActivation(
  sources: <RegisteredSource>[
    RegisteredSource(
      id: 'kugou',
      capabilities: <String, RegisteredCapability>{
        'auth@1': RegisteredCapability(
          methods: <String>{'restoreSession', 'logout'},
          constants: <String, Object?>{},
        ),
        'search@1': RegisteredCapability(
          methods: <String>{'searchSongs'},
          constants: <String, Object?>{},
        ),
        'playback.audio@1': RegisteredCapability(
          methods: <String>{'getAudioSource'},
          constants: <String, Object?>{},
        ),
        'lyrics@1': RegisteredCapability(
          methods: <String>{'getLyrics'},
          constants: <String, Object?>{},
        ),
        'library@1': RegisteredCapability(
          methods: <String>{
            'getUserPlaylists',
            'getPlaylistTracks',
            'getLikedSongs',
          },
          constants: <String, Object?>{},
        ),
        'recommendations@1': RegisteredCapability(
          methods: <String>{
            'getDailySongs',
            'getFmChannels',
            'getRecommendationEntries',
            'getRecommendedPlaylists',
            'getFmOptions',
            'getFmTracks',
            'reportFmFeedback',
          },
          constants: <String, Object?>{},
        ),
        'mutations@1': RegisteredCapability(
          methods: <String>{
            'likeSong',
            'addSongToPlaylist',
            'removeSongFromPlaylist',
            'createPlaylist',
            'deletePlaylist',
          },
          constants: <String, Object?>{},
        ),
      },
    ),
  ],
);

Map<String, Object?> _song(String id, String title) => <String, Object?>{
  'id': id,
  'title': title,
  'artists': <Map<String, String>>[
    <String, String>{'name': '周杰伦'},
  ],
  'album': <String, String>{'name': '叶惠美'},
  'durationMs': 269000,
  'coverUrl': 'https://img.example.com/$id.jpg',
  'data': <String, Object?>{'hash': id, 'cloudFileid': 'f-$id'},
};

class _Harness {
  _Harness() {
    runtime = FakePluginRuntime(
      activation: _kugouActivation(),
      onInvoke: (call) async {
        calls.add(call);
        final override = overrideInvoke;
        if (override != null) return override(call);
        switch (call.method) {
          case 'restoreSession':
            return <String, Object?>{
              'userId': 'u1',
              'nickname': '酷狗测试号',
              'credentials': null,
            };
          case 'getUserPlaylists':
            return <Map<String, Object?>>[
              <String, Object?>{
                'id': 'like',
                'name': '我喜欢',
                'trackCount': 1,
                'isOwn': true,
                'isLiked': true,
              },
              <String, Object?>{
                'id': 'pl1',
                'name': '通勤',
                'coverUrl': 'https://img.example.com/pl1.jpg',
                'trackCount': 1,
                'isOwn': true,
              },
            ];
          case 'getPlaylistTracks':
          case 'getLikedSongs':
          case 'getFmTracks':
            return <String, Object?>{
              'items': <Object?>[
                _song(call.method == 'getFmTracks' ? 'fm1' : 's1', '晴天'),
              ],
              'total': 1,
              'hasMore': false,
            };
          case 'getDailySongs':
            return <Object?>[_song('d1', '稻香')];
          case 'getFmChannels':
            return <Map<String, Object?>>[
              <String, Object?>{
                'id': 'normal',
                'name': '私人漫游',
                'hint': '按口味连续推荐',
                'personal': true,
              },
            ];
          case 'getRecommendationEntries':
            return <Map<String, Object?>>[
              <String, Object?>{
                'id': 'guess',
                'name': '猜你喜欢',
                'hint': '越听越懂你',
                'icon': 'heart',
                'personal': true,
              },
            ];
          case 'getRecommendedPlaylists':
            return <Map<String, Object?>>[
              <String, Object?>{
                'id': 'rec1',
                'name': '深夜适合听的歌',
                'coverUrl': 'https://img.example.com/rec1.jpg',
                'creator': '可颂电台',
                'trackCount': 30,
                'playCount': 12345,
                'description': '夜晚听的歌',
                'data': <String, Object?>{'type': 'daily', 'recId': 'r-1'},
              },
              <String, Object?>{'id': '', 'name': '坏歌单'},
            ];
          case 'getFmOptions':
            return <String, Object?>{
              'subtitle': ' 晚上好呀 ',
              'selectedId': '1000',
              'groups': <Map<String, Object?>>[
                <String, Object?>{
                  'id': 'mode',
                  'title': '听歌模式',
                  'layout': 'chips',
                  'options': <Map<String, Object?>>[
                    <String, Object?>{
                      'id': '1001',
                      'name': '探索模式',
                      'hint': '探索',
                      'iconUrl': 'http://img.example.com/explore.png',
                    },
                    <String, Object?>{
                      'id': '1000',
                      'name': '默认模式',
                      'iconUrl': 'https://img.example.com/default.png',
                    },
                    <String, Object?>{
                      'id': '1000',
                      'name': '重复默认',
                      'iconUrl': 'https://img.example.com/dup.png',
                    },
                    <String, Object?>{'id': '', 'name': '坏数据'},
                  ],
                },
                <String, Object?>{
                  'id': 'scene',
                  'title': '音乐风格与场景',
                  'layout': 'grid',
                  'options': <Map<String, Object?>>[
                    <String, Object?>{
                      'id': '4056',
                      'name': '动感DJ',
                      'iconUrl': 'javascript:alert(1)',
                    },
                  ],
                },
                <String, Object?>{
                  'id': 'empty',
                  'title': '空组',
                  'options': <Object?>[],
                },
              ],
            };
          case 'reportFmFeedback':
            return <Object?>[_song('fm2', '夜曲')];
          case 'likeSong':
            return <String, Object?>{
              'changed': true,
              'song': _song('hashC', '青花瓷'),
            };
          case 'addSongToPlaylist':
            return <String, Object?>{
              'added': true,
              'song': _song('hashC', '青花瓷'),
            };
          case 'createPlaylist':
            return <String, Object?>{
              'id': 'new1',
              'name': '新歌单',
              'trackCount': 0,
              'isOwn': true,
            };
          default:
            return null;
        }
      },
    );
    kv = MemoryKeyValueStore();
    fs = MemoryPluginStorageFs();
    secrets = MemoryPluginSecrets();
  }

  late final FakePluginRuntime runtime;
  Future<Object?> Function(FakeRuntimeCall call)? overrideInvoke;
  late final MemoryKeyValueStore kv;
  late final MemoryPluginStorageFs fs;
  late final MemoryPluginSecrets secrets;
  final List<FakeRuntimeCall> calls = <FakeRuntimeCall>[];
  late final ProviderContainer container;
  ProviderSubscription<PluginManagerState>? _sub;

  Future<void> boot() async {
    final official = PluginOfficialKey(
      keyId: _keyId,
      publicKeyBase64: await testPublicKeyBase64(kTestSigningSeed),
    );
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(fs),
        pluginSecretsStoreProvider.overrideWithValue(secrets),
        pluginOfficialKeyProvider.overrideWithValue(official),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.3.0',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(() => runtime),
        pluginHttpTransportProvider.overrideWithValue(_UnusedTransport()),
        pluginClockProvider.overrideWithValue(() => 1766200000000),
      ],
    );
    _sub = container.listen(pluginManagerProvider, (_, _) {});
    final files = await signTestPluginFiles(
      samplePluginFiles(manifest: _kugouManifest()),
      seed: kTestSigningSeed,
      keyId: _keyId,
    );
    final manager = container.read(pluginManagerProvider.notifier);
    final staged = await manager.stageFromBytes(packTestPlugin(files));
    await manager.installStaged(staged);
    await manager.enablePlugin(_pluginId);
    final entry = container.read(pluginManagerProvider).entry(_pluginId)!;
    expect(entry.status, PluginStatus.running, reason: entry.error);
    await container.read(pluginAccountManagerProvider.notifier).bootstrap();
    await container
        .read(pluginAccountManagerProvider.notifier)
        .saveSession(
          'kugou',
          PluginAuthSession(userId: 'u1', nickname: '酷狗测试号'),
        );
  }

  PluginCloudGateway get gateway => container.read(pluginCloudGatewayProvider);

  void dispose() {
    _sub?.close();
    container.dispose();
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

void main() {
  test('library/recommendations/mutations 网关映射与冻结契约', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot();
    final g = h.gateway;
    expect(g.supports('kugou', 'library@1'), isTrue);
    expect(g.supports('kugou', 'library@1', 'getLikedSongs'), isTrue);
    expect(g.supports('kugou', 'recommendations@1', 'getFmTracks'), isTrue);
    expect(
      g.supports('kugou', 'recommendations@1', 'getRecommendationEntries'),
      isTrue,
    );
    expect(
      g.supports('kugou', 'recommendations@1', 'getRecommendedPlaylists'),
      isTrue,
    );
    expect(g.supports('kugou', 'mutations@1', 'deletePlaylist'), isTrue);

    final playlists = await g.getPlaylists('kugou');
    expect(playlists.map((e) => e.name), <String>['我喜欢', '通勤']);
    expect(playlists.first.isLike, isTrue);
    expect(playlists.last.cover, 'https://img.example.com/pl1.jpg');

    final page = await g.getPlaylistTracks('kugou', 'pl1');
    expect(page.total, 1);
    expect(page.hasMore, isFalse);
    expect(page.tracks.single.title, '晴天');
    expect(page.tracks.single.cloudFileid, 'f-s1');

    final liked = await g.getLikedSongs('kugou');
    expect(liked.tracks.single.title, '晴天');

    final daily = await g.getDailySongs('kugou');
    expect(daily.single.title, '稻香');
    // 曲目来源名取插件清单里的中文来源名，不在播放页露原始 id。
    expect(daily.single.source.label, '酷狗音乐');
    expect(MusicSource.fromId('netease').label, '网易云音乐');

    final channels = await g.getFmChannels('kugou');
    expect(channels.single.id, 'normal');
    expect(channels.single.hint, '按口味连续推荐');
    expect(channels.single.personal, isTrue);
    final entries = await g.getRecommendationEntries('kugou');
    expect(entries.map((e) => e.id), <String>['guess']);
    expect(entries.single.name, '猜你喜欢');
    expect(entries.single.hint, '越听越懂你');
    expect(entries.single.icon, 'heart');
    expect(entries.single.personal, isTrue);

    final recommended = await g.getRecommendedPlaylists('kugou');
    expect(recommended.single.id, 'rec1');
    expect(recommended.single.name, '深夜适合听的歌');
    expect(recommended.single.cover, 'https://img.example.com/rec1.jpg');
    expect(recommended.single.creator, '可颂电台');
    expect(recommended.single.trackCount, 30);
    expect(recommended.single.playCount, 12345);
    expect(recommended.single.description, '夜晚听的歌');
    expect(recommended.single.data['type'], 'daily');
    expect(recommended.single.source.id, 'kugou');
    expect(recommended.single.source.label, '酷狗音乐');

    final catalog = await g.getFmOptions('kugou', 'guess');
    expect(catalog.subtitle, '晚上好呀');
    expect(catalog.selectedId, '1000');
    expect(catalog.groups.map((e) => e.id), <String>['mode', 'scene']);
    expect(catalog.groups.first.layout, 'chips');
    expect(catalog.groups.last.layout, 'grid');
    expect(catalog.groups.first.options.map((e) => e.id), <String>[
      '1001',
      '1000',
    ]);
    expect(
      catalog.groups.first.options.first.iconUrl,
      'https://img.example.com/explore.png',
    );
    expect(catalog.groups.last.options.single.iconUrl, '');
    expect(catalog.optionById('1000')?.name, '默认模式');
    expect(catalog.optionById('missing'), isNull);
    expect(catalog.firstOptionId, '1001');
    expect(h.calls.last.args, <Object?>['guess']);

    final fm = await g.getFmTracks('kugou', 'normal');
    expect(fm.tracks.single.title, '晴天');
    expect(h.calls.last.args, <Object?>['normal']);
    final optionFm = await g.getFmTracks('kugou', 'guess', optionId: '4056');
    expect(optionFm.tracks.single.title, '晴天');
    expect(h.calls.last.args, <Object?>['guess', '4056']);
    final next = await g.reportFmFeedback(
      'kugou',
      fm.tracks.single,
      const PluginFmFeedback(
        action: 'play',
        playtime: 1,
        overplay: false,
        remain: 30,
        mode: 'guess',
        optionId: '4056',
      ),
    );
    expect(next.single.title, '夜曲');
    final feedbackCall = h.calls.lastWhere(
      (call) => call.method == 'reportFmFeedback',
    );
    final feedbackArg = feedbackCall.args[1]! as Map<Object?, Object?>;
    expect(feedbackArg['optionId'], '4056');
    expect(feedbackArg['mode'], 'guess');

    final likedResult = await g.likeSong('kugou', page.tracks.single, true);
    expect(likedResult.changed, isTrue);
    expect(likedResult.track?.ref, 'hashC');
    final addResult = await g.addSongToPlaylist(
      'kugou',
      'pl1',
      page.tracks.single,
    );
    expect(addResult.changed, isTrue);
    final created = await g.createPlaylist('kugou', '新歌单');
    expect(created.listid, 'new1');
    await g.removeSongFromPlaylist('kugou', 'pl1', page.tracks.single);
    await g.deletePlaylist('kugou', 'new1');
  });

  test('停用账号插件后账号视图清空、云端歌单不可用并清掉内存数据', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot();
    expect(h.container.read(activeAccountProvider).pluginReady, isTrue);
    expect(h.container.read(activeAccountProvider).state.isLoggedIn, isTrue);
    expect(
      h.container
          .read(pluginAccountManagerProvider.notifier)
          .pluginIdForSource('kugou'),
      _pluginId,
    );
    final sub = h.container.listen(cloudLibraryControllerProvider, (_, _) {});
    addTearDown(sub.close);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    await h.container
        .read(cloudLibraryControllerProvider.notifier)
        .loadPlaylists(force: true);
    expect(
      h.container.read(cloudLibraryControllerProvider).playlists,
      isNotEmpty,
    );

    await h.container
        .read(pluginManagerProvider.notifier)
        .disablePlugin(_pluginId);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    final active = h.container.read(activeAccountProvider);
    expect(active.pluginId, isNull);
    expect(active.state.isLoggedIn, isFalse);
    expect(
      h.container
          .read(pluginAccountManagerProvider.notifier)
          .pluginIdForSource('kugou'),
      isNull,
    );
    expect(h.container.read(pluginCloudLibraryActiveProvider), isFalse);
    expect(h.container.read(pluginCloudRecommendationsActiveProvider), isFalse);
    expect(h.container.read(pluginCloudMutationsActiveProvider), isFalse);
    expect(h.container.read(cloudLibraryControllerProvider).playlists, isEmpty);
  });

  test('官方酷狗插件注册来源描述符与客户端', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot();
    final descriptors = h.container.read(sourceRegistryProvider);
    final kugou = descriptors.where((d) => d.id == 'kugou').single;
    expect(kugou.origin, isA<PluginSourceOrigin>());
    expect(kugou.name, '酷狗音乐');
    expect(
      h.container.read(sourceClientsProvider).keys.map((e) => e.id),
      contains('kugou'),
    );
  });

  test('CloudLibraryController 通过插件完成歌单、喜欢、每日推荐与写入', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot();
    h.container.listen(cloudLibraryControllerProvider, (_, _) {});
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final notifier = h.container.read(cloudLibraryControllerProvider.notifier);
    await notifier.loadPlaylists(force: true);
    var state = h.container.read(cloudLibraryControllerProvider);
    expect(state.playlists.map((e) => e.name), <String>['我喜欢', '通勤']);
    expect(state.playlists.last.cover, isNotNull);

    final tracks = await notifier.fetchPlaylistTracks(state.playlists.last);
    expect(tracks.single.title, '晴天');

    await notifier.loadLiked(force: true);
    await notifier.loadDaily(force: true);
    state = h.container.read(cloudLibraryControllerProvider);
    expect(state.likedTracks.single.title, '晴天');
    expect(state.dailyTracks.single.title, '稻香');

    final liked = await notifier.toggleLike(kTrackC);
    expect(liked, isTrue);
    expect(
      h.container.read(cloudLibraryControllerProvider).isLikedTrack(kTrackC),
      isTrue,
    );
    expect(h.calls.where((c) => c.method == 'likeSong').last.args[1], isTrue);

    final added = await notifier.addTrackToPlaylist(
      kTrackC,
      state.playlists.last,
    );
    expect(added, isTrue);
    final created = await notifier.createPlaylist('新歌单');
    expect(created.name, '新歌单');
    expect(
      h.container.read(cloudLibraryControllerProvider).playlists.first.isLike,
      isTrue,
    );
  });

  test('云端能力边界：未运行来源、插件错误透传与异常返回格式', () async {
    final h = _Harness();
    addTearDown(h.dispose);
    await h.boot();
    final g = h.gateway;
    expect(g.supports('kugou', 'unknown@1'), isFalse);
    await expectLater(
      g.getPlaylists('nope'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('没有运行中的插件'),
        ),
      ),
    );

    h.overrideInvoke = (_) async =>
        throw const PluginException('session-expired', '登录状态已过期');
    await expectLater(
      g.getPlaylists('kugou'),
      throwsA(
        isA<PluginCloudException>()
            .having((e) => e.code, 'code', 'session-expired')
            .having((e) => e.message, 'message', '登录状态已过期'),
      ),
    );

    h.overrideInvoke = (_) async => <String, Object?>{'not': 'a list'};
    await expectLater(
      g.getPlaylists('kugou'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getUserPlaylists 返回格式不对'),
        ),
      ),
    );
    await expectLater(
      g.getDailySongs('kugou'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getDailySongs 返回格式不对'),
        ),
      ),
    );
    await expectLater(
      g.getFmChannels('kugou'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getFmChannels 返回格式不对'),
        ),
      ),
    );
    await expectLater(
      g.getRecommendationEntries('kugou'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getRecommendationEntries 返回格式不对'),
        ),
      ),
    );
    await expectLater(
      g.getRecommendedPlaylists('kugou'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getRecommendedPlaylists 返回格式不对'),
        ),
      ),
    );
    await expectLater(
      g.getFmOptions('kugou', 'guess'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getFmOptions 返回格式不对'),
        ),
      ),
    );
    await expectLater(
      g.getPlaylistTracks('kugou', 'pl1'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('getPlaylistTracks 返回格式不对'),
        ),
      ),
    );

    h.overrideInvoke = (_) async => <String, Object?>{'name': '缺 id'};
    await expectLater(
      g.createPlaylist('kugou', '新歌单'),
      throwsA(
        isA<PluginCloudException>().having(
          (e) => e.message,
          'message',
          contains('createPlaylist 没有返回有效歌单'),
        ),
      ),
    );

    // 插件停用后不支持 recommendations@1：FM 反馈直接返回空列表，不调用插件。
    h.overrideInvoke = (_) async => throw StateError('不应调用插件');
    await h.container
        .read(pluginManagerProvider.notifier)
        .disablePlugin(_pluginId);
    expect(g.supports('kugou', 'recommendations@1'), isFalse);
    final next = await g.reportFmFeedback(
      'kugou',
      Track(
        id: 'kugou:x',
        source: MusicSource.kugou,
        title: '晴天',
        artist: '周杰伦',
        ref: 'x',
      ),
      const PluginFmFeedback(
        action: 'play',
        playtime: 1,
        overplay: false,
        remain: 30,
      ),
    );
    expect(next, isEmpty);
    // 用坏数据验证解析容错：非 Map 忽略、缺字段跳过、默认值正确。
    expect(parseCloudPlaylistDto(null), isNull);
    expect(parseCloudPlaylistDto(<String, Object?>{}), isNull);
    expect(parseCloudPlaylistDto(<String, Object?>{'id': '  '}), isNull);
    final fallback = parseCloudPlaylistDto(<String, Object?>{
      'id': ' 9 ',
      'name': ' 通勤 ',
      'trackCount': '12',
      'data': <String, Object?>{'gid': ''},
    })!;
    expect(fallback.listid, '9');
    expect(fallback.name, '通勤');
    expect(fallback.count, 0);
    expect(fallback.gid, '9');
    expect(fallback.isOwn, isTrue);
    expect(fallback.isLike, isFalse);
    final notOwn = parseCloudPlaylistDto(<String, Object?>{
      'id': '2',
      'name': '收藏',
      'trackCount': 3,
      'isOwn': false,
      'isLiked': true,
    })!;
    expect(notOwn.isOwn, isFalse);
    expect(notOwn.isLike, isTrue);
    expect(notOwn.count, 3);
  });

  group('发现页推荐入口缓存（冷启动不闪卡片底）', () {
    test('record 落盘后重新加载保留来源/入口，空来源也记住，坏缓存回退为空', () async {
      final store = MemoryKeyValueStore();
      final cache = DiscoveryEntriesCache();
      expect(cache.latest, isNull);
      cache.record(store, 'qq', <PluginRecommendationEntry>[_kGuessEntry]);
      await Future<void>.delayed(Duration.zero);

      final reloaded = await DiscoveryEntriesCache.load(store);
      expect(reloaded.lastSourceId, 'qq');
      expect(reloaded.containsSource('qq'), isTrue);
      expect(reloaded.latest?.sourceId, 'qq');
      expect(reloaded.latest?.entries.single.id, 'guess');
      expect(reloaded.latest?.entries.single.icon, 'heart');
      expect(reloaded.latest?.entries.single.personal, isTrue);

      // 切到不支持动态入口的来源时记录空列表，下次启动不能还留着 QQ 卡片。
      reloaded.record(store, 'kugou', const <PluginRecommendationEntry>[]);
      await Future<void>.delayed(Duration.zero);
      final afterSwitch = await DiscoveryEntriesCache.load(store);
      expect(afterSwitch.lastSourceId, 'kugou');
      expect(afterSwitch.latest?.entries, isEmpty);
      expect(afterSwitch.containsSource('kugou'), isTrue);
      expect(afterSwitch.entriesFor('qq'), hasLength(1));

      // 损坏的 JSON / 结构直接回到空缓存，不影响首页。
      await store.setString(DiscoveryEntriesCache.storageKey, '{broken');
      expect((await DiscoveryEntriesCache.load(store)).latest, isNull);
      await store.setString(
        DiscoveryEntriesCache.storageKey,
        jsonEncode(<String, Object?>{
          'lastSourceId': 'qq',
          'sources': <String, Object?>{
            'qq': <Object?>[
              <String, Object?>{'id': '  ', 'name': '无效'},
              <String, Object?>{
                'id': ' guess ',
                'name': ' 猜你喜欢 ',
                'hint': 123,
                'personal': 'yes',
                'icon': false,
              },
            ],
            'bad': 'not-a-list',
            '': <Object?>[],
          },
        }),
      );
      final sanitized = await DiscoveryEntriesCache.load(store);
      expect(sanitized.lastSourceId, 'qq');
      final entry = sanitized.latest!.entries.single;
      expect(entry.id, 'guess');
      expect(entry.name, '猜你喜欢');
      expect(entry.hint, '');
      expect(entry.icon, '');
      expect(entry.personal, isFalse);
      expect(sanitized.containsSource('bad'), isFalse);
    });

    test('冷启动选中来源未恢复完时不请求过渡来源、不覆盖缓存 lastSourceId', () async {
      final store = MemoryKeyValueStore();
      final cache = DiscoveryEntriesCache(
        initialLastSourceId: 'qq',
        bySource: <String, List<PluginRecommendationEntry>>{
          'qq': <PluginRecommendationEntry>[_kGuessEntry],
          'netease': <PluginRecommendationEntry>[_kNeteaseFmEntry],
        },
      );
      final gateway = FakeCloudGateway()
        ..supportedSources.addAll(<String>['qq', 'netease'])
        ..recommendationEntries = <PluginRecommendationEntry>[_kNeteaseFmEntry];
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          discoveryEntriesCacheProvider.overrideWithValue(cache),
          pluginCloudGatewayProvider.overrideWithValue(gateway),
          initialAccountSourceProvider.overrideWithValue('netease'),
          // 模拟启动过渡：插件尚未启动完，activeAccount 先落到先启动的 QQ。
          activeAccountProvider.overrideWith(
            (ref) => const ActiveAccount(
              state: AccountState(
                session: AccountSession(token: 'plugin:qq', userid: 'u1'),
                ready: true,
                accountLabel: 'QQ 音乐',
              ),
              pluginId: 'official-qq',
              sourceId: 'qq',
              sourceName: 'QQ 音乐',
              shortName: 'QQ',
              supportsDailyVip: false,
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(container.read(activeAccountSourceSelectionProvider), 'netease');
      expect(container.read(activeAccountSourceRestoredProvider), isFalse);
      final snap = await container.read(recommendationEntriesProvider.future);
      expect(snap.sourceId, 'netease');
      expect(snap.entries.single.name, '私人漫游');
      expect(gateway.recommendationEntrySources, isEmpty);
      expect(cache.lastSourceId, 'qq');
      expect(cache.entriesFor('qq'), hasLength(1));
      await Future<void>.delayed(Duration.zero);
      expect(container.read(activeAccountSourceRestoredProvider), isTrue);
    });

    test('冷启动插件未就绪时先返回上次缓存，插件就绪后刷新并写回缓存', () async {
      final store = MemoryKeyValueStore();
      final cache = DiscoveryEntriesCache();
      cache.record(store, 'qq', <PluginRecommendationEntry>[_kGuessEntry]);
      final notReady = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          discoveryEntriesCacheProvider.overrideWithValue(cache),
          activeAccountProvider.overrideWith(
            (ref) => const ActiveAccount(
              state: AccountState(ready: false, accountLabel: '账号'),
            ),
          ),
        ],
      );
      addTearDown(notReady.dispose);
      final coldStart = await notReady.read(
        recommendationEntriesProvider.future,
      );
      expect(coldStart.sourceId, 'qq');
      expect(coldStart.entries.single.name, '猜你喜欢');

      final gateway = FakeCloudGateway()
        ..supportedSources.add('qq')
        ..recommendationEntries = <PluginRecommendationEntry>[
          const PluginRecommendationEntry(
            id: 'guess',
            name: '猜你喜欢',
            hint: '新版文案',
            icon: 'heart',
            personal: true,
          ),
        ];
      final ready = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          discoveryEntriesCacheProvider.overrideWithValue(cache),
          pluginCloudGatewayProvider.overrideWithValue(gateway),
          activeAccountProvider.overrideWith(
            (ref) => const ActiveAccount(
              state: AccountState(
                session: AccountSession(token: 'plugin:qq', userid: 'u1'),
                ready: true,
                accountLabel: 'QQ 音乐',
              ),
              pluginId: 'official-qq',
              sourceId: 'qq',
              sourceName: 'QQ 音乐',
              shortName: 'QQ',
              supportsDailyVip: false,
            ),
          ),
        ],
      );
      addTearDown(ready.dispose);
      final fresh = await ready.read(recommendationEntriesProvider.future);
      expect(fresh.sourceId, 'qq');
      expect(fresh.entries.single.hint, '新版文案');
      expect(gateway.recommendationEntrySources, <String>['qq']);
      await Future<void>.delayed(Duration.zero);
      final persisted = await DiscoveryEntriesCache.load(store);
      expect(persisted.latest?.entries.single.hint, '新版文案');

      // 刷新失败时保留该来源上次入口，不把「猜你喜欢」闪回「私人 FM」。
      gateway.failRecommendationEntries = true;
      final failed = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          discoveryEntriesCacheProvider.overrideWithValue(persisted),
          pluginCloudGatewayProvider.overrideWithValue(gateway),
          activeAccountProvider.overrideWith(
            (ref) => const ActiveAccount(
              state: AccountState(
                session: AccountSession(token: 'plugin:qq', userid: 'u1'),
                ready: true,
                accountLabel: 'QQ 音乐',
              ),
              pluginId: 'official-qq',
              sourceId: 'qq',
              sourceName: 'QQ 音乐',
              shortName: 'QQ',
              supportsDailyVip: false,
            ),
          ),
        ],
      );
      addTearDown(failed.dispose);
      final fallback = await failed.read(recommendationEntriesProvider.future);
      expect(fallback.sourceId, 'qq');
      expect(fallback.entries.single.name, '猜你喜欢');
    });

    test('就绪后来源不支持推荐入口时清空并记住该来源为空', () async {
      final store = MemoryKeyValueStore();
      final cache = DiscoveryEntriesCache();
      cache.record(store, 'qq', <PluginRecommendationEntry>[_kGuessEntry]);
      final gateway = FakeCloudGateway()..supportedSources.add('qq');
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          discoveryEntriesCacheProvider.overrideWithValue(cache),
          pluginCloudGatewayProvider.overrideWithValue(gateway),
          activeAccountProvider.overrideWith(
            (ref) => const ActiveAccount(
              state: AccountState(accountLabel: '酷狗', ready: true),
              pluginId: 'official-kugou',
              sourceId: 'kugou',
              sourceName: '酷狗',
              shortName: '酷狗',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      final snap = await container.read(recommendationEntriesProvider.future);
      expect(snap.sourceId, 'kugou');
      expect(snap.entries, isEmpty);
      expect(cache.lastSourceId, 'kugou');
      expect(cache.entriesFor('qq'), hasLength(1));
    });
  });
}
