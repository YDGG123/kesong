import '../models/quality_preference.dart';
import '../models/track.dart';
import 'moe_http.dart';
import 'play_probe.dart';
import 'source_models.dart';

/// 社区解析器：官方接口拿不到（会员曲/下架）或只给试听时，向第三方接口再要一次地址。
abstract interface class CommunityResolver {
  String get id;

  /// 界面上给用户看的名字。
  String get name;

  Set<MusicSource> get supports;

  Future<PlayUrl> resolve(Track track);
}

/// 可选能力：社区解析器按用户音质偏好选档位，拿不到就逐级降。
abstract interface class QualityAwareResolver {
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  );
}

const String _desktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36';

/// QQ 音乐：vkeys.cn 公共接口（它自己维护 QQ 账号，能补会员曲）。
class QqVkeysResolver implements CommunityResolver, QualityAwareResolver {
  QqVkeysResolver({MoeHttpClient? http, Uri? endpoint})
    : _http = http ?? MoeHttpClient(),
      _endpoint =
          endpoint ?? Uri.parse('https://api.vkeys.cn/music/tencent/song/link');

  /// 8 = 320k，4 = 192k，2 = 48k；高音质拿不到就逐级降。
  static const List<String> _qualities = <String>['8', '4', '2'];

  /// 标准省流从 192k 起步，不再冲 320k；高品/无损优先仍从 320k 起。
  static const List<String> _standardQualities = <String>['4', '2'];

  final MoeHttpClient _http;
  final Uri _endpoint;

  @override
  String get id => 'vkeys';

  @override
  String get name => 'vkeys';

  @override
  Set<MusicSource> get supports => const <MusicSource>{MusicSource.qq};

  @override
  Future<PlayUrl> resolve(Track track) => _resolveLevels(track, _qualities);

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) {
    final levels = switch (preference) {
      AudioQualityPreference.standard => _standardQualities,
      _ => _qualities,
    };
    return _resolveLevels(track, levels);
  }

  Future<PlayUrl> _resolveLevels(Track track, List<String> levels) async {
    PlayUrl? partial;
    var lastMessage = '';
    for (final quality in levels) {
      Object? body;
      try {
        body = await _http.getJson(
          _endpoint.replace(
            queryParameters: <String, String>{
              'mid': track.ref,
              'quality': quality,
            },
          ),
          headers: const <String, String>{'User-Agent': _desktopUa},
          timeout: const Duration(seconds: 8),
        );
      } on MoeHttpException catch (error) {
        lastMessage = error.message;
        break;
      }
      if (body is! Map) {
        lastMessage = '返回格式异常';
        continue;
      }
      final code = _asInt(body['code']);
      final data = body['data'];
      final url = data is Map ? data['url'] : null;
      if (code != 0 || url is! String || url.isEmpty) {
        lastMessage = '${body['message'] ?? 'code $code'}';
        // 110001 是它自己的 QQ 账号被风控，换音质也没用。
        if (code == 110001) break;
        continue;
      }
      try {
        final play = await probePlayUrl(
          _http,
          url,
          seconds: track.duration ?? 0,
          format: 'mp3',
          headers: const <String, String>{'User-Agent': _desktopUa},
        );
        if (!play.partial) return play;
        partial ??= play;
      } on MoeHttpException catch (error) {
        lastMessage = error.message;
      } on SourceException catch (error) {
        lastMessage = error.message;
      }
    }
    if (partial != null) return partial;
    throw SourceException(
      lastMessage.isEmpty ? 'vkeys 没给地址' : 'vkeys：$lastMessage',
    );
  }

  static int _asInt(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? 0;
  }
}

/// 酷我：海棠接口。酷我官方常只回十几秒试听，它能拿到完整文件。
class KuwoHaitangResolver implements CommunityResolver, QualityAwareResolver {
  KuwoHaitangResolver({MoeHttpClient? http, Uri? endpoint})
    : _http = http ?? MoeHttpClient(),
      _endpoint =
          endpoint ?? Uri.parse('https://musicapi.haitangw.net/music/kw.php');

  /// 先要无损，不行再降 320、128。
  static const List<String> _levels = <String>['flac', '320', '128'];
  static const List<String> _highLevels = <String>['320', '128'];
  static const List<String> _standardLevels = <String>['128'];

  final MoeHttpClient _http;
  final Uri _endpoint;

  @override
  String get id => 'haitang';

  @override
  String get name => '海棠';

  @override
  Set<MusicSource> get supports => const <MusicSource>{MusicSource.kuwo};

  @override
  Future<PlayUrl> resolve(Track track) => _resolveLevels(track, _levels);

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) {
    final levels = switch (preference) {
      AudioQualityPreference.lossless => _levels,
      AudioQualityPreference.high => _highLevels,
      AudioQualityPreference.standard => _standardLevels,
    };
    return _resolveLevels(track, levels);
  }

  Future<PlayUrl> _resolveLevels(Track track, List<String> levels) async {
    PlayUrl? partial;
    var lastMessage = '';
    for (final level in levels) {
      Object? body;
      try {
        body = await _http.getJson(
          _endpoint.replace(
            queryParameters: <String, String>{
              'id': track.ref,
              'level': level,
              'type': 'json',
            },
          ),
          headers: const <String, String>{'User-Agent': _desktopUa},
          timeout: const Duration(seconds: 10),
        );
      } on MoeHttpException catch (error) {
        lastMessage = error.message;
        break;
      }
      if (body is! Map) {
        lastMessage = '返回格式异常';
        continue;
      }
      final code = _asInt(body['code']);
      final data = body['data'];
      final url = data is Map ? data['url'] : null;
      if (code != 200 || url is! String || url.isEmpty) {
        lastMessage = '${body['msg'] ?? 'code $code'}';
        continue;
      }
      final format =
          RegExp(r'\.m4a(\?|$)', caseSensitive: false).hasMatch(url) ||
              url.contains('mp4')
          ? 'm4a'
          : 'mp3';
      try {
        final play = await probePlayUrl(
          _http,
          url,
          seconds: track.duration ?? 0,
          format: format,
          headers: const <String, String>{'User-Agent': _desktopUa},
        );
        if (!play.partial) return play;
        partial ??= play;
      } on MoeHttpException catch (error) {
        lastMessage = error.message;
      } on SourceException catch (error) {
        lastMessage = error.message;
      }
    }
    if (partial != null) return partial;
    throw SourceException(lastMessage.isEmpty ? '海棠没给地址' : '海棠：$lastMessage');
  }

  static int _asInt(Object? raw) {
    if (raw is num) return raw.toInt();
    return int.tryParse('${raw ?? ''}') ?? 0;
  }
}

List<CommunityResolver> defaultCommunityResolvers() => <CommunityResolver>[
  QqVkeysResolver(),
  KuwoHaitangResolver(),
];
