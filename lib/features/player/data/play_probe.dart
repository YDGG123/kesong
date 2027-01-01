import '../../plugins/lx/lx_stream_probe.dart';
import 'audio_format_guard.dart';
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
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    throw const SourceException('播放地址格式不对');
  }
  final encrypted = encryptedAudioFormat(url: raw, format: format);
  if (encrypted.isNotEmpty) {
    throw SourceException('音源返回了加密音频格式（$encrypted），无法直接播放');
  }

  final probe = await http.probe(uri, headers: headers);
  if (!probe.ok) {
    throw SourceException('链接打不开（HTTP ${probe.statusCode}）');
  }
  final detected = probeAudioFormat(
    url: raw,
    contentType: probe.contentType,
    headBytes: probe.headBytes,
  );
  final resolvedFormat = detected.isNotEmpty ? detected : format;
  if (isNonAudioStream(
    contentType: probe.contentType,
    headBytes: probe.headBytes,
    format: detected,
  )) {
    final type = probe.contentType.split(';').first.trim();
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
    url: raw,
    format: resolvedFormat,
    bitrate: bitrate,
    headers: headers,
    partial: partial,
  );
}
