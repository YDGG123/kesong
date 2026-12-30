/// 网络图片请求头：部分图床（如网易云音乐 CDN）会按 User-Agent 拦截默认的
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
