import '../models/quality_preference.dart';
import '../models/search_playlist.dart';
import '../models/track.dart';

/// 音源层统一异常：message 是直接能给用户看的中文原因。
class SourceException implements Exception {
  const SourceException(
    this.message, {
    this.trace = const <String>[],
    this.code,
  });

  final String message;

  /// 换源/社区解析的步骤记录，用于诊断面板。
  final List<String> trace;

  /// 可选的机器可读错误码（如 `auth-required` / `unsupported`），来自插件语义错误。
  final String? code;

  @override
  String toString() => message;
}

class SearchResult {
  const SearchResult({required this.tracks, required this.total, this.hasMore});

  final List<Track> tracks;
  final int total;

  /// 源显式告诉宿主是否还有下一页；为空时沿用 count/total 的旧判定。
  final bool? hasMore;
}

/// 错误码：来源不支持该可选能力（旧插件未实现歌单搜索等）。
const String kSourceErrorUnsupported = 'unsupported';

/// 错误码：该来源需要登录后才能完成这次调用。
const String kSourceErrorAuthRequired = 'auth-required';

class PlaylistSearchResult {
  const PlaylistSearchResult({
    required this.playlists,
    required this.total,
    this.hasMore,
  });

  final List<SearchPlaylist> playlists;
  final int total;
  final bool? hasMore;
}

/// 可选能力：支持搜索歌单和读取公开歌单曲目（`search@1` 兼容扩展）。
/// 不改 [MusicSourceClient] 原接口，第三方/测试替身不必全部跟着升级。
abstract interface class PlaylistSourceClient {
  Future<PlaylistSearchResult> searchPlaylists(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  });

  Future<SearchResult> getPublicPlaylistTracks(
    SearchPlaylist playlist, {
    int page = 1,
    int pageSize = 200,
  });
}

class LyricFetch {
  const LyricFetch({required this.raw, bool isKrc = false, this.format})
    : _legacyKrcFlag = isKrc;

  final String raw;
  final bool _legacyKrcFlag;

  /// 歌词格式：`lrc` / `krc` / `yrc` / `qrc` / `ttml`，未知为空。
  final String? format;

  bool get isKrc => _legacyKrcFlag || format == 'krc';
}

/// 单个音源客户端必须提供的三件事：搜索、取流、歌词。
/// 酷狗、QQ、酷我各自实现一份；聚合层只依赖这个接口。
abstract interface class MusicSourceClient {
  MusicSource get source;

  /// 最近一次取流的步骤记录，失败时用于诊断。
  List<String> get resolveTrace;

  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  });

  Future<PlayUrl> resolve(Track track);

  Future<LyricFetch?> lyric(Track track);
}

/// 可选能力：支持按用户音质偏好取流的官方客户端。
/// 不改 MusicSourceClient 原接口，第三方/测试替身不必全部跟着升级。
abstract interface class QualityAwareSourceClient {
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  );
}
