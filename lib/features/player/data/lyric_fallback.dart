import '../models/track.dart';
import 'kesong_http.dart';
import 'source_models.dart';

/// 最后的歌词兜底：主源、换源、跨源搜索都拿不到歌词时，再按歌名/歌手问一次公共歌词库。
abstract interface class LyricFallbackProvider {
  Future<LyricFetch?> fetch(Track track);
}

/// LrcAPI 公共接口（https://docs.lrc.cx），按歌名 + 歌手返回纯文本 LRC。
class LrcApiLyricFallback implements LyricFallbackProvider {
  LrcApiLyricFallback({KesongHttpClient? http, Uri? endpoint})
    : _http = http ?? KesongHttpClient(),
      _endpoint = endpoint ?? Uri.parse('https://api.lrc.cx/lyrics');

  static const String _userAgent = 'KesongMusic/2.0 (Flutter; lyric fallback)';
  static final RegExp _timestamp = RegExp(
    r'\[\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?\]',
  );

  final KesongHttpClient _http;
  final Uri _endpoint;

  @override
  Future<LyricFetch?> fetch(Track track) async {
    final title = track.title.trim();
    if (title.isEmpty) return null;
    final artist = track.artist.trim();
    final uri = _endpoint.replace(
      queryParameters: <String, String>{
        'title': title,
        if (artist.isNotEmpty) 'artist': artist,
      },
    );
    final body = await _http.getString(
      uri,
      headers: const <String, String>{'User-Agent': _userAgent},
      timeout: const Duration(seconds: 8),
      retries: 0,
    );
    final raw = body.replaceFirst('\uFEFF', '').trim();
    if (raw.isEmpty || !_timestamp.hasMatch(raw)) return null;
    return LyricFetch(raw: raw, isKrc: false, format: 'lrc');
  }
}
