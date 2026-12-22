import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/capabilities/plugin_source_adapter.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/player/models/track.dart';

import 'support/plugin_test_support.dart';

/// 离线契约回归：快照来自 2026-12-20 内置客户端与官方插件同关键词真实网络返回。
/// 不联网，只锁住「插件 DTO → 宿主 Track/歌词」字段映射与内置结果一致。
void main() {
  final fixture = jsonDecode(
    File('test/fixtures/mc_compare_golden.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final searchCases = (fixture['searchCases'] as List)
      .cast<Map<String, dynamic>>();
  final lyricCases = (fixture['lyricCases'] as List)
      .cast<Map<String, dynamic>>();

  group('真实对拍 golden：搜索字段映射', () {
    for (final c in searchCases) {
      final source = c['source'] as String;
      final keyword = c['keyword'] as String;
      test('$source / $keyword：插件 DTO 与内置客户端逐条一致', () {
        final items = (c['items'] as List).cast<Map<String, dynamic>>();
        expect(items.length, c['count']);
        expect(items.length, 20);
        final rejected = <String>[];
        for (final pair in items) {
          final b = pair['builtin'] as Map<String, dynamic>;
          final track = parseSongDto(
            pair['plugin'],
            sourceId: source,
            source: MusicSource.fromId(source),
            onReject: rejected.add,
          );
          expect(track, isNotNull, reason: '${b['ref']} 被拒绝，原因：$rejected');
          expect(track!.id, '$source:${b['ref']}');
          expect(track.ref, b['ref']);
          expect(track.title, b['title']);
          expect(track.artist, b['artist']);
          expect(track.album, b['album']);
          expect(track.cover, b['cover']);
          final seconds = b['durationSec'];
          if (seconds == null) {
            expect(track.duration, isNull);
          } else {
            expect(track.duration, closeTo((seconds as num).toDouble(), 0.001));
          }
          expect(track.quality, b['quality']);
          expect(track.vip, b['vip']);
          expect(track.data, b['data']);
        }
        expect(rejected, isEmpty);
      });
    }

    test('多歌手曲目沿用内置分隔符「、」而不是「 / 」', () {
      final qqTaylor = searchCases.firstWhere(
        (c) => c['source'] == 'qq' && c['keyword'] == 'Taylor',
      );
      final multi = (qqTaylor['items'] as List)
          .cast<Map<String, dynamic>>()
          .where(
            (p) => ((p['builtin'] as Map)['artist'] as String).contains('、'),
          )
          .toList();
      expect(multi, isNotEmpty);
      for (final pair in multi) {
        final track = parseSongDto(
          pair['plugin'],
          sourceId: 'qq',
          source: MusicSource.qq,
        )!;
        expect(track.artist, (pair['builtin'] as Map)['artist']);
        expect(track.artist, contains('、'));
      }
    });
  });

  group('真实对拍 golden：歌词原文解析', () {
    PluginSourceClient buildClient(FakePluginRuntime runtime, String source) {
      final manifest = PluginManifest.parse(
        sampleManifestMap(
          id: 'official-$source',
          sources: [
            {
              'id': source,
              'name': source,
              'shortName': source,
              'color': '#000000',
              'requires': ['lyrics@1'],
            },
          ],
        ),
        allowReservedSourceIds: true,
      );
      return PluginSourceClient(
        pluginId: manifest.id,
        pluginName: manifest.name,
        manifest: manifest,
        declaration: manifest.sources.single,
        registration: RegisteredSource(
          id: source,
          capabilities: const {
            'lyrics@1': RegisteredCapability(
              methods: {'getLyrics'},
              constants: {},
            ),
          },
        ),
        runtime: runtime,
        onReject: (reason) => fail('歌词 DTO 被拒绝：$reason'),
      );
    }

    for (final c in lyricCases) {
      final source = c['source'] as String;
      final keyword = c['keyword'] as String;
      final raw = c['raw'] as String;
      final format = c['format'] as String;
      test('$source / $keyword：保留完整 $format 原文与格式标记', () async {
        final runtime = FakePluginRuntime(
          activation: PluginActivation(
            sources: [
              RegisteredSource(
                id: source,
                capabilities: const {
                  'lyrics@1': RegisteredCapability(
                    methods: {'getLyrics'},
                    constants: {},
                  ),
                },
              ),
            ],
          ),
          onInvoke: (_) async => {'raw': raw, 'format': format},
        );
        await runtime.activate(
          PluginRuntimeEnvironment(
            pluginId: 'official-$source',
            pluginVersion: '1.0.0',
            code: '',
            filename: 'index.js',
            appVersion: '1.0.3',
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            deviceId: 'd',
            storage: const {},
            localeStrings: const {},
          ),
          onHostRequest: (_) async => null,
        );
        final client = buildClient(runtime, source);
        final track = Track(
          id: '$source:golden',
          source: MusicSource.fromId(source),
          title: c['title'] as String,
          artist: 'golden',
          ref: 'golden',
        );
        final lyric = await client.lyric(track);
        expect(lyric, isNotNull);
        expect(lyric!.raw, raw);
        expect(lyric.format, format);
        expect(lyric.isKrc, format == 'krc');
        final expectedLength = c['expectedLength'];
        if (expectedLength != null) {
          expect(lyric.raw.length, expectedLength);
        } else {
          // 内置首次查询 301 失败，插件重试成功；仍锁定插件返回的 LRC 原文。
          expect(c['builtinError'], isNotNull);
          expect(lyric.raw.length, 3711);
        }
        final expectedHash = c['expectedSha256'];
        if (expectedHash != null) {
          expect(
            sha256.convert(utf8.encode(lyric.raw)).toString(),
            expectedHash,
          );
        }
      });
    }
  });
}
