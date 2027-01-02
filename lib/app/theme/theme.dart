import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';

import 'tokens.dart';

const List<String> kesongFontFallback = <String>[
  'PingFang SC',
  'Hiragino Sans GB',
  'Noto Sans SC',
  'Microsoft YaHei',
  'sans-serif',
];

/// 页面转场：轻微上移 + 淡入，比系统默认更轻。
class KesongPageTransitionsBuilder extends PageTransitionsBuilder {
  const KesongPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: KesongMotion.emphasized,
      reverseCurve: KesongMotion.exit,
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.035),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}

TextTheme buildKesongTextTheme(KesongColors colors) {
  TextStyle style({
    required double size,
    required FontWeight weight,
    double height = 1.35,
    double letterSpacing = 0,
    Color? color,
  }) {
    return TextStyle(
      fontSize: size,
      fontWeight: weight,
      height: height,
      letterSpacing: letterSpacing,
      color: color ?? colors.ink,
      fontFamilyFallback: kesongFontFallback,
      leadingDistribution: TextLeadingDistribution.even,
    );
  }

  return TextTheme(
    displaySmall: style(
      size: 30,
      weight: FontWeight.w700,
      height: 1.2,
      letterSpacing: -0.4,
    ),
    headlineMedium: style(
      size: 26,
      weight: FontWeight.w700,
      height: 1.22,
      letterSpacing: -0.2,
    ),
    headlineSmall: style(size: 22, weight: FontWeight.w700, height: 1.25),
    titleLarge: style(size: 20, weight: FontWeight.w600, height: 1.3),
    titleMedium: style(size: 16, weight: FontWeight.w600, height: 1.35),
    titleSmall: style(size: 14, weight: FontWeight.w600, height: 1.35),
    bodyLarge: style(size: 16, weight: FontWeight.w400, height: 1.55),
    bodyMedium: style(size: 14, weight: FontWeight.w400, height: 1.55),
    bodySmall: style(
      size: 12,
      weight: FontWeight.w400,
      height: 1.45,
      color: colors.muted,
    ),
    labelLarge: style(size: 15, weight: FontWeight.w600, height: 1.25),
    labelMedium: style(size: 13, weight: FontWeight.w600, height: 1.25),
    labelSmall: style(
      size: 11,
      weight: FontWeight.w500,
      height: 1.25,
      letterSpacing: 0.2,
    ),
  );
}

ThemeData buildKesongTheme(
  Brightness brightness, {
  KesongThemeStyle style = KesongThemeStyle.cream,
}) {
  final colors = KesongColors.forTheme(style, brightness);

  final scheme =
      ColorScheme.fromSeed(
        seedColor: colors.accent,
        brightness: brightness,
      ).copyWith(
        primary: colors.accent,
        onPrimary: colors.onAccent,
        primaryContainer: colors.accentSoft,
        onPrimaryContainer: colors.accentInk,
        secondary: colors.sage,
        onSecondary: colors.ink,
        secondaryContainer: colors.sageStart,
        onSecondaryContainer: colors.ink,
        surface: colors.surfaceSolid,
        onSurface: colors.ink,
        onSurfaceVariant: colors.inkSoft,
        error: colors.danger,
        onError: Colors.white,
        outline: colors.line,
        outlineVariant: colors.lineSoft,
      );

  final textTheme = buildKesongTextTheme(colors);
  final isDark = brightness == Brightness.dark;
  final snackBg = isDark ? colors.surfaceSolid : colors.ink;
  final snackFg = isDark ? colors.ink : colors.bg;

  return ThemeData(
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: colors.bg,
    canvasColor: colors.bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    shadowColor: colors.shadowCard,
    dividerColor: colors.line,
    extensions: <ThemeExtension<dynamic>>[colors],
    textTheme: textTheme,
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: colors.surfaceSolid,
      surfaceTintColor: Colors.transparent,
    ),
    // 确认类弹窗统一成居中的圆角卡片：横屏下也保持 380–420pt 宽，不贴满屏幕。
    dialogTheme: DialogThemeData(
      backgroundColor: colors.surfaceSolid,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      // 必须同时给 minWidth：只写 maxWidth 会覆盖 AlertDialog 自带的 minWidth 280，
      // 内容短的弹窗（如新建歌单的输入框）会被压成一条窄卡片。
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 420),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: colors.surfaceSolid,
      surfaceTintColor: Colors.transparent,
    ),
    datePickerTheme: DatePickerThemeData(
      backgroundColor: colors.surfaceSolid,
      surfaceTintColor: Colors.transparent,
    ),
    timePickerTheme: TimePickerThemeData(backgroundColor: colors.surfaceSolid),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: snackBg,
      actionTextColor: isDark ? colors.accent : colors.warmStart,
      contentTextStyle: textTheme.bodyMedium?.copyWith(
        color: snackFg,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(KesongRadius.md + 2),
      ),
      insetPadding: const EdgeInsets.fromLTRB(
        KesongGutter.page,
        0,
        KesongGutter.page,
        14,
      ),
      elevation: 6,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        TargetPlatform.android: KesongPageTransitionsBuilder(),
        TargetPlatform.macOS: KesongPageTransitionsBuilder(),
      },
    ),
  );
}

/// 按主题风格取浅/深主题。
ThemeData kesongThemeFor(KesongThemeStyle style, Brightness brightness) =>
    buildKesongTheme(brightness, style: style);

/// 默认（奶油烘焙）主题；[buildKesongTheme] 不传 style 时同此。
ThemeData get kesongLightTheme => buildKesongTheme(Brightness.light);
ThemeData get kesongDarkTheme => buildKesongTheme(Brightness.dark);
