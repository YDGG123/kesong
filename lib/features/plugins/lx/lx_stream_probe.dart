/// 洛雪脚本内候选链接流式探测的解析与判定辅助（纯函数，方便单测覆盖边界）。
///
/// 说明：
/// - 所有 `bitrate` 统一使用可颂全链路一致的 **bps**（如 128000 / 320000 / 1660000）；
/// - 优先看文件头魔数与 `Content-Range`，不盲信 CDN 的 `Content-Type` 或 URL 后缀；
/// - 只有明确返回 `text/html` / `application/json` 且文件头不是音频时才判为非音频。
library;

int? probeTotalBytes(Map<String, String> headers) {
  String? valueOf(String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value.trim();
    }
    return null;
  }

  final range = valueOf('content-range');
  if (range != null) {
    final slash = range.lastIndexOf('/');
    if (slash >= 0 && slash + 1 < range.length) {
      final total = int.tryParse(range.substring(slash + 1).trim());
      if (total != null && total > 0) return total;
    }
  }
  final len = valueOf('content-length');
  final parsed = len == null ? null : int.tryParse(len);
  return parsed != null && parsed > 0 ? parsed : null;
}

int? probeBitrateBps(int? totalBytes, double seconds) {
  if (totalBytes == null || totalBytes <= 0 || seconds <= 0) return null;
  return (((totalBytes * 8.0) / seconds) / 1000.0).round() * 1000;
}

/// 从魔数识别音频容器格式；识别不出再退回 URL 后缀或 Content-Type。
/// 魔数能证明是 MP3 时返回 `mp3`，能证明是 `fLaC` 时返回 `flac`。
String probeAudioFormat({
  required String url,
  String contentType = '',
  List<int> headBytes = const <int>[],
}) {
  if (headBytes.length >= 4 &&
      headBytes[0] == 0x66 &&
      headBytes[1] == 0x4C &&
      headBytes[2] == 0x61 &&
      headBytes[3] == 0x43) {
    return 'flac';
  }
  if (headBytes.length >= 4 &&
      headBytes[0] == 0x4F &&
      headBytes[1] == 0x67 &&
      headBytes[2] == 0x67 &&
      headBytes[3] == 0x53) {
    return 'ogg';
  }
  if (headBytes.length >= 12 &&
      headBytes[0] == 0x52 &&
      headBytes[1] == 0x49 &&
      headBytes[2] == 0x46 &&
      headBytes[3] == 0x46) {
    return 'wav';
  }
  if (headBytes.length >= 3 &&
      headBytes[0] == 0x49 &&
      headBytes[1] == 0x44 &&
      headBytes[2] == 0x33) {
    return 'mp3';
  }
  if (headBytes.length >= 2 &&
      headBytes[0] == 0xFF &&
      (headBytes[1] & 0xE0) == 0xE0) {
    return 'mp3';
  }
  if (headBytes.length >= 8 &&
      headBytes[4] == 0x66 &&
      headBytes[5] == 0x74 &&
      headBytes[6] == 0x79 &&
      headBytes[7] == 0x70) {
    return 'm4a';
  }

  final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
  final dot = path.lastIndexOf('.');
  final ext = dot >= 0 ? path.substring(dot + 1) : '';
  switch (ext) {
    case 'flac':
    case 'mp3':
    case 'ogg':
    case 'wav':
    case 'm4a':
    case 'aac':
      return ext;
  }
  final ct = contentType.toLowerCase();
  if (ct.contains('flac')) return 'flac';
  if (ct.contains('mpeg') || ct.contains('mp3')) return 'mp3';
  if (ct.contains('ogg')) return 'ogg';
  if (ct.contains('mp4') || ct.contains('m4a')) return 'm4a';
  return '';
}

/// 判断响应是否明显不是音频（错误页/JSON 报错）。
/// 只要魔数能证明是音频就一律放行（兼容 `application/x-flac`、错标 `audio/x-ogg` 的 CDN）。
bool isNonAudioStream({
  required String contentType,
  required List<int> headBytes,
  required String format,
}) {
  if (format == 'flac' ||
      format == 'mp3' ||
      format == 'ogg' ||
      format == 'wav') {
    // format 可能来自 URL 后缀，只有魔数匹配时才无条件豁免 Content-Type 检查。
    if (_hasAudioMagic(headBytes)) return false;
  }
  final ct = contentType.toLowerCase();
  if (ct.isEmpty) return false;
  if (ct.contains('audio') ||
      ct.contains('video') ||
      ct.contains('octet-stream') ||
      ct.contains('flac') ||
      ct.contains('ogg') ||
      ct.contains('mpegurl')) {
    return false;
  }
  if (ct.contains('text/html') ||
      ct.contains('application/json') ||
      ct.contains('text/plain') ||
      ct.startsWith('text/')) {
    return true;
  }
  // 其它自定义 `application/x-flac`、`application/octet-*` 等未知类型不武断拦截。
  return false;
}

bool _hasAudioMagic(List<int> b) {
  if (b.length >= 4 &&
      b[0] == 0x66 &&
      b[1] == 0x4C &&
      b[2] == 0x61 &&
      b[3] == 0x43) {
    return true;
  }
  if (b.length >= 4 &&
      b[0] == 0x4F &&
      b[1] == 0x67 &&
      b[2] == 0x67 &&
      b[3] == 0x53) {
    return true;
  }
  if (b.length >= 3 && b[0] == 0x49 && b[1] == 0x44 && b[2] == 0x33) {
    return true;
  }
  if (b.length >= 2 && b[0] == 0xFF && (b[1] & 0xE0) == 0xE0) return true;
  return false;
}
