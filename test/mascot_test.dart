import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/widgets/kesong_logo_mark.dart';
import 'package:kesong/core/widgets/kesong_mascot.dart';
import 'package:kesong/core/widgets/kesong_state_view.dart';
import 'package:kesong/features/search/search_page.dart';

import 'image_test_helpers.dart';

String? _imageAssetName(WidgetTester tester) {
  final images = tester.widgetList<Image>(find.byType(Image));
  for (final image in images) {
    final name = assetNameOf(image.image);
    if (name != null) return name;
  }
  return null;
}

Widget _wrap(
  Widget child, {
  KesongThemeStyle style = KesongThemeStyle.cream,
  Brightness brightness = Brightness.light,
  bool reduceMotion = true,
}) {
  return ProviderScope(
    overrides: [
      initialAppSettingsProvider.overrideWithValue(
        AppSettings(
          themeStyle: style,
          themeMode: brightness == Brightness.dark
              ? ThemeMode.dark
              : ThemeMode.light,
          reduceMotion: reduceMotion,
        ),
      ),
    ],
    child: MaterialApp(
      theme: kesongThemeFor(style, brightness),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('两套皮肤的七种酥酥姿态与两枚应用图标都在资源包里', () async {
    for (final style in <String>['cream', 'jelly']) {
      for (final pose in KesongMascotPose.values) {
        final data = await rootBundle.load(
          'assets/mascot/$style/${pose.name}.webp',
        );
        expect(
          data.lengthInBytes,
          greaterThan(1024),
          reason: '$style/${pose.name} 不能是空图',
        );
      }
    }
    for (final icon in <String>[
      'assets/branding/app_icon.webp',
      'assets/branding/app_icon_jelly.webp',
    ]) {
      final data = await rootBundle.load(icon);
      expect(data.lengthInBytes, greaterThan(1024));
    }
  });

  testWidgets('酥酥按当前皮肤取素材，奶油与琉璃各不相同', (tester) async {
    for (final pose in KesongMascotPose.values) {
      await tester.pumpWidget(_wrap(KesongMascot(pose: pose, size: 80)));
      expect(_imageAssetName(tester), 'assets/mascot/cream/${pose.name}.webp');
      expect(find.bySemanticsLabel('酥酥 · ${pose.label}'), findsOneWidget);
    }

    await tester.pumpWidget(
      _wrap(
        const KesongMascot(pose: KesongMascotPose.radio, size: 80),
        style: KesongThemeStyle.jelly,
        brightness: Brightness.dark,
      ),
    );
    await tester.pumpAndSettle();
    expect(_imageAssetName(tester), 'assets/mascot/jelly/radio.webp');
  });

  testWidgets('应用内 Logo 跟随主题风格切换两枚新图标', (tester) async {
    await tester.pumpWidget(_wrap(const KesongLogoMark(size: 44)));
    expect(_imageAssetName(tester), 'assets/branding/app_icon.webp');

    await tester.pumpWidget(
      _wrap(const KesongLogoMark(size: 44), style: KesongThemeStyle.jelly),
    );
    await tester.pumpAndSettle();
    expect(_imageAssetName(tester), 'assets/branding/app_icon_jelly.webp');
  });

  testWidgets('状态页传 mascot 时用酥酥替代图标，不传时保持原插画', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const KesongStateView(
          icon: Icons.search_off_rounded,
          mascot: KesongMascotPose.search,
          title: '没找到',
          compact: true,
        ),
      ),
    );
    expect(find.byType(KesongMascot), findsOneWidget);
    expect(find.byType(Icon), findsNothing);

    await tester.pumpWidget(
      _wrap(
        const KesongStateView(
          icon: Icons.search_off_rounded,
          title: '没找到',
          compact: true,
        ),
      ),
    );
    expect(find.byType(KesongMascot), findsNothing);
    expect(find.byIcon(Icons.search_off_rounded), findsOneWidget);
  });

  test('酥酥动效幅度足够明显，按姿态区分且测试环境自动停住', () {
    final hero = KesongMascotMotion.forPose(
      KesongMascotPose.hero,
      scale: 82 / 96,
    );
    final sleep = KesongMascotMotion.forPose(
      KesongMascotPose.sleep,
      scale: 82 / 96,
    );
    final heart = KesongMascotMotion.forPose(
      KesongMascotPose.heart,
      scale: 82 / 96,
    );
    expect(hero.lift, greaterThan(3.0));
    expect(hero.tilt, greaterThan(0.03));
    expect(hero.growY, greaterThan(0.04));
    expect(sleep.lift, lessThan(hero.lift));
    expect(heart.growY, greaterThan(hero.growY));
    expect(KesongMascotMotion.isTestBinding, isTrue);
  });

  test('问候语按小时切换，覆盖凌晨到深夜边界', () {
    expect(kesongGreetingForHour(0), '夜深了');
    expect(kesongGreetingForHour(4), '夜深了');
    expect(kesongGreetingForHour(5), '早上好');
    expect(kesongGreetingForHour(10), '早上好');
    expect(kesongGreetingForHour(11), '中午好');
    expect(kesongGreetingForHour(13), '中午好');
    expect(kesongGreetingForHour(14), '下午好');
    expect(kesongGreetingForHour(17), '下午好');
    expect(kesongGreetingForHour(18), '晚上好');
    expect(kesongGreetingForHour(23), '晚上好');
  });
}
