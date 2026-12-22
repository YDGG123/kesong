import '../models/quality_preference.dart';
import '../models/track.dart';
import 'aggregate_search.dart';
import 'community_resolvers.dart';
import 'lyric_fallback.dart';
import 'kesong_http.dart';
import 'source_models.dart';

/// 取流成功的结果：实际用的是哪个源/解析器，以及一路试过的步骤。
class ResolvedPlay {
  const ResolvedPlay({
    required this.url,
    required this.via,
    required this.trace,
    this.resolverName,
    this.actualQuality,
  });

  final PlayUrl url;
  final Track via;
  final String? resolverName;
  final List<String> trace;

  /// 插件/客户端如实回报的实际音质档位（如偏好无损但只拿到高品）。
  final String? actualQuality;
}

/// 三源统一目录：搜索聚合 + 取流换源 + 歌词兜底。
class MusicCatalog {
  MusicCatalog({
    required this.clients,
    this.resolvers = const <CommunityResolver>[],
    this.lyricFallback,
  });

  final Map<MusicSource, MusicSourceClient> clients;
  final List<CommunityResolver> resolvers;
  final LyricFallbackProvider? lyricFallback;

  Future<AggregateSearchResult> search(
    String keyword, {
    MusicSource? source,
    int page = 1,
    int pageSize = 20,
  }) {
    return searchAcrossSources(
      clients,
      keyword,
      only: source,
      page: page,
      pageSize: pageSize,
    );
  }

  /// 顺着「主源 → alts → 现场搜索其他源」依次试。
  Future<ResolvedPlay> resolve(
    Track track, {
    Set<MusicSource> skip = const <MusicSource>{},
    AudioQualityPreference preference = AudioQualityPreference.lossless,
  }) async {
    final tried = <MusicSource>{...skip};
    final trace = <String>[];
    final errors = <String>[];
    ResolvedPlay? partial;

    final first = await _tryChain(
      <Track>[track, ...track.alts],
      tried: tried,
      trace: trace,
      errors: errors,
      preference: preference,
    );
    if (first.full != null) return first.full!;
    partial = first.partial;

    // 单源搜索/旧会话里的歌没有 alts，失败后现场去其他源按歌名+歌手找同一首。
    final discoveries = await _discoverAlternatives(track, tried);
    if (discoveries.isNotEmpty) {
      final second = await _tryChain(
        discoveries,
        tried: tried,
        trace: trace,
        errors: errors,
        preference: preference,
      );
      if (second.full != null) return second.full!;
      partial ??= second.partial;
    }

    if (partial != null) return partial;
    final message = errors.isEmpty ? '所有音源都放不了' : errors.join('；');
    throw SourceException(message, trace: List<String>.unmodifiable(trace));
  }

  /// 歌词：先用主源（酷狗通常有 KRC 逐字），主源失败/为空再试实际出声的换源。
  Future<LyricFetch?> resolveLyric(Track track, {Track? via}) async {
    final attempts = <Track>[
      track,
      if (via != null && (via.source != track.source || via.ref != track.ref))
        via,
    ];
    final triedSources = <MusicSource>{};
    Object? firstError;
    var anyFetched = false;

    Future<LyricFetch?> tryLyric(Track target) async {
      final client = clients[target.source];
      if (client == null) return null;
      triedSources.add(target.source);
      try {
        final fetch = await client.lyric(target);
        anyFetched = true;
        if (fetch != null && fetch.raw.trim().isNotEmpty) return fetch;
      } catch (error) {
        firstError ??= error;
      }
      return null;
    }

    for (final target in attempts) {
      final fetch = await tryLyric(target);
      if (fetch != null) return fetch;
    }

    // 跨源找歌词：复用换源时同一套歌名/时长/歌手匹配规则。
    for (final source in clients.keys) {
      if (triedSources.contains(source)) continue;
      final client = clients[source];
      if (client == null) continue;
      Track? match;
      try {
        final result = await client.search(track.title, page: 1, pageSize: 10);
        for (final candidate in result.tracks) {
          if (_matches(track, candidate)) {
            match = candidate;
            break;
          }
        }
      } catch (_) {
        // 搜索失败不打断歌词兜底，继续试下一个源。
        continue;
      }
      if (match == null) continue;
      final fetch = await tryLyric(match);
      if (fetch != null) return fetch;
    }

    final fallback = lyricFallback;
    if (fallback != null) {
      try {
        final fetch = await fallback.fetch(track);
        if (fetch != null && fetch.raw.trim().isNotEmpty) return fetch;
      } catch (error) {
        firstError ??= error;
      }
    }

    final error = firstError;
    if (!anyFetched && error != null) {
      if (error is SourceException) throw error;
      throw SourceException(_message(error));
    }
    return null;
  }

  Future<_ChainOutcome> _tryChain(
    List<Track> chain, {
    required Set<MusicSource> tried,
    required List<String> trace,
    required List<String> errors,
    required AudioQualityPreference preference,
  }) async {
    ResolvedPlay? partial;
    for (final target in chain) {
      if (tried.contains(target.source)) continue;
      tried.add(target.source);
      final attempt = await _attemptTrack(target, preference);
      if (attempt.error != null) errors.add(attempt.error!);
      if (attempt.full != null) {
        final full = attempt.full!;
        trace.addAll(full.trace);
        return _ChainOutcome(
          full: ResolvedPlay(
            url: full.url,
            via: full.via,
            resolverName: full.resolverName,
            actualQuality: full.actualQuality,
            trace: List<String>.unmodifiable(trace),
          ),
        );
      }
      trace.addAll(attempt.trace);
      partial ??= attempt.partial;
    }
    return _ChainOutcome(partial: partial);
  }

  Future<_TrackAttempt> _attemptTrack(
    Track target,
    AudioQualityPreference preference,
  ) async {
    final label = target.source.label;
    final client = clients[target.source];
    if (client == null) {
      return _TrackAttempt(error: '还没有接入$label');
    }
    final trace = <String>[];
    final errors = <String>[];
    PlayUrl? partial;
    String? partialResolver;

    try {
      final url = client is QualityAwareSourceClient
          ? await (client as QualityAwareSourceClient).resolveWithQuality(
              target,
              preference,
            )
          : await client.resolve(target);
      final clientTrace = client.resolveTrace;
      if (clientTrace.isNotEmpty) trace.addAll(clientTrace);
      if (!url.partial) {
        return _TrackAttempt(
          full: ResolvedPlay(
            url: url,
            via: target,
            trace: List<String>.unmodifiable(trace),
          ),
          trace: const <String>[],
        );
      }
      partial = url;
      trace.add('$label官方：只给到试听片段');
    } catch (error) {
      errors.add(_message(error));
      final clientTrace = client.resolveTrace;
      trace.addAll(
        clientTrace.isEmpty
            ? <String>['$label官方：${_message(error)}']
            : clientTrace,
      );
    }

    for (final resolver in resolvers) {
      final accepts = resolver is OpenCommunityResolver
          ? (resolver as OpenCommunityResolver).accepts(target.source)
          : resolver.supports.contains(target.source);
      if (!accepts) continue;
      try {
        final url = resolver is QualityAwareResolver
            ? await (resolver as QualityAwareResolver).resolveWithQuality(
                target,
                preference,
              )
            : await resolver.resolve(target);
        if (!url.partial) {
          trace.add('${resolver.name}解析：成功');
          return _TrackAttempt(
            full: ResolvedPlay(
              url: url,
              via: target,
              resolverName: resolver.name,
              trace: List<String>.unmodifiable(trace),
            ),
            trace: const <String>[],
          );
        }
        partial ??= url;
        partialResolver ??= resolver.name;
        trace.add('${resolver.name}解析：只给到试听片段');
      } catch (error) {
        trace.add('${resolver.name}解析：${_message(error)}');
      }
    }

    if (partial != null) {
      return _TrackAttempt(
        partial: ResolvedPlay(
          url: partial,
          via: target,
          resolverName: partialResolver,
          trace: List<String>.unmodifiable(trace),
        ),
      );
    }
    return _TrackAttempt(
      error: errors.isEmpty ? '$label放不了' : errors.join('；'),
      trace: trace,
    );
  }

  Future<List<Track>> _discoverAlternatives(
    Track track,
    Set<MusicSource> tried,
  ) async {
    final result = <Track>[];
    for (final source in clients.keys) {
      if (source == track.source || tried.contains(source)) continue;
      final client = clients[source];
      if (client == null) continue;
      try {
        final search = await client.search(track.title, page: 1, pageSize: 10);
        Track? match;
        for (final candidate in search.tracks) {
          if (_matches(track, candidate)) {
            match = candidate.copyWith(alts: const <Track>[]);
            break;
          }
        }
        if (match != null) result.add(match);
      } catch (_) {
        // 换源时的现场搜索失败不打断主错误，继续试下一个源。
      }
    }
    return result;
  }

  static bool _matches(Track a, Track b) {
    if (normalizeKeyPart(a.title) != normalizeKeyPart(b.title)) return false;
    if (a.duration != null &&
        b.duration != null &&
        a.duration! > 0 &&
        b.duration! > 0) {
      if ((a.duration! - b.duration!).abs() > 8) return false;
    }
    final artistA = normalizeKeyPart(a.artist);
    final artistB = normalizeKeyPart(b.artist);
    return artistA == artistB ||
        artistA.contains(artistB) ||
        artistB.contains(artistA);
  }

  static String _message(Object error) {
    if (error is SourceException) return error.message;
    if (error is KesongHttpException) return error.message;
    return '$error';
  }
}

class _ChainOutcome {
  const _ChainOutcome({this.full, this.partial});

  final ResolvedPlay? full;
  final ResolvedPlay? partial;
}

class _TrackAttempt {
  const _TrackAttempt({
    this.full,
    this.partial,
    this.error,
    this.trace = const <String>[],
  });

  final ResolvedPlay? full;
  final ResolvedPlay? partial;
  final String? error;
  final List<String> trace;
}
