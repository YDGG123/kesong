import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

/// 全站主题风格（皮肤）。每套风格各自带浅色/深色色板。
///
/// - [cream]「奶油烘焙」：奶油底 + 珊瑚粉，暖乎乎，App 默认。
/// - [jelly]「琉璃果冻」：青提汽水 + 柔光玻璃，清透发亮。
enum KesongThemeStyle {
  cream('奶油烘焙', '奶油底 · 暖乎乎'),
  jelly('琉璃果冻', '青提汽水 · 清透');

  const KesongThemeStyle(this.label, this.blurb);

  final String label;
  final String blurb;

  static KesongThemeStyle fromName(Object? name) {
    for (final value in KesongThemeStyle.values) {
      if (value.name == name) return value;
    }
    return KesongThemeStyle.cream;
  }
}

/// 可颂设计系统的全部颜色令牌。
///
/// 两套风格共用同一组字段：
/// - 奶油烘焙：浅色是「奶油 + 珊瑚粉」，深色是「暖褐」——不用纯黑。
/// - 琉璃果冻：浅色是「青提汽水」，深色是「午夜青提」——半透明玻璃 + 柔光。
@immutable
class KesongColors extends ThemeExtension<KesongColors> {
  const KesongColors({
    required this.style,
    required this.bg,
    required this.bgGlow,
    required this.surface,
    required this.surfaceSoft,
    required this.surfaceSolid,
    required this.ink,
    required this.inkSoft,
    required this.muted,
    required this.accent,
    required this.accent2,
    required this.accentDeep,
    required this.accentInk,
    required this.accentSoft,
    required this.onAccent,
    required this.sage,
    required this.line,
    required this.lineSoft,
    required this.glass,
    required this.glassStrong,
    required this.glassLine,
    required this.glassShine,
    required this.warmStart,
    required this.warmEnd,
    required this.coolStart,
    required this.coolEnd,
    required this.coolInk,
    required this.sageStart,
    required this.sageEnd,
    required this.meshA,
    required this.meshB,
    required this.meshC,
    required this.danger,
    required this.shadowSoft,
    required this.shadowCard,
  });

  final KesongThemeStyle style;
  final Color bg;
  final Color bgGlow;
  final Color surface;
  final Color surfaceSoft;

  /// 不透明面板底色：底部弹层、弹窗、提示条等覆盖在其它内容之上的容器使用。
  /// 琉璃风格的面板带透明度，直接铺在旧页面上会透出下层文字，所以覆盖层统一用它。
  final Color surfaceSolid;
  final Color ink;
  final Color inkSoft;
  final Color muted;

  /// 品牌主色：用于大色块、进度、图标。
  final Color accent;

  /// 主色亮一档：与 [accent] 组成果冻渐变（琉璃果冻的主按钮/选中态）。
  final Color accent2;

  /// 品牌深一档：用于大字号强调。
  final Color accentDeep;

  /// 正文用主色：在浅色背景上满足 AA 对比度。
  final Color accentInk;

  final Color accentSoft;
  final Color onAccent;
  final Color sage;
  final Color line;
  final Color lineSoft;
  final Color glass;
  final Color glassStrong;

  /// 玻璃描边高光（浅色偏白、深色是细亮线）。
  final Color glassLine;

  /// 玻璃顶部反光。
  final Color glassShine;
  final Color warmStart;
  final Color warmEnd;
  final Color coolStart;
  final Color coolEnd;
  final Color coolInk;
  final Color sageStart;
  final Color sageEnd;

  /// 琉璃果冻背景的三颗柔光色团（蜜桃 / 薄荷 / 天蓝）。
  final Color meshA;
  final Color meshB;
  final Color meshC;
  final Color danger;
  final Color shadowSoft;
  final Color shadowCard;

  bool get isJelly => style == KesongThemeStyle.jelly;

  /// 带目标透明度的表面色。
  ///
  /// 奶油烘焙的 surface 是不透明底色，直接换透明度；琉璃果冻的 surface 自带玻璃
  /// 透明度，直接改成 0.7 会把深色表面叠成灰白，所以在原透明度上做比例缩放。
  Color surfaceAt(double opacity) => isJelly
      ? surface.withValues(alpha: surface.a * opacity)
      : surface.withValues(alpha: opacity);

  /// 在玻璃令牌原透明度上按比例缩放，避免把半透明白直接改成高透明灰白。
  Color _scaleAlpha(Color color, double factor) =>
      color.withValues(alpha: color.a * factor);

  Color glassAt(double factor) => _scaleAlpha(glass, factor);
  Color glassLineAt(double factor) => _scaleAlpha(glassLine, factor);
  Color glassShineAt(double factor) => _scaleAlpha(glassShine, factor);

  /// 把表面色以 [weight] 比例叠到 [base] 上。
  ///
  /// 奶油烘焙直接做不透明插值；琉璃果冻用半透明表面叠色，深色下不会混出灰白。
  Color surfaceOver(Color base, double weight) => isJelly
      ? Color.alphaBlend(surface.withValues(alpha: surface.a * weight), base)
      : Color.lerp(base, surface, weight)!;

  static const light = KesongColors(
    style: KesongThemeStyle.cream,
    bg: Color(0xFFFAF6F2),
    bgGlow: Color(0xFFFDEBE3),
    surface: Color(0xFFFFFFFF),
    surfaceSoft: Color(0xFFF5EEE8),
    surfaceSolid: Color(0xFFFFFFFF),
    ink: Color(0xFF3B2F28),
    inkSoft: Color(0xFF6F6057),
    muted: Color(0xFF796D65),
    accent: Color(0xFFE5896F),
    accent2: Color(0xFFE5896F),
    accentDeep: Color(0xFFD1715A),
    accentInk: Color(0xFFA84831),
    accentSoft: Color(0xFFFBECE6),
    onAccent: Color(0xFFFFFFFF),
    sage: Color(0xFFA8C3B4),
    line: Color(0x14463428),
    lineSoft: Color(0x0A463428),
    glass: Color(0xB8FFFFFF),
    glassStrong: Color(0xF2FFFCF9),
    glassLine: Color(0x99FFFFFF),
    glassShine: Color(0x80FFFFFF),
    warmStart: Color(0xFFFFD6C4),
    warmEnd: Color(0xFFFFF0E8),
    coolStart: Color(0xFFD4E2FF),
    coolEnd: Color(0xFFF0F6FF),
    coolInk: Color(0xFF4A6FA8),
    sageStart: Color(0xFFDCEBE2),
    sageEnd: Color(0xFFF0F7F2),
    meshA: Color(0xFFFFD6C4),
    meshB: Color(0xFFDCEBE2),
    meshC: Color(0xFFD4E2FF),
    danger: Color(0xFFC75450),
    shadowSoft: Color(0x177E5E4A),
    shadowCard: Color(0x247E5E4A),
  );

  static const dark = KesongColors(
    style: KesongThemeStyle.cream,
    bg: Color(0xFF17120F),
    bgGlow: Color(0x26EF9C82),
    surface: Color(0xFF221B17),
    surfaceSoft: Color(0xFF2B231E),
    surfaceSolid: Color(0xFF221B17),
    ink: Color(0xFFF3E9E3),
    inkSoft: Color(0xFFC6B6AB),
    muted: Color(0xFFA2958C),
    accent: Color(0xFFEF9C82),
    accent2: Color(0xFFEF9C82),
    accentDeep: Color(0xFFF6B7A2),
    accentInk: Color(0xFFF6B7A2),
    accentSoft: Color(0xFF2E221D),
    onAccent: Color(0xFF2B1D18),
    sage: Color(0xFF9CBBA9),
    line: Color(0x1AFFEEE4),
    lineSoft: Color(0x12FFEEE4),
    glass: Color(0x12FFFFFF),
    glassStrong: Color(0xF0261E1A),
    glassLine: Color(0x1AFFEEE4),
    glassShine: Color(0x14FFEEE4),
    warmStart: Color(0xFF5A3A2E),
    warmEnd: Color(0xFF33231D),
    coolStart: Color(0xFF2D3B52),
    coolEnd: Color(0xFF1E2735),
    coolInk: Color(0xFFB9CDF0),
    sageStart: Color(0xFF273B31),
    sageEnd: Color(0xFF1B2922),
    meshA: Color(0xFF5A3A2E),
    meshB: Color(0xFF273B31),
    meshC: Color(0xFF2D3B52),
    danger: Color(0xFFFF8A80),
    shadowSoft: Color(0x42000000),
    shadowCard: Color(0x66000000),
  );

  /// 琉璃果冻 · 浅色「青提汽水」。
  static const jellyLight = KesongColors(
    style: KesongThemeStyle.jelly,
    bg: Color(0xFFF4FBF8),
    bgGlow: Color(0xFFC9F1E2),
    surface: Color(0xD1FFFFFF),
    surfaceSoft: Color(0xFFE2F2EC),
    surfaceSolid: Color(0xFFFBFEFD),
    ink: Color(0xFF16302B),
    inkSoft: Color(0xFF3F5B54),
    muted: Color(0xFF54706A),
    accent: Color(0xFF087868),
    accent2: Color(0xFF0C8577),
    accentDeep: Color(0xFF0A6558),
    accentInk: Color(0xFF0A6558),
    accentSoft: Color(0xFFD5F3E9),
    onAccent: Color(0xFFFFFFFF),
    sage: Color(0xFF4FD3AE),
    line: Color(0x1A1A584C),
    lineSoft: Color(0x0F1A584C),
    glass: Color(0x8CFFFFFF),
    glassStrong: Color(0xF0F4FBF8),
    glassLine: Color(0xB3FFFFFF),
    glassShine: Color(0xA6FFFFFF),
    warmStart: Color(0xFFFFD9CC),
    warmEnd: Color(0xFFFFE8DE),
    coolStart: Color(0xFFCDEBFF),
    coolEnd: Color(0xFFE1EEFF),
    coolInk: Color(0xFF245CA6),
    sageStart: Color(0xFFC9F1E2),
    sageEnd: Color(0xFFDCF7EF),
    meshA: Color(0xFFFFD9CC),
    meshB: Color(0xFFC9F1E2),
    meshC: Color(0xFFCDEBFF),
    danger: Color(0xFFB92E47),
    shadowSoft: Color(0x290C6856),
    shadowCard: Color(0x380C6856),
  );

  /// 琉璃果冻 · 深色「午夜青提」。
  static const jellyDark = KesongColors(
    style: KesongThemeStyle.jelly,
    bg: Color(0xFF0D2226),
    bgGlow: Color(0x575BDCC4),
    surface: Color(0x12FFFFFF),
    surfaceSoft: Color(0x0FFFFFFF),
    surfaceSolid: Color(0xFF1E3235),
    ink: Color(0xFFEDF9F5),
    inkSoft: Color(0xFFC3DBD4),
    muted: Color(0xFF93B3AB),
    accent: Color(0xFF5BDCC4),
    accent2: Color(0xFF7FEAD6),
    accentDeep: Color(0xFF7FEAD6),
    accentInk: Color(0xFF86E9D6),
    accentSoft: Color(0xFF123B36),
    onAccent: Color(0xFF04211C),
    sage: Color(0xFF58D6B4),
    line: Color(0x1AFFFFFF),
    lineSoft: Color(0x0FFFFFFF),
    glass: Color(0x14FFFFFF),
    glassStrong: Color(0xD10D2224),
    glassLine: Color(0x2BFFFFFF),
    glassShine: Color(0x21FFFFFF),
    warmStart: Color(0xFFFF9E7E),
    warmEnd: Color(0xFF3A2722),
    coolStart: Color(0xFF77B4FF),
    coolEnd: Color(0xFF172A4A),
    coolInk: Color(0xFF9CC7FF),
    sageStart: Color(0xFF12332F),
    sageEnd: Color(0xFF0F2A26),
    meshA: Color(0x575BDCC4),
    meshB: Color(0x42FF8C78),
    meshC: Color(0x3880A0FF),
    danger: Color(0xFFFF8FA3),
    shadowSoft: Color(0x40000000),
    shadowCard: Color(0x73000000),
  );

  static KesongColors of(BuildContext context) {
    final colors = Theme.of(context).extension<KesongColors>();
    assert(colors != null, 'KesongColors 未挂在 ThemeData.extensions 上');
    return colors ?? light;
  }

  /// 按主题风格 + 亮暗取色板。
  static KesongColors forTheme(KesongThemeStyle style, Brightness brightness) {
    return switch (style) {
      KesongThemeStyle.cream => brightness == Brightness.dark ? dark : light,
      KesongThemeStyle.jelly =>
        brightness == Brightness.dark ? jellyDark : jellyLight,
    };
  }

  /// 给测试和无 BuildContext 的场景取默认（奶油烘焙）亮暗色板用。
  static KesongColors forBrightness(Brightness brightness) =>
      brightness == Brightness.dark ? dark : light;

  @override
  KesongColors copyWith({
    KesongThemeStyle? style,
    Color? bg,
    Color? bgGlow,
    Color? surface,
    Color? surfaceSoft,
    Color? surfaceSolid,
    Color? ink,
    Color? inkSoft,
    Color? muted,
    Color? accent,
    Color? accent2,
    Color? accentDeep,
    Color? accentInk,
    Color? accentSoft,
    Color? onAccent,
    Color? sage,
    Color? line,
    Color? lineSoft,
    Color? glass,
    Color? glassStrong,
    Color? glassLine,
    Color? glassShine,
    Color? warmStart,
    Color? warmEnd,
    Color? coolStart,
    Color? coolEnd,
    Color? coolInk,
    Color? sageStart,
    Color? sageEnd,
    Color? meshA,
    Color? meshB,
    Color? meshC,
    Color? danger,
    Color? shadowSoft,
    Color? shadowCard,
  }) {
    return KesongColors(
      style: style ?? this.style,
      bg: bg ?? this.bg,
      bgGlow: bgGlow ?? this.bgGlow,
      surface: surface ?? this.surface,
      surfaceSoft: surfaceSoft ?? this.surfaceSoft,
      surfaceSolid: surfaceSolid ?? this.surfaceSolid,
      ink: ink ?? this.ink,
      inkSoft: inkSoft ?? this.inkSoft,
      muted: muted ?? this.muted,
      accent: accent ?? this.accent,
      accent2: accent2 ?? this.accent2,
      accentDeep: accentDeep ?? this.accentDeep,
      accentInk: accentInk ?? this.accentInk,
      accentSoft: accentSoft ?? this.accentSoft,
      onAccent: onAccent ?? this.onAccent,
      sage: sage ?? this.sage,
      line: line ?? this.line,
      lineSoft: lineSoft ?? this.lineSoft,
      glass: glass ?? this.glass,
      glassStrong: glassStrong ?? this.glassStrong,
      glassLine: glassLine ?? this.glassLine,
      glassShine: glassShine ?? this.glassShine,
      warmStart: warmStart ?? this.warmStart,
      warmEnd: warmEnd ?? this.warmEnd,
      coolStart: coolStart ?? this.coolStart,
      coolEnd: coolEnd ?? this.coolEnd,
      coolInk: coolInk ?? this.coolInk,
      sageStart: sageStart ?? this.sageStart,
      sageEnd: sageEnd ?? this.sageEnd,
      meshA: meshA ?? this.meshA,
      meshB: meshB ?? this.meshB,
      meshC: meshC ?? this.meshC,
      danger: danger ?? this.danger,
      shadowSoft: shadowSoft ?? this.shadowSoft,
      shadowCard: shadowCard ?? this.shadowCard,
    );
  }

  @override
  KesongColors lerp(ThemeExtension<KesongColors>? other, double t) {
    if (other is! KesongColors) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return KesongColors(
      style: t < 0.5 ? style : other.style,
      bg: mix(bg, other.bg),
      bgGlow: mix(bgGlow, other.bgGlow),
      surface: mix(surface, other.surface),
      surfaceSoft: mix(surfaceSoft, other.surfaceSoft),
      surfaceSolid: mix(surfaceSolid, other.surfaceSolid),
      ink: mix(ink, other.ink),
      inkSoft: mix(inkSoft, other.inkSoft),
      muted: mix(muted, other.muted),
      accent: mix(accent, other.accent),
      accent2: mix(accent2, other.accent2),
      accentDeep: mix(accentDeep, other.accentDeep),
      accentInk: mix(accentInk, other.accentInk),
      accentSoft: mix(accentSoft, other.accentSoft),
      onAccent: mix(onAccent, other.onAccent),
      sage: mix(sage, other.sage),
      line: mix(line, other.line),
      lineSoft: mix(lineSoft, other.lineSoft),
      glass: mix(glass, other.glass),
      glassStrong: mix(glassStrong, other.glassStrong),
      glassLine: mix(glassLine, other.glassLine),
      glassShine: mix(glassShine, other.glassShine),
      warmStart: mix(warmStart, other.warmStart),
      warmEnd: mix(warmEnd, other.warmEnd),
      coolStart: mix(coolStart, other.coolStart),
      coolEnd: mix(coolEnd, other.coolEnd),
      coolInk: mix(coolInk, other.coolInk),
      sageStart: mix(sageStart, other.sageStart),
      sageEnd: mix(sageEnd, other.sageEnd),
      meshA: mix(meshA, other.meshA),
      meshB: mix(meshB, other.meshB),
      meshC: mix(meshC, other.meshC),
      danger: mix(danger, other.danger),
      shadowSoft: mix(shadowSoft, other.shadowSoft),
      shadowCard: mix(shadowCard, other.shadowCard),
    );
  }
}

/// 音源标识色（徽标、胶囊小圆点）。低饱和，两套皮肤共用；不使用紫色。
abstract final class KesongSourceColors {
  static const Color kugou = Color(0xFF2F6FD0);
  static const Color qq = Color(0xFF1F9E63);
  static const Color kuwo = Color(0xFFB06000);
  static const Color fallback = Color(0xFFC2557A);

  /// 插件源未在描述符里指定颜色时的候选色板（按 id 稳定取一个）。
  static const List<Color> palette = <Color>[
    Color(0xFF3D7EA6),
    Color(0xFF2E8B70),
    Color(0xFFB26A2C),
    Color(0xFFC2557A),
    Color(0xFF5A7D3A),
    Color(0xFFB0523A),
  ];

  static Color of(String sourceId) {
    switch (sourceId) {
      case 'kugou':
        return kugou;
      case 'qq':
        return qq;
      case 'kuwo':
        return kuwo;
    }
    if (sourceId.isEmpty) return fallback;
    var hash = 0;
    for (final unit in sourceId.codeUnits) {
      hash = (hash * 31 + unit) & 0x7fffffff;
    }
    return palette[hash % palette.length];
  }
}

/// 圆角阶梯：越大的容器越圆，整体偏「软」。
abstract final class KesongRadius {
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 22;
  static const double xl = 28;
  static const double xxl = 34;
  static const double pill = 999;
}

/// 4pt 间距系统。
abstract final class KesongSpace {
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
  static const double huge = 40;
}

/// 动效时长与曲线。避免魔法数字散落在页面里。
abstract final class KesongMotion {
  static const Duration instant = Duration(milliseconds: 90);
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 360);
  static const Duration page = Duration(milliseconds: 380);

  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve emphasized = Cubic(0.2, 0.8, 0.2, 1.0);
  static const Curve gentle = Cubic(0.34, 1.15, 0.64, 1.0);
  static const Curve exit = Cubic(0.4, 0.0, 1.0, 1.0);
}

/// 触控最小尺寸（iOS HIG 44pt / Material 48dp 取 44-48）。
abstract final class KesongTouch {
  static const double minTarget = 44;
  static const double comfortable = 48;
}

/// 页面横向安全边距。
abstract final class KesongGutter {
  static const double page = 20;
}

double kesongLerp(double a, double b, double t) => lerpDouble(a, b, t)!;
