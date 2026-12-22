import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';

double _channel(double v) {
  return v <= 0.03928
      ? v / 12.92
      : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
}

double _luminance(Color color) {
  return 0.2126 * _channel(color.r) +
      0.7152 * _channel(color.g) +
      0.0722 * _channel(color.b);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  test('iOS 使用原生 Cupertino 转场（自带左缘右滑返回），Android 保持轻淡入转场', () {
    final builders = kesongLightTheme.pageTransitionsTheme.builders;
    expect(
      builders[TargetPlatform.iOS],
      isA<CupertinoPageTransitionsBuilder>(),
    );
    expect(
      builders[TargetPlatform.android],
      isA<KesongPageTransitionsBuilder>(),
    );
  });

  group('设计令牌', () {
    test('浅色与深色正文、辅助文字、强调文字满足 WCAG AA', () {
      for (final colors in <KesongColors>[
        KesongColors.light,
        KesongColors.dark,
        KesongColors.jellyLight,
        KesongColors.jellyDark,
      ]) {
        expect(_contrast(colors.ink, colors.bg), greaterThanOrEqualTo(7.0));
        expect(_contrast(colors.inkSoft, colors.bg), greaterThanOrEqualTo(4.5));
        expect(_contrast(colors.muted, colors.bg), greaterThanOrEqualTo(4.5));
        expect(
          _contrast(colors.accentInk, colors.bg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.accentInk, colors.accentSoft),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.onAccent, colors.accentInk),
          greaterThanOrEqualTo(4.5),
        );
      }
    });

    test('浅色到深色可以连续插值，不丢令牌', () {
      final mid = KesongColors.light.lerp(KesongColors.dark, 0.5);
      expect(mid.bg, isNot(KesongColors.light.bg));
      expect(mid.bg, isNot(KesongColors.dark.bg));
      expect(mid.accentInk, isNot(KesongColors.light.accentInk));
    });

    test('主题挂载颜色扩展与完整文字层级', () {
      final light = kesongLightTheme;
      final dark = kesongDarkTheme;
      expect(light.extension<KesongColors>(), KesongColors.light);
      expect(dark.extension<KesongColors>(), KesongColors.dark);
      expect(
        light.textTheme.bodyLarge?.fontFamilyFallback,
        contains('PingFang SC'),
      );
      expect(dark.textTheme.headlineMedium?.fontWeight, FontWeight.w700);
    });

    test('两套主题风格各自挂载浅深色板，默认奶油烘焙', () {
      expect(KesongThemeStyle.fromName('jelly'), KesongThemeStyle.jelly);
      expect(KesongThemeStyle.fromName('neon'), KesongThemeStyle.cream);
      expect(KesongThemeStyle.fromName(null), KesongThemeStyle.cream);

      final creamLight = buildKesongTheme(Brightness.light);
      expect(creamLight.extension<KesongColors>(), KesongColors.light);
      expect(creamLight.extension<KesongColors>()!.isJelly, isFalse);

      final jellyLight = kesongThemeFor(
        KesongThemeStyle.jelly,
        Brightness.light,
      );
      final jellyDark = kesongThemeFor(KesongThemeStyle.jelly, Brightness.dark);
      expect(jellyLight.extension<KesongColors>(), KesongColors.jellyLight);
      expect(jellyDark.extension<KesongColors>(), KesongColors.jellyDark);
      expect(jellyLight.extension<KesongColors>()!.isJelly, isTrue);
      // 两套风格的色板确实不同，不是只换名字。
      expect(KesongColors.jellyLight.accent, isNot(KesongColors.light.accent));
      expect(KesongColors.jellyDark.bg, isNot(KesongColors.dark.bg));
      expect(
        KesongColors.forTheme(KesongThemeStyle.cream, Brightness.dark),
        KesongColors.dark,
      );
    });

    test('琉璃果冻的强调色渐变与玻璃描边令牌齐全', () {
      for (final colors in <KesongColors>[
        KesongColors.jellyLight,
        KesongColors.jellyDark,
      ]) {
        expect(colors.accent2, isNot(colors.accent));
        expect(colors.glassLine.a, greaterThan(0));
        expect(colors.glassShine.a, greaterThan(0));
        expect(colors.meshA.a, greaterThan(0));
        expect(colors.meshB.a, greaterThan(0));
        expect(colors.meshC.a, greaterThan(0));
      }
      // 深色琉璃果冻的表面自带低透明度，surfaceAt 不能把它叠成灰白。
      final darkSurface = KesongColors.jellyDark.surfaceAt(0.72);
      expect(darkSurface.a, lessThan(0.1));
      expect(
        KesongColors.jellyLight.surfaceAt(0.6).a,
        lessThan(KesongColors.jellyLight.surface.a),
      );
      expect(KesongColors.light.surfaceAt(0.72).a, closeTo(0.72, 1e-6));
      // 半透明表面叠到实色底上仍是实色，不会把卡片洗成灰白。
      final blended = KesongColors.jellyDark.surfaceOver(
        KesongColors.jellyDark.accentSoft,
        0.65,
      );
      expect(blended.a, 1.0);
      expect(blended, isNot(KesongColors.jellyDark.surface));
      expect(
        KesongColors.light.surfaceOver(KesongColors.light.accentSoft, 0.5).a,
        1.0,
      );
      // 跨风格插值时 style 在中点切换，不会永远停在起始风格。
      final mid = KesongColors.light.lerp(KesongColors.jellyLight, 0.6);
      expect(mid.style, KesongThemeStyle.jelly);
    });
  });
}
