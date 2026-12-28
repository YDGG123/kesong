import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 支持覆盖请求头的网络图片 Provider。
///
/// Flutter 自带 `NetworkImage` 写入自定义请求头时用的是 `headers.add()`，而
/// dart:io 的 `HttpClient` 已经预置了 `User-Agent: Dart/x (dart:io)`，结果实际
/// 发出两个 User-Agent；按 UA 拦截图床的 CDN（如网易云 `*.music.126.net`）仍会
/// 判定为 Dart 客户端并返回 403。这里统一用 `headers.set()`，只发出浏览器 UA。
@immutable
class KesongNetworkImageProvider
    extends ImageProvider<KesongNetworkImageProvider> {
  const KesongNetworkImageProvider(this.url, {this.scale = 1.0, this.headers});

  final String url;
  final double scale;
  final Map<String, String>? headers;

  @override
  Future<KesongNetworkImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) {
    return SynchronousFuture<KesongNetworkImageProvider>(this);
  }

  @override
  ImageStreamCompleter loadImage(
    KesongNetworkImageProvider key,
    ImageDecoderCallback decode,
  ) {
    final chunkEvents = StreamController<ImageChunkEvent>();
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, chunkEvents, decode),
      chunkEvents: chunkEvents.stream,
      scale: key.scale,
      debugLabel: key.url,
      informationCollector: () => <DiagnosticsNode>[
        ErrorDescription('Image provider: $this'),
        ErrorDescription('Image key: $key'),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    KesongNetworkImageProvider key,
    StreamController<ImageChunkEvent> chunkEvents,
    ImageDecoderCallback decode,
  ) async {
    final HttpClient client = HttpClient()..autoUncompress = false;
    try {
      final Uri resolved = Uri.base.resolve(key.url);
      final HttpClientRequest request = await client.getUrl(resolved);
      key.headers?.forEach((String name, String value) {
        request.headers.set(name, value);
      });
      final HttpClientResponse response = await request.close();
      if (response.statusCode != HttpStatus.ok) {
        await response.drain<List<int>>(<int>[]);
        throw NetworkImageLoadException(
          statusCode: response.statusCode,
          uri: resolved,
        );
      }
      final Uint8List bytes = await consolidateHttpClientResponseBytes(
        response,
        onBytesReceived: (int cumulative, int? total) {
          if (!chunkEvents.isClosed) {
            chunkEvents.add(
              ImageChunkEvent(
                cumulativeBytesLoaded: cumulative,
                expectedTotalBytes: total,
              ),
            );
          }
        },
      );
      if (bytes.lengthInBytes == 0) {
        throw Exception('NetworkImage is an empty file: $resolved');
      }
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // 图片缓存可能还没来得及登记 key，补一次清理，避免下次命中失败缓存。
      scheduleMicrotask(() {
        PaintingBinding.instance.imageCache.evict(key);
      });
      rethrow;
    } finally {
      client.close(force: true);
      unawaited(
        chunkEvents.close().catchError((Object error, StackTrace stack) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stack,
              library: 'kesong image',
              context: ErrorDescription(
                'while closing chunkEvents stream in KesongNetworkImageProvider',
              ),
            ),
          );
        }),
      );
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is KesongNetworkImageProvider &&
        other.url == url &&
        other.scale == scale &&
        mapEquals(other.headers, headers);
  }

  @override
  int get hashCode {
    final entries = <MapEntry<String, String>>[...?headers?.entries]
      ..sort((a, b) => a.key.compareTo(b.key));
    return Object.hash(
      url,
      scale,
      Object.hashAll(entries.map((e) => Object.hash(e.key, e.value))),
    );
  }

  @override
  String toString() => 'KesongNetworkImageProvider("$url", scale: $scale)';
}
