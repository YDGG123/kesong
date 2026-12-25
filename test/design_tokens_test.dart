import 'dart:io';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/features/player/widgets/player_sheets.dart';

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

    test('玻璃分组/卡片在四套色板上文字对比度达标，半透明令牌按比例缩放', () {
      for (final colors in <KesongColors>[
        KesongColors.light,
        KesongColors.dark,
        KesongColors.jellyLight,
        KesongColors.jellyDark,
      ]) {
        final reason = '${colors.style}/${colors.bg}';
        // 插件页分组标题/说明、发现页卡片都铺在 surfaceAt(0.72) 上。
        final panel = Color.alphaBlend(colors.surfaceAt(0.72), colors.bg);
        expect(
          _contrast(colors.ink, panel),
          greaterThanOrEqualTo(7.0),
          reason: reason,
        );
        expect(
          _contrast(colors.inkSoft, panel),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
        expect(
          _contrast(colors.muted, panel),
          greaterThanOrEqualTo(4.5),
          reason: reason,
        );
        // 半透明玻璃令牌缩放后不能变成高透明白。
        expect(
          colors.glassAt(0.72).a,
          closeTo(colors.glass.a * 0.72, 1e-6),
          reason: reason,
        );
        expect(
          colors.glassLineAt(0.9).a,
          closeTo(colors.glassLine.a * 0.9, 1e-6),
          reason: reason,
        );
        expect(
          colors.glassShineAt(0.45).a,
          closeTo(colors.glassShine.a * 0.45, 1e-6),
          reason: reason,
        );
      }
    });

    test('源码不再直接改写半透明令牌的 alpha，统一走 surfaceAt/glass*At', () {
      final patterns = <RegExp>[
        RegExp(r'\bsurface\.withValues\(alpha:'),
        RegExp(r'\bglass\.withValues\(alpha:'),
        RegExp(r'\bglassLine\.withValues\(alpha:'),
      ];
      final shinePattern = RegExp(
        r'glassShine\.withValues\(alpha:\s*([^)]*)\)',
      );
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        if (entity.path.endsWith('lib/app/theme/tokens.dart')) continue;
        final source = entity.readAsStringSync();
        final shinyBad = shinePattern
            .allMatches(source)
            .any((m) => m.group(1)!.trim() != '0');
        if (patterns.any((re) => re.hasMatch(source)) || shinyBad) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty);
      final pluginsPage = File('lib/features/plugins/ui/plugins_page.dart')
          .readAsStringSync();
      expect(pluginsPage, contains('colors.surfaceAt(0.72)'));
      final buttons = File('lib/core/widgets/kesong_buttons.dart')
          .readAsStringSync();
      expect(buttons, contains('colors.surfaceAt(0.6)'));
    });
  });

  group('覆盖层不透明性（琉璃模式防透字）', () {
    test('四套色板的覆盖层面板色完全不透明，且文字对比度达标', () {
      for (final colors in <KesongColors>[
        KesongColors.light,
        KesongColors.dark,
        KesongColors.jellyLight,
        KesongColors.jellyDark,
      ]) {
        expect(colors.surfaceSolid.a, 1.0);
        if (colors.isJelly) {
          expect(colors.surfaceSolid, isNot(colors.surface));
        }
        expect(
          _contrast(colors.ink, colors.surfaceSolid),
          greaterThanOrEqualTo(7.0),
        );
        expect(
          _contrast(colors.inkSoft, colors.surfaceSolid),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.muted, colors.surfaceSolid),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrast(colors.accentInk, colors.surfaceSolid),
          greaterThanOrEqualTo(4.5),
        );
      }
      // 琉璃浅色/深色的透明表面仍是玻璃卡片；覆盖层另有实色面板。
      expect(KesongColors.jellyDark.surface.a, lessThan(0.1));
      expect(KesongColors.jellyLight.surface.a, lessThan(1.0));
      expect(KesongColors.light.surfaceSolid, KesongColors.light.surface);
      expect(KesongColors.dark.surfaceSolid, KesongColors.dark.surface);
    });

    test('所有主题与亮暗模式的弹层/弹窗/菜单/时间选择器/提示条底色均不透明', () {
      for (final style in KesongThemeStyle.values) {
        for (final brightness in <Brightness>[
          Brightness.light,
          Brightness.dark,
        ]) {
          final theme = kesongThemeFor(style, brightness);
          final colors = theme.extension<KesongColors>()!;
          final reason = '$style/$brightness';
          expect(
            theme.colorScheme.surface,
            colors.surfaceSolid,
            reason: reason,
          );
          expect(theme.colorScheme.surface.a, 1.0, reason: reason);
          expect(
            theme.bottomSheetTheme.backgroundColor,
            colors.surfaceSolid,
            reason: reason,
          );
          expect(
            theme.dialogTheme.backgroundColor,
            colors.surfaceSolid,
            reason: reason,
          );
          expect(
            theme.popupMenuTheme.color,
            colors.surfaceSolid,
            reason: reason,
          );
          expect(
            theme.datePickerTheme.backgroundColor,
            colors.surfaceSolid,
            reason: reason,
          );
          expect(
            theme.timePickerTheme.backgroundColor,
            colors.surfaceSolid,
            reason: reason,
          );
          expect(theme.snackBarTheme.backgroundColor?.a, 1.0, reason: reason);
        }
      }
    });

    test('源码中不再用半透明 surface 当弹窗背景，覆盖层统一引用 surfaceSolid', () {
      final offenders = <String>[];
      for (final entity in Directory('lib').listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        final source = entity.readAsStringSync();
        if (RegExp(r'backgroundColor:\s*(colors|dialogColors)\.surface\b')
            .hasMatch(source)) {
          offenders.add(entity.path);
        }
      }
      expect(offenders, isEmpty);

      const overlayFiles = <String>[
        'lib/features/settings/diagnostics_export_sheet.dart',
        'lib/features/settings/diagnostics_page.dart',
        'lib/features/settings/settings_page.dart',
        'lib/features/update/update_sheet.dart',
        'lib/features/plugins/ui/plugin_login_sheet.dart',
        'lib/features/plugins/ui/lx_import_sheet.dart',
        'lib/features/plugins/ui/install_confirm_sheet.dart',
        'lib/features/plugins/ui/plugin_download_dialog.dart',
        'lib/features/library/widgets/library_sheets.dart',
        'lib/features/library/cache_page.dart',
        'lib/features/account/fm_page.dart',
        'lib/features/player/widgets/player_sheets.dart',
      ];
      for (final path in overlayFiles) {
        expect(
          File(path).readAsStringSync(),
          contains('surfaceSolid'),
          reason: '$path 的覆盖层必须使用不透明 panel 色',
        );
      }
      final drawer = File('lib/features/player/widgets/player_sheets.dart')
          .readAsStringSync();
      expect(drawer, isNot(contains('color: colors.glassStrong')));
    });

    testWidgets('通用底部弹层在四套主题的竖屏与横屏下都是实色面板', (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final style in KesongThemeStyle.values) {
        for (final brightness in <Brightness>[
          Brightness.light,
          Brightness.dark,
        ]) {
          final theme = kesongThemeFor(style, brightness);
          final colors = theme.extension<KesongColors>()!;
          final reason = '$style/$brightness';
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1.0;
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showKesongSheet<void>(
                      context: context,
                      builder: (_) => const SizedBox(height: 120),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          var frame = tester.widget<Container>(
            find.byKey(const Key('kesong-sheet-portrait-frame')),
          );
          expect(
            (frame.decoration! as BoxDecoration).color,
            colors.surfaceSolid,
            reason: reason,
          );
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();

          tester.view.physicalSize = const Size(844, 390);
          await tester.pumpAndSettle();
          await tester.tap(find.text('open'));
          await tester.pumpAndSettle();
          frame = tester.widget<Container>(
            find.byKey(const Key('kesong-sheet-landscape-drawer')),
          );
          expect(
            (frame.decoration! as BoxDecoration).color,
            colors.surfaceSolid,
            reason: reason,
          );
          await tester.tapAt(const Offset(10, 10));
          await tester.pumpAndSettle();
        }
      }
    });
  });
}
