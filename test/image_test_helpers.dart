import 'package:material_ui/material_ui.dart';

/// 测试里只关心最终资源名时，把按显示尺寸包了一层或多层 ResizeImage 拆开。
ImageProvider unwrapResizeProvider(ImageProvider provider) {
  var current = provider;
  while (current is ResizeImage) {
    current = current.imageProvider;
  }
  return current;
}

AssetImage? assetImageOf(ImageProvider provider) {
  final unwrapped = unwrapResizeProvider(provider);
  return unwrapped is AssetImage ? unwrapped : null;
}

String? assetNameOf(ImageProvider provider) =>
    assetImageOf(provider)?.assetName;

ResizeImage? resizeImageOf(ImageProvider provider) =>
    provider is ResizeImage ? provider : null;
