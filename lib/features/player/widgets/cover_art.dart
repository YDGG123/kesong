import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_image_cache.dart';
import '../../../core/widgets/kesong_image_headers.dart';
import '../../../core/widgets/kesong_network_image.dart';

/// 封面：网络图加载中/失败时显示暖色渐变 + 音符占位，不闪烁不秃。
class KesongCoverArt extends StatelessWidget {
  const KesongCoverArt({
    super.key,
    required this.cover,
    this.size = 56,
    this.radius = KesongRadius.md,
    this.iconSize,
    this.localPath,
    this.matteColor,
    this.borderColor,
  });

  final String? cover;

  /// 离线缓存到沙盒的封面路径；有就优先本地，失败再回退网络。
  final String? localPath;
  final double size;
  final double radius;
  final double? iconSize;

  /// 封面圆角边缘的衬底色与描边色，默认跟随主题（`surfaceSoft` / `lineSoft`）。
  final Color? matteColor;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final placeholder = _CoverPlaceholder(size: size, iconSize: iconSize);
    final url = cover?.trim() ?? '';
    final local = localPath?.trim() ?? '';
    final decodeSide = kesongCoverDecodeSide(size);
    ImageProvider? provider;
    Widget Function() fallback = () => placeholder;
    if (local.isNotEmpty) {
      provider = FileImage(File(local));
      fallback = () => _networkOrPlaceholder(url, placeholder, decodeSide);
    } else if (url.isNotEmpty) {
      provider = KesongNetworkImageProvider(
        url,
        headers: kesongImageHeaders(url),
      );
    }
    final Widget child = provider == null
        ? placeholder
        : Image(
            image: kesongSizedImageProvider(
              provider,
              width: decodeSide,
              height: decodeSide,
            ),
            width: size,
            height: size,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            frameBuilder: (context, image, frame, syncLoaded) {
              if (syncLoaded) return image;
              return Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  placeholder,
                  AnimatedOpacity(
                    opacity: frame == null ? 0 : 1,
                    duration: KesongMotion.normal,
                    curve: KesongMotion.standard,
                    child: image,
                  ),
                ],
              );
            },
            errorBuilder: (context, error, stackTrace) => fallback(),
          );

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: matteColor ?? colors.surfaceSoft,
          border: Border.all(color: borderColor ?? colors.lineSoft),
        ),
        child: child,
      ),
    );
  }

  Widget _networkOrPlaceholder(
    String url,
    Widget placeholder,
    double decodeSide,
  ) {
    if (url.isEmpty) return placeholder;
    return Image(
      image: kesongSizedImageProvider(
        KesongNetworkImageProvider(url, headers: kesongImageHeaders(url)),
        width: decodeSide,
        height: decodeSide,
      ),
      width: size,
      height: size,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      frameBuilder: (context, image, frame, syncLoaded) {
        if (syncLoaded) return image;
        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            placeholder,
            AnimatedOpacity(
              opacity: frame == null ? 0 : 1,
              duration: KesongMotion.normal,
              curve: KesongMotion.standard,
              child: image,
            ),
          ],
        );
      },
      errorBuilder: (context, error, stackTrace) => placeholder,
    );
  }
}

class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.size, this.iconSize});

  final double size;
  final double? iconSize;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[colors.warmStart, colors.warmEnd],
        ),
      ),
      alignment: Alignment.center,
      child: Icon(
        Icons.music_note_rounded,
        size: iconSize ?? size * 0.42,
        color: colors.accentInk.withValues(alpha: 0.66),
      ),
    );
  }
}
