import '../../plugins/lx/lx_stream_probe.dart';
import '../models/track.dart';
import 'kesong_http.dart';
import 'source_models.dart';

/// 第三方/官方给的链接不一定真是整首：有的给试听片段，有的给一段广告，有的直接返回网页。
/// 统一用 Range 探测文件总大小，按「大小 ÷ 时长」反推码率，低于 40kbps 视为片段。
///
/// 约定（M73 修正）：
/// - 不擅自把 `http://` 改写成 `https://`（原链接什么协议就用什么协议探测和播放，与设计文档一致）；
/// - 用响应前几个字节魔数辅助识别真实格式（修正 `fLaC` 被标成 `audio/x-ogg`、或 `.flac` 链接实为 mp3 的情况）；
/// - 非 2xx/3xx 或明确是网页/JSON 时抛 [SourceException]，由调用方决定是否保留候选兜底。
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
