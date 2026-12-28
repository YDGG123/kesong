import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/widgets/kesong_image_cache.dart';
import '../../../core/widgets/kesong_image_headers.dart';
import '../../../core/widgets/kesong_network_image.dart';

/// 从封面提取出的两种氛围色（主色 + 辅助色）。
@immutable
class CoverPalette {
  const CoverPalette({required this.primary, required this.secondary});

  final Color primary;
  final Color secondary;

  @override
  bool operator ==(Object other) {
    return other is CoverPalette &&
        other.primary == primary &&
        other.secondary == secondary;
  }

  @override
  int get hashCode => Object.hash(primary, secondary);
}

/// 纯函数：从 RGBA 像素字节里提取封面主色。
///
/// 做法：按色相分成 12 个桶，过滤接近黑白/透明的像素，用「饱和度 × 明度居中程度」
/// 加权；取权重最高的桶作为主色，其次再找一个色相明显不同的桶作为辅助色。
/// 最后把饱和度/明度收进柔和区间，既保留专辑气质又不会抢文字的戏。
CoverPalette? extractCoverPalette(
  Uint8List rgba, {
  required int width,
  required int height,
}) {
  if (width <= 0 || height <= 0) return null;
  final totalPixels = width * height;
  if (rgba.length < totalPixels * 4) return null;

  const bucketCount = 12;
  final weights = List<double>.filled(bucketCount, 0);
  final rSum = List<double>.filled(bucketCount, 0);
  final gSum = List<double>.filled(bucketCount, 0);
  final bSum = List<double>.filled(bucketCount, 0);

  final step = math.max(1, (totalPixels / 1600).ceil());
  var validWeight = 0.0;

  for (var p = 0; p < totalPixels; p += step) {
    final i = p * 4;
    if (rgba[i + 3] < 160) continue;
    final r = rgba[i];
    final g = rgba[i + 1];
    final b = rgba[i + 2];
    final hsv = HSVColor.fromColor(Color.fromARGB(255, r, g, b));
    if (hsv.saturation < 0.10 || hsv.value < 0.12 || hsv.value > 0.97) {
      continue;
    }
    final center = 1 - ((hsv.value - 0.56).abs() / 0.48).clamp(0.0, 1.0);
    final weight = hsv.saturation * (0.35 + 0.65 * center);
    if (weight <= 0.01) continue;
    final bucket = (hsv.hue / 30).floor().clamp(0, bucketCount - 1);
    weights[bucket] += weight;
    rSum[bucket] += r * weight;
    gSum[bucket] += g * weight;
    bSum[bucket] += b * weight;
    validWeight += weight;
  }

  if (validWeight < 0.2) return null;

  var primaryBucket = -1;
  var bestWeight = 0.0;
  for (var i = 0; i < bucketCount; i++) {
    if (weights[i] > bestWeight) {
      bestWeight = weights[i];
      primaryBucket = i;
    }
  }
  if (primaryBucket < 0 || bestWeight <= 0) return null;

  final primary = _normalizedAverage(
    rSum[primaryBucket] / bestWeight,
    gSum[primaryBucket] / bestWeight,
    bSum[primaryBucket] / bestWeight,
  );

  // 辅助色：找色相至少隔开 60° 的第二大桶；没有就沿色环偏 28° 生成。
  var secondaryBucket = -1;
  var secondWeight = 0.0;
  for (var i = 0; i < bucketCount; i++) {
    if (i == primaryBucket) continue;
    final diff = (i - primaryBucket).abs();
    final circular = math.min(diff, bucketCount - diff);
    if (circular < 2) continue;
    if (weights[i] > secondWeight) {
      secondWeight = weights[i];
      secondaryBucket = i;
    }
  }
  Color secondary;
  if (secondaryBucket >= 0 && secondWeight >= bestWeight * 0.12) {
    secondary = _normalizedAverage(
      rSum[secondaryBucket] / secondWeight,
      gSum[secondaryBucket] / secondWeight,
      bSum[secondaryBucket] / secondWeight,
    );
  } else {
    final hsv = HSVColor.fromColor(primary);
    secondary = hsv
        .withHue((hsv.hue + 28) % 360)
        .withSaturation((hsv.saturation * 0.86).clamp(0.28, 0.62).toDouble())
        .withValue((hsv.value * 0.94).clamp(0.52, 0.80).toDouble())
        .toColor();
  }
  return CoverPalette(primary: primary, secondary: secondary);
}

Color _normalizedAverage(double r, double g, double b) {
  final hsv = HSVColor.fromColor(
    Color.fromARGB(
      255,
      r.round().clamp(0, 255),
      g.round().clamp(0, 255),
      b.round().clamp(0, 255),
    ),
  );
  return hsv
      .withSaturation(hsv.saturation.clamp(0.30, 0.64).toDouble())
      .withValue(hsv.value.clamp(0.58, 0.80).toDouble())
      .toColor();
}

/// 封面主色加载器：带会话级缓存，复用 Flutter 图片缓存，不额外下载封面。
class CoverPaletteLoader {
  CoverPaletteLoader._();

  static final Map<String, Future<CoverPalette?>> _cache =
      <String, Future<CoverPalette?>>{};

  static const int _maxCacheEntries = 64;

  static void clearCache() => _cache.clear();

  static Future<CoverPalette?> load({
    String? cover,
    String? localPath,
    double devicePixelRatio = 1.0,
  }) {
    final local = localPath?.trim() ?? '';
    final url = cover?.trim() ?? '';
    if (local.isEmpty && url.isEmpty) {
      return Future<CoverPalette?>.value(null);
    }
    final key = '$local|$url';
    final existing = _cache[key];
    if (existing != null) return existing;
    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    final future = _load(
      local: local,
      url: url,
      devicePixelRatio: devicePixelRatio,
    );
    _cache[key] = future;
    return future;
  }

  static Future<CoverPalette?> _load({
    required String local,
    required String url,
    required double devicePixelRatio,
  }) async {
    try {
      ImageProvider? provider;
      if (local.isNotEmpty) {
        final file = File(local);
        if (await file.exists()) provider = FileImage(file);
      }
      if (provider == null && url.isNotEmpty) {
        provider = KesongNetworkImageProvider(
          url,
          headers: kesongImageHeaders(url),
        );
      }
      if (provider == null) return null;
      // 与播放页大封面使用同一个 256 逻辑像素桶，直接命中已解码缓存；
      // 取主色只需要 24×24，不再为一张封面额外保留整张原图。
      final image = await _resolveImage(
        kesongSizedImageProvider(
          provider,
          width: kKesongLargeCoverDecodeSide,
          height: kKesongLargeCoverDecodeSide,
        ),
        devicePixelRatio: devicePixelRatio,
      );
      if (image == null) return null;
      return await _paletteOf(image);
    } on Object {
      return null;
    }
  }

  static Future<ui.Image?> _resolveImage(
    ImageProvider provider, {
    required double devicePixelRatio,
  }) {
    final completer = Completer<ui.Image?>();
    final stream = provider.resolve(
      ImageConfiguration(
        devicePixelRatio: devicePixelRatio.isFinite && devicePixelRatio > 0
            ? devicePixelRatio
            : 1.0,
      ),
    );
    var finished = false;
    late final ImageStreamListener listener;

    void finish(ui.Image? image) {
      if (finished) return;
      finished = true;
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.complete(image);
    }

    listener = ImageStreamListener(
      (info, _) => finish(info.image),
      onError: (Object error, StackTrace? stackTrace) => finish(null),
    );
    stream.addListener(listener);
    Timer(const Duration(seconds: 6), () => finish(null));
    return completer.future;
  }

  static Future<CoverPalette?> _paletteOf(ui.Image image) async {
    if (image.width <= 0 || image.height <= 0) return null;
    const target = 24;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(0, 0, target.toDouble(), target.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    ui.Image? small;
    try {
      small = await picture.toImage(target, target);
      final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      return extractCoverPalette(bytes, width: target, height: target);
    } finally {
      small?.dispose();
      picture.dispose();
    }
  }
}
