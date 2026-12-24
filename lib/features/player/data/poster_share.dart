import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class PosterExportException implements Exception {
  const PosterExportException(this.message);
  final String message;
  @override
  String toString() => message;
}

class PosterShareException implements Exception {
  const PosterShareException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 海报保存与分享原生能力：iOS 走相册权限 + UIActivityViewController，Android 走 MediaStore + FileProvider。
abstract interface class PosterShareService {
  Future<void> saveImage(Uint8List bytes, {required String name});
  Future<void> shareImage(Uint8List bytes, {required String name});
}

class KesongPosterShareService implements PosterShareService {
  const KesongPosterShareService({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.yd.kesong.music/share');

  final MethodChannel _channel;

  Future<void> _invoke(
    String method,
    Uint8List bytes, {
    required String name,
  }) async {
    if (bytes.isEmpty) {
      throw const PosterShareException('海报图片是空的，请重试');
    }
    try {
      final ok = await _channel.invokeMethod<bool>(method, <String, Object>{
        'bytes': bytes,
        'name': name,
      });
      if (ok != true) {
        throw PosterShareException(
          method == 'saveImage' ? '保存失败，请重试' : '分享失败，请重试',
        );
      }
    } on MissingPluginException {
      throw PosterShareException(
        method == 'saveImage' ? '当前系统暂不支持保存到相册' : '当前系统暂不支持系统分享',
      );
    } on PlatformException catch (error) {
      throw PosterShareException(error.message ?? '操作失败，请重试');
    }
  }

  @override
  Future<void> saveImage(Uint8List bytes, {required String name}) {
    return _invoke('saveImage', bytes, name: name);
  }

  @override
  Future<void> shareImage(Uint8List bytes, {required String name}) {
    return _invoke('shareImage', bytes, name: name);
  }
}

typedef PosterExporter = Future<Uint8List> Function(GlobalKey boundaryKey);

/// 把海报 RepaintBoundary 渲染为 1080×1440 的 PNG 字节（3:4 预览自动按比例放大）。
Future<Uint8List> capturePosterPng(
  GlobalKey boundaryKey, {
  double targetWidth = 1080,
}) async {
  final renderObject = boundaryKey.currentContext?.findRenderObject();
  if (renderObject is! RenderRepaintBoundary) {
    throw const PosterExportException('海报还没准备好，请稍后再试');
  }
  final logicalWidth = renderObject.size.width;
  if (logicalWidth <= 0 || renderObject.size.height <= 0) {
    throw const PosterExportException('海报还没准备好，请稍后再试');
  }
  // 目标宽高为 1080×1440；toImage 会向上取整像素，这里留极小余量避免
  // 浮点误差把 1440 撑成 1441（或把宽度撑成 1081）。
  final logicalHeight = renderObject.size.height;
  final targetHeight = targetWidth * 4 / 3;
  final ratio =
      (targetWidth / logicalWidth < targetHeight / logicalHeight
          ? targetWidth / logicalWidth
          : targetHeight / logicalHeight) -
      1e-6;
  final image = await renderObject.toImage(
    pixelRatio: ratio.clamp(1.0, 6.0).toDouble(),
  );
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) {
      throw const PosterExportException('导出图片失败，请重试');
    }
    return data.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

final posterShareServiceProvider = Provider<PosterShareService>(
  (ref) => const KesongPosterShareService(),
);

final posterExporterProvider = Provider<PosterExporter>(
  (ref) => capturePosterPng,
);
