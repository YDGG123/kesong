import 'dart:convert';

import '../models/quality_preference.dart';
import '../models/track.dart';
import 'moe_http.dart';
import 'source_models.dart';

/// QQ 音乐匿名接口（旧版 M1 实测可用的三个公开端点）。
class QqClient implements MusicSourceClient, QualityAwareSourceClient {
  QqClient({
    MoeHttpClient? http,
    Uri? searchEndpoint,
    Uri? vkeyEndpoint,
    Uri? lyricEndpoint,
  }) : _http = http ?? MoeHttpClient(),
       _searchEndpoint =
           searchEndpoint ??
           Uri.parse('https://c.y.qq.com/soso/fcgi-bin/search_cp'),
       _vkeyEndpoint =
           vkeyEndpoint ?? Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
       _lyricEndpoint =
           lyricEndpoint ??
           Uri.parse(
             'https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg',
           );

  static const String userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 16_4 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.4 Mobile/15E148 Safari/604.1';
  static const String referer = 'https://y.qq.com/';
  static const String guid = '10000';

  final MoeHttpClient _http;
  final Uri _searchEndpoint;
  final Uri _vkeyEndpoint;
  final Uri _lyricEndpoint;
  final List<String> _trace = <String>[];

  @override
  MusicSource get source => MusicSource.qq;

  @override
  List<String> get resolveTrace => List<String>.unmodifiable(_trace);

  static const Map<String, String> _webHeaders = <String, String>{
    'User-Agent': userAgent,
    'Referer': referer,
  };

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final uri = _searchEndpoint.replace(
      queryParameters: <String, String>{
        'w': keyword,
        'format': 'json',
        'p': '$page',
        'n': '$pageSize',
        'cr': '1',
        't': '0',
        'aggr': '1',
        'lossless': '0',
        'flag_qc': '0',
      },
    );
    final body = await _http.getJson(uri, headers: _webHeaders);
    if (body is! Map) throw const SourceException('QQ 音乐搜索返回格式异常');
    final code = _asInt(body['code']);
    final data = body['data'];
    final song = data is Map ? data['song'] : null;
    if (code != 0 || song is! Map) {
      throw SourceException('QQ 音乐搜索没返回数据（code ${body['code'] ?? '未知'}）');
    }
    final rawList = song['list'];
    final tracks = <Track>[];
    if (rawList is List) {
      for (final item in rawList) {
        final track = _trackFromSearchItem(item);
        if (track != null) tracks.add(track);
      }
    }
    return SearchResult(
      tracks: tracks,
      total: mathMax(_asInt(song['totalnum']), tracks.length),
    );
  }

  Track? _trackFromSearchItem(Object? raw) {
    if (raw is! Map) return null;
    final mid = raw['songmid'];
    if (mid is! String || mid.isEmpty) return null;
    final title = '${raw['songname'] ?? ''}'.trim();
    if (title.isEmpty) return null;
    final singers = <String>[];
    String? firstSingerMid;
    final singerRaw = raw['singer'];
    if (singerRaw is List) {
      for (final singer in singerRaw) {
        if (singer is Map) {
          final name = '${singer['name'] ?? ''}'.trim();
          if (name.isNotEmpty) singers.add(name);
          final midValue = '${singer['mid'] ?? ''}'.trim();
          if (firstSingerMid == null && midValue.isNotEmpty) {
            firstSingerMid = midValue;
          }
        }
      }
    }
    final albumMid = '${raw['albummid'] ?? ''}'.trim();
    final pay = raw['pay'];
    final vip = pay is Map && _asInt(pay['payplay']) == 1;
    final duration = _asInt(raw['interval']).toDouble();
    // 无专辑的现场/片段（albummid 为空）退回首位歌手头像，避免封面显示占位音符。
    final cover = albumMid.isNotEmpty
        ? 'https://y.qq.com/music/photo_new/T002R300x300M000$albumMid.jpg'
        : (firstSingerMid != null
              ? 'https://y.qq.com/music/photo_new/T001R300x300M000$firstSingerMid.jpg'
              : null);
    return Track(
      id: 'qq:$mid',
      source: MusicSource.qq,
      title: title,
      artist: singers.isEmpty ? '未知歌手' : singers.join('、'),
      album: _nonEmpty(raw['albumname']),
      cover: cover,
      duration: duration > 0 ? duration : null,
      ref: mid,
      quality: _qualityOf(raw),
      vip: vip,
    );
  }

  static String _qualityOf(Map<Object?, Object?> raw) {
    if (_asInt(raw['sizeflac']) > 0) return 'flac';
    if (_asInt(raw['size320']) > 0) return '320k';
    return '128k';
  }

  /// 官方 vkey 的常规入口（不带文件名，保持旧能力：给什么就用什么）。
  @override
  Future<PlayUrl> resolve(Track track) async {
    _trace.clear();
    try {
      final play = await _fetchVkey(track, filename: null);
      _trace.add('qq vkey: 成功');
      return play;
    } on _VkeyFailure catch (failure) {
      _trace.add('qq vkey: ${failure.message}');
      throw SourceException(failure.message);
    }
  }

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    _trace.clear();
    final plan = switch (preference) {
      AudioQualityPreference.lossless => _kLosslessPlan,
      AudioQualityPreference.high => _kHighPlan,
      AudioQualityPreference.standard => _kStandardPlan,
    };
    _VkeyFailure? lastFailure;
    for (final quality in plan) {
      try {
        final play = await _fetchVkey(
          track,
          filename: '${quality.prefix}${track.ref}${track.ref}.${quality.ext}',
          bitrate: quality.bitrate,
          format: quality.ext,
        );
        _trace.add('qq vkey: 成功（${quality.label}）');
        return play;
      } on _VkeyFailure catch (failure) {
        lastFailure = failure;
        _trace.add('qq vkey: ${quality.label}不可用（${failure.message}）');
        // 会员/下架换档位也没用，别浪费时间连续请求。
        if (failure.fatal) throw SourceException(failure.message);
      }
    }
    // 指定文件名都没拿到时回落到老接口，宁可给默认音质也别放不了。
    try {
      final play = await _fetchVkey(track, filename: null);
      _trace.add('qq vkey: 成功（默认音质）');
      return play;
    } on _VkeyFailure catch (failure) {
      final message = lastFailure?.fatal == true
          ? lastFailure!.message
          : failure.message;
      _trace.add('qq vkey: $message');
      throw SourceException(message);
    }
  }

  Future<PlayUrl> _fetchVkey(
    Track track, {
    required String? filename,
    int? bitrate,
    String? format,
  }) async {
    final param = <String, Object>{
      'guid': guid,
      'songmid': <String>[track.ref],
      'songtype': <int>[0],
      'uin': '0',
      'loginflag': 1,
      'platform': '20',
      if (filename != null) 'filename': <String>[filename],
    };
    final body = <String, Object>{
      'req_0': <String, Object>{
        'module': 'vkey.GetVkeyServer',
        'method': 'CgiGetVkey',
        'param': param,
      },
      'comm': <String, Object>{'uin': 0, 'format': 'json', 'ct': 24, 'cv': 0},
    };
    final raw = await _http.postJson(
      _vkeyEndpoint,
      body,
      headers: _webHeaders,
      timeout: const Duration(seconds: 10),
    );
    if (raw is! Map) {
      _trace.add('qq vkey: 返回格式异常');
      throw const _VkeyFailure('QQ 音乐取流返回格式异常');
    }
    final req0 = raw['req_0'];
    final data = req0 is Map ? req0['data'] : null;
    final infos = data is Map ? data['midurlinfo'] : null;
    final info = infos is List && infos.isNotEmpty ? infos.first : null;
    final purl = info is Map ? info['purl'] : null;
    if (purl is! String || purl.isEmpty) {
      final code = info is Map ? _asInt(info['result']) : 0;
      final message = switch (code) {
        104003 => 'QQ 音乐这边要会员，放不了整首',
        101404 => 'QQ 音乐里这首歌已下架',
        _ => 'QQ 音乐没给直链（${code > 0 ? code : '未知'}）',
      };
      throw _VkeyFailure(message, fatal: code == 104003 || code == 101404);
    }
    final sipRaw = data is Map ? data['sip'] : null;
    final sip = sipRaw is List && sipRaw.isNotEmpty && sipRaw.first is String
        ? sipRaw.first as String
        : 'http://aqqmusic.tc.qq.com/';
    final url = '$sip$purl'.replaceFirst(
      RegExp(r'^http://', caseSensitive: false),
      'https://',
    );
    return PlayUrl(
      url: url,
      format: format ?? 'm4a',
      bitrate: bitrate,
      headers: const <String, String>{'User-Agent': userAgent},
    );
  }

  @override
  Future<LyricFetch?> lyric(Track track) async {
    final uri = _lyricEndpoint.replace(
      queryParameters: <String, String>{
        'songmid': track.ref,
        'pcachetime': '${DateTime.now().millisecondsSinceEpoch}',
        'g_tk': '5381',
        'loginUin': '0',
        'hostUin': '0',
        'format': 'json',
        'inCharset': 'utf8',
        'outCharset': 'utf-8',
        'notice': '0',
        'platform': 'yqq.json',
        'needNewCode': '0',
      },
    );
    final body = await _http.getJson(uri, headers: _webHeaders);
    if (body is! Map) throw const SourceException('QQ 音乐歌词返回格式异常');
    final lyric = body['lyric'];
    if (lyric is! String || lyric.isEmpty) return null;
    String text;
    try {
      text = utf8
          .decode(base64Decode(lyric.replaceAll(RegExp(r'\s+'), '')))
          .replaceFirst('\uFEFF', '');
    } catch (_) {
      throw const SourceException('QQ 音乐歌词解码失败');
    }
    if (text.trim().isEmpty) return null;
    return LyricFetch(raw: text, isKrc: false);
  }

  static int _asInt(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? 0;
  }

  static String? _nonEmpty(Object? raw) {
    final text = '${raw ?? ''}'.trim();
    return text.isEmpty ? null : text;
  }
}

int mathMax(int a, int b) => a > b ? a : b;

class _QqQuality {
  const _QqQuality(this.prefix, this.ext, this.label, this.bitrate);

  final String prefix;
  final String ext;
  final String label;
  final int bitrate;
}

const List<_QqQuality> _kLosslessPlan = <_QqQuality>[
  _QqQuality('F000', 'flac', '无损', 999000),
  _QqQuality('M800', 'mp3', '高品', 320000),
  _QqQuality('M500', 'mp3', '标准', 128000),
];

const List<_QqQuality> _kHighPlan = <_QqQuality>[
  _QqQuality('M800', 'mp3', '高品', 320000),
  _QqQuality('M500', 'mp3', '标准', 128000),
];

const List<_QqQuality> _kStandardPlan = <_QqQuality>[
  _QqQuality('M500', 'mp3', '标准', 128000),
];

class _VkeyFailure implements Exception {
  const _VkeyFailure(this.message, {this.fatal = false});

  final String message;
  final bool fatal;
}
