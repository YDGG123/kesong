import 'dart:convert';

/// 一条 Cookie（按插件隔离的持久化罐，存 `kesong-plugin-data/<id>/cookies.json`）。
class PluginCookie {
  const PluginCookie({
    required this.name,
    required this.value,
    required this.domain,
    this.path = '/',
    this.expiresAt,
    this.secure = true,
    this.httpOnly = false,
    this.hostOnly = true,
  });

  final String name;
  final String value;
  final String domain;
  final String path;

  /// Unix 毫秒；null 表示会话 Cookie（仍会持久化，直到插件清掉；跨启动保留）。
  final int? expiresAt;
  final bool secure;
  final bool httpOnly;

  /// true 表示只对 domain 完全相同的 host 生效（没有 Domain= 属性时）。
  final bool hostOnly;

  bool get isExpired =>
      expiresAt != null && DateTime.now().millisecondsSinceEpoch > expiresAt!;

  bool matches(Uri uri) {
    final host = uri.host.toLowerCase();
    final d = domain.toLowerCase();
    final domainOk = hostOnly ? host == d : (host == d || host.endsWith('.$d'));
    if (!domainOk) return false;
    final pathOk =
        uri.path == path ||
        uri.path.startsWith(path.endsWith('/') ? path : '$path/');
    if (!pathOk) return false;
    if (secure && uri.scheme != 'https') return false;
    return !isExpired;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    if (expiresAt != null) 'expiresAt': expiresAt,
    'secure': secure,
    'httpOnly': httpOnly,
    'hostOnly': hostOnly,
  };

  /// 给 `host.net.cookies.list()` 的简化视图。
  Map<String, dynamic> toPublicJson() => <String, dynamic>{
    'name': name,
    'value': value,
    'domain': domain,
    'path': path,
    if (expiresAt != null) 'expiresAt': expiresAt,
    'secure': secure,
    'httpOnly': httpOnly,
  };

  static PluginCookie? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final value = raw['value'];
    final domain = raw['domain'];
    if (name is! String || value is! String || domain is! String) return null;
    return PluginCookie(
      name: name,
      value: value,
      domain: domain,
      path: raw['path'] is String && (raw['path'] as String).isNotEmpty
          ? raw['path'] as String
          : '/',
      expiresAt: raw['expiresAt'] is num
          ? (raw['expiresAt'] as num).toInt()
          : null,
      secure: raw['secure'] != false,
      httpOnly: raw['httpOnly'] == true,
      hostOnly: raw['hostOnly'] != false,
    );
  }
}

/// 每个插件独立的 Cookie 罐：按 RFC 6265 的最小子集匹配域名/路径。
class PluginCookieJar {
  PluginCookieJar({List<PluginCookie> initial = const <PluginCookie>[]})
    : _cookies = List<PluginCookie>.of(initial) {
    _pruneExpired();
  }

  final List<PluginCookie> _cookies;

  List<PluginCookie> get cookies => List<PluginCookie>.unmodifiable(_cookies);

  void _pruneExpired() => _cookies.removeWhere((cookie) => cookie.isExpired);

  /// 为发往 [uri] 的请求拼 Cookie 头；没有匹配返回 null。
  String? headerFor(Uri uri) {
    _pruneExpired();
    final matched = _cookies.where((cookie) => cookie.matches(uri)).toList()
      ..sort((a, b) => b.path.length.compareTo(a.path.length));
    if (matched.isEmpty) return null;
    return matched.map((cookie) => '${cookie.name}=${cookie.value}').join('; ');
  }

  /// 解析响应里的 Set-Cookie 头并写入罐子。返回是否有变化。
  bool absorb(Uri uri, List<String> setCookieHeaders) {
    var changed = false;
    for (final header in setCookieHeaders) {
      changed = _absorbOne(uri, header) || changed;
    }
    if (changed) _pruneExpired();
    return changed;
  }

  bool _absorbOne(Uri uri, String header) {
    final parts = header.split(';');
    final first = parts.first;
    final eq = first.indexOf('=');
    if (eq <= 0) return false;
    final name = first.substring(0, eq).trim();
    final value = first.substring(eq + 1).trim();
    if (name.isEmpty) return false;
    final defaultDomain = uri.host.toLowerCase();
    var domain = defaultDomain;
    var path = _defaultPath(uri.path);
    var hostOnly = true;
    int? expiresAt;
    var secure = false;
    var httpOnly = false;
    var expired = false;
    for (final rawAttr in parts.skip(1)) {
      final attr = rawAttr.trim();
      if (attr.isEmpty) continue;
      final idx = attr.indexOf('=');
      final key = (idx < 0 ? attr : attr.substring(0, idx))
          .trim()
          .toLowerCase();
      final attrValue = idx < 0 ? '' : attr.substring(idx + 1).trim();
      switch (key) {
        case 'domain':
          final cleaned = attrValue
              .replaceFirst(RegExp(r'^\.+'), '')
              .toLowerCase();
          if (cleaned.isNotEmpty) {
            // 只接受与请求 host 同域或父域的 Domain。
            if (defaultDomain != cleaned &&
                !defaultDomain.endsWith('.$cleaned')) {
              return false;
            }
            domain = cleaned;
            hostOnly = false;
          }
        case 'path':
          if (attrValue.startsWith('/')) path = attrValue;
        case 'max-age':
          final seconds = int.tryParse(attrValue);
          if (seconds != null) {
            if (seconds <= 0) {
              expired = true;
            } else {
              expiresAt =
                  DateTime.now().millisecondsSinceEpoch + seconds * 1000;
            }
          }
        case 'expires':
          final parsed = _parseHttpDate(attrValue);
          if (parsed != null) expiresAt = parsed;
        case 'secure':
          secure = true;
        case 'httponly':
          httpOnly = true;
      }
    }
    _cookies.removeWhere(
      (c) => c.name == name && c.domain == domain && c.path == path,
    );
    if (expired) return true;
    _cookies.add(
      PluginCookie(
        name: name,
        value: value,
        domain: domain,
        path: path,
        expiresAt: expiresAt,
        secure: secure,
        httpOnly: httpOnly,
        hostOnly: hostOnly,
      ),
    );
    return true;
  }

  static String _defaultPath(String uriPath) {
    if (!uriPath.startsWith('/') || uriPath.isEmpty) return '/';
    final lastSlash = uriPath.lastIndexOf('/');
    if (lastSlash <= 0) return '/';
    return uriPath.substring(0, lastSlash);
  }

  static int? _parseHttpDate(String text) {
    final ms = DateTime.tryParse(text)?.millisecondsSinceEpoch;
    if (ms != null) return ms;
    // 常见格式：Wed, 21 Oct 2015 07:28:00 GMT（RFC 1123）DateTime.tryParse 已覆盖；
    // 其余格式解析失败时忽略（会按会话 Cookie 处理）。
    return null;
  }

  /// 手动设置：不传 domain 时按 host 同名、hostOnly；不传 path 时 `/`。
  PluginCookie set(String name, String value, {String? domain, String? path}) {
    final d = (domain == null || domain.trim().isEmpty)
        ? ''
        : domain.trim().replaceFirst(RegExp(r'^\.+'), '').toLowerCase();
    final targetDomain = d.isEmpty ? 'localhost' : d;
    final targetPath = (path == null || path.isEmpty || !path.startsWith('/'))
        ? '/'
        : path;
    _cookies.removeWhere(
      (c) => c.name == name && c.domain == targetDomain && c.path == targetPath,
    );
    final cookie = PluginCookie(
      name: name,
      value: value,
      domain: targetDomain,
      path: targetPath,
      hostOnly: true,
    );
    _cookies.add(cookie);
    return cookie;
  }

  /// 设 Cookie 时如果只有 name（无 domain），尽量沿用该名字已有 Cookie 的 domain；
  /// 都没有时返回 null，由调用方报 invalid-argument。
  bool setByName(String name, String value, {String? domain, String? path}) {
    if (domain == null || domain.isEmpty) {
      final existing = _cookies.where((c) => c.name == name).toList();
      if (existing.isEmpty) return false;
      final base = existing.first;
      _cookies.removeWhere(
        (c) => c.name == name && c.domain == base.domain && c.path == base.path,
      );
      _cookies.add(
        PluginCookie(
          name: name,
          value: value,
          domain: base.domain,
          path: base.path,
          expiresAt: base.expiresAt,
          secure: base.secure,
          httpOnly: base.httpOnly,
          hostOnly: base.hostOnly,
        ),
      );
      return true;
    }
    set(name, value, domain: domain, path: path);
    return true;
  }

  /// 按名字删除（不分域名/路径）。
  bool remove(String name) {
    final before = _cookies.length;
    _cookies.removeWhere((c) => c.name == name);
    return _cookies.length != before;
  }

  /// 取指定名字的第一个未过期 Cookie。
  PluginCookie? getByName(String name) {
    _pruneExpired();
    for (final cookie in _cookies) {
      if (cookie.name == name) return cookie;
    }
    return null;
  }

  void clear() => _cookies.clear();

  String encode() =>
      jsonEncode(_cookies.map((cookie) => cookie.toJson()).toList());

  static List<PluginCookie> decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const <PluginCookie>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <PluginCookie>[];
      return decoded
          .map(PluginCookie.fromJson)
          .whereType<PluginCookie>()
          .toList();
    } on FormatException {
      return const <PluginCookie>[];
    }
  }
}
