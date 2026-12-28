import 'package:flutter/painting.dart';

/// Flutter 默认会缓存 100MB 解码后的图片；搜索结果、歌单和播放页连续浏览时，
/// 这些整张原图会长期占着内存。这里把缓存收紧到足够顺畅复用的规模。
const int kKesongImageCacheMaxEntries = 300;
const int kKesongImageCacheMaxBytes = 32 * 1024 * 1024;

/// 大封面统一按 256 逻辑像素桶解码，播放页封面、主色提取可以复用同一张
/// 已解码缓存，不重复下载也不重复解码整张原图；小封面仍按实际显示尺寸解码。
const double kKesongLargeCoverDecodeSide = 256;
const double kKesongLargeCoverDecodeThreshold = 96;

double kesongCoverDecodeSide(double displaySize) {
  if (!displaySize.isFinite || displaySize <= 0) {
    return kKesongLargeCoverDecodeSide;
  }
  return displaySize >= kKesongLargeCoverDecodeThreshold
      ? kKesongLargeCoverDecodeSide
      : displaySize;
}

void configureKesongImageCache([ImageCache? cache]) {
  final target = cache ?? PaintingBinding.instance.imageCache;
  target.maximumSize = kKesongImageCacheMaxEntries;
  target.maximumSizeBytes = kKesongImageCacheMaxBytes;
}

/// 让图片按界面上的逻辑尺寸 × 设备像素比解码，而不是按原图大图整张解码。
///
/// 只是减少 [ImageCache] 里的像素占用，绘制尺寸、裁剪和圆角仍由调用方决定。
ImageProvider<Object> kesongSizedImageProvider(
  ImageProvider provider, {
  required double width,
  required double height,
}) {
  final logicalWidth = width.isFinite && width > 0 ? width.ceil() : 1;
  final logicalHeight = height.isFinite && height > 0 ? height.ceil() : 1;
  return ResizeImage(
    provider,
    width: logicalWidth,
    height: logicalHeight,
    policy: ResizeImagePolicy.fit,
    useLogicalSize: true,
  );
}
