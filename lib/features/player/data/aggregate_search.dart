import '../models/search_playlist.dart';
import '../models/track.dart';
import 'source_models.dart';

class SourceSearchState {
  const SourceSearchState({
    required this.source,
    required this.ok,
    required this.count,
    required this.total,
    required this.elapsedMs,
    this.hasMore,
    this.error,
  });

  final MusicSource source;
  final bool ok;
  final int count;
  final int total;
  final int elapsedMs;

  /// 源显式给出的「还有下一页」；为空时用旧判定（条数/total）。
  final bool? hasMore;
  final String? error;
}

class AggregateSearchResult {
  const AggregateSearchResult({
    required this.items,
    required this.total,
    required this.states,
    required this.rawCount,
    required this.elapsedMs,
  });

  final List<Track> items;
  final int total;
  final List<SourceSearchState> states;
  final int rawCount;
  final int elapsedMs;

  bool get allFailed => states.every((state) => !state.ok);
  List<SourceSearchState> get failed =>
      states.where((state) => !state.ok).toList(growable: false);

  bool hasMore({required int page, required int pageSize}) {
    for (final state in states) {
      if (!state.ok) continue;
      final explicit = state.hasMore;
      if (explicit != null) {
        if (explicit) return true;
        continue;
      }
      if (state.count >= pageSize) return true;
      if (state.total > page * pageSize) return true;
    }
    return false;
  }
}

/// 搜索聚合：各源并发、单源失败不影响其他源；同名同歌手的曲目合并成一条并保留 alts。
Future<AggregateSearchResult> searchAcrossSources(
  Map<MusicSource, MusicSourceClient> clients,
  String keyword, {
  MusicSource? only,
  int page = 1,
  int pageSize = 20,
}) async {
  final started = Stopwatch()..start();
  // 搜索顺序 = 调用方传入的 clients 顺序（由 SourceRegistry 按启用顺序构造）。
  final sources = only == null
      ? clients.keys.toList(growable: false)
      : <MusicSource>[only].where(clients.containsKey).toList(growable: false);
  final outcomes = await Future.wait(
    sources.map(
      (source) => _searchOne(clients[source]!, keyword, page, pageSize),
    ),
  );
  final states = <SourceSearchState>[];
  final okTrackLists = <List<Track>>[];
  for (final outcome in outcomes) {
    states.add(outcome.state);
    if (outcome.state.ok) okTrackLists.add(outcome.tracks);
  }
  final items = <Track>[];
  final indexByKey = <String, int>{};
  final maxLength = okTrackLists.fold<int>(
    0,
    (max, list) => list.length > max ? list.length : max,
  );
  var rawCount = 0;
  for (final list in okTrackLists) {
    rawCount += list.length;
  }
  // 按每个源的第 1、2、3…条交错排列，避免三个源的结果各占一大段。
  for (var i = 0; i < maxLength; i++) {
    for (final list in okTrackLists) {
      if (i >= list.length) continue;
      final track = list[i];
      final key = mergeKey(track);
      final existingIndex = indexByKey[key];
      if (existingIndex == null) {
        indexByKey[key] = items.length;
        items.add(track.copyWith(alts: const <Track>[]));
      } else {
        items[existingIndex] = _mergeDuplicate(items[existingIndex], track);
      }
    }
  }
  final total = states
      .where((state) => state.ok)
      .fold<int>(0, (sum, state) => sum + state.total);
  return AggregateSearchResult(
    items: List<Track>.unmodifiable(items),
    total: total,
    states: List<SourceSearchState>.unmodifiable(states),
    rawCount: rawCount,
    elapsedMs: started.elapsedMilliseconds,
  );
}

Future<_SourceOutcome> _searchOne(
  MusicSourceClient client,
  String keyword,
  int page,
  int pageSize,
) async {
  final watch = Stopwatch()..start();
  try {
    final result = await client.search(keyword, page: page, pageSize: pageSize);
    return _SourceOutcome(
      source: client.source,
      tracks: result.tracks,
      state: SourceSearchState(
        source: client.source,
        ok: true,
        count: result.tracks.length,
        total: result.total,
        hasMore: result.hasMore,
        elapsedMs: watch.elapsedMilliseconds,
      ),
    );
  } on SourceException catch (error) {
    return _SourceOutcome.failed(
      client.source,
      error.message,
      watch.elapsedMilliseconds,
    );
  } catch (error) {
    return _SourceOutcome.failed(
      client.source,
      '搜索失败：$error',
      watch.elapsedMilliseconds,
    );
  }
}

class _SourceOutcome {
  _SourceOutcome({
    required this.source,
    required this.tracks,
    required this.state,
  }) : error = null;

  _SourceOutcome.failed(this.source, this.error, int elapsedMs)
    : tracks = const <Track>[],
      state = SourceSearchState(
        source: source,
        ok: false,
        count: 0,
        total: 0,
        elapsedMs: elapsedMs,
        error: error,
      );

  final MusicSource source;
  final List<Track> tracks;
  final SourceSearchState state;
  final String? error;
}

Track _mergeDuplicate(Track primary, Track other) {
  final alts = List<Track>.of(primary.alts);
  final already =
      primary.source == other.source ||
      alts.any((item) => item.source == other.source) ||
      (primary.source == other.source && primary.ref == other.ref);
  if (!already && alts.length < 3) {
    // alts 只保留跨源引用，不再嵌套 alts，避免 JSON 膨胀。
    alts.add(other.copyWith(alts: const <Track>[]));
  }
  return primary.copyWith(
    cover: primary.cover ?? other.cover,
    album: primary.album ?? other.album,
    duration: primary.duration ?? other.duration,
    quality: qualityOf(primary.quality) >= qualityOf(other.quality)
        ? primary.quality
        : other.quality,
    // 只要有一个源是免费的，就先用这个源试，不因为另一个源标了 VIP 就直接放弃。
    vip: primary.vip && other.vip,
    alts: List<Track>.unmodifiable(alts),
  );
}

String mergeKey(Track track) =>
    '${normalizeKeyPart(track.title)}|${normalizeKeyPart(track.artist)}';

String normalizeKeyPart(String input) {
  var text = input.toLowerCase();
  text = text.replaceAll(RegExp(r'\s+'), '');
  text = text.replaceAll(RegExp(r'[（）()\[\]【】·•・.．\-–—_/\\]'), '');
  return text;
}

int qualityOf(String? quality) {
  switch (quality) {
    case 'flac':
      return 4;
    case '320k':
      return 3;
    case '128k':
      return 2;
    default:
      return 0;
  }
}

/// 单个来源的歌单搜索状态（含不支持/需要登录等分类）。
class SourcePlaylistSearchState {
  const SourcePlaylistSearchState({
    required this.source,
    required this.ok,
    required this.count,
    required this.total,
    required this.elapsedMs,
    this.hasMore,
    this.error,
    this.errorCode,
  });

  final MusicSource source;
  final bool ok;
  final int count;
  final int total;
  final int elapsedMs;
  final bool? hasMore;
  final String? error;
  final String? errorCode;

  bool get isUnsupported =>
      !ok &&
      (errorCode == kSourceErrorUnsupported || errorCode == 'not-implemented');

  bool get isAuthRequired => !ok && errorCode == kSourceErrorAuthRequired;
}

class AggregatePlaylistSearchResult {
  const AggregatePlaylistSearchResult({
    required this.items,
    required this.total,
    required this.states,
    required this.rawCount,
    required this.elapsedMs,
  });

  final List<SearchPlaylist> items;
  final int total;
  final List<SourcePlaylistSearchState> states;
  final int rawCount;
  final int elapsedMs;

  bool get allFailed => states.isNotEmpty && states.every((state) => !state.ok);

  List<SourcePlaylistSearchState> get failed =>
      states.where((state) => !state.ok).toList(growable: false);

  bool hasMore({required int page, required int pageSize}) {
    for (final state in states) {
      if (!state.ok) continue;
      final explicit = state.hasMore;
      if (explicit != null) {
        if (explicit) return true;
        continue;
      }
      if (state.count >= pageSize) return true;
      if (state.total > page * pageSize) return true;
    }
    return false;
  }
}

/// 歌单搜索聚合：各源并发、单源失败/不支持/需登录都不影响其他源；
/// 跨平台同名歌单**不合并去重**，按来源交错混排，让每个平台各自露出。
Future<AggregatePlaylistSearchResult> searchPlaylistsAcrossSources(
  Map<MusicSource, MusicSourceClient> clients,
  String keyword, {
  MusicSource? only,
  int page = 1,
  int pageSize = 20,
}) async {
  final started = Stopwatch()..start();
  final sources = only == null
      ? clients.keys.toList(growable: false)
      : <MusicSource>[only].where(clients.containsKey).toList(growable: false);
  final outcomes = await Future.wait(
    sources.map(
      (source) =>
          _searchPlaylistsOne(clients[source]!, keyword, page, pageSize),
    ),
  );
  final states = <SourcePlaylistSearchState>[];
  final okLists = <List<SearchPlaylist>>[];
  var rawCount = 0;
  for (final outcome in outcomes) {
    states.add(outcome.state);
    if (outcome.state.ok) {
      okLists.add(outcome.playlists);
      rawCount += outcome.playlists.length;
    }
  }
  final items = <SearchPlaylist>[];
  final maxLength = okLists.fold<int>(
    0,
    (max, list) => list.length > max ? list.length : max,
  );
  for (var i = 0; i < maxLength; i++) {
    for (final list in okLists) {
      if (i < list.length) items.add(list[i]);
    }
  }
  final total = states
      .where((state) => state.ok)
      .fold<int>(0, (sum, state) => sum + state.total);
  return AggregatePlaylistSearchResult(
    items: List<SearchPlaylist>.unmodifiable(items),
    total: total,
    states: List<SourcePlaylistSearchState>.unmodifiable(states),
    rawCount: rawCount,
    elapsedMs: started.elapsedMilliseconds,
  );
}

Future<_PlaylistSourceOutcome> _searchPlaylistsOne(
  MusicSourceClient client,
  String keyword,
  int page,
  int pageSize,
) async {
  final watch = Stopwatch()..start();
  if (client is! PlaylistSourceClient) {
    return _PlaylistSourceOutcome.failed(
      client.source,
      '${client.source.label} 暂不支持搜索歌单',
      kSourceErrorUnsupported,
      watch.elapsedMilliseconds,
    );
  }
  try {
    final result = await (client as PlaylistSourceClient).searchPlaylists(
      keyword,
      page: page,
      pageSize: pageSize,
    );
    return _PlaylistSourceOutcome(
      source: client.source,
      playlists: result.playlists,
      state: SourcePlaylistSearchState(
        source: client.source,
        ok: true,
        count: result.playlists.length,
        total: result.total,
        hasMore: result.hasMore,
        elapsedMs: watch.elapsedMilliseconds,
      ),
    );
  } on SourceException catch (error) {
    return _PlaylistSourceOutcome.failed(
      client.source,
      error.message,
      error.code,
      watch.elapsedMilliseconds,
    );
  } catch (error) {
    return _PlaylistSourceOutcome.failed(
      client.source,
      '歌单搜索失败：$error',
      null,
      watch.elapsedMilliseconds,
    );
  }
}

class _PlaylistSourceOutcome {
  _PlaylistSourceOutcome({
    required this.source,
    required this.playlists,
    required this.state,
  });

  _PlaylistSourceOutcome.failed(
    this.source,
    String? error,
    String? errorCode,
    int elapsedMs,
  ) : playlists = const <SearchPlaylist>[],
      state = SourcePlaylistSearchState(
        source: source,
        ok: false,
        count: 0,
        total: 0,
        elapsedMs: elapsedMs,
        error: error,
        errorCode: errorCode,
      );

  final MusicSource source;
  final List<SearchPlaylist> playlists;
  final SourcePlaylistSearchState state;
}
