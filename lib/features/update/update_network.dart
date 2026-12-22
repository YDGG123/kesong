import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/artifacts/artifact_downloader.dart';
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
    : _client = client ?? _defaultClient() {
    _downloader = ArtifactDownloader(client: _client, userAgent: _userAgent);
  }

  final HttpClient _client;
  late final ArtifactDownloader _downloader;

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
    try {
      await _downloader.download(
        uri,
        target,
        onProgress: onProgress,
        isCancelled: isCancelled,
        expectedTotal: expectedTotal,
      );
    } on ArtifactCancelled {
      throw const UpdateCancelled();
    } on ArtifactDownloadException catch (error) {
      throw UpdateException(error.message);
    }
  }
}
