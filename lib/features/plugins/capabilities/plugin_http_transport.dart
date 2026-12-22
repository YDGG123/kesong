import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../models/plugin_error.dart';

/// `host.net.fetch` 的一次底层 HTTP 响应。
class PluginHttpResponseData {
  const PluginHttpResponseData({
    required this.status,
    required this.headers,
    required this.setCookies,
    required this.body,
  });

  final int status;

  /// 响应头（键统一小写；多个同名头用 `, ` 连接）。
  final Map<String, String> headers;
  final List<String> setCookies;
  final Uint8List body;
}

/// 可替换的 HTTP 传输层：真实实现走 dart:io，测试用 Fake 注入。
abstract interface class PluginHttpTransport {
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  });
}

class IoPluginHttpTransport implements PluginHttpTransport {
  IoPluginHttpTransport({HttpClient? client}) : _client = client ?? _create();

  final HttpClient _client;

  static HttpClient _create() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 15)
      ..autoUncompress = true;
  }

  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) async {
    try {
      final request = await _client.openUrl(method, url).timeout(timeout);
      request.followRedirects = false;
      headers.forEach((key, value) => request.headers.set(key, value));
      if (body != null && body.isNotEmpty) {
        request.add(body);
      }
      final response = await request.close().timeout(timeout);
      final headerMap = <String, String>{};
      response.headers.forEach((name, values) {
        headerMap[name.toLowerCase()] = values.join(', ');
      });
      final setCookies =
          response.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        builder.add(chunk);
        if (builder.length > maxBytes) {
          throw const PluginException(
            PluginErrorCodes.network,
            '响应过大（上限 8 MB）',
          );
        }
      }
      return PluginHttpResponseData(
        status: response.statusCode,
        headers: headerMap,
        setCookies: setCookies,
        body: builder.takeBytes(),
      );
    } on PluginException {
      rethrow;
    } on TimeoutException {
      throw const PluginException(PluginErrorCodes.network, '请求超时，请检查网络后重试');
    } on HandshakeException {
      throw const PluginException(PluginErrorCodes.network, '安全连接失败，请稍后重试');
    } on SocketException {
      throw const PluginException(PluginErrorCodes.network, '网络连接失败，请检查网络后重试');
    } on HttpException catch (error) {
      throw PluginException(
        PluginErrorCodes.network,
        '网络请求失败：${error.message}',
      );
    } on ArgumentError catch (error) {
      throw PluginException(
        PluginErrorCodes.invalidArgument,
        '请求参数不合法：${error.message}',
      );
    } catch (error) {
      throw const PluginException(PluginErrorCodes.network, '网络请求失败');
    }
  }

  void close() => _client.close(force: true);
}
