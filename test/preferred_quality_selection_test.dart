import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/features/player/data/community_resolvers.dart';
import 'package:kesong/features/player/data/music_catalog.dart';
import 'package:kesong/features/player/data/source_models.dart';
import 'package:kesong/features/player/models/quality_preference.dart';
import 'package:kesong/features/player/models/track.dart';

import 'support/fakes.dart';

Track _track() => Track(
  id: 'kugou:pref-1',
  source: MusicSource.kugou,
  title: '稻香',
  artist: '周杰伦',
  ref: 'pref-1',
  duration: 223,
);

class _Resolver implements CommunityResolver {
  _Resolver(this.id, this.name, this.onResolve);

  @override
  final String id;
  @override
  final String name;
  @override
  Set<MusicSource> get supports => <MusicSource>{MusicSource.kugou};
  final Future<PlayUrl> Function(Track track) onResolve;

  @override
  Future<PlayUrl> resolve(Track track) => onResolve(track);
}

const PlayUrl _mp3_320 = PlayUrl(
  url: 'https://cdn.test/320.mp3',
  format: 'mp3',
  bitrate: 320000,
);
const PlayUrl _mp3_128 = PlayUrl(
  url: 'https://cdn.test/128.mp3',
  format: 'mp3',
  bitrate: 128000,
);
const PlayUrl _flac = PlayUrl(
  url: 'https://cdn.test/lossless.flac',
  format: 'flac',
  bitrate: 1000000,
);

MusicCatalog _catalog(
  List<CommunityResolver> resolvers, {
  MusicSourceClient? official,
  Duration preferredQualityGrace = const Duration(milliseconds: 500),
  Duration raceTimeout = const Duration(seconds: 4),
}) {
  return MusicCatalog(
    clients: <MusicSource, MusicSourceClient>{
      MusicSource.kugou:
          official ??
          FakeSourceClient(
            MusicSource.kugou,
            onResolve: (_) async => throw const SourceException('官方无版权'),
          ),
    },
    resolvers: resolvers,
    preferredQualityGrace: preferredQualityGrace,
    raceTimeout: raceTimeout,
  );
}

void main() {
  test('高品偏好：无损先到不抢跑，宽限内等到的 320K 胜出', () async {
    final official = FakeSourceClient(
      MusicSource.kugou,
      onResolve: (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return _mp3_320;
      },
    );
    final catalog = _catalog(
      <CommunityResolver>[_Resolver('flac', '无损源', (_) async => _flac)],
      official: official,
      preferredQualityGrace: const Duration(milliseconds: 600),
    );

    final play = await catalog.resolve(
      _track(),
      preference: AudioQualityPreference.high,
    );
    expect(play.url.url, _mp3_320.url);
    expect(play.url.bitrate, 320000);
  });

  test('高品偏好：宽限内等不到 320K，用已到手的无损先播且不拖满超时', () async {
    final slow = Completer<PlayUrl>();
    final catalog = _catalog(
      <CommunityResolver>[
        _Resolver('flac', '无损源', (_) async => _flac),
        _Resolver('slow', '慢源', (_) => slow.future),
      ],
      preferredQualityGrace: const Duration(milliseconds: 120),
      raceTimeout: const Duration(seconds: 5),
    );
    final before = KesongLog.instance.memoryCount;
    final sw = Stopwatch()..start();

    final play = await catalog.resolve(
      _track(),
      preference: AudioQualityPreference.high,
    );
    sw.stop();

    expect(play.url.url, _flac.url);
    expect(sw.elapsedMilliseconds, lessThan(1200));
    final events = KesongLog.instance.entries
        .sublist(before)
        .map((e) => e.event)
        .toList();
    expect(events, contains('resolve.race.preferred_grace'));
    if (!slow.isCompleted) slow.complete(_mp3_320);
  });

  test('高品偏好：没有 320K 时仍保留无损优先于 128K 的兜底顺序', () async {
    final catalog = _catalog(<CommunityResolver>[
      _Resolver('low', '标准源', (_) async => _mp3_128),
      _Resolver('flac', '无损源', (_) async => _flac),
    ], preferredQualityGrace: const Duration(milliseconds: 80));

    final play = await catalog.resolve(
      _track(),
      preference: AudioQualityPreference.high,
    );
    expect(play.url.url, _flac.url);
  });

  test('标准省流：320K 先到不抢跑，宽限内等到的 128K 胜出', () async {
    final catalog = _catalog(<CommunityResolver>[
      _Resolver('high', '高品源', (_) async => _mp3_320),
      _Resolver('standard', '标准源', (_) async {
        await Future<void>.delayed(const Duration(milliseconds: 60));
        return _mp3_128;
      }),
    ], preferredQualityGrace: const Duration(milliseconds: 600));

    final play = await catalog.resolve(
      _track(),
      preference: AudioQualityPreference.standard,
    );
    expect(play.url.url, _mp3_128.url);
    expect(play.url.bitrate, 128000);
  });

  test('标准省流：没有 128K 时退而求其次，先 320K 再无损', () async {
    final catalog = _catalog(<CommunityResolver>[
      _Resolver('flac', '无损源', (_) async => _flac),
      _Resolver('high', '高品源', (_) async => _mp3_320),
    ], preferredQualityGrace: const Duration(milliseconds: 80));

    final play = await catalog.resolve(
      _track(),
      preference: AudioQualityPreference.standard,
    );
    expect(play.url.url, _mp3_320.url);
  });
}
