import '../models/track.dart';
import 'kesong_http.dart';
import 'source_models.dart';

/// 第三方/官方给的链接不一定真是整首：有的给试听片段，有的给一段广告，有的直接返回网页。
Future<PlayUrl> probePlayUrl(
  KesongHttpClient http,
  String rawUrl, {
  required double seconds,
  required String format,
  required Map<String, String> headers,
}) async {
  final raw = rawUrl.trim();
  final local = RegExp(
    r'^http://(127\.0\.0\.1|localhost)([:/]|$)',
    caseSensitive: false,
  ).hasMatch(raw);
  final url = local
      ? raw
      : raw.replaceFirst(RegExp(r'^http://', caseSensitive: false), 'https://');
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    throw const SourceException('播放地址格式不对');
  }

  final probe = await http.probe(uri, headers: headers);
  if (!probe.ok) {
    throw SourceException('链接打不开（HTTP ${probe.statusCode}）');
  }
  final type = probe.contentType.split(';').first.trim();
  if (type.isNotEmpty &&
      !RegExp(
        r'audio|video|octet-stream|mpegurl',
        caseSensitive: false,
      ).hasMatch(type)) {
    throw SourceException('返回的不是音频（$type）');
  }

  final total = probe.totalBytes;
  int? bitrate;
  var partial = false;
  if (total > 0 && seconds > 0) {
    bitrate = ((total * 8) / seconds / 1000).round() * 1000;
    partial = bitrate < 40000;
  }
  return PlayUrl(
    url: url,
    format: format,
    bitrate: bitrate,
    headers: headers,
    partial: partial,
  );
}
