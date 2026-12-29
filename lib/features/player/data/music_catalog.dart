import 'dart:async';

import '../../../core/diagnostics/kesong_log.dart';
import '../models/quality_preference.dart';
import '../models/search_playlist.dart';
import '../models/track.dart';
import 'aggregate_search.dart';
import 'community_resolvers.dart';
import 'line_candidate_matcher.dart';
import 'lyric_fallback.dart';
import 'kesong_http.dart';
import 'platform_adapters.dart';
import 'resolver_health.dart';
import 'source_models.dart';

/// 取流成功的结果：实际用的是哪个源/解析器，以及一路试过的步骤。
class ResolvedPlay {
  const ResolvedPlay({
    required this.url,
    required this.via,
    required this.trace,
    this.resolverName,
    this.actualQuality,
    this.originSource,
    this.lineSource,
    this.lineLabel,
  });

  final PlayUrl url;
  final Track via;
  final String? resolverName;
  final List<String> trace;

  /// 插件/客户端如实回报的实际音质档位（如偏好无损但只拿到高品）。
  final String? actualQuality;

  /// 队列里原曲的来源；为空时回退 [via] 的来源，兼容旧调用。
  final MusicSource? originSource;

  /// 实际出声的线路平台（跨平台补源/插件自搜可能与原曲平台不同）；
  /// 为空时回退 [PlayUrl.lineSource] 或 [via] 的来源。
  final MusicSource? lineSource;

  /// 实际线路的展示文案（如「酷狗线路」），可空。
  final String? lineLabel;

  MusicSource get effectiveOriginSource => originSource ?? via.source;

  MusicSource get effectiveLineSource =>
      lineSource ?? url.lineSource ?? via.source;

  ResolvedPlay copyWith({
    PlayUrl? url,
    Track? via,
    String? resolverName,
    String? actualQuality,
    List<String>? trace,
    MusicSource? originSource,
    MusicSource? lineSource,
    String? lineLabel,
  }) {
    return ResolvedPlay(
      url: url ?? this.url,
      via: via ?? this.via,
      resolverName: resolverName ?? this.resolverName,
      actualQuality: actualQuality ?? this.actualQuality,
      trace: trace ?? this.trace,
      originSource: originSource ?? this.originSource,
      lineSource: lineSource ?? this.lineSource,
      lineLabel: lineLabel ?? this.lineLabel,
    );
  }
}

/// 三源统一目录：搜索聚合 + 取流换源 + 歌词兜底。
class MusicCatalog {
  MusicCatalog({
    required this.clients,
    this.resolvers = const <CommunityResolver>[],
    this.lyricFallback,
    this.raceTimeout = const Duration(seconds: 18),
    this.highFallbackGrace = const Duration(seconds: 7),
    this.lowFallbackGrace = const Duration(seconds: 6),
    this.preferredQualityGrace = const Duration(milliseconds: 800),
    this.losslessFirstWindow = const Duration(milliseconds: 2000),
    this.resolverWaveSize = 2,
    this.resolverWaveDelay = const Duration(milliseconds: 1500),
    this.enableCrossPlatform = true,
    this.crossPlatformTimeout = const Duration(seconds: 8),
    this.crossPlatformMaxPlatforms = 2,
    this.crossPlatformMatcher = const CrossPlatformMatchMatcher(),
    ResolverHealthTracker? resolverHealth,
  }) : resolverHealth = resolverHealth ?? ResolverHealthTracker();

  final Map<MusicSource, MusicSourceClient> clients;
  final List<CommunityResolver> resolvers;
  final LyricFallbackProvider? lyricFallback;

  /// 多路并发补源的总预算；与洛雪脚本内部 14 秒降级预算对齐，超时后取已拿到的最好结果。
  final Duration raceTimeout;

  /// 无损偏好首轮竞速里，出现 ≥320K 的完整流后最多再等多久的无损窗口（默认 7 秒）。
  /// 到点仍无无损但已有验证过的高品完整流时提前开播，随后交给后台补无损；传 null 关闭。
  final Duration? highFallbackGrace;

  /// 竞速中先拿到比用户偏好更高的完整流时，最多再等多久偏好档位的候选（默认 800ms）。
  /// 等不到就用已拿到的最好结果开播，避免因为一直等偏好档位拖慢起播；传 Duration.zero 可立即开播。
  final Duration preferredQualityGrace;

  /// 降级兜底宽限：偏好无损/高品，但首轮只有低于偏好档位的完整流（如偏好无损却只拿到
  final Duration? lowFallbackGrace;

  /// 无损偏好起播时的「跨源无损优先窗口」：同源链与跨源酷狗无损快探并行，
  /// 窗口内谁先出真无损直接用谁开播；窗口到点仍无无损则用已拿到的最佳完整流（如 320K）稳播。
  /// 播放中不再做后台补无损换流，因此起播这一次选对源至关重要。传 Duration.zero 可关闭。
  final Duration losslessFirstWindow;

  /// 首轮最多同时启动的脚本解析器数量（官方源不占名额）。
  final int resolverWaveSize;

  /// 首轮未达标时，补发其余脚本前的等待时间；首轮全部提前失败会立即补发。
  final Duration resolverWaveDelay;

  /// 记录各脚本近况：失败后短暂降权，冷却结束后恢复优先级排序。
  final ResolverHealthTracker resolverHealth;

  /// 跨平台补源阶段开关（放在同源失败后、现有官方兜底前）。
  final bool enableCrossPlatform;

  /// 跨平台补源独立超时预算；到点即取消/忽略剩余线路，回到原回退链路。
  final Duration crossPlatformTimeout;

  /// 单次解析最多尝试的目标平台数；每个目标平台最多 1 个候选。
  final int crossPlatformMaxPlatforms;

  /// 高置信候选匹配器（歌名 + 歌手 + 时长 + 版本噪声校验）。
  final CrossPlatformMatchMatcher crossPlatformMatcher;

  bool _crossPlatformCancelled = false;
  List<CommunityResolver> _activeCrossResolvers = const <CommunityResolver>[];

  /// 切歌/取消加载时由播放控制器调用：取消当前跨平台线路请求并让阶段尽快结束。
  void cancelPendingCrossPlatform() {
    _crossPlatformCancelled = true;
    final active = _activeCrossResolvers;
    _activeCrossResolvers = const <CommunityResolver>[];
    for (final resolver in active) {
      if (resolver is CancellableResolver) {
        try {
          (resolver as CancellableResolver).cancelPending();
        } catch (_) {}
      }
    }
  }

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

  Future<AggregatePlaylistSearchResult> searchPlaylists(
    String keyword, {
    MusicSource? source,
    int page = 1,
    int pageSize = 20,
  }) {
    return searchPlaylistsAcrossSources(
      clients,
      keyword,
      only: source,
      page: page,
      pageSize: pageSize,
    );
  }

  /// 读取搜索结果里公开歌单的曲目：显式走该歌单所属来源的插件账号，
  /// 不依赖当前 active account，也不复用账号资料库的 `library@1`。
  Future<SearchResult> getPublicPlaylistTracks(
    SearchPlaylist playlist, {
    int page = 1,
    int pageSize = 200,
  }) {
    final client = clients[playlist.source];
    if (client == null) {
      throw SourceException('${playlist.source.label} 没有可用的音源');
    }
    if (client is! PlaylistSourceClient) {
      throw SourceException(
        '${client.source.label} 暂不支持打开公开歌单',
        code: kSourceErrorUnsupported,
      );
    }
    return (client as PlaylistSourceClient).getPublicPlaylistTracks(
      playlist,
      page: page,
      pageSize: pageSize,
    );
  }

  /// 顺着「主源 → alts → 现场搜索其他源」依次试：
  Future<ResolvedPlay> resolve(
    Track track, {
    Set<MusicSource> skip = const <MusicSource>{},
    AudioQualityPreference preference = AudioQualityPreference.lossless,
    bool Function(MusicSource source)? preferOfficialFor,
    void Function(MusicSource source)? onPreferredOfficialFailed,
    String? attemptId,
    bool enableCrossSourceLossless = false,
    Duration? fallbackGraceOverride,
    void Function(ResolvedPlay play)? onOfficialFallback,
  }) async {
    final log = KesongLog.instance;
    final stopwatch = Stopwatch()..start();
    log.info(
      'resolve',
      'resolve.start',
      message: '${track.title} · ${track.artist}',
      fields: <String, Object?>{
        'source': track.source.id,
        'ref': track.ref,
        'title': track.title,
        'artist': track.artist,
        'preference': preference.name,
        'alts': track.alts.length,
        'resolvers': resolvers.length,
        'skip': skip.map((source) => source.id).toList(growable: false),
      },
      attemptId: attemptId,
    );
    final tried = <MusicSource>{...skip};
    final trace = <String>[];
    final errors = <String>[];
    ResolvedPlay? partial;

    if (preference == AudioQualityPreference.lossless &&
        enableCrossSourceLossless &&
        clients[MusicSource.kugou] != null &&
        losslessFirstWindow > Duration.zero &&
        fallbackGraceOverride == null) {
      final fast = await _resolveLosslessFirst(
        track,
        initialTried: tried,
        errors: errors,
        preferOfficialFor: preferOfficialFor,
        onPreferredOfficialFailed: onPreferredOfficialFailed,
        attemptId: attemptId,
        onOfficialFallback: onOfficialFallback,
      );
      tried.addAll(fast.triedSources);
      trace.addAll(fast.trace);
      if (fast.full != null) {
        final tagged = _withLineInfo(fast.full!, track);
        _logResolveSuccess(
          log,
          stopwatch,
          tagged,
          track,
          preference,
          attemptId,
        );
        return tagged;
      }
      partial ??= fast.partial;
    }

    final first = await _tryChain(
      <Track>[track, ...track.alts],
      tried: tried,
      trace: trace,
      errors: errors,
      preference: preference,
      preferOfficialFor: preferOfficialFor,
      onPreferredOfficialFailed: onPreferredOfficialFailed,
      attemptId: attemptId,
      onOfficialFallback: onOfficialFallback,
      // 酷狗会员有效时参与跨源首发：QQ/网易云歌曲直接拿酷狗 VIP 官方线路竞速。
      // 无损偏好走上面的跨源无损窗口；后台缓存升级（带宽限覆盖）则统一走竞速并包含酷狗线路。
      crossSourceVipLine:
          enableCrossSourceLossless &&
          (preference != AudioQualityPreference.lossless ||
              fallbackGraceOverride != null) &&
          track.source != MusicSource.kugou &&
          clients[MusicSource.kugou] != null,
      fallbackGraceOverride: fallbackGraceOverride,
    );
    if (first.full != null) {
      final tagged = _withLineInfo(first.full!, track);
      _logResolveSuccess(log, stopwatch, tagged, track, preference, attemptId);
      return tagged;
    }
    partial = first.partial;

    // 同源链与 alts 官方换源都失败后，进入跨平台补源阶段：
    // 只用插件/LX 解析器作为线路提供者，保留原曲身份，失败再回到原官方兜底链路。
    if (enableCrossPlatform) {
      final cross = await _resolveCrossPlatform(
        track,
        preference,
        trace: trace,
        attemptId: attemptId,
      );
      if (cross != null) {
        _logResolveSuccess(log, stopwatch, cross, track, preference, attemptId);
        return cross;
      }
    }

    // 单源搜索/旧会话里的歌没有 alts，失败后现场去其他源按歌名+歌手找同一首。
    final discoveries = await _discoverAlternatives(
      track,
      tried,
      attemptId: attemptId,
    );
    if (discoveries.isNotEmpty) {
      log.info(
        'resolve',
        'resolve.alternatives',
        message: '现场找到 ${discoveries.length} 个其他来源的同曲',
        fields: <String, Object?>{
          'count': discoveries.length,
          'sources': discoveries
              .map((item) => item.source.id)
              .toList(growable: false),
        },
        attemptId: attemptId,
      );
      final second = await _tryChain(
        discoveries,
        tried: tried,
        trace: trace,
        errors: errors,
        preference: preference,
        preferOfficialFor: preferOfficialFor,
        onPreferredOfficialFailed: onPreferredOfficialFailed,
        attemptId: attemptId,
        onOfficialFallback: onOfficialFallback,
      );
      if (second.full != null) {
        final tagged = _withLineInfo(second.full!, track);
        _logResolveSuccess(
          log,
          stopwatch,
          tagged,
          track,
          preference,
          attemptId,
        );
        return tagged;
      }
      partial ??= second.partial;
    }

    if (partial != null) {
      log.warn(
        'resolve',
        'resolve.partial',
        message: '只拿到试听片段',
        fields: <String, Object?>{
          'via': partial.via.source.id,
          'resolver': partial.resolverName ?? 'official',
          'bitrate': partial.url.bitrate,
          'elapsedMs': stopwatch.elapsedMilliseconds,
        },
        attemptId: attemptId,
      );
      return _withLineInfo(partial, track);
    }
    final message = errors.isEmpty ? '所有音源都放不了' : errors.toSet().join('；');
    log.error(
      'resolve',
      'resolve.failed',
      message: message,
      fields: <String, Object?>{
        'source': track.source.id,
        'ref': track.ref,
        'title': track.title,
        'artist': track.artist,
        'preference': preference.name,
        'elapsedMs': stopwatch.elapsedMilliseconds,
        'errors': errors,
        'trace': trace,
      },
      attemptId: attemptId,
    );
    throw SourceException(message, trace: List<String>.unmodifiable(trace));
  }

  /// 歌词：先用主源（酷狗通常有 KRC 逐字），主源失败/为空再试实际出声的换源；
  /// 还是没有就去其他源按歌名+歌手找同一首取歌词，避免某一个源歌词接口抽风就没歌词。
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

  /// 方案 B 起播无损优先：同源链与跨源酷狗无损快探并行一个短窗口。
  /// 任一真无损到手立即交付；窗口结束都没有无损，则交付窗口内已出的最高码率完整流稳播。
  Future<_LosslessFirstOutcome> _resolveLosslessFirst(
    Track track, {
    required Set<MusicSource> initialTried,
    required List<String> errors,
    bool Function(MusicSource source)? preferOfficialFor,
    void Function(MusicSource source)? onPreferredOfficialFailed,
    String? attemptId,
    void Function(ResolvedPlay play)? onOfficialFallback,
  }) async {
    final sw = Stopwatch()..start();
    final window = losslessFirstWindow;
    final completer = Completer<_LosslessFirstOutcome>();
    final triedSources = <MusicSource>{...initialTried};
    final trace = <String>[];
    final completedFulls = <ResolvedPlay>[];
    final partials = <ResolvedPlay>[];
    var sameDone = false;
    var kugouDone = false;
    var kugouSearchCount = 0;
    Timer? windowTimer;

    bool isLossless(ResolvedPlay item) =>
        !item.url.partial &&
        qualityRankForBitrate(item.url.bitrate, format: item.url.format) >=
            AudioQualityPreference.lossless.expectedRank;

    void finishWithBest(String reason) {
      if (completer.isCompleted) return;
      ResolvedPlay? best;
      for (final candidate in completedFulls) {
        final rank = qualityRankForBitrate(
          candidate.url.bitrate,
          format: candidate.url.format,
        );
        final bestRank = best == null
            ? -1
            : qualityRankForBitrate(best.url.bitrate, format: best.url.format);
        if (best == null ||
            rank > bestRank ||
            (rank == bestRank &&
                (candidate.url.bitrate ?? 0) > (best.url.bitrate ?? 0))) {
          best = candidate;
        }
      }
      best ??= partials.isEmpty ? null : partials.first;
      final localBest = best;
      if (localBest != null && isLossless(localBest)) {
        trace.addAll(localBest.trace);
      }
      KesongLog.instance.info(
        'resolve',
        'resolve.lossless_first',
        message: localBest == null
            ? '无损首发窗口内无完整流，继续走其他源兜底'
            : isLossless(localBest)
            ? '起播直接命中无损，整首不再换流'
            : '无损首发窗口内未出无损，采用最佳已出码率稳播到底',
        fields: <String, Object?>{
          'reason': reason,
          'bitrate': localBest?.url.bitrate,
          'format': localBest?.url.format,
          'isLossless': localBest != null && isLossless(localBest),
          'viaSource': localBest?.via.source.id,
          'kugouSearch': kugouSearchCount,
          'elapsedMs': sw.elapsedMilliseconds,
        },
        attemptId: attemptId,
      );
      windowTimer?.cancel();
      completer.complete(
        _LosslessFirstOutcome(
          full: localBest,
          partial: partials.isEmpty ? null : partials.first,
          trace: List<String>.unmodifiable(trace),
          triedSources: Set<MusicSource>.unmodifiable(triedSources),
        ),
      );
    }

    void maybeFinishIfAllDone() {
      if (sameDone && kugouDone) finishWithBest('both_done');
    }

    // 1) 同源链：保留原有同源竞速与会员官方优先逻辑，最长受窗口超时约束。
    final sameFuture =
        _tryChain(
              <Track>[track, ...track.alts],
              tried: triedSources,
              trace: trace,
              errors: errors,
              preference: AudioQualityPreference.lossless,
              preferOfficialFor: preferOfficialFor,
              onPreferredOfficialFailed: onPreferredOfficialFailed,
              attemptId: attemptId,
              onOfficialFallback: onOfficialFallback,
            )
            .then((outcome) {
              if (outcome.full != null && !outcome.full!.url.partial) {
                completedFulls.add(outcome.full!);
              }
              if (outcome.partial != null) partials.add(outcome.partial!);
              sameDone = true;
              if (outcome.full != null && isLossless(outcome.full!)) {
                finishWithBest('same_source_lossless');
                return;
              }
              maybeFinishIfAllDone();
            })
            .catchError((Object e) {
              errors.add('$e');
              sameDone = true;
              maybeFinishIfAllDone();
            });

    // 2) 跨源酷狗快探：复用已验证的后台补源路径（搜酷狗 + 酷狗官方及高权重补源最多 2 个）。
    final kugouClient = clients[MusicSource.kugou]!;
    final kugouFuture = (() async {
      try {
        if (track.source != MusicSource.kugou) {
          final searchBudgetMs = (window.inMilliseconds * 0.55).round().clamp(
            400,
            1500,
          );
          final search = await kugouClient
              .search(track.title, page: 1, pageSize: 10)
              .timeout(Duration(milliseconds: searchBudgetMs));
          kugouSearchCount = search.tracks.length;
          Track? match;
          for (final candidate in search.tracks) {
            if (_matches(track, candidate)) {
              match = candidate.copyWith(alts: const <Track>[]);
              break;
            }
          }
          if (match != null) {
            final remainingMs = window.inMilliseconds - sw.elapsedMilliseconds;
            if (remainingMs > 120) {
              final attempt = await _attemptTrack(
                match,
                AudioQualityPreference.lossless,
                preferOfficial: false,
                maxResolvers: 2,
                raceTimeoutOverride: raceTimeout,
                attemptId: attemptId,
                onOfficialFallback: onOfficialFallback,
              );
              if (attempt.full != null) {
                completedFulls.add(attempt.full!);
              }
              if (attempt.partial != null) partials.add(attempt.partial!);
              kugouDone = true;
              if (attempt.full != null && isLossless(attempt.full!)) {
                finishWithBest('kugou_cross_lossless');
                return;
              }
            } else {
              kugouDone = true;
            }
          } else {
            kugouDone = true;
          }
        } else {
          kugouDone = true;
        }
      } catch (e) {
        errors.add('酷狗跨源快探失败：$e');
        kugouDone = true;
      }
      maybeFinishIfAllDone();
    })();

    windowTimer = Timer(window, () {
      if (completer.isCompleted) return;
      if (completedFulls.isNotEmpty || partials.isNotEmpty) {
        finishWithBest('window_timeout');
        return;
      }
      // 窗口内连完整流/片段都还没出来（如慢网）：不放弃同源链，继续等其最终结果兜底。
      () async {
        try {
          await Future.wait<void>(<Future<void>>[sameFuture, kugouFuture])
              .timeout(const Duration(seconds: 6));
        } catch (_) {}
        finishWithBest('late_chain_done');
      }();
    });
    return completer.future;
  }

  ResolvedPlay _withLineInfo(ResolvedPlay play, Track origin) {
    final lineSource =
        play.lineSource ?? play.url.lineSource ?? play.via.source;
    final originSource = play.originSource ?? origin.source;
    final lineLabel =
        play.lineLabel ??
        play.url.lineLabel ??
        (lineSource == originSource
            ? null
            : platformAdapters.adapterFor(lineSource).lineLabel);
    return ResolvedPlay(
      url: play.url,
      via: play.via,
      resolverName: play.resolverName,
      actualQuality: play.actualQuality,
      trace: play.trace,
      originSource: originSource,
      lineSource: lineSource,
      lineLabel: lineLabel,
    );
  }

  Track _publicCandidateTrack(Track source) {
    return Track(
      id: source.id,
      source: source.source,
      title: source.title,
      artist: source.artist,
      ref: source.ref,
      album: source.album,
      cover: source.cover,
      duration: source.duration,
      quality: source.quality,
      vip: source.vip,
      data: const <String, dynamic>{},
    );
  }

  List<CommunityResolver> _lineResolversFor(
    MusicSource target, {
    List<String>? skippedCooling,
  }) {
    final matchedIndices = <int>[];
    for (var i = 0; i < resolvers.length; i++) {
      final resolver = resolvers[i];
      if (resolver is! CrossPlatformLineResolver) continue;
      final accepts = resolver is OpenCommunityResolver
          ? (resolver as OpenCommunityResolver).accepts(target)
          : resolver.supports.contains(target);
      if (!accepts) continue;
      final cooling = switch (resolver) {
        UpstreamCooldownAwareResolver aware => aware.isUpstreamCoolingDown,
        _ => false,
      };
      if (cooling) {
        skippedCooling?.add(resolver.name);
        continue;
      }
      matchedIndices.add(i);
    }
    matchedIndices.sort(
      (a, b) => _compareResolverOrder(resolvers[a], a, resolvers[b], b),
    );
    return <CommunityResolver>[for (final i in matchedIndices) resolvers[i]];
  }

  /// 同源链失败后的跨平台补源阶段。
  Future<ResolvedPlay?> _resolveCrossPlatform(
    Track origin,
    AudioQualityPreference preference, {
    required List<String> trace,
    String? attemptId,
  }) async {
    if (crossPlatformTimeout <= Duration.zero ||
        crossPlatformMaxPlatforms <= 0) {
      return null;
    }
    _crossPlatformCancelled = false;
    _activeCrossResolvers = const <CommunityResolver>[];
    final log = KesongLog.instance;
    final stopwatch = Stopwatch()..start();
    final originSource = origin.source;
    final skippedCooling = <String>[];
    final candidateSources = <MusicSource, String>{};
    final candidates = <MusicSource, Track>{};

    List<CommunityResolver> providersFor(MusicSource target) =>
        _lineResolversFor(target, skippedCooling: skippedCooling);

    log.info(
      'resolve',
      'resolve.cross_platform.start',
      message: '跨平台补源开始',
      fields: <String, Object?>{
        'origin': originSource.id,
        'timeoutMs': crossPlatformTimeout.inMilliseconds,
        'maxPlatforms': crossPlatformMaxPlatforms,
        'lineProviders': <String>[
          for (final resolver in resolvers)
            if (resolver is CrossPlatformLineResolver) resolver.name,
        ],
      },
      attemptId: attemptId,
    );

    // 1) 优先用原曲 alts（同名同歌手的跨源候选），零搜索请求。
    for (final alt in origin.alts) {
      if (candidates.length >= crossPlatformMaxPlatforms) break;
      if (alt.source == originSource || candidates.containsKey(alt.source)) {
        continue;
      }
      if (providersFor(alt.source).isEmpty) continue;
      if (!crossPlatformMatcher.isHighConfidenceMatch(origin, alt)) {
        log.info(
          'resolve',
          'resolve.cross_platform.candidate_rejected',
          message: '跨平台候选匹配置信度不足，跳过',
          fields: <String, Object?>{
            'origin': originSource.id,
            'target': alt.source.id,
            'from': 'alts',
          },
          attemptId: attemptId,
        );
        continue;
      }
      candidates[alt.source] = _publicCandidateTrack(alt);
      candidateSources[alt.source] = 'alts';
    }

    // 2) alts 没有可用候选时，按需搜索具备搜索能力的已启用平台。
    if (candidates.isEmpty &&
        !_crossPlatformCancelled &&
        stopwatch.elapsed < crossPlatformTimeout) {
      final searchTargets = <MusicSource>[];
      for (final source in clients.keys) {
        if (source == originSource || candidates.containsKey(source)) {
          continue;
        }
        if (providersFor(source).isEmpty) continue;
        searchTargets.add(source);
        if (searchTargets.length >= crossPlatformMaxPlatforms) break;
      }
      if (searchTargets.isNotEmpty && !_crossPlatformCancelled) {
        final searchBudget = crossPlatformTimeout - stopwatch.elapsed;
        log.info(
          'resolve',
          'resolve.cross_platform.search',
          message: 'alts 无可用候选，按需搜索目标平台',
          fields: <String, Object?>{
            'origin': originSource.id,
            'targets': searchTargets.map((source) => source.id).toList(),
          },
          attemptId: attemptId,
        );
        final futures = <Future<MapEntry<MusicSource, Track?>?>>[];
        for (final target in searchTargets) {
          futures.add(() async {
            if (searchBudget <= Duration.zero) return null;
            final client = clients[target];
            if (client == null) return null;
            try {
              final result = await client
                  .search(origin.title, page: 1, pageSize: 10)
                  .timeout(searchBudget);
              for (final track in result.tracks) {
                if (track.source != target) continue;
                if (!crossPlatformMatcher.isHighConfidenceMatch(
                  origin,
                  track,
                )) {
                  continue;
                }
                return MapEntry<MusicSource, Track?>(
                  target,
                  _publicCandidateTrack(track),
                );
              }
            } catch (_) {
              // 搜索失败/超时不影响其他目标平台与原回退链路。
            }
            return null;
          }());
        }
        final searched = await Future.wait(futures);
        for (final entry in searched) {
          if (entry == null || entry.value == null || _crossPlatformCancelled) {
            continue;
          }
          if (candidates.length >= crossPlatformMaxPlatforms) break;
          if (candidates.containsKey(entry.key)) continue;
          if (providersFor(entry.key).isEmpty) continue;
          candidates[entry.key] = entry.value!;
          candidateSources[entry.key] = 'search';
        }
      }
    }

    if (skippedCooling.isNotEmpty) {
      log.info(
        'resolve',
        'resolve.cross_platform.cooling_skip',
        message: '跨平台补源跳过冷却中的线路：${skippedCooling.toSet().join('、')}',
        fields: <String, Object?>{
          'origin': originSource.id,
          'skipped': skippedCooling.toSet().toList(growable: false),
        },
        attemptId: attemptId,
      );
    }

    log.info(
      'resolve',
      'resolve.cross_platform.candidates',
      message: candidates.isEmpty
          ? '跨平台补源没有可用候选'
          : '跨平台候选：${candidates.keys.map((s) => s.id).join('、')}',
      fields: <String, Object?>{
        'origin': originSource.id,
        'count': candidates.length,
        'targets': <Map<String, Object?>>[
          for (final entry in candidates.entries)
            <String, Object?>{
              'source': entry.key.id,
              'from': candidateSources[entry.key] ?? 'unknown',
            },
        ],
      },
      attemptId: attemptId,
    );

    // 3) 逐个目标平台尝试插件/LX 线路；每平台最多 1 个候选、最多 2 个平台。
    for (final entry in candidates.entries) {
      if (_crossPlatformCancelled) break;
      final targetSource = entry.key;
      final candidate = entry.value;
      final remaining = crossPlatformTimeout - stopwatch.elapsed;
      if (remaining <= const Duration(milliseconds: 80)) {
        log.info(
          'resolve',
          'resolve.cross_platform.timeout',
          message: '跨平台补源预算已用完',
          fields: <String, Object?>{
            'origin': originSource.id,
            'target': targetSource.id,
            'elapsedMs': stopwatch.elapsedMilliseconds,
          },
          attemptId: attemptId,
        );
        break;
      }
      final providers = providersFor(targetSource);
      if (providers.isEmpty) continue;
      final attemptStart = stopwatch.elapsedMilliseconds;
      _activeCrossResolvers = providers;
      final attempt = await _attemptTrack(
        candidate,
        preference,
        preferOfficial: false,
        attemptId: attemptId,
        raceTimeoutOverride: remaining,
        includeOfficial: false,
        lineProvidersOnly: true,
      );
      _activeCrossResolvers = const <CommunityResolver>[];
      final adapter = platformAdapters.adapterFor(targetSource);
      if (attempt.full != null && !attempt.full!.url.partial) {
        if (_crossPlatformCancelled) return null;
        final full = attempt.full!;
        final lineSource = full.effectiveLineSource;
        final lineAdapter = platformAdapters.adapterFor(lineSource);
        final lineLabel =
            full.lineLabel ??
            full.url.lineLabel ??
            (lineSource == originSource ? null : lineAdapter.lineLabel);
        trace.addAll(full.trace);
        final resolved = ResolvedPlay(
          url: full.url,
          via: candidate,
          resolverName: full.resolverName,
          actualQuality: full.actualQuality,
          trace: List<String>.unmodifiable(trace),
          originSource: originSource,
          lineSource: lineSource,
          lineLabel: lineLabel,
        );
        log.info(
          'resolve',
          'resolve.cross_platform.success',
          message: '跨平台线路成功：${originSource.label} → ${lineAdapter.displayName}',
          fields: <String, Object?>{
            'origin': originSource.id,
            'target': targetSource.id,
            'provider': full.resolverName ?? 'line',
            'lineSource': lineSource.id,
            'bitrate': full.url.bitrate,
            'format': full.url.format,
            'from': candidateSources[targetSource] ?? 'unknown',
            'elapsedMs': stopwatch.elapsedMilliseconds,
          },
          attemptId: attemptId,
        );
        return resolved;
      }
      final reason =
          attempt.error ?? (attempt.partial != null ? '只给到试听片段' : '未能取流');
      trace.add('跨平台${adapter.displayName}：$reason');
      log.info(
        'resolve',
        'resolve.cross_platform.fail',
        message: '跨平台线路失败：${adapter.displayName} · $reason',
        fields: <String, Object?>{
          'origin': originSource.id,
          'target': targetSource.id,
          'providers': providers.map((resolver) => resolver.name).toList(),
          'reason': reason,
          'elapsedMs': stopwatch.elapsedMilliseconds - attemptStart,
        },
        attemptId: attemptId,
      );
    }

    // 4) 插件内部自搜（模式 B）：声明自搜能力的插件接收原曲 DTO +
    //    可选公开候选（不含 data），返回可用 viaSource/viaLabel 标明实际线路。
    if (!_crossPlatformCancelled) {
      final selfResolvers = <CommunityResolver>[];
      final selfIndices = <int>[];
      for (var i = 0; i < resolvers.length; i++) {
        final resolver = resolvers[i];
        if (resolver is! CrossPlatformSelfResolver) continue;
        if (!(resolver as CrossPlatformSelfResolver).supportsSelfCrossSearch) {
          continue;
        }
        final accepts = resolver is OpenCommunityResolver
            ? (resolver as OpenCommunityResolver).accepts(originSource)
            : resolver.supports.contains(originSource);
        if (!accepts) continue;
        final cooling = switch (resolver) {
          UpstreamCooldownAwareResolver aware => aware.isUpstreamCoolingDown,
          _ => false,
        };
        if (cooling) continue;
        selfIndices.add(i);
      }
      selfIndices.sort(
        (a, b) => _compareResolverOrder(resolvers[a], a, resolvers[b], b),
      );
      for (final index in selfIndices) {
        selfResolvers.add(resolvers[index]);
        if (selfResolvers.length >= 2) break;
      }
      final publicCandidates = <Track>[];
      final seen = <String>{};
      for (final item in <Track>[
        ...candidates.values,
        ...origin.alts.where(
          (alt) =>
              alt.source != originSource &&
              crossPlatformMatcher.isHighConfidenceMatch(origin, alt),
        ),
      ]) {
        if (publicCandidates.length >= 3) break;
        final key = '${item.source.id}:${item.ref}';
        if (!seen.add(key)) continue;
        publicCandidates.add(_publicCandidateTrack(item));
      }
      for (final resolver in selfResolvers) {
        if (_crossPlatformCancelled) break;
        final remaining = crossPlatformTimeout - stopwatch.elapsed;
        if (remaining <= const Duration(milliseconds: 80)) break;
        final self = resolver as CrossPlatformSelfResolver;
        final startMs = stopwatch.elapsedMilliseconds;
        _activeCrossResolvers = <CommunityResolver>[resolver];
        try {
          final url = await self
              .resolveWithCrossCandidates(origin, publicCandidates)
              .timeout(remaining);
          if (_crossPlatformCancelled) {
            log.info(
              'resolve',
              'resolve.cross_platform.self_search',
              message: '插件自搜在切歌/取消后返回，已忽略',
              fields: <String, Object?>{
                'origin': originSource.id,
                'provider': resolver.name,
                'status': 'cancelled',
              },
              attemptId: attemptId,
            );
            return null;
          }
          if (!url.partial) {
            final lineSource = url.lineSource ?? originSource;
            final lineLabel =
                url.lineLabel ??
                (lineSource == originSource
                    ? null
                    : platformAdapters.adapterFor(lineSource).lineLabel);
            log.info(
              'resolve',
              'resolve.cross_platform.self_search',
              message: '插件自搜成功：${resolver.name}',
              fields: <String, Object?>{
                'origin': originSource.id,
                'provider': resolver.name,
                'status': 'ok',
                'lineSource': lineSource.id,
                'elapsedMs': stopwatch.elapsedMilliseconds - startMs,
              },
              attemptId: attemptId,
            );
            return ResolvedPlay(
              url: url,
              via: origin,
              resolverName: resolver.name,
              trace: List<String>.unmodifiable(<String>[
                ...trace,
                '${resolver.name}解析：成功',
              ]),
              originSource: originSource,
              lineSource: lineSource,
              lineLabel: lineLabel,
            );
          }
          log.info(
            'resolve',
            'resolve.cross_platform.self_search',
            message: '插件自搜只给到试听片段，忽略',
            fields: <String, Object?>{
              'origin': originSource.id,
              'provider': resolver.name,
              'status': 'partial',
            },
            attemptId: attemptId,
          );
        } on TimeoutException {
          if (resolver is CancellableResolver) {
            try {
              (resolver as CancellableResolver).cancelPending();
            } catch (_) {}
          }
          log.info(
            'resolve',
            'resolve.cross_platform.self_search',
            message: '插件自搜超时',
            fields: <String, Object?>{
              'origin': originSource.id,
              'provider': resolver.name,
              'status': 'timeout',
              'elapsedMs': stopwatch.elapsedMilliseconds - startMs,
            },
            attemptId: attemptId,
          );
        } catch (error) {
          log.info(
            'resolve',
            'resolve.cross_platform.self_search',
            message: '插件自搜失败：${_message(error)}',
            fields: <String, Object?>{
              'origin': originSource.id,
              'provider': resolver.name,
              'status': 'failed',
              'reason': _message(error),
              'elapsedMs': stopwatch.elapsedMilliseconds - startMs,
            },
            attemptId: attemptId,
          );
        } finally {
          _activeCrossResolvers = const <CommunityResolver>[];
        }
      }
    }

    log.info(
      'resolve',
      'resolve.cross_platform.end',
      message: _crossPlatformCancelled ? '跨平台补源已取消' : '跨平台补源无可用线路',
      fields: <String, Object?>{
        'origin': originSource.id,
        'cancelled': _crossPlatformCancelled,
        'elapsedMs': stopwatch.elapsedMilliseconds,
      },
      attemptId: attemptId,
    );
    return null;
  }

  Future<_ChainOutcome> _tryChain(
    List<Track> chain, {
    required Set<MusicSource> tried,
    required List<String> trace,
    required List<String> errors,
    required AudioQualityPreference preference,
    bool Function(MusicSource source)? preferOfficialFor,
    void Function(MusicSource source)? onPreferredOfficialFailed,
    String? attemptId,
    Duration? raceTimeoutOverride,
    void Function(ResolvedPlay play)? onOfficialFallback,
    bool crossSourceVipLine = false,
    Duration? fallbackGraceOverride,
  }) async {
    ResolvedPlay? partial;
    var firstTarget = true;
    for (final target in chain) {
      if (tried.contains(target.source)) continue;
      tried.add(target.source);
      final attempt = await _attemptTrack(
        target,
        preference,
        preferOfficial: preferOfficialFor?.call(target.source) ?? false,
        onPreferredOfficialFailed: onPreferredOfficialFailed,
        attemptId: attemptId,
        raceTimeoutOverride: raceTimeoutOverride,
        onOfficialFallback: onOfficialFallback,
        includeCrossSourceKugouVip:
            crossSourceVipLine &&
            firstTarget &&
            target.source != MusicSource.kugou &&
            clients[MusicSource.kugou] != null,
        fallbackGraceOverride: fallbackGraceOverride,
      );
      firstTarget = false;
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
    AudioQualityPreference preference, {
    required bool preferOfficial,
    void Function(MusicSource source)? onPreferredOfficialFailed,
    String? attemptId,
    int? maxResolvers,
    Duration? raceTimeoutOverride,
    bool includeOfficial = true,
    bool losslessCapableResolversOnly = false,
    bool lineProvidersOnly = false,
    bool includeCrossSourceKugouVip = false,
    Duration? fallbackGraceOverride,
    void Function(ResolvedPlay play)? onOfficialFallback,
  }) async {
    final log = KesongLog.instance;
    final label = target.source.label;
    final client = clients[target.source];
    final matchedIndices = <int>[];
    for (var i = 0; i < resolvers.length; i++) {
      final resolver = resolvers[i];
      if (lineProvidersOnly && resolver is! CrossPlatformLineResolver) {
        continue;
      }
      final accepts = resolver is OpenCommunityResolver
          ? (resolver as OpenCommunityResolver).accepts(target.source)
          : resolver.supports.contains(target.source);
      if (accepts) matchedIndices.add(i);
    }
    matchedIndices.sort(
      (a, b) => _compareResolverOrder(resolvers[a], a, resolvers[b], b),
    );
    final matchedResolvers = <CommunityResolver>[
      for (final i in matchedIndices) resolvers[i],
    ];
    if (losslessCapableResolversOnly) {
      matchedResolvers.removeWhere(
        (resolver) => !_isLosslessCapableResolver(resolver),
      );
    }
    bool isCooling(CommunityResolver resolver) => switch (resolver) {
      UpstreamCooldownAwareResolver aware => aware.isUpstreamCoolingDown,
      _ => false,
    };
    final coolingSkipped = <String>[];
    matchedResolvers.removeWhere((resolver) {
      final cooling = isCooling(resolver);
      if (cooling) coolingSkipped.add(resolver.name);
      return cooling;
    });
    if (coolingSkipped.isNotEmpty) {
      log.info(
        'resolve',
        'resolve.cooldown_skip',
        message: '上游风控冷却中的补源本轮跳过：${coolingSkipped.join('、')}',
        fields: <String, Object?>{
          'source': target.source.id,
          'skipped': coolingSkipped,
          'remainingResolvers': matchedResolvers.length,
        },
        attemptId: attemptId,
      );
    }
    if (maxResolvers != null && matchedResolvers.length > maxResolvers) {
      matchedResolvers.removeRange(maxResolvers, matchedResolvers.length);
    }

    final officialCancel = _CancelState();
    final officialSpec = _CandidateSpec(
      order: 0,
      resolverName: null,
      timeoutLine: '$label官方：超时',
      cancelState: officialCancel,
      run: () async {
        final stopwatch = Stopwatch()..start();
        if (client == null) {
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$label官方：还没有接入',
            fields: <String, Object?>{
              'candidate': '$label官方',
              'source': target.source.id,
              'status': 'missing',
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          return _CandidateResult(
            order: 0,
            traceName: '$label官方',
            error: '还没有接入$label',
            traceLines: <String>['$label官方：还没有接入'],
          );
        }
        try {
          final url = client is QualityAwareSourceClient
              ? await (client as QualityAwareSourceClient).resolveWithQuality(
                  target,
                  preference,
                )
              : await client.resolve(target);
          final clientTrace = List<String>.from(client.resolveTrace);
          if (officialCancel.cancelled) {
            return _CandidateResult(
              order: 0,
              traceName: '$label官方',
              error: '已取消',
            );
          }
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$label官方：${url.partial ? '只给到试听片段' : '成功'}',
            fields: <String, Object?>{
              'candidate': '$label官方',
              'source': target.source.id,
              'status': url.partial ? 'partial' : 'ok',
              'bitrate': url.bitrate,
              'format': url.format,
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          if (url.partial) {
            return _CandidateResult(
              order: 0,
              traceName: '$label官方',
              url: url,
              traceLines: <String>[...clientTrace, '$label官方：只给到试听片段'],
            );
          }
          return _CandidateResult(
            order: 0,
            traceName: '$label官方',
            url: url,
            traceLines: clientTrace,
          );
        } catch (error) {
          if (officialCancel.cancelled) {
            return _CandidateResult(
              order: 0,
              traceName: '$label官方',
              error: '已取消',
            );
          }
          final message = _message(error);
          final clientTrace = List<String>.from(client.resolveTrace);
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$label官方：$message',
            fields: <String, Object?>{
              'candidate': '$label官方',
              'source': target.source.id,
              'status': 'failed',
              'error': message,
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          return _CandidateResult(
            order: 0,
            traceName: '$label官方',
            error: message,
            traceLines: clientTrace.isEmpty
                ? <String>['$label官方：$message']
                : clientTrace,
          );
        }
      },
    );

    _CandidateSpec resolverSpec(int order, CommunityResolver resolver) {
      final dynamicQuality =
          resolver is DynamicQualityResolver &&
          (resolver as DynamicQualityResolver).qualityIsDynamic;
      final ceilingRank = !dynamicQuality && resolver is QualityCappedResolver
          ? (resolver as QualityCappedResolver).maxQualityRank
          : null;
      final fallbackBitrate = bitrateForQualityRank(ceilingRank);
      final cancel = _CancelState();
      return _CandidateSpec(
        order: order,
        resolverId: resolver.id,
        resolverName: resolver.name,
        timeoutLine: '${resolver.name}解析：超时',
        cooling: resolverHealth.isCooling(resolver.id),
        cancelState: cancel,
        onCancel: resolver is CancellableResolver
            ? (resolver as CancellableResolver).cancelPending
            : null,
        run: () async {
          final stopwatch = Stopwatch()..start();
          try {
            final url = resolver is QualityAwareResolver
                ? await (resolver as QualityAwareResolver).resolveWithQuality(
                    target,
                    preference,
                  )
                : await resolver.resolve(target);
            if (cancel.cancelled) {
              return _CandidateResult(
                order: order,
                traceName: '${resolver.name}解析',
                resolverName: resolver.name,
                error: '已取消',
              );
            }
            log.info(
              'resolve',
              'resolve.candidate',
              message: '${resolver.name}解析：${url.partial ? '只给到试听片段' : '成功'}',
              fields: <String, Object?>{
                'candidate': resolver.name,
                'resolverId': resolver.id,
                'source': target.source.id,
                'status': url.partial ? 'partial' : 'ok',
                'bitrate': url.bitrate,
                'format': url.format,
                'elapsedMs': stopwatch.elapsedMilliseconds,
              },
              attemptId: attemptId,
            );
            if (!url.partial) {
              return _CandidateResult(
                order: order,
                traceName: '${resolver.name}解析',
                resolverName: resolver.name,
                url: url,
                fallbackBitrate: fallbackBitrate > 0 ? fallbackBitrate : null,
                traceLines: <String>['${resolver.name}解析：成功'],
              );
            }
            return _CandidateResult(
              order: order,
              traceName: '${resolver.name}解析',
              resolverName: resolver.name,
              url: url,
              traceLines: <String>['${resolver.name}解析：只给到试听片段'],
            );
          } catch (error) {
            if (cancel.cancelled) {
              return _CandidateResult(
                order: order,
                traceName: '${resolver.name}解析',
                resolverName: resolver.name,
                error: '已取消',
              );
            }
            final message = _message(error);
            log.info(
              'resolve',
              'resolve.candidate',
              message: '${resolver.name}解析：$message',
              fields: <String, Object?>{
                'candidate': resolver.name,
                'resolverId': resolver.id,
                'source': target.source.id,
                'status': 'failed',
                'error': message,
                'elapsedMs': stopwatch.elapsedMilliseconds,
              },
              attemptId: attemptId,
            );
            return _CandidateResult(
              order: order,
              traceName: '${resolver.name}解析',
              resolverName: resolver.name,
              error: message,
              traceLines: <String>['${resolver.name}解析：$message'],
            );
          }
        },
      );
    }

    final crossSourceVipSpec =
        includeCrossSourceKugouVip &&
            target.source != MusicSource.kugou &&
            clients[MusicSource.kugou] != null
        ? _crossSourceKugouVipSpec(
            order: includeOfficial ? 1 : 0,
            origin: target,
            preference: preference,
            attemptId: attemptId,
          )
        : null;

    // 会员（活跃且未过期）：官方优先，不为正常播放主动给补源加压；
    // 官方失败、只给片段或明确低于设定音质时，再并发补源并保留官方兜底。
    if (includeOfficial && preferOfficial && client != null) {
      final official = await officialSpec.run();
      if (official.isFull) {
        onOfficialFallback?.call(
          ResolvedPlay(
            url: official.url!,
            via: target,
            trace: const <String>[],
          ),
        );
      }
      if (official.isFull &&
          _officialResultAcceptable(official.url!, preference)) {
        return _TrackAttempt(
          full: ResolvedPlay(
            url: official.url!,
            via: target,
            trace: List<String>.unmodifiable(official.traceLines),
          ),
          trace: const <String>[],
        );
      }
      if (official.error != null || official.url?.partial == true) {
        onPreferredOfficialFailed?.call(target.source);
      }
      if (matchedResolvers.isEmpty && crossSourceVipSpec == null) {
        final trace = _traceLines(
          <_CandidateSpec>[officialSpec],
          <int, _CandidateResult>{0: official},
        );
        return _attemptOutcome(
          target: target,
          preference: preference,
          results: <_CandidateResult>[official],
          trace: trace,
          clientMissing: false,
          resolverAttempts: 0,
        );
      }
      final vipCount = crossSourceVipSpec == null ? 0 : 1;
      final resolverSpecs = <_CandidateSpec>[
        ?crossSourceVipSpec,
        for (var index = 0; index < matchedResolvers.length; index++)
          resolverSpec(index + 1 + vipCount, matchedResolvers[index]),
      ];
      final race = await _race(
        resolverSpecs,
        preference,
        attemptId: attemptId,
        timeout: raceTimeoutOverride,
        fallbackGraceOverride: fallbackGraceOverride,
        onOfficialReady: (result) {
          if (result.isFull) {
            onOfficialFallback?.call(
              ResolvedPlay(
                url: result.url!,
                via: target,
                trace: const <String>[],
              ),
            );
          }
        },
      );
      final trace = <String>[
        ...official.traceLines,
        ..._traceLines(resolverSpecs, race.results, timedOut: race.timedOut),
      ];
      final results = <_CandidateResult>[
        official,
        for (final spec in resolverSpecs)
          if (race.results[spec.order] != null) race.results[spec.order]!,
      ];
      return _attemptOutcome(
        target: target,
        preference: preference,
        results: results,
        trace: List<String>.unmodifiable(trace),
        clientMissing: false,
        resolverAttempts: resolverSpecs.length,
      );
    }

    // 非会员或会员状态未知：官方与补源直接并发，不等待官方失败再补源。
    final vipCount = crossSourceVipSpec == null ? 0 : 1;
    final specs = <_CandidateSpec>[
      if (includeOfficial) officialSpec,
      ?crossSourceVipSpec,
      for (var index = 0; index < matchedResolvers.length; index++)
        resolverSpec(index + 1 + vipCount, matchedResolvers[index]),
    ];
    if (specs.isEmpty) {
      return _TrackAttempt(
        error: '${target.source.label}没有可用的线路提供者',
        trace: const <String>[],
      );
    }
    final race = await _race(
      specs,
      preference,
      attemptId: attemptId,
      timeout: raceTimeoutOverride,
      fallbackGraceOverride: fallbackGraceOverride,
      onOfficialReady: (result) {
        if (result.isFull) {
          onOfficialFallback?.call(
            ResolvedPlay(
              url: result.url!,
              via: target,
              trace: const <String>[],
            ),
          );
        }
      },
    );
    final trace = _traceLines(specs, race.results, timedOut: race.timedOut);
    final results = <_CandidateResult>[
      for (final spec in specs)
        if (race.results[spec.order] != null) race.results[spec.order]!,
    ];
    return _attemptOutcome(
      target: target,
      preference: preference,
      results: results,
      trace: trace,
      clientMissing: client == null,
      resolverAttempts: matchedResolvers.length,
    );
  }

  /// 跨源酷狗 VIP 官方线路：用已登录且会员有效的酷狗官方，按歌名+歌手+时长+版本
  /// 高置信匹配同曲后直接官方取流，参与同源竞速。
  _CandidateSpec _crossSourceKugouVipSpec({
    required int order,
    required Track origin,
    required AudioQualityPreference preference,
    required String? attemptId,
  }) {
    final cancel = _CancelState();
    const traceName = '酷狗音乐官方线路';
    final log = KesongLog.instance;
    return _CandidateSpec(
      order: order,
      resolverName: null,
      timeoutLine: '$traceName：超时',
      cancelState: cancel,
      run: () async {
        final stopwatch = Stopwatch()..start();
        final kugou = clients[MusicSource.kugou];
        if (kugou == null) {
          return _CandidateResult(
            order: order,
            traceName: traceName,
            error: '还没有接入酷狗音乐',
            traceLines: const <String>['$traceName：还没有接入'],
          );
        }
        Track? match;
        try {
          final search = await kugou
              .search(origin.title, page: 1, pageSize: 10)
              .timeout(const Duration(milliseconds: 3000));
          for (final candidate in search.tracks) {
            if (candidate.source != MusicSource.kugou) continue;
            if (crossPlatformMatcher.isHighConfidenceMatch(origin, candidate)) {
              match = candidate.copyWith(alts: const <Track>[]);
              break;
            }
          }
        } catch (error) {
          if (cancel.cancelled) {
            return _CandidateResult(
              order: order,
              traceName: traceName,
              error: '已取消',
            );
          }
          final message = _message(error);
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$traceName：搜索失败 · $message',
            fields: <String, Object?>{
              'candidate': traceName,
              'source': origin.source.id,
              'viaSource': MusicSource.kugou.id,
              'status': 'search_failed',
              'error': message,
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          return _CandidateResult(
            order: order,
            traceName: traceName,
            error: '搜索失败：$message',
            traceLines: <String>['$traceName：搜索失败'],
          );
        }
        if (match == null) {
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$traceName：没搜到高置信匹配',
            fields: <String, Object?>{
              'candidate': traceName,
              'source': origin.source.id,
              'viaSource': MusicSource.kugou.id,
              'status': 'unmatched',
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          return _CandidateResult(
            order: order,
            traceName: traceName,
            error: '没搜到高置信匹配',
            traceLines: const <String>['$traceName：没搜到高置信匹配'],
          );
        }
        final matched = match;
        try {
          final url = kugou is QualityAwareSourceClient
              ? await (kugou as QualityAwareSourceClient).resolveWithQuality(
                  matched,
                  preference,
                )
              : await kugou.resolve(matched);
          if (cancel.cancelled) {
            return _CandidateResult(
              order: order,
              traceName: traceName,
              error: '已取消',
            );
          }
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$traceName：${url.partial ? '只给到试听片段' : '成功'}',
            fields: <String, Object?>{
              'candidate': traceName,
              'source': origin.source.id,
              'viaSource': MusicSource.kugou.id,
              'matchedRef': matched.ref,
              'status': url.partial ? 'partial' : 'ok',
              'bitrate': url.bitrate,
              'format': url.format,
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          return _CandidateResult(
            order: order,
            traceName: traceName,
            url: url,
            via: matched,
            traceLines: <String>[
              '$traceName：${url.partial ? '只给到试听片段' : '成功'}',
            ],
          );
        } catch (error) {
          if (cancel.cancelled) {
            return _CandidateResult(
              order: order,
              traceName: traceName,
              error: '已取消',
            );
          }
          final message = _message(error);
          log.info(
            'resolve',
            'resolve.candidate',
            message: '$traceName：$message',
            fields: <String, Object?>{
              'candidate': traceName,
              'source': origin.source.id,
              'viaSource': MusicSource.kugou.id,
              'matchedRef': matched.ref,
              'status': 'failed',
              'error': message,
              'elapsedMs': stopwatch.elapsedMilliseconds,
            },
            attemptId: attemptId,
          );
          return _CandidateResult(
            order: order,
            traceName: traceName,
            error: message,
            traceLines: <String>['$traceName：$message'],
          );
        }
      },
    );
  }

  bool _officialResultAcceptable(
    PlayUrl url,
    AudioQualityPreference preference,
  ) {
    if (url.partial) return false;
    final rank = qualityRankForBitrate(url.bitrate, format: url.format);
    // 官方没回报码率时无法判定降级，先当作可用，避免会员正常播放被无谓补源。
    return rank == 0 || rank >= preference.expectedRank;
  }

  static int? _effectiveBitrate(_CandidateResult result) {
    final measured = result.url?.bitrate;
    if (measured != null && measured > 0) return measured;
    final fallback = result.fallbackBitrate;
    return fallback != null && fallback > 0 ? fallback : null;
  }

  static bool _isLosslessCapableResolver(CommunityResolver resolver) {
    final dynamicQuality =
        resolver is DynamicQualityResolver &&
        (resolver as DynamicQualityResolver).qualityIsDynamic;
    if (dynamicQuality || resolver is! QualityCappedResolver) return true;
    final cap = (resolver as QualityCappedResolver).maxQualityRank;
    return cap == null || cap >= AudioQualityPreference.lossless.expectedRank;
  }

  bool _meetsPreference(
    _CandidateResult result,
    AudioQualityPreference preference,
  ) {
    final url = result.url;
    if (url == null || url.partial) return false;
    return qualityRankForBitrate(
          _effectiveBitrate(result),
          format: url.format,
        ) >=
        preference.expectedRank;
  }

  void _recordResolverHealth(
    String? resolverId,
    _CandidateResult result,
    AudioQualityPreference preference,
  ) {
    if (resolverId == null) return;
    if (result.url != null) {
      resolverHealth.recordSuccess(resolverId);
      if (_meetsPreference(result, preference)) {
        resolverHealth.recordPreferredHit(resolverId);
      }
    } else {
      resolverHealth.recordFailure(resolverId);
    }
  }

  int _compareResolverOrder(
    CommunityResolver a,
    int indexA,
    CommunityResolver b,
    int indexB,
  ) {
    final coolingA = resolverHealth.isCooling(a.id) ? 1 : 0;
    final coolingB = resolverHealth.isCooling(b.id) ? 1 : 0;
    if (coolingA != coolingB) return coolingA.compareTo(coolingB);
    final priorityA = a is PrioritizedResolver
        ? (a as PrioritizedResolver).priority
        : 0;
    final priorityB = b is PrioritizedResolver
        ? (b as PrioritizedResolver).priority
        : 0;
    if (priorityA != priorityB) return priorityB.compareTo(priorityA);
    final hitsA = resolverHealth.preferredHitsOf(a.id);
    final hitsB = resolverHealth.preferredHitsOf(b.id);
    if (hitsA != hitsB) return hitsB.compareTo(hitsA);
    final failuresA = resolverHealth.failuresOf(a.id);
    final failuresB = resolverHealth.failuresOf(b.id);
    if (failuresA != failuresB) return failuresA.compareTo(failuresB);
    return indexA.compareTo(indexB);
  }

  Future<_RaceOutcome> _race(
    List<_CandidateSpec> specs,
    AudioQualityPreference preference, {
    String? attemptId,
    Duration? timeout,
    Duration? fallbackGraceOverride,
    void Function(_CandidateResult result)? onOfficialReady,
  }) async {
    final log = KesongLog.instance;
    final effectiveTimeout = timeout ?? raceTimeout;
    String specName(_CandidateSpec spec) =>
        spec.resolverName ?? spec.timeoutLine.replaceAll('：超时', '');
    final raceStopwatch = Stopwatch()..start();
    if (specs.length > 1) {
      log.info(
        'resolve',
        'resolve.race.start',
        message: '开始竞速 ${specs.length} 个候选',
        fields: <String, Object?>{
          'candidates': specs.map(specName).toList(growable: false),
          'timeoutMs': effectiveTimeout.inMilliseconds,
          'waveSize': resolverWaveSize,
          'waveDelayMs': resolverWaveDelay.inMilliseconds,
        },
        attemptId: attemptId,
      );
    }
    if (specs.length == 1) {
      final spec = specs.single;
      _CandidateResult result;
      try {
        result = timeout != null
            ? await spec.run().timeout(timeout)
            : await spec.run();
      } on TimeoutException {
        spec.cancelState.cancelled = true;
        spec.onCancel?.call();
        final name = spec.timeoutLine.replaceAll('：超时', '');
        result = _CandidateResult(
          order: spec.order,
          traceName: name,
          resolverName: spec.resolverName,
          error: '超时',
          traceLines: <String>[spec.timeoutLine],
        );
      } catch (error) {
        final message = _message(error);
        final name = spec.timeoutLine.replaceAll('：超时', '');
        result = _CandidateResult(
          order: spec.order,
          traceName: name,
          resolverName: spec.resolverName,
          error: message,
          traceLines: <String>['$name：$message'],
        );
      }
      if (spec.order == 0 && result.isFull) {
        onOfficialReady?.call(result);
      }
      _recordResolverHealth(spec.resolverId, result, preference);
      return _RaceOutcome(
        results: <int, _CandidateResult>{result.order: result},
      );
    }

    final results = <int, _CandidateResult>{};
    final startedOrders = <int>{};
    final done = Completer<_RaceOutcome>();
    Timer? timer;
    Timer? waveTimer;
    Timer? highFallbackTimer;
    Timer? lowFallbackTimer;
    Timer? preferredQualityTimer;
    var timedOut = false;
    var launched = 0;
    var pending = 0;

    void finish() {
      if (done.isCompleted) return;
      timer?.cancel();
      waveTimer?.cancel();
      highFallbackTimer?.cancel();
      lowFallbackTimer?.cancel();
      preferredQualityTimer?.cancel();
      highFallbackTimer = null;
      lowFallbackTimer = null;
      preferredQualityTimer = null;
      waveTimer = null;
      // 已分出胜负/超时后取消仍在跑或排队的解析器调用，避免慢脚本占住 QuickJS
      // 运行时，把下一首的请求堵在队列里造成连续跳歌。
      final cancelled = <String>[];
      final unstarted = <String>[];
      for (final spec in specs) {
        if (!results.containsKey(spec.order)) {
          if (!startedOrders.contains(spec.order)) {
            unstarted.add(specName(spec));
            continue;
          }
          cancelled.add(specName(spec));
          spec.cancelState.cancelled = true;
          spec.onCancel?.call();
        }
      }
      if (specs.length > 1) {
        log.info(
          'resolve',
          'resolve.race.finish',
          message: timedOut ? '竞速超时' : '竞速分出结果',
          fields: <String, Object?>{
            'timedOut': timedOut,
            'launched': launched,
            'completed': results.length,
            'cancelled': cancelled,
            'unstarted': unstarted,
            'results': <String>[
              for (final spec in specs)
                if (results[spec.order] case final result?)
                  '${specName(spec)}:${result.error != null ? 'failed' : (result.url?.partial == true ? 'partial' : 'ok')}:${result.url?.bitrate ?? '-'}'
                else if (!startedOrders.contains(spec.order))
                  '${specName(spec)}:unstarted'
                else
                  '${specName(spec)}:${timedOut ? 'timeout' : 'cancelled'}',
            ],
            'elapsedMs': raceStopwatch.elapsedMilliseconds,
          },
          attemptId: attemptId,
        );
      }
      done.complete(
        _RaceOutcome(
          results: Map<int, _CandidateResult>.unmodifiable(results),
          timedOut: timedOut,
        ),
      );
    }

    void check() {
      if (done.isCompleted) return;
      final fullRanks = <int>[
        for (final result in results.values)
          if (result.isFull)
            qualityRankForBitrate(
              _effectiveBitrate(result),
              format: result.url!.format,
            ),
      ];
      if (fullRanks.contains(preference.expectedRank)) {
        finish();
        return;
      }
      final hasHigher = fullRanks.any((rank) => rank > preference.expectedRank);
      if (hasHigher) {
        if (preferredQualityGrace <= Duration.zero) {
          finish();
          return;
        }
        if (preferredQualityTimer == null || !preferredQualityTimer!.isActive) {
          preferredQualityTimer = Timer(preferredQualityGrace, () {
            if (done.isCompleted) return;
            log.info(
              'resolve',
              'resolve.race.preferred_grace',
              message: '偏好档位未到，已有更高品质完整流，宽限结束先开播',
              fields: <String, Object?>{
                'preference': preference.name,
                'expectedRank': preference.expectedRank,
                'elapsedMs': raceStopwatch.elapsedMilliseconds,
                'graceMs': preferredQualityGrace.inMilliseconds,
              },
              attemptId: attemptId,
            );
            finish();
          });
        }
      }
      if (results.length == specs.length) finish();
    }

    final scriptWindow = resolverWaveSize < 1 ? 1 : resolverWaveSize;
    var runningScripts = 0;
    var runningHealthyScripts = 0;
    var waitingHealthyScripts = specs
        .where((spec) => spec.order != 0 && !spec.cooling)
        .length;
    var coolingReleased = false;

    bool canStartNext() {
      if (launched >= specs.length) return false;
      final next = specs[launched];
      if (!next.cooling) return true;
      // 冷却源不因官方快速失败或出现空位而提前补位；等波次计时器放行，
      // 或者所有健康脚本都已经结束/失败后才提前启动兜底。
      return coolingReleased ||
          (runningHealthyScripts == 0 && waitingHealthyScripts == 0);
    }

    void startNext() {
      if (launched >= specs.length) return;
      final spec = specs[launched++];
      startedOrders.add(spec.order);
      pending++;
      final isScript = spec.order != 0;
      final isHealthyScript = isScript && !spec.cooling;
      if (isScript) runningScripts++;
      if (isHealthyScript) {
        runningHealthyScripts++;
        waitingHealthyScripts--;
      }
      unawaited(() async {
        _CandidateResult result;
        try {
          result = await spec.run();
        } catch (error) {
          final message = _message(error);
          final name = spec.timeoutLine.replaceAll('：超时', '');
          result = _CandidateResult(
            order: spec.order,
            traceName: name,
            resolverName: spec.resolverName,
            error: message,
            traceLines: <String>['$name：$message'],
          );
        }
        if (done.isCompleted) return;
        if (spec.order == 0 && result.isFull) {
          onOfficialReady?.call(result);
        }
        results[spec.order] = result;
        pending--;
        if (isScript) runningScripts--;
        if (isHealthyScript) runningHealthyScripts--;
        _recordResolverHealth(spec.resolverId, result, preference);
        check();
        if (done.isCompleted) return;
        // 首轮全部提前结束且仍未达标时，无需干等补发计时器，直接启动后续脚本。
        if (pending == 0 && launched < specs.length) {
          waveTimer?.cancel();
          waveTimer = null;
          coolingReleased = true;
          while (launched < specs.length) {
            startNext();
          }
          return;
        }
        // 首发窗口内出现空位（如脚本快速失败或只出了 128K 不满足无损）时立即补位，
        // 不让后续能出无损的脚本死等 1.5s 波次计时器；慢候选仍由 waveTimer 兜底放行。
        if (launched < specs.length && runningScripts < scriptWindow) {
          while (launched < specs.length &&
              runningScripts < scriptWindow &&
              canStartNext()) {
            startNext();
          }
        }
      }());
    }

    final fallbackGrace = fallbackGraceOverride ?? highFallbackGrace;
    if (fallbackGrace != null &&
        fallbackGrace > Duration.zero &&
        preference == AudioQualityPreference.lossless &&
        specs.length > 1) {
      highFallbackTimer = Timer(fallbackGrace, () {
        if (done.isCompleted) return;
        final hasHighFallback = results.values.any(
          (result) =>
              result.isFull &&
              qualityRankForBitrate(
                    _effectiveBitrate(result),
                    format: result.url!.format,
                  ) >=
                  AudioQualityPreference.high.expectedRank,
        );
        if (!hasHighFallback) return;
        log.info(
          'resolve',
          'resolve.race.high_fallback',
          message: '竞速宽限内已有高品完整流，提前开播稳播到底',
          fields: <String, Object?>{
            'elapsedMs': raceStopwatch.elapsedMilliseconds,
            'graceMs': fallbackGrace.inMilliseconds,
          },
          attemptId: attemptId,
        );
        finish();
      });
    }

    final lowGrace = fallbackGraceOverride ?? lowFallbackGrace;
    if (lowGrace != null && lowGrace > Duration.zero && specs.length > 1) {
      lowFallbackTimer = Timer(lowGrace, () {
        if (done.isCompleted) return;
        // 偏好无损时，低于高品（<320K）的完整流才走低品宽限，320K 仍交给 highFallbackGrace 等无损；
        // 偏好高品时，低于 320K 的完整流在宽限到点后先开播。标准偏好首轮达标会直接结束。
        final lowFulls = results.values.where((result) {
          if (!result.isFull) return false;
          final rank = qualityRankForBitrate(
            _effectiveBitrate(result),
            format: result.url!.format,
          );
          if (preference == AudioQualityPreference.lossless) return rank < 2;
          if (preference == AudioQualityPreference.high) return rank < 2;
          return false;
        }).toList();
        if (lowFulls.isEmpty) return;
        log.info(
          'resolve',
          'resolve.race.low_fallback',
          message: '偏好档位暂未到达，已有可播完整流，低品宽限结束先开播',
          fields: <String, Object?>{
            'preference': preference.name,
            'elapsedMs': raceStopwatch.elapsedMilliseconds,
            'graceMs': lowGrace.inMilliseconds,
            'results': <String>[
              for (final result in lowFulls)
                '${result.traceName}:${result.url?.bitrate ?? '-'}',
            ],
          },
          attemptId: attemptId,
        );
        finish();
      });
    }

    timer = Timer(effectiveTimeout, () {
      timedOut = true;
      for (final spec in specs) {
        if (startedOrders.contains(spec.order) &&
            !results.containsKey(spec.order)) {
          _recordResolverHealth(
            spec.resolverId,
            _CandidateResult(
              order: spec.order,
              traceName: spec.timeoutLine.replaceAll('：超时', ''),
              resolverName: spec.resolverName,
              error: '超时',
            ),
            preference,
          );
        }
      }
      finish();
    });

    // 非会员并发路径：官方源不占脚本名额；会员补源路径没有 order=0 的官方源。
    final hasOfficial = specs.first.order == 0;
    final maxScripts = resolverWaveSize < 1 ? 1 : resolverWaveSize;
    final healthyScripts = specs
        .where((spec) => spec.order != 0 && !spec.cooling)
        .length;
    // 冷却中的失败源不占首轮名额，先让健康源跑；只有全部脚本都在冷却或健康源
    // 已跑完/空出名额时，才按原有波次兜底放行冷却源，避免每首歌都去撞刚失败的源。
    final initialScripts = healthyScripts > 0
        ? (healthyScripts < maxScripts ? healthyScripts : maxScripts)
        : maxScripts;
    final initialLimit = (hasOfficial ? 1 : 0) + initialScripts;
    final initial = initialLimit < specs.length ? initialLimit : specs.length;
    while (launched < initial) {
      startNext();
    }
    if (initial < specs.length) {
      waveTimer = Timer(resolverWaveDelay, () {
        if (done.isCompleted) return;
        waveTimer = null;
        coolingReleased = true;
        while (launched < specs.length) {
          startNext();
        }
      });
    }
    return done.future;
  }

  void _logResolveSuccess(
    KesongLog log,
    Stopwatch stopwatch,
    ResolvedPlay play,
    Track track,
    AudioQualityPreference preference,
    String? attemptId,
  ) {
    log.info(
      'resolve',
      'resolve.success',
      message: '${track.title} · ${track.artist}',
      fields: <String, Object?>{
        'via': play.via.source.id,
        'ref': play.via.ref,
        'resolver': play.resolverName ?? 'official',
        'bitrate': play.url.bitrate,
        'format': play.url.format,
        'partial': play.url.partial,
        'preference': preference.name,
        'originSource': play.effectiveOriginSource.id,
        'lineSource': play.effectiveLineSource.id,
        if (play.lineLabel != null) 'lineLabel': play.lineLabel,
        'elapsedMs': stopwatch.elapsedMilliseconds,
        'trace': play.trace,
      },
      attemptId: attemptId,
    );
  }

  List<String> _traceLines(
    List<_CandidateSpec> specs,
    Map<int, _CandidateResult> results, {
    bool timedOut = false,
  }) {
    final lines = <String>[];
    for (final spec in specs) {
      final result = results[spec.order];
      if (result != null) {
        lines.addAll(result.traceLines);
      } else if (timedOut) {
        lines.add(spec.timeoutLine);
      }
    }
    return List<String>.unmodifiable(lines);
  }

  _TrackAttempt _attemptOutcome({
    required Track target,
    required AudioQualityPreference preference,
    required List<_CandidateResult> results,
    required List<String> trace,
    required bool clientMissing,
    required int resolverAttempts,
  }) {
    final fulls = results.where((result) => result.isFull).toList()
      ..sort((a, b) => _compareFullCandidates(a, b, preference));
    if (fulls.isNotEmpty) {
      final chosen = fulls.first;
      final chosenUrl = chosen.url!;
      final bitrate = _effectiveBitrate(chosen);
      final effectiveUrl = bitrate == null || bitrate == chosenUrl.bitrate
          ? chosenUrl
          : PlayUrl(
              url: chosenUrl.url,
              format: chosenUrl.format,
              bitrate: bitrate,
              headers: chosenUrl.headers,
              partial: chosenUrl.partial,
              lineSource: chosenUrl.lineSource,
              lineLabel: chosenUrl.lineLabel,
            );
      return _TrackAttempt(
        full: ResolvedPlay(
          url: effectiveUrl,
          via: chosen.via ?? target,
          resolverName: chosen.resolverName,
          trace: trace,
        ),
        trace: const <String>[],
      );
    }

    final partials =
        results
            .where((result) => result.url != null && result.url!.partial)
            .toList()
          ..sort((a, b) => a.order.compareTo(b.order));
    if (partials.isNotEmpty) {
      final chosen = partials.first;
      return _TrackAttempt(
        partial: ResolvedPlay(
          url: chosen.url!,
          via: chosen.via ?? target,
          resolverName: chosen.resolverName,
          trace: trace,
        ),
      );
    }

    final official = results.where((result) => result.order == 0).toList();
    final base = official.isNotEmpty && official.first.error != null
        ? official.first.error!
        : '${target.source.label}放不了';
    // 官方超时或放不了时，带上最多 2 条补源关键失败原因（去重、截断），
    // 让报错摘要和风控判断能看到补源侧原因，不再只剩一句“QQ 音乐放不了”。
    final notes = <String>[];
    for (final result in results) {
      if (result.order == 0 || result.error == null) continue;
      final reason = result.error!.trim();
      if (reason.isEmpty || reason == '已取消' || base.contains(reason)) {
        continue;
      }
      final short = reason.length > 56 ? '${reason.substring(0, 56)}…' : reason;
      if (!notes.any((item) => item.contains(short) || short.contains(item))) {
        notes.add(short);
      }
      if (notes.length >= 2) break;
    }
    final detail = notes.isEmpty ? '' : '（${notes.join('；')}）';
    final message = clientMissing && resolverAttempts > 0
        ? '$base，补源也没能接上$detail'
        : '$base$detail';
    return _TrackAttempt(error: message, trace: trace);
  }

  /// 候选排序档位（整数放大 10 倍以容纳「未知码率」的半档位置）：
  /// 实测能播但探测不到文件大小的候选（既非官方标称兜底）排在明确高品之后、明确 128K 之前，
  /// 避免真正的好链接因为服务器不给 Content-Length 而被 128K 挤掉。
  static int _sortRankOf(_CandidateResult result) {
    final bitrate = _effectiveBitrate(result);
    final rank = qualityRankForBitrate(bitrate, format: result.url?.format);
    final hasMeasuredOrFallback = bitrate != null && bitrate > 0;
    if (!hasMeasuredOrFallback && rank < 3) return 15;
    return rank * 10;
  }

  static const List<int> _losslessFallbackOrder = <int>[30, 20, 15, 10];
  static const List<int> _highFallbackOrder = <int>[20, 30, 15, 10];
  static const List<int> _standardFallbackOrder = <int>[10, 20, 30, 15];

  static int _compareFullCandidates(
    _CandidateResult a,
    _CandidateResult b,
    AudioQualityPreference preference,
  ) {
    final rankA = _sortRankOf(a);
    final rankB = _sortRankOf(b);
    if (rankA != rankB) {
      final order = switch (preference) {
        AudioQualityPreference.lossless => _losslessFallbackOrder,
        AudioQualityPreference.high => _highFallbackOrder,
        AudioQualityPreference.standard => _standardFallbackOrder,
      };
      final indexA = order.indexOf(rankA);
      final indexB = order.indexOf(rankB);
      final priorityA = indexA < 0 ? order.length : indexA;
      final priorityB = indexB < 0 ? order.length : indexB;
      if (priorityA != priorityB) return priorityA.compareTo(priorityB);
      return rankB.compareTo(rankA);
    }
    final left = _effectiveBitrate(a) ?? 0;
    final right = _effectiveBitrate(b) ?? 0;
    if (left != right) return right.compareTo(left);
    return a.order.compareTo(b.order);
  }

  /// 无损偏好下首轮只拿到低档（如 320K）时的后台补源。
  Future<ResolvedPlay?> resolveLosslessFromAlternatives(
    Track track, {
    Set<MusicSource>? excludeSources,
    int maxAlternativeSources = 2,
    int maxResolversPerAlternative = 2,
    Duration budget = const Duration(seconds: 10),
    String? attemptId,
  }) async {
    if (budget <= Duration.zero) return null;
    final log = KesongLog.instance;
    final sw = Stopwatch()..start();

    // 1) 先对当前曲目直接尝试支持无损的已启用补源（含洛雪宇宙等脚本），不重复打官方会员墙。
    //    解决只开 QQ 源时后台补无损只搜跨源官方源导致空转、永不问宇宙要 FLAC 的问题。
    final hasSameSourceResolvers = resolvers.any(
      (r) =>
          (r is OpenCommunityResolver
              ? (r as OpenCommunityResolver).accepts(track.source)
              : r.supports.contains(track.source)) &&
          _isLosslessCapableResolver(r),
    );
    if (hasSameSourceResolvers) {
      final excludedPre = <MusicSource>{track.source, ...?excludeSources};
      final hasCrossCandidates = clients.keys.any(
        (s) =>
            s != track.source && !excludedPre.contains(s) && clients[s] != null,
      );
      final sameBudget = hasCrossCandidates && maxAlternativeSources > 0
          ? Duration(milliseconds: budget.inMilliseconds * 7 ~/ 10)
          : budget;
      final attempt = await _attemptTrack(
        track,
        AudioQualityPreference.lossless,
        preferOfficial: false,
        includeOfficial: false,
        losslessCapableResolversOnly: true,
        raceTimeoutOverride: sameBudget,
        attemptId: attemptId,
      );
      final sameFull = attempt.full;
      if (sameFull != null &&
          !sameFull.url.partial &&
          qualityRankForBitrate(
                sameFull.url.bitrate,
                format: sameFull.url.format,
              ) >=
              AudioQualityPreference.lossless.expectedRank) {
        log.info(
          'resolve',
          'resolve.lossless_upgrade',
          message: '后台补无损：同源补源补到无损',
          fields: <String, Object?>{
            'sameSourceFound': true,
            'found': true,
            'bitrate': sameFull.url.bitrate,
            'format': sameFull.url.format,
            'viaSource': sameFull.via.source.id,
            if (sameFull.resolverName != null)
              'resolver': sameFull.resolverName,
            'elapsedMs': sw.elapsedMilliseconds,
          },
          attemptId: attemptId,
        );
        return sameFull;
      }
    }

    // 2) 再走原有跨平台官方源搜索 + 精简取流（最多 2 个跨源源）。
    final remainingBeforeSearch = budget - sw.elapsed;
    if (remainingBeforeSearch <= const Duration(milliseconds: 300)) {
      log.info(
        'resolve',
        'resolve.lossless_upgrade',
        message: '后台补无损：预算不足，放弃跨源补搜',
        fields: <String, Object?>{
          'sameSourceFound': false,
          'found': false,
          'elapsedMs': sw.elapsedMilliseconds,
        },
        attemptId: attemptId,
      );
      return null;
    }

    final excluded = <MusicSource>{track.source, ...?excludeSources};
    final searchBudgetMs = (remainingBeforeSearch.inMilliseconds ~/ 2)
        .clamp(300, 5000)
        .toInt();
    final searchBudget = Duration(milliseconds: searchBudgetMs);

    final targets = <MusicSource>[];
    if (maxAlternativeSources > 0) {
      for (final source in clients.keys) {
        if (excluded.contains(source)) continue;
        if (clients[source] == null) continue;
        targets.add(source);
        if (targets.length >= maxAlternativeSources) break;
      }
    }

    // 各跨源并行搜索，限制总耗时不超过剩余预算的一半。
    final searched = targets.isEmpty
        ? <Track?>[]
        : await Future.wait(
            targets.map((source) async {
              final client = clients[source]!;
              try {
                final result = await client
                    .search(track.title, page: 1, pageSize: 10)
                    .timeout(searchBudget);
                for (final candidate in result.tracks) {
                  if (_matches(track, candidate)) {
                    return candidate.copyWith(alts: const <Track>[]);
                  }
                }
              } catch (_) {}
              return null;
            }),
          );
    final altTracks = <Track>[for (final alt in searched) ?alt];
    final remaining = budget - sw.elapsed;
    if (altTracks.isEmpty || remaining <= const Duration(milliseconds: 300)) {
      log.info(
        'resolve',
        'resolve.lossless_upgrade',
        message: altTracks.isEmpty ? '后台补无损：跨源未搜到匹配同曲' : '后台补无损：预算不足，放弃本轮',
        fields: <String, Object?>{
          'searchedSources': targets.map((s) => s.id).toList(),
          'alternatives': altTracks.length,
          'found': false,
          'elapsedMs': sw.elapsedMilliseconds,
        },
        attemptId: attemptId,
      );
      return null;
    }

    final completer = Completer<ResolvedPlay?>();
    var pending = altTracks.length;
    for (final alt in altTracks) {
      unawaited(() async {
        ResolvedPlay? found;
        try {
          final attempt = await _attemptTrack(
            alt,
            AudioQualityPreference.lossless,
            preferOfficial: false,
            maxResolvers: maxResolversPerAlternative,
            raceTimeoutOverride: remaining,
            attemptId: attemptId,
          );
          final full = attempt.full;
          if (full != null &&
              !full.url.partial &&
              qualityRankForBitrate(
                    full.url.bitrate,
                    format: full.url.format,
                  ) >=
                  AudioQualityPreference.lossless.expectedRank) {
            found = full;
          }
        } catch (_) {}
        if (found != null && !completer.isCompleted) {
          completer.complete(found);
        }
        pending--;
        if (pending == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      }());
    }
    final resolved = await completer.future.timeout(
      remaining,
      onTimeout: () => null,
    );
    final remainingAfter = budget - sw.elapsed;
    log.info(
      'resolve',
      'resolve.lossless_upgrade',
      message: resolved != null ? '后台补到跨源无损' : '后台补无损：本轮未拿到无损',
      fields: <String, Object?>{
        'searchedSources': targets.map((s) => s.id).toList(),
        'alternatives': altTracks.length,
        'found': resolved != null,
        if (resolved != null) 'bitrate': resolved.url.bitrate,
        if (resolved != null) 'format': resolved.url.format,
        if (resolved != null) 'viaSource': resolved.via.source.id,
        'elapsedMs': sw.elapsedMilliseconds,
        'remainingBudgetMs': remainingAfter.inMilliseconds,
      },
      attemptId: attemptId,
    );
    return resolved;
  }

  Future<List<Track>> _discoverAlternatives(
    Track track,
    Set<MusicSource> tried, {
    String? attemptId,
  }) async {
    final result = <Track>[];
    final scannedSources = <String>[];
    final outcomes = <String>[];
    for (final source in clients.keys) {
      if (source == track.source || tried.contains(source)) continue;
      final client = clients[source];
      if (client == null) continue;
      scannedSources.add(source.id);
      try {
        final search = await client.search(track.title, page: 1, pageSize: 10);
        Track? match;
        for (final candidate in search.tracks) {
          if (_matches(track, candidate)) {
            match = candidate.copyWith(alts: const <Track>[]);
            break;
          }
        }
        if (match != null) {
          outcomes.add('${source.id}:命中');
          // 只补 1 个替代源：找到第一个能匹配的平台就用它，不再把每个平台同名曲
          // 都拉出来各跑一整轮补源竞速，避免放大对第三方接口的请求风暴。
          result.add(match);
          break;
        }
        outcomes.add('${source.id}:无匹配(${search.tracks.length})');
      } catch (error) {
        // 换源时的现场搜索失败不打断主错误，继续试下一个源；但记进日志便于诊断。
        final text = '$error';
        final short = text.length > 60 ? text.substring(0, 60) : text;
        outcomes.add('${source.id}:搜索失败($short)');
      }
    }
    KesongLog.instance.info(
      'resolve',
      'resolve.alternatives.scan',
      message: scannedSources.isEmpty
          ? '${track.title} 跨源补搜：无其它已启用源可搜'
          : '${track.title} 跨源补搜：扫描 ${scannedSources.length} 个源，命中 ${result.length} 个',
      fields: <String, Object?>{
        'trackRef': track.ref,
        'sources': scannedSources,
        'outcomes': outcomes,
        'found': result.length,
      },
      attemptId: attemptId,
    );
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

class _LosslessFirstOutcome {
  const _LosslessFirstOutcome({
    this.full,
    this.partial,
    this.trace = const <String>[],
    this.triedSources = const <MusicSource>{},
  });

  final ResolvedPlay? full;
  final ResolvedPlay? partial;
  final List<String> trace;
  final Set<MusicSource> triedSources;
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

class _CancelState {
  bool cancelled = false;
}

class _CandidateSpec {
  _CandidateSpec({
    required this.order,
    this.resolverId,
    required this.resolverName,
    required this.timeoutLine,
    required this.run,
    this.cooling = false,
    this.onCancel,
    _CancelState? cancelState,
  }) : cancelState = cancelState ?? _CancelState();

  final int order;
  final String? resolverId;
  final String? resolverName;
  final String timeoutLine;
  final bool cooling;
  final Future<_CandidateResult> Function() run;
  final void Function()? onCancel;
  final _CancelState cancelState;
}

class _CandidateResult {
  const _CandidateResult({
    required this.order,
    required this.traceName,
    this.resolverName,
    this.url,
    this.via,
    this.fallbackBitrate,
    this.error,
    this.traceLines = const <String>[],
  });

  final int order;
  final String traceName;
  final String? resolverName;
  final PlayUrl? url;

  /// 跨源官方线路命中时记录实际取流的对端曲目，让线路信息与歌词来源跟着走。
  final Track? via;

  /// 解析器声明了最高档位但没回报真实码率时的兜底码率（仅 full 使用）。
  final int? fallbackBitrate;

  final String? error;
  final List<String> traceLines;

  bool get isFull => url != null && !url!.partial;
}

class _RaceOutcome {
  const _RaceOutcome({
    this.results = const <int, _CandidateResult>{},
    this.timedOut = false,
  });

  final Map<int, _CandidateResult> results;
  final bool timedOut;
}
