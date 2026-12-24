import 'dart:io';

import '../models/plugin_error.dart';

typedef LxHostResolver = Future<List<InternetAddress>> Function(String host);

/// 洛雪兼容网络通道的公网地址守卫：字面 IP 与 DNS 解析结果都必须是公网地址。
class LxNetworkGuard {
  LxNetworkGuard({LxHostResolver? resolver})
    : _resolver = resolver ?? InternetAddress.lookup;

  final LxHostResolver _resolver;

  /// 校验 URL 并返回解析后的 [Uri]；不合规抛 [PluginException]。
  Future<Uri> ensureAllowedUrl(String rawUrl, {required bool allowHttp}) async {
    final text = rawUrl.trim();
    final uri = Uri.tryParse(text);
    if (uri == null || !uri.hasScheme) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'url 格式不合法',
      );
    }
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'https' && scheme != 'http') {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        '仅允许 HTTP / HTTPS 地址',
      );
    }
    if (scheme == 'http' && !allowHttp) {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        '该脚本已关闭 HTTP 兼容，当前仅允许 HTTPS 请求',
      );
    }
    var host = uri.host.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    if (host.isEmpty) {
      throw const PluginException(PluginErrorCodes.invalidArgument, 'url 缺少域名');
    }
    final literal = InternetAddress.tryParse(host);
    if (literal != null) {
      if (!isPublicAddress(literal)) {
        throw const PluginException(
          PluginErrorCodes.hostNotAllowed,
          '仅允许访问公网地址，已拦截内网 / 保留地址',
        );
      }
      return uri;
    }
    if (host == 'localhost' ||
        host.endsWith('.localhost') ||
        host.endsWith('.local') ||
        host.endsWith('.internal') ||
        host.endsWith('.lan') ||
        !host.contains('.')) {
      throw const PluginException(
        PluginErrorCodes.hostNotAllowed,
        '仅允许访问公网地址，已拦截内网 / 本地地址',
      );
    }
    List<InternetAddress> addresses;
    try {
      addresses = await _resolver(host);
    } catch (_) {
      throw const PluginException(PluginErrorCodes.network, '域名解析失败，请检查网络后重试');
    }
    if (addresses.isEmpty) {
      throw const PluginException(PluginErrorCodes.network, '域名解析失败，请检查网络后重试');
    }
    for (final address in addresses) {
      if (!isPublicAddress(address)) {
        throw const PluginException(
          PluginErrorCodes.hostNotAllowed,
          '域名解析到内网 / 保留地址，已拦截',
        );
      }
    }
    return uri;
  }

  /// 便捷判定：非法或非公网返回 false。
  Future<bool> isAllowedUrl(String rawUrl, {required bool allowHttp}) async {
    try {
      await ensureAllowedUrl(rawUrl, allowHttp: allowHttp);
      return true;
    } on PluginException {
      return false;
    }
  }

  static bool isPublicAddress(InternetAddress address) {
    final bytes = address.rawAddress;
    if (address.type == InternetAddressType.IPv4 && bytes.length == 4) {
      return _isPublicIpv4(bytes);
    }
    if (address.type == InternetAddressType.IPv6 && bytes.length == 16) {
      return _isPublicIpv6(bytes);
    }
    return false;
  }

  static bool _isPublicIpv4(List<int> b) {
    final a = b[0];
    final c = b[1];
    if (a == 0 || a == 10 || a == 127) return false;
    if (a == 100 && c >= 64 && c <= 127) return false;
    if (a == 169 && c == 254) return false;
    if (a == 172 && c >= 16 && c <= 31) return false;
    if (a == 192 && c == 168) return false;
    if (a == 192 && c == 0 && (b[2] == 0 || b[2] == 2)) return false;
    if (a == 198 && (c == 18 || c == 19)) return false;
    if (a == 198 && c == 51 && b[2] == 100) return false;
    if (a == 203 && c == 0 && b[2] == 113) return false;
    if (a >= 224) return false;
    return true;
  }

  static bool _isPublicIpv6(List<int> b) {
    // :: 与 ::1、IPv4 兼容地址
    var firstTwelveZero = true;
    for (var i = 0; i < 12; i++) {
      if (b[i] != 0) {
        firstTwelveZero = false;
        break;
      }
    }
    if (firstTwelveZero) return false;
    // IPv4 映射地址 ::ffff:a.b.c.d
    var mapped = true;
    for (var i = 0; i < 10; i++) {
      if (b[i] != 0) {
        mapped = false;
        break;
      }
    }
    if (mapped && b[10] == 0xff && b[11] == 0xff) {
      return _isPublicIpv4(b.sublist(12));
    }
    // NAT64 64:ff9b::/96：纯 IPv6 蜂窝网络（iPhone 5G + DNS64）会把 IPv4 域名
    // 解析成这个前缀的合成地址。它本身是公网 IPv4 的映射，取出后 4 字节按 IPv4
    // 规则判定；64:ff9b:1::/48 等本地用途 NAT64 前缀仍拦截。
    if (b[0] == 0x00 && b[1] == 0x64 && b[2] == 0xff && b[3] == 0x9b) {
      final wellKnown =
          b[4] == 0 &&
          b[5] == 0 &&
          b[6] == 0 &&
          b[7] == 0 &&
          b[8] == 0 &&
          b[9] == 0 &&
          b[10] == 0 &&
          b[11] == 0;
      if (!wellKnown) return false;
      return _isPublicIpv4(b.sublist(12));
    }
    if (b[0] == 0xff) return false; // 组播
    if (b[0] == 0xfe && (b[1] & 0xc0) == 0x80) return false; // 链路本地 fe80::/10
    if ((b[0] & 0xfe) == 0xfc) return false; // 唯一本地 fc00::/7
    if (b[0] == 0x20 && b[1] == 0x01 && b[2] == 0x0d && b[3] == 0xb8) {
      return false; // 文档地址 2001:db8::/32
    }
    return true;
  }
}
