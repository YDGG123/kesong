import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 统一的网络错误：带一句给用户看的中文原因与可选 HTTP 状态码。
class KesongHttpException implements Exception {
  const KesongHttpException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// 探测播放地址用的轻量响应：只看状态码、文件总大小与类型，不下载内容。
class HttpProbeResult {
  const HttpProbeResult({
    required this.statusCode,
    required this.contentLength,
    required this.contentRange,
    required this.contentType,
  });

  final int statusCode;
  final int contentLength;
  final String contentRange;
  final String contentType;

  bool get ok => statusCode >= 200 && statusCode < 400;

  int get totalBytes {
    final slash = contentRange.lastIndexOf('/');
    if (slash >= 0) {
      final parsed = int.tryParse(contentRange.substring(slash + 1).trim());
      if (parsed != null && parsed > 0) return parsed;
    }
    return contentLength > 0 ? contentLength : 0;
  }
}

/// 轻量 HTTP 客户端：统一 UA、超时、UTF-8 解码与一次重试。
class KesongHttpClient {
  KesongHttpClient({HttpClient? client}) : _client = client ?? _defaultClient();

  final HttpClient _client;

  static HttpClient _defaultClient() {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..idleTimeout = const Duration(seconds: 15)
      ..autoUncompress = true;
    return client;
  }

  static const String defaultUserAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';

  Future<String> getString(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
    int retries = 1,
    bool throwOnHttpError = true,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        final request = await _client.getUrl(uri).timeout(timeout);
        request.headers.set(
          HttpHeaders.userAgentHeader,
          headers?['User-Agent'] ?? defaultUserAgent,
        );
        if (headers != null) {
          headers.forEach((key, value) {
            if (key.toLowerCase() != 'user-agent') {
              request.headers.set(key, value);
            }
          });
        }
        final response = await request.close().timeout(timeout);
        final text = await utf8.decoder.bind(response).join().timeout(timeout);
        if (throwOnHttpError && response.statusCode != 200) {
          final error = KesongHttpException(
            '服务器返回 HTTP ${response.statusCode}',
            statusCode: response.statusCode,
          );
          final transient =
              response.statusCode >= 500 || response.statusCode == 429;
          if (!transient || attempt >= retries) throw error;
          lastError = error;
        } else {
          return text;
        }
      } on KesongHttpException {
        rethrow;
      } on TimeoutException {
        lastError = const KesongHttpException('请求超时，请检查网络后重试');
      } on SocketException {
        lastError = const KesongHttpException('网络连接失败，请检查网络后重试');
      } on HandshakeException {
        lastError = const KesongHttpException('安全连接失败，请稍后重试');
      } on HttpException catch (error) {
        lastError = KesongHttpException('网络请求失败：${error.message}');
      } catch (error) {
        lastError = KesongHttpException('网络请求失败：$error');
      }
      if (attempt < retries) {
        await Future<void>.delayed(const Duration(milliseconds: 260));
      }
    }
    throw lastError ?? const KesongHttpException('网络请求失败');
  }

  Future<Object?> getJson(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
    int retries = 1,
  }) async {
    final text = await getString(
      uri,
      headers: headers,
      timeout: timeout,
      retries: retries,
    );
    try {
      return jsonDecode(text);
    } on FormatException {
      throw const KesongHttpException('返回内容不是有效的 JSON');
    }
  }

  Future<Object?> postJson(
    Uri uri,
    Object body, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
    int retries = 1,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        final request = await _client.postUrl(uri).timeout(timeout);
        request.headers.contentType = ContentType.json;
        request.headers.set(
          HttpHeaders.userAgentHeader,
          headers?['User-Agent'] ?? defaultUserAgent,
        );
        if (headers != null) {
          headers.forEach((key, value) {
            if (key.toLowerCase() != 'user-agent' &&
                key.toLowerCase() != 'content-type') {
              request.headers.set(key, value);
            }
          });
        }
        request.add(utf8.encode(jsonEncode(body)));
        final response = await request.close().timeout(timeout);
        final text = await utf8.decoder.bind(response).join().timeout(timeout);
        if (response.statusCode != 200) {
          final error = KesongHttpException(
            '服务器返回 HTTP ${response.statusCode}',
            statusCode: response.statusCode,
          );
          final transient =
              response.statusCode >= 500 || response.statusCode == 429;
          if (!transient || attempt >= retries) throw error;
          lastError = error;
        } else {
          try {
            return jsonDecode(text);
          } on FormatException {
            throw const KesongHttpException('返回内容不是有效的 JSON');
          }
        }
      } on KesongHttpException {
        rethrow;
      } catch (error) {
        lastError = _friendlyError(error);
      }
      if (attempt < retries) {
        await Future<void>.delayed(const Duration(milliseconds: 260));
      }
    }
    throw lastError ?? const KesongHttpException('网络请求失败');
  }

  /// 用 Range: bytes=0-1023 探测播放链接是否有效，并拿文件总大小估算码率。
  Future<HttpProbeResult> probe(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      final request = await _client.getUrl(uri).timeout(timeout);
      request.headers.set(
        HttpHeaders.userAgentHeader,
        headers?['User-Agent'] ?? defaultUserAgent,
      );
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-1023');
      if (headers != null) {
        headers.forEach((key, value) {
          final lower = key.toLowerCase();
          if (lower != 'user-agent' && lower != 'range') {
            request.headers.set(key, value);
          }
        });
      }
      final response = await request.close().timeout(timeout);
      final result = HttpProbeResult(
        statusCode: response.statusCode,
        contentLength: response.contentLength,
        contentRange:
            response.headers.value(HttpHeaders.contentRangeHeader) ?? '',
        contentType:
            response.headers.value(HttpHeaders.contentTypeHeader) ?? '',
      );
      await response.drain<void>().timeout(timeout);
      return result;
    } catch (error) {
      throw _friendlyError(error);
    }
  }

  static KesongHttpException _friendlyError(Object error) {
    if (error is KesongHttpException) return error;
    if (error is TimeoutException) {
      return const KesongHttpException('请求超时，请检查网络后重试');
    }
    if (error is SocketException) {
      return const KesongHttpException('网络连接失败，请检查网络后重试');
    }
    if (error is HandshakeException) {
      return const KesongHttpException('安全连接失败，请稍后重试');
    }
    if (error is HttpException) {
      return KesongHttpException('网络请求失败：${error.message}');
    }
    return KesongHttpException('网络请求失败：$error');
  }

  void close() => _client.close(force: true);
}
