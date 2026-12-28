import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 下载进度：已接收字节数与总长度（服务端未给 Content-Length 时为 null）。
typedef ArtifactProgressCallback = void Function(int received, int? total);

/// 用户取消下载（调用方用 `isCancelled` 返回 true 触发）。
class ArtifactCancelled implements Exception {
  const ArtifactCancelled();

  @override
  String toString() => '下载已取消';
}

/// 下载/拉取文本失败；[message] 可直接展示给用户。
class ArtifactDownloadException implements Exception {
  const ArtifactDownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

class DownloadedArtifact {
  const DownloadedArtifact({
    required this.file,
    required this.sha256Hex,
    required this.size,
    this.contentType,
  });

  final File file;
  final String sha256Hex;
  final int size;
  final String? contentType;
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

/// 通用文件下载器：流式写文件 + 流式 SHA-256 + 进度/取消/大小上限/重定向协议校验。
/// 更新安装包、插件包与插件源索引共用；不引入第三方依赖。
class ArtifactDownloader {
  ArtifactDownloader({
    HttpClient? client,
    this.userAgent = _defaultUserAgent,
    this.maxRedirects = 5,
  }) : _client = client ?? _createClient();

  final HttpClient _client;
  final String userAgent;
  final int maxRedirects;

  static const String _defaultUserAgent =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/120.0 Safari/537.36';

  static HttpClient _createClient() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 20)
      ..autoUncompress = true;
  }

  /// 拉取小体积文本（清单/索引），限制 [maxBytes]，只接受 200。
  Future<String> fetchText(
    Uri uri, {
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = 2 * 1024 * 1024,
    bool Function(Uri uri)? allowUri,
  }) async {
    final resolved = await _openFollowingRedirects(
      uri,
      timeout: timeout,
      allowUri: allowUri,
      accept: 'application/json, */*',
    );
    final response = resolved.response;
    try {
      if (response.statusCode != 200) {
        await response.drain<void>().catchError((_) {});
        throw ArtifactDownloadException('请求失败（HTTP ${response.statusCode}）');
      }
      final builder = BytesBuilder(copy: false);
      var total = 0;
      await for (final chunk in response.timeout(timeout)) {
        total += chunk.length;
        if (total > maxBytes) {
          throw const ArtifactDownloadException('响应内容过大');
        }
        builder.add(chunk);
      }
      return utf8.decode(builder.takeBytes(), allowMalformed: true);
    } on ArtifactDownloadException {
      rethrow;
    } on TimeoutException {
      throw const ArtifactDownloadException('请求超时，请检查网络后重试');
    } on HandshakeException {
      throw const ArtifactDownloadException('安全连接失败，请稍后重试');
    } on SocketException {
      throw const ArtifactDownloadException('网络连接失败，请检查网络后重试');
    } on HttpException catch (error) {
      throw ArtifactDownloadException('请求失败：${error.message}');
    }
  }

  /// 下载到 [target]；成功返回文件、大小与 SHA-256（小写 hex）。失败/取消时清理目标文件。
  Future<DownloadedArtifact> download(
    Uri uri,
    File target, {
    required ArtifactProgressCallback onProgress,
    required bool Function() isCancelled,
    int? expectedTotal,
    int maxBytes = 32 * 1024 * 1024,
    Duration timeout = const Duration(seconds: 15),
    Duration idleTimeout = const Duration(seconds: 25),
    bool Function(Uri uri)? allowUri,
  }) async {
    IOSink? sink;
    try {
      final resolved = await _openFollowingRedirects(
        uri,
        timeout: timeout,
        allowUri: allowUri,
        accept: '*/*',
      );
      final response = resolved.response;
      final total = response.contentLength > 0
          ? response.contentLength
          : expectedTotal;
      if (response.statusCode != 200) {
        await response.drain<void>().catchError((_) {});
        throw ArtifactDownloadException('下载失败（HTTP ${response.statusCode}）');
      }
      if (total != null && total > maxBytes) {
        await response.drain<void>().catchError((_) {});
        throw const ArtifactDownloadException('文件超过 32 MB 上限');
      }
      await target.parent.create(recursive: true);
      if (await target.exists()) await target.delete();
      sink = target.openWrite();
      final digestSink = _DigestSink();
      final hashInput = sha256.startChunkedConversion(digestSink);
      var received = 0;
      onProgress(0, total);
      await for (final chunk in response.timeout(idleTimeout)) {
        if (isCancelled()) throw const ArtifactCancelled();
        received += chunk.length;
        if (received > maxBytes) {
          throw const ArtifactDownloadException('文件超过 32 MB 上限');
        }
        sink.add(chunk);
        hashInput.add(chunk);
        onProgress(received, total);
      }
      hashInput.close();
      await sink.flush();
      await sink.close();
      sink = null;
      if (isCancelled()) throw const ArtifactCancelled();
      final digest = digestSink.value;
      if (digest == null) {
        throw const ArtifactDownloadException('下载失败，请稍后重试');
      }
      return DownloadedArtifact(
        file: target,
        sha256Hex: digest.toString(),
        size: received,
        contentType: response.headers.contentType?.mimeType,
      );
    } on ArtifactCancelled {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      rethrow;
    } on ArtifactDownloadException {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      rethrow;
    } on TimeoutException {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      throw const ArtifactDownloadException('下载超时，请检查网络后重试');
    } on HandshakeException {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      throw const ArtifactDownloadException('下载失败：安全连接异常');
    } on SocketException {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      throw const ArtifactDownloadException('下载失败：网络连接中断');
    } on HttpException catch (error) {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      throw ArtifactDownloadException('下载失败：${error.message}');
    } on FileSystemException {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      throw const ArtifactDownloadException('文件保存失败，请检查存储空间');
    } catch (_) {
      await _closeQuietly(sink);
      await _deleteQuietly(target);
      throw const ArtifactDownloadException('下载失败，请稍后重试');
    }
  }

  Future<_OpenedResponse> _openFollowingRedirects(
    Uri uri, {
    required Duration timeout,
    required String accept,
    bool Function(Uri uri)? allowUri,
  }) async {
    var current = uri;
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (allowUri == null) {
        if (current.scheme != 'https') {
          throw const ArtifactDownloadException('下载地址仅支持 HTTPS');
        }
      } else if (!allowUri(current)) {
        throw const ArtifactDownloadException('下载地址仅支持 HTTPS');
      }
      final request = await _client.getUrl(current).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, userAgent);
      request.headers.set(HttpHeaders.acceptHeader, accept);
      request.followRedirects = false;
      final response = await request.close().timeout(timeout);
      if (_isRedirect(response.statusCode)) {
        final location = response.headers.value(HttpHeaders.locationHeader);
        await response.drain<void>().catchError((_) {});
        if (location == null || location.isEmpty) {
          throw const ArtifactDownloadException('下载失败：重定向缺少地址');
        }
        final next = current.resolve(location);
        if (next.scheme != 'https' && allowUri == null) {
          throw const ArtifactDownloadException('重定向目标仅允许 HTTPS');
        }
        current = next;
        continue;
      }
      return _OpenedResponse(response);
    }
    throw const ArtifactDownloadException('下载失败：重定向次数过多');
  }

  static bool _isRedirect(int status) =>
      status == 301 ||
      status == 302 ||
      status == 303 ||
      status == 307 ||
      status == 308;

  Future<void> _closeQuietly(IOSink? sink) async {
    if (sink == null) return;
    try {
      await sink.close();
    } catch (_) {}
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

class _OpenedResponse {
  _OpenedResponse(this.response);

  final HttpClientResponse response;
}
