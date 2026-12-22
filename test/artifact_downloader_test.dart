import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/artifacts/artifact_downloader.dart';

void main() {
  late HttpServer server;
  late Directory tmp;
  const payload = 'hello-artifact-downloader-你好';

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ks_artifact_test_');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      final response = request.response;
      if (path == '/file') {
        final bytes = utf8.encode(payload);
        response.headers.contentType = ContentType('application', 'zip');
        response.contentLength = bytes.length;
        response.add(bytes);
        await response.close();
      } else if (path == '/redirect') {
        response.statusCode = 302;
        response.headers.set(HttpHeaders.locationHeader, '/file');
        await response.close();
      } else if (path == '/redirect-out') {
        response.statusCode = 302;
        response.headers.set(
          HttpHeaders.locationHeader,
          'http://example.invalid/file',
        );
        await response.close();
      } else if (path == '/json') {
        response.headers.contentType = ContentType.json;
        response.write('{"ok":true}');
        await response.close();
      } else if (path == '/404') {
        response.statusCode = 404;
        response.write('missing');
        await response.close();
      } else if (path == '/declared-big') {
        response.contentLength = 100;
        response.add(List<int>.filled(100, 65));
        await response.close();
      } else if (path == '/stream-big') {
        response.add(List<int>.filled(100, 66));
        await response.close();
      } else if (path == '/slow') {
        response.contentLength = 60;
        for (var i = 0; i < 6; i++) {
          response.add(List<int>.filled(10, 67));
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        await response.close();
      } else {
        response.statusCode = 404;
        await response.close();
      }
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (await tmp.exists()) await tmp.delete(recursive: true);
  });

  Uri uri(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

  bool allowLocal(Uri u) => u.scheme == 'http' && u.host == '127.0.0.1';

  test('下载写入文件并返回正确大小与 sha256', () async {
    final target = File('${tmp.path}/nested/out.zip');
    final progress = <int>[];
    final result = await ArtifactDownloader().download(
      uri('/file'),
      target,
      onProgress: (received, total) => progress.add(received),
      isCancelled: () => false,
      allowUri: allowLocal,
    );
    expect(await target.readAsString(), payload);
    expect(result.size, utf8.encode(payload).length);
    expect(result.sha256Hex, sha256.convert(utf8.encode(payload)).toString());
    expect(result.contentType, 'application/zip');
    expect(progress.first, 0);
    expect(progress.last, result.size);
  });

  test('重定向跟随到同源文件', () async {
    final target = File('${tmp.path}/redirect.zip');
    final result = await ArtifactDownloader().download(
      uri('/redirect'),
      target,
      onProgress: (_, _) {},
      isCancelled: () => false,
      allowUri: allowLocal,
    );
    expect(await target.readAsString(), payload);
    expect(result.sha256Hex, sha256.convert(utf8.encode(payload)).toString());
  });

  test('默认仅允许 HTTPS，HTTP 地址直接拒绝且不落盘', () async {
    final target = File('${tmp.path}/no.zip');
    await expectLater(
      ArtifactDownloader().download(
        uri('/file'),
        target,
        onProgress: (_, _) {},
        isCancelled: () => false,
      ),
      throwsA(
        isA<ArtifactDownloadException>().having(
          (ArtifactDownloadException e) => e.message,
          'message',
          contains('HTTPS'),
        ),
      ),
    );
    expect(await target.exists(), isFalse);
  });

  test('重定向到非允许协议会被拒绝', () async {
    final target = File('${tmp.path}/out.zip');
    await expectLater(
      ArtifactDownloader().download(
        uri('/redirect-out'),
        target,
        onProgress: (_, _) {},
        isCancelled: () => false,
        allowUri: allowLocal,
      ),
      throwsA(isA<ArtifactDownloadException>()),
    );
    expect(await target.exists(), isFalse);
  });

  test('非 200 状态报错且不留下半成品', () async {
    final target = File('${tmp.path}/404.zip');
    await expectLater(
      ArtifactDownloader().download(
        uri('/404'),
        target,
        onProgress: (_, _) {},
        isCancelled: () => false,
        allowUri: allowLocal,
      ),
      throwsA(
        isA<ArtifactDownloadException>().having(
          (ArtifactDownloadException e) => e.message,
          'message',
          contains('404'),
        ),
      ),
    );
    expect(await target.exists(), isFalse);
  });

  test('声明长度超上限时提前拒绝', () async {
    final target = File('${tmp.path}/big.zip');
    await expectLater(
      ArtifactDownloader().download(
        uri('/declared-big'),
        target,
        onProgress: (_, _) {},
        isCancelled: () => false,
        maxBytes: 50,
        allowUri: allowLocal,
      ),
      throwsA(isA<ArtifactDownloadException>()),
    );
    expect(await target.exists(), isFalse);
  });

  test('流式超出上限时中断并清理文件', () async {
    final target = File('${tmp.path}/stream-big.zip');
    await expectLater(
      ArtifactDownloader().download(
        uri('/stream-big'),
        target,
        onProgress: (_, _) {},
        isCancelled: () => false,
        maxBytes: 50,
        allowUri: allowLocal,
      ),
      throwsA(isA<ArtifactDownloadException>()),
    );
    expect(await target.exists(), isFalse);
  });

  test('取消下载抛 ArtifactCancelled 并清理目标文件', () async {
    final target = File('${tmp.path}/cancel.zip');
    var cancelled = false;
    await expectLater(
      ArtifactDownloader().download(
        uri('/slow'),
        target,
        onProgress: (received, _) {
          if (received > 0) cancelled = true;
        },
        isCancelled: () => cancelled,
        allowUri: allowLocal,
      ),
      throwsA(isA<ArtifactCancelled>()),
    );
    expect(await target.exists(), isFalse);
  });

  test('fetchText 读取文本并限制体积与状态码', () async {
    final text = await ArtifactDownloader().fetchText(
      uri('/json'),
      allowUri: allowLocal,
    );
    expect(jsonDecode(text), {'ok': true});

    await expectLater(
      ArtifactDownloader().fetchText(
        uri('/json'),
        allowUri: allowLocal,
        maxBytes: 3,
      ),
      throwsA(
        isA<ArtifactDownloadException>().having(
          (ArtifactDownloadException e) => e.message,
          'message',
          contains('过大'),
        ),
      ),
    );
    await expectLater(
      ArtifactDownloader().fetchText(uri('/404'), allowUri: allowLocal),
      throwsA(isA<ArtifactDownloadException>()),
    );
  });
}
