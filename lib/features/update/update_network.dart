import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'update_manifest.dart';

typedef UpdateProgressCallback = void Function(int received, int? total);

abstract class UpdateNetwork {
  Future<String> fetchText(Uri uri);

  Future<void> download(
    Uri uri,
    File target, {
    required UpdateProgressCallback onProgress,
    required bool Function() isCancelled,
    int? expectedTotal,
  });
}

/// 基于 dart:io HttpClient 的轻量更新网络实现（不额外引入第三方依赖）。
class HttpUpdateNetwork implements UpdateNetwork {
  HttpUpdateNetwork({HttpClient? client})
    : _client = client ?? _defaultClient();

  final HttpClient _client;

  static HttpClient _defaultClient() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 20)
      ..autoUncompress = true;
  }

  static const String _userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';

  @override
  Future<String> fetchText(Uri uri) async {
    try {
      final request = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json, */*');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw UpdateException('检查更新失败（HTTP ${response.statusCode}）');
      }
      return text;
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('检查更新超时，请检查网络后重试');
    } on HandshakeException {
      throw const UpdateException('安全连接失败，请稍后重试');
    } on SocketException {
      throw const UpdateException('网络连接失败，请检查网络后重试');
    } on HttpException catch (error) {
      throw UpdateException('检查更新失败：${error.message}');
    } catch (_) {
      throw const UpdateException('检查更新失败，请稍后重试');
    }
  }

  @override
  Future<void> download(
    Uri uri,
    File target, {
    required UpdateProgressCallback onProgress,
    required bool Function() isCancelled,
    int? expectedTotal,
  }) async {
    IOSink? sink;
    try {
      final request = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 15));
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, '*/*');
      final response = await request.close().timeout(
        const Duration(seconds: 15),
      );
      if (response.statusCode != 200) {
        throw UpdateException('下载失败（HTTP ${response.statusCode}）');
      }
      final total = response.contentLength > 0
          ? response.contentLength
          : expectedTotal;
      await target.parent.create(recursive: true);
      if (await target.exists()) await target.delete();
      sink = target.openWrite();
      var received = 0;
      onProgress(0, total);
      await for (final chunk in response.timeout(const Duration(seconds: 25))) {
        if (isCancelled()) throw const UpdateCancelled();
        sink.add(chunk);
        received += chunk.length;
        onProgress(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      if (isCancelled()) throw const UpdateCancelled();
    } on UpdateException {
      await _closeQuietly(sink);
      rethrow;
    } on UpdateCancelled {
      await _closeQuietly(sink);
      rethrow;
    } on TimeoutException {
      await _closeQuietly(sink);
      throw const UpdateException('下载超时，请检查网络后重试');
    } on HandshakeException {
      await _closeQuietly(sink);
      throw const UpdateException('下载失败：安全连接异常');
    } on SocketException {
      await _closeQuietly(sink);
      throw const UpdateException('下载失败：网络连接中断');
    } on HttpException catch (error) {
      await _closeQuietly(sink);
      throw UpdateException('下载失败：${error.message}');
    } on FileSystemException {
      await _closeQuietly(sink);
      throw const UpdateException('安装包保存失败，请检查存储空间');
    } catch (_) {
      await _closeQuietly(sink);
      throw const UpdateException('下载失败，请稍后重试');
    }
  }

  Future<void> _closeQuietly(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {
      // 忽略关闭临时文件的错误，交给上层统一提示。
    }
  }
}
