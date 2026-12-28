import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/widgets/kesong_image_headers.dart';
import 'package:kesong/core/widgets/kesong_network_image.dart';

/// 1x1 透明 PNG，用来验证解码链路完整可用。
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('网易云图床请求只带一个浏览器 UA，不会再附带 Dart 默认 UA', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null; // 解除 flutter_test 的 400 拦截，走真实本机 HTTP。
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seenUa = <List<String>>[];
    final seenPaths = <String>[];
    server.listen((request) async {
      seenPaths.add(request.uri.path);
      seenUa.add(List<String>.of(request.headers['user-agent'] ?? const []));
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('image', 'png')
        ..add(_tinyPng);
      await request.response.close();
    });

    final url = 'http://127.0.0.1:${server.port}/cover.png';
    final provider = KesongNetworkImageProvider(
      url,
      headers: kesongImageHeaders('https://p1.music.126.net/cover.jpg'),
    );
    expect(provider.headers, isNotNull, reason: '网易云图床应带浏览器 UA');

    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<ImageInfo>();
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info);
      },
      onError: (Object error, StackTrace? stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    final info = await completer.future.timeout(const Duration(seconds: 5));
    expect(info.image.width, 1);
    expect(info.image.height, 1);
    stream.removeListener(listener);

    expect(seenPaths, <String>['/cover.png']);
    expect(seenUa, hasLength(1));
    expect(seenUa.single, <String>[
      kKesongBrowserImageUserAgent,
    ], reason: '必须覆盖 dart:io 默认 UA，而不是追加成两个值');
    // 相同地址与请求头复用同一个缓存 key，避免列表滑动反复重新下载。
    final same = KesongNetworkImageProvider(
      url,
      headers: Map<String, String>.of(kKesongBrowserImageHeaders),
    );
    expect(same, provider);
    expect(same.hashCode, provider.hashCode);
  });

  test('非网易云图床不额外覆盖 UA，按普通请求正常加载', () async {
    final previousOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = previousOverrides);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final seenUa = <List<String>>[];
    server.listen((request) async {
      seenUa.add(List<String>.of(request.headers['user-agent'] ?? const []));
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType('image', 'png')
        ..add(_tinyPng);
      await request.response.close();
    });

    final url = 'http://127.0.0.1:${server.port}/other.png';
    final provider = KesongNetworkImageProvider(
      url,
      headers: kesongImageHeaders('https://y.gtimg.cn/music/photo/1.jpg'),
    );
    expect(provider.headers, isNull);

    final stream = provider.resolve(const ImageConfiguration());
    final completer = Completer<ImageInfo>();
    final listener = ImageStreamListener(
      (info, _) {
        if (!completer.isCompleted) completer.complete(info);
      },
      onError: (Object error, StackTrace? stack) {
        if (!completer.isCompleted) completer.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    final info = await completer.future.timeout(const Duration(seconds: 5));
    expect(info.image.width, 1);
    stream.removeListener(listener);
    expect(seenUa, hasLength(1));
    expect(seenUa.single, hasLength(1));
  });
}
