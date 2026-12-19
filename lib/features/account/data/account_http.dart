import 'dart:async';
import 'dart:convert';
import 'dart:io';

class AccountHttpResponse {
  const AccountHttpResponse({
    required this.status,
    required this.text,
    required this.bytes,
    required this.headers,
  });

  final int status;
  final String text;
  final List<int> bytes;
  final Map<String, String> headers;

  bool get ok => status >= 200 && status < 300;

  Object? get json {
    try {
      return jsonDecode(text);
    } on FormatException {
      return null;
    }
  }
}

/// 账号接口专用的轻量 HTTP：要自定义请求头、原始 body、读响应头（ssa-code）、读二进制。
class AccountHttp {
  AccountHttp({HttpClient? client}) : _client = client ?? _default();

  final HttpClient _client;

  static HttpClient _default() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 15)
      ..autoUncompress = true;
  }

  Future<AccountHttpResponse> send(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const <String, String>{},
    List<int>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      final uri = Uri.parse(url);
      final request = await _client.openUrl(method, uri).timeout(timeout);
      request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
      headers.forEach((key, value) => request.headers.set(key, value));
      if (body != null) request.add(body);
      final response = await request.close().timeout(timeout);
      final bytes = await response
          .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk))
          .timeout(timeout);
      final map = <String, String>{};
      response.headers.forEach((name, values) {
        map[name.toLowerCase()] = values.join(',');
      });
      return AccountHttpResponse(
        status: response.statusCode,
        text: utf8.decode(bytes, allowMalformed: true),
        bytes: bytes,
        headers: map,
      );
    } on TimeoutException {
      throw const AccountHttpException('请求超时，请检查网络后重试');
    } on SocketException {
      throw const AccountHttpException('网络连接失败，请检查网络后重试');
    } on HandshakeException {
      throw const AccountHttpException('安全连接失败，请稍后重试');
    } on HttpException catch (error) {
      throw AccountHttpException('网络请求失败：${error.message}');
    }
  }

  Future<AccountHttpResponse> postJson(
    String url,
    Object body, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 10),
  }) {
    return send(
      url,
      method: 'POST',
      headers: <String, String>{'content-type': 'application/json', ...headers},
      body: utf8.encode(jsonEncode(body)),
      timeout: timeout,
    );
  }

  Future<AccountHttpResponse> postText(
    String url,
    String body, {
    Map<String, String> headers = const <String, String>{},
    Duration timeout = const Duration(seconds: 10),
  }) {
    return send(
      url,
      method: 'POST',
      headers: <String, String>{'content-type': 'application/json', ...headers},
      body: utf8.encode(body),
      timeout: timeout,
    );
  }
}

class AccountHttpException implements Exception {
  const AccountHttpException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 把 query 拼到 URL，值按字符串编码。
String withQuery(String base, Map<String, Object?> params) {
  final uri = Uri.parse(base);
  final query = params.map(
    (key, value) => MapEntry(key, value is String ? value : '$value'),
  );
  return uri
      .replace(
        queryParameters: <String, String>{...uri.queryParameters, ...query},
      )
      .toString();
}
