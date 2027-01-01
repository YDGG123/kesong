import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/engine/playback_clock.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/player_controller.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/quickjs_plugin_runtime.dart';

import 'support/fakes.dart';

class _FakeResolver implements CommunityResolver {
  _FakeResolver({
    required this.id,
    required this.name,
    required this.onResolve,
  });

  @override
  final String id;
  @override
  final String name;
  final Future<PlayUrl> Function(Track track) onResolve;

  @override
  Set<MusicSource> get supports => <MusicSource>{MusicSource.qq};

  @override
  Future<PlayUrl> resolve(Track track) => onResolve(track);
}

Track _track(MusicSource source, String ref, String title) {
  return Track(
    id: '${source.id}:$ref',
    source: source,
    title: title,
    artist: '林檎',
    ref: ref,
    duration: 210,
  );
}

class _StubCatalog extends MusicCatalog {
  _StubCatalog({required this.onResolveTrack})
    : super(clients: const <MusicSource, MusicSourceClient>{});

  final Future<ResolvedPlay> Function(Track track) onResolveTrack;
  final Map<String, int> resolveCalls = <String, int>{};

  @override
  Future<ResolvedPlay> resolve(
    Track track, {
    Set<MusicSource> skip = const <MusicSource>{},
    Set<String> skipResolverNames = const <String>{},
    AudioQualityPreference preference = AudioQualityPreference.lossless,
    bool Function(MusicSource source)? preferOfficialFor,
    bool Function(Track track)? officialLastFor,
    void Function(MusicSource source)? onPreferredOfficialFailed,
    String? attemptId,
    bool enableCrossSourceLossless = false,
    Duration? fallbackGraceOverride,
    void Function(ResolvedPlay play)? onOfficialFallback,
  }) {
    resolveCalls[track.id] = (resolveCalls[track.id] ?? 0) + 1;
    return onResolveTrack(track);
  }
}

Future<void> _pumpUntil(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw StateError('pumpUntil 超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

/// 按歌曲 ref 模拟成功/失败的轻量 JS 引擎，无需原生 QuickJS 即可验证 runtime 日志。
class _ScriptedJsEngine implements JsEngine {
  _ScriptedJsEngine({required this.delayMs});

  final int delayMs;
  final Map<int, String> _callRefs = <int, String>{};

  @override
  Future<int> create({int memoryLimitMb = 64}) async => 1;

  @override
  Future<String> eval(int runtimeId, String code, String filename) async {
    Object? wrapValue;
    if (code.startsWith('__ks_take_activate_result(')) {
      wrapValue = jsonEncode(<String, Object?>{'ok': true});
    } else if (code == '__ks_dump_sources()') {
      wrapValue = '[]';
    } else if (code.startsWith('__ks_invoke_start(')) {
      final match = RegExp(r', (\d+)\);$').firstMatch(code);
      final callId = int.parse(match!.group(1)!);
      final refMatch = RegExp(r'ref[^a-zA-Z0-9]+([a-zA-Z0-9]+)')
          .firstMatch(code);
      _callRefs[callId] = refMatch?.group(1) ?? '';
    } else {
      final takeMatch = RegExp(r'__ks_take_result\((\d+)\)').firstMatch(code);
      if (takeMatch != null) {
        final callId = int.parse(takeMatch.group(1)!);
        final ref = _callRefs[callId] ?? '';
        final fail = ref == 'FAIL';
        final delay = ref.isEmpty ? 20 : delayMs;
        await Future<void>.delayed(Duration(milliseconds: delay));
        wrapValue = fail
            ? jsonEncode(<String, Object?>{
                'callId': callId,
                'ok': false,
                'error': <String, Object?>{
                  'code': 'script',
                  'message': '音质 flac：QQ官方vkey 无数据；音质 320k：风控冷却；音质 128k：返回链接无效',
                },
              })
            : jsonEncode(<String, Object?>{
                'callId': callId,
                'ok': true,
                'value': 'https://cdn.test/$callId.mp3',
              });
      }
    }
    return jsonEncode(<String, Object?>{'ok': true, 'value': wrapValue});
  }

  @override
  Future<String> pump(int runtimeId) async => '{"error":null}';

  @override
  Future<String> takeRequests(int runtimeId) async => '[]';

  @override
  Future<void> resolve(int runtimeId, int id, bool ok, String payload) async {}

  @override
  Future<void> interrupt(int runtimeId) async {}

  @override
  Future<void> destroy(int runtimeId) async {}
}

void main() {
  group('M76 错误摘要与跨源补搜日志', () {
    test('官方会员墙 + vkeys 风控冷却时，错误摘要包含补源原因且 trace 完整，跨源搜索写出日志', () async {
      final beforeCount = KesongLog.instance.memoryCount;
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onResolve: (_) async =>
                throw const SourceException('QQ 音乐这边要会员，放不了整首'),
          ),
        },
        resolvers: <CommunityResolver>[
          _FakeResolver(
            id: 'vkeys',
            name: 'vkeys',
            onResolve: (_) async =>
                throw const SourceException('上游接口风控冷却中（api.vkeys.cn，约 2s 后恢复）'),
          ),
          _FakeResolver(
            id: 'shiguang',
            name: '拾光',
            onResolve: (_) async =>
                throw const SourceException('所有后端均失败（已尝试音质：128k）'),
          ),
        ],
        raceTimeout: const Duration(seconds: 3),
        resolverWaveDelay: const Duration(milliseconds: 30),
      );
      final track = _track(MusicSource.qq, '000a7q1c1iQ6ht', '参悟 · 毒药');

      Object? caught;
      try {
        await catalog.resolve(track, attemptId: 'm76-a1');
      } catch (error) {
        caught = error;
      }

      expect(caught, isA<SourceException>());
      final sourceError = caught! as SourceException;
      expect(sourceError.message, contains('QQ 音乐这边要会员'));
      expect(sourceError.message, contains('上游接口风控冷却中'));
      expect(sourceError.message, isNot(contains('已取消')));
      expect(sourceError.trace.join('\n'), contains('拾光'));

      final newEntries = KesongLog.instance.entries.sublist(beforeCount);
      final scans = newEntries
          .where((e) => e.event == 'resolve.alternatives.scan')
          .toList();
      expect(scans, isNotEmpty);
      expect(scans.first.fields['sources'], isEmpty);
      expect(scans.first.fields['found'], 0);
      expect(scans.first.attemptId, 'm76-a1');
    });

    test('官方超时无结果时不只报一句“放不了”，还带上补源失败摘要', () async {
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onResolve: (_) => Completer<PlayUrl>().future,
          ),
        },
        resolvers: <CommunityResolver>[
          _FakeResolver(
            id: 'lx',
            name: '宇宙音源',
            onResolve: (_) async =>
                throw const SourceException('洛雪音质 320k 取流超时'),
          ),
        ],
        raceTimeout: const Duration(milliseconds: 400),
        resolverWaveDelay: const Duration(milliseconds: 20),
      );

      Object? caught;
      try {
        await catalog.resolve(_track(MusicSource.qq, 'r2', '超时歌'));
      } catch (error) {
        caught = error;
      }
      expect(caught, isA<SourceException>());
      final message = (caught! as SourceException).message;
      expect(message, contains('放不了'));
      expect(message, contains('洛雪音质 320k 取流超时'));
    });

    test('跨源现场搜索遇到其它平台报错时写入 outcomes 而不抛异常', () async {
      final beforeCount = KesongLog.instance.memoryCount;
      final catalog = MusicCatalog(
        clients: <MusicSource, MusicSourceClient>{
          MusicSource.qq: FakeSourceClient(
            MusicSource.qq,
            onResolve: (_) async => throw const SourceException('会员放不了'),
          ),
          MusicSource.kugou: FakeSourceClient(
            MusicSource.kugou,
            onSearch: (_) async => throw const SourceException('酷狗搜索超时'),
          ),
          MusicSource.kuwo: FakeSourceClient(
            MusicSource.kuwo,
            onSearch: (_) async =>
                const SearchResult(tracks: <Track>[], total: 0),
          ),
        },
        raceTimeout: const Duration(seconds: 2),
      );

      await expectLater(
        catalog.resolve(
          _track(MusicSource.qq, 'r3', '跨源搜'),
          attemptId: 'm76-scan',
        ),
        throwsA(isA<SourceException>()),
      );

      final scans = KesongLog.instance.entries
          .sublist(beforeCount)
          .where((e) => e.event == 'resolve.alternatives.scan')
          .toList();
      expect(scans, hasLength(1));
      expect(scans.first.fields['sources'], <String>['kugou', 'kuwo']);
      final outcomes = (scans.first.fields['outcomes'] as List).join(' ');
      expect(outcomes, contains('kugou:搜索失败'));
      expect(outcomes, contains('kuwo:无匹配'));
      expect(scans.first.fields['found'], 0);
    });
  });

  group('M76 风控判断结合 trace 跳过原地重试', () {
    ProviderContainer makeContainer(_StubCatalog catalog) {
      return ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(MemoryKeyValueStore()),
          playbackClockProvider.overrideWithValue(
            PlaybackClock(nowMicros: () => 0),
          ),
          playbackRetryDelayProvider.overrideWithValue(Duration.zero),
          playerEngineProvider.overrideWithValue(FakePlayerEngine()),
          musicCatalogProvider.overrideWithValue(catalog),
        ],
      );
    }

    test('message 只有官方失败但 trace 含风控冷却：不原地重试第一首，直接切下一首', () async {
      final trackA = _track(MusicSource.qq, 'a-fail', '参悟');
      final trackB = _track(MusicSource.qq, 'b-ok', '无名星辰');
      final catalog = _StubCatalog(
        onResolveTrack: (track) async {
          if (track.id == trackA.id) {
            throw const SourceException(
              'QQ 音乐放不了',
              trace: <String>['vkeys解析：vkeys：上游接口风控冷却中（api.vkeys.cn，约 2s 后恢复）'],
            );
          }
          return ResolvedPlay(
            url: const PlayUrl(
              url: 'https://cdn.test/b.flac',
              format: 'flac',
              bitrate: 900000,
            ),
            via: trackB,
            trace: const <String>[],
          );
        },
      );
      final container = makeContainer(catalog);
      addTearDown(container.dispose);
      final controller = container.read(playerControllerProvider.notifier);
      final beforeCount = KesongLog.instance.memoryCount;

      await controller.playTrack(trackA, queue: <Track>[trackA, trackB]);
      await _pumpUntil(
        () =>
            container.read(playerControllerProvider).track?.id == trackB.id &&
            container.read(playerControllerProvider).status ==
                PlaybackStatus.playing,
      );

      expect(catalog.resolveCalls[trackA.id], 1);
      expect(catalog.resolveCalls[trackB.id], 1);
      final events = KesongLog.instance.entries
          .sublist(beforeCount)
          .map((e) => e.event)
          .toList();
      expect(events, contains('playback.retry.skip_throttle'));
      expect(events, isNot(contains('playback.retry')));
    });

    test('message 和 trace 都没有风控词（普通网络失败）：仍按原逻辑原地重试一次', () async {
      final trackA = _track(MusicSource.qq, 'a-net', '普通网络失败');
      final trackB = _track(MusicSource.qq, 'b-ok2', '下一首');
      final catalog = _StubCatalog(
        onResolveTrack: (track) async {
          if (track.id == trackA.id) {
            throw const SourceException(
              '网络连接失败，请检查网络后重试',
              trace: <String>['QQ 音乐官方：网络连接失败'],
            );
          }
          return ResolvedPlay(
            url: const PlayUrl(
              url: 'https://cdn.test/b2.flac',
              format: 'flac',
              bitrate: 900000,
            ),
            via: trackB,
            trace: const <String>[],
          );
        },
      );
      final container = makeContainer(catalog);
      addTearDown(container.dispose);
      final controller = container.read(playerControllerProvider.notifier);
      final beforeCount = KesongLog.instance.memoryCount;

      await controller.playTrack(trackA, queue: <Track>[trackA, trackB]);
      await _pumpUntil(
        () =>
            container.read(playerControllerProvider).track?.id == trackB.id &&
            container.read(playerControllerProvider).status ==
                PlaybackStatus.playing,
      );

      expect(catalog.resolveCalls[trackA.id], 2);
      final events = KesongLog.instance.entries
          .sublist(beforeCount)
          .map((e) => e.event)
          .toList();
      expect(events, contains('playback.retry'));
      expect(events, isNot(contains('playback.retry.skip_throttle')));
    });
  });

  group('M76 plugin.invoke 真实耗时与歌曲标签', () {
    test('慢调用成功与失败都记录真实 elapsedMs，并附曲目 track 标签与完整错误原因', () async {
      final runtime = QuickJsPluginRuntime(
        engineFactory: () => _ScriptedJsEngine(delayMs: 120),
      );
      addTearDown(runtime.dispose);
      await runtime.activate(
        const PluginRuntimeEnvironment(
          pluginId: 'm76-plugin',
          pluginVersion: '1.0.0',
          code: '// test',
          filename: 'index.js',
          appVersion: '1.0.7',
          platform: 'ios',
          osVersion: '16.4',
          language: 'zh-Hans',
          deviceId: 'm76-device',
          storage: <String, Object?>{},
          localeStrings: <String, String>{},
        ),
        onHostRequest: (_) async => null,
      );

      final beforeCount = KesongLog.instance.memoryCount;
      final okResult = await runtime.invoke(
        sourceId: 'm76-ok-src',
        capability: 'playback.audio@1',
        method: 'getAudioSource',
        args: <Object?>[
          <String, Object?>{'title': '参悟 · 毒药', 'ref': '000a7q1c1iQ6ht'},
          'lossless',
        ],
      );
      expect(okResult, isNotNull);

      Object? failedError;
      try {
        await runtime.invoke(
          sourceId: 'm76-err-src',
          capability: 'playback.audio@1',
          method: 'getAudioSource',
          args: <Object?>[
            <String, Object?>{'title': '参悟 · 毒药', 'ref': 'FAIL'},
            'lossless',
          ],
        );
      } catch (error) {
        failedError = error;
      }
      expect(failedError, isA<PluginException>());
      expect(
        (failedError! as PluginException).message,
        contains('音质 flac：QQ官方vkey 无数据'),
      );

      await runtime.invoke(
        sourceId: 'm76-search-src',
        capability: 'search@1',
        method: 'search',
        args: const <Object?>['晴天'],
      );

      final invokes = KesongLog.instance.entries
          .sublist(beforeCount)
          .where((e) => e.event == 'plugin.invoke')
          .toList();

      final okLog = invokes.singleWhere(
        (e) =>
            e.fields['sourceId'] == 'm76-ok-src' && e.fields['status'] == 'ok',
      );
      expect(okLog.fields['elapsedMs'], isA<int>());
      expect(okLog.fields['elapsedMs'] as int, greaterThanOrEqualTo(80));
      expect(okLog.fields['track'], '参悟 · 毒药(000a7q1c1iQ6ht)');

      final errLog = invokes.singleWhere(
        (e) => e.fields['sourceId'] == 'm76-err-src',
      );
      expect(errLog.fields['status'], 'failed');
      expect(errLog.fields['elapsedMs'] as int, greaterThanOrEqualTo(80));
      expect(errLog.fields['track'], '参悟 · 毒药(FAIL)');
      expect('${errLog.fields['error']}', contains('音质 320k：风控冷却'));
      expect('${errLog.fields['error']}', contains('音质 128k：返回链接无效'));

      final searchLog = invokes.singleWhere(
        (e) => e.fields['sourceId'] == 'm76-search-src',
      );
      expect(searchLog.fields.containsKey('track'), isFalse);
      expect(searchLog.fields['elapsedMs'], isA<int>());
    });
  });
}
