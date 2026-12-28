/// 网络图片请求头：部分图床（如网易云音乐 CDN）会按 User-Agent 拦截默认的
/// Dart/Flutter 客户端，直接返回 403；表现为同一张封面缓存成文件后能显示、
/// 未缓存时列表与歌单卡片里却是占位图。这里给受影响的域名带上常见浏览器 UA。
const String kKesongBrowserImageUserAgent =
    'Mozilla/5.0 (iPhone; CPU iPhone OS 16_4 like Mac OS X) '
    'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.4 '
    'Mobile/15E148 Safari/604.1';

const Map<String, String> kKesongBrowserImageHeaders = <String, String>{
  'User-Agent': kKesongBrowserImageUserAgent,
};

/// 按图片地址返回需要的请求头；不需要额外请求头时返回 null。
Map<String, String>? kesongImageHeaders(String url) {
  final host = Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';
  if (host.isEmpty) return null;
  if (host == 'music.126.net' || host.endsWith('.music.126.net')) {
    return kKesongBrowserImageHeaders;
  }
  return null;
}
