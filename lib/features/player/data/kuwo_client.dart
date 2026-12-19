import 'dart:math';

import '../models/quality_preference.dart';
import '../models/track.dart';
import 'moe_http.dart';
import 'play_probe.dart';
import 'source_models.dart';

/// 酷我音乐匿名接口。
class KuwoClient implements MusicSourceClient, QualityAwareSourceClient {
  KuwoClient({
    MoeHttpClient? http,
    Uri? searchEndpoint,
    Uri? playEndpoint,
    Uri? lyricEndpoint,
  }) : _http = http ?? MoeHttpClient(),
       _searchEndpoint =
           searchEndpoint ?? Uri.parse('https://search.kuwo.cn/r.s'),
       _playEndpoint =
           playEndpoint ?? Uri.parse('https://antiserver.kuwo.cn/anti.s'),
       _lyricEndpoint =
           lyricEndpoint ??
           Uri.parse('https://m.kuwo.cn/newh5/singles/songinfoandlrc');

  static const String userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 16_4 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.4 Mobile/15E148 Safari/604.1';
  static const String _coverHost = 'https://img1.kuwo.cn/star/albumcover';
  static const String _artistCoverHost =
      'https://img1.kuwo.cn/star/starheads/500';

  final MoeHttpClient _http;
  final Uri _searchEndpoint;
  final Uri _playEndpoint;
  final Uri _lyricEndpoint;
  final List<String> _trace = <String>[];

  @override
  MusicSource get source => MusicSource.kuwo;

  @override
  List<String> get resolveTrace => List<String>.unmodifiable(_trace);

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final uri = _searchEndpoint.replace(
      queryParameters: <String, String>{
        'all': keyword,
        'ft': 'music',
        'itemset': 'web_2013',
        'client': 'kt',
        'pn': '${(page - 1) * pageSize}',
        'rn': '$pageSize',
        'rformat': 'json',
        'encoding': 'utf8',
        'vipver': '1',
        'show_copyright_off': '1',
        'pcmp4': '1',
        'isbang': '1',
        'mobi': '1',
      },
    );
    final body = await _http.getJson(
      uri,
      headers: const <String, String>{'User-Agent': userAgent},
    );
    if (body is! Map) throw const SourceException('酷我搜索返回格式异常');
    final rawList = body['abslist'];
    final tracks = <Track>[];
    if (rawList is List) {
      for (final item in rawList) {
        final track = _trackFromSearchItem(item);
        if (track != null) tracks.add(track);
      }
    }
    final total = _asInt(body['TOTAL']);
    return SearchResult(
      tracks: tracks,
      total: total > 0 ? total : tracks.length,
    );
  }

  Track? _trackFromSearchItem(Object? raw) {
    if (raw is! Map) return null;
    final rawRid = '${raw['MUSICRID'] ?? ''}'.trim();
    if (rawRid.isEmpty) return null;
    final ref = rawRid.replaceFirst(RegExp(r'^MUSIC_'), '');
    if (ref.isEmpty) return null;
    final title = '${raw['SONGNAME'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    final artist = '${raw['ARTIST'] ?? ''}'.trim();
    final album = '${raw['ALBUM'] ?? ''}'.trim();
    final pic = '${raw['web_albumpic_short'] ?? ''}'.trim();
    final artistPic = '${raw['web_artistpic_short'] ?? ''}'.trim();
    final duration = _asInt(raw['DURATION']).toDouble();
    return Track(
      id: 'kuwo:$ref',
      source: MusicSource.kuwo,
      title: _unescapeHtml(title),
      artist: artist.isEmpty ? '未知歌手' : _unescapeHtml(artist),
      album: album.isEmpty ? null : _unescapeHtml(album),
      cover: _coverOf(pic, artistPic),
      duration: duration > 0 ? duration : null,
      ref: ref,
      quality: _qualityOf('${raw['MINFO'] ?? ''}'),
      // 酷我的付费字段不稳定，真实是否完整在取流时探测大小判定。
      vip: false,
    );
  }

  /// 优先专辑封面；现场版/无专辑条目接口只给歌手图，用 500 号头像兜底，避免列表出现空封面。
  static String? _coverOf(String albumPic, String artistPic) {
    final useArtist = albumPic.isEmpty;
    final pic = useArtist ? artistPic : albumPic;
    if (pic.isEmpty) return null;
    if (pic.startsWith('http')) {
      return pic.replaceFirst(RegExp(r'^http://'), 'https://');
    }
    var path = pic.startsWith('/') ? pic.substring(1) : pic;
    // 歌手图字段自带尺寸段（如 120/s4s56/...），换成 500 号头像时去掉原尺寸段。
    if (useArtist) path = path.replaceFirst(RegExp(r'^\d+/'), '');
    final host = useArtist ? _artistCoverHost : _coverHost;
    return '$host/$path';
  }

  static String _qualityOf(String minfo) {
    if (RegExp(r'format:flac', caseSensitive: false).hasMatch(minfo)) {
      return 'flac';
    }
    var top = 0;
    for (final match in RegExp(r'bitrate:(\d+)').allMatches(minfo)) {
      final value = int.tryParse(match.group(1) ?? '') ?? 0;
      if (value > top) top = value;
    }
    if (top >= 320) return '320k';
    return '128k';
  }

  @override
  Future<PlayUrl> resolve(Track track) async {
    _trace.clear();
    return _resolveRequest(track, format: 'mp3');
  }

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    _trace.clear();
    final (format, br) = switch (preference) {
      AudioQualityPreference.lossless => ('flac', 'flac'),
      AudioQualityPreference.high => ('mp3', '320kmp3'),
      AudioQualityPreference.standard => ('mp3', '128kmp3'),
    };
    try {
      return await _resolveRequest(track, format: format, br: br);
    } on SourceException {
      // 档位参数被拒就退回默认请求，不因为挑音质把能放的歌弄放不了。
      _trace.clear();
      _trace.add('kuwo anti: ${preference.label}没拿到，回退默认');
      return _resolveRequest(track, format: 'mp3');
    }
  }

  Future<PlayUrl> _resolveRequest(
    Track track, {
    required String format,
    String? br,
  }) async {
    final uri = _playEndpoint.replace(
      queryParameters: <String, String>{
        'type': 'convert_url',
        'format': format,
        'br': ?br,
        'response': 'url',
        'rid': 'MUSIC_${track.ref}',
      },
    );
    String text;
    try {
      text = await _http.getString(
        uri,
        headers: const <String, String>{'User-Agent': userAgent},
        timeout: const Duration(seconds: 10),
      );
    } on MoeHttpException catch (error) {
      _trace.add('kuwo anti: ${error.message}');
      throw SourceException(error.message);
    }
    final rawUrl = text.trim();
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(rawUrl)) {
      final preview = rawUrl.length > 40 ? rawUrl.substring(0, 40) : rawUrl;
      final message = '酷我没给播放地址（${preview.isEmpty ? '空响应' : preview}）';
      _trace.add('kuwo anti: 无地址');
      throw SourceException(message);
    }
    final resolvedFormat =
        RegExp(r'\.flac(\?|$)', caseSensitive: false).hasMatch(rawUrl)
        ? 'flac'
        : format;
    try {
      final play = await probePlayUrl(
        _http,
        rawUrl,
        seconds: track.duration ?? 0,
        format: resolvedFormat,
        headers: const <String, String>{'User-Agent': userAgent},
      );
      _trace.add(
        play.partial
            ? 'kuwo anti: 只给到试听片段（${(play.bitrate ?? 0) ~/ 1000}kbps）'
            : 'kuwo anti: 成功',
      );
      return play;
    } on MoeHttpException catch (error) {
      _trace.add('kuwo anti: 探测失败（${error.message}）');
      throw SourceException('酷我直链打不开：${error.message}');
    } on SourceException catch (error) {
      _trace.add('kuwo anti: 探测失败（${error.message}）');
      rethrow;
    }
  }

  static final Random _random = Random();

  static String _requestId() => List<String>.generate(
    32,
    (_) => _random.nextInt(16).toRadixString(16),
  ).join();

  @override
  Future<LyricFetch?> lyric(Track track) async {
    // 酷我新版歌词接口需要 httpsStatus=1 和 reqId，且不能带 m.kuwo.cn 的 Referer。
    Object? lastBody;
    for (var attempt = 0; attempt < 3; attempt++) {
      final uri = _lyricEndpoint.replace(
        queryParameters: <String, String>{
          'musicId': track.ref,
          'httpsStatus': '1',
          'reqId': _requestId(),
        },
      );
      final body = await _http.getJson(
        uri,
        headers: const <String, String>{'User-Agent': userAgent},
      );
      lastBody = body;
      if (body is! Map) throw const SourceException('酷我歌词返回格式异常');
      final data = body['data'];
      final status = _asInt(body['status']);
      if (data == null && status != 0 && status != 200) {
        if (attempt < 2) continue;
        throw SourceException('酷我歌词查询失败（$status）');
      }
      final rawList = data is Map ? data['lrclist'] : null;
      if (rawList is! List || rawList.isEmpty) return null;
      final lines = <String>[];
      for (final item in rawList) {
        if (item is! Map) continue;
        final text = _unescapeHtml('${item['lineLyric'] ?? ''}').trim();
        if (text.isEmpty) continue;
        final sec = double.tryParse('${item['time'] ?? ''}') ?? 0;
        lines.add('${_stamp(sec)}$text');
      }
      if (lines.isEmpty) return null;
      return LyricFetch(raw: lines.join('\n'), isKrc: false);
    }
    if (lastBody is! Map) throw const SourceException('酷我歌词返回格式异常');
    return null;
  }

  static String _stamp(double seconds) {
    final safe = seconds.isFinite && seconds > 0 ? seconds : 0.0;
    final hundredths = (safe * 100).round();
    final min = hundredths ~/ 6000;
    final rest = hundredths % 6000;
    final sec = rest ~/ 100;
    final frac = rest % 100;
    return '[${min.toString().padLeft(2, '0')}:'
        '${sec.toString().padLeft(2, '0')}.'
        '${frac.toString().padLeft(2, '0')}]';
  }

  static String _unescapeHtml(String text) {
    if (!text.contains('&')) return text;
    var out = text
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&apos;', "'")
        .replaceAll('&#39;', "'");
    out = out.replaceAllMapped(RegExp(r'&#(\d+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '');
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    out = out.replaceAllMapped(RegExp(r'&#x([0-9a-fA-F]+);'), (m) {
      final code = int.tryParse(m.group(1) ?? '', radix: 16);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    });
    return out;
  }

  static int _asInt(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? 0;
  }
}
