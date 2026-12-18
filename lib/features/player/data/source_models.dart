import '../models/quality_preference.dart';
import '../models/track.dart';

/// 音源层统一异常：message 是直接能给用户看的中文原因。
class SourceException implements Exception {
  const SourceException(this.message, {this.trace = const <String>[]});

  final String message;

  /// 换源/社区解析的步骤记录，用于诊断面板。
  final List<String> trace;

  @override
  String toString() => message;
}

class SearchResult {
  const SearchResult({required this.tracks, required this.total});

  final List<Track> tracks;
  final int total;
}

class LyricFetch {
  const LyricFetch({required this.raw, required this.isKrc});

  final String raw;
  final bool isKrc;
}

/// 单个音源客户端必须提供的三件事：搜索、取流、歌词。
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
abstract interface class QualityAwareSourceClient {
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  );
}
