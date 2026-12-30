import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';

/// 品牌图标：可颂唱片 2.0。奶油烘焙是酥酥抱黑胶，琉璃果冻是青提琉璃版。
class KesongLogoMark extends StatelessWidget {
  const KesongLogoMark({super.key, this.size = 44, this.showShadow = true});

  final double size;
  final bool showShadow;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);

    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.225),
        boxShadow: showShadow
            ? <BoxShadow>[
                BoxShadow(
                  color: colors.shadowSoft,
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ]
            : null,
      ),
      child: Image.asset(
        colors.isJelly
            ? 'assets/branding/app_icon_jelly.webp'
            : 'assets/branding/app_icon.webp',
        width: size,
        height: size,
        cacheWidth: size.ceil(),
        cacheHeight: size.ceil(),
        useLogicalCacheSize: true,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        semanticLabel: '可颂音乐',
      ),
    );
  }
}
