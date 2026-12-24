import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/widgets/kesong_bottom_nav.dart';
import 'package:kesong/core/widgets/kesong_pill_chip.dart';
import 'package:kesong/core/widgets/kesong_playlist_cover.dart';
import 'package:kesong/core/widgets/kesong_pressable.dart';
import 'package:kesong/core/widgets/kesong_section_header.dart';

Widget _wrap(Widget child, {KesongThemeStyle style = KesongThemeStyle.cream}) {
  return ProviderScope(
    child: MaterialApp(
      theme: kesongThemeFor(style, Brightness.light),
      home: Scaffold(body: Center(child: child)),
    ),
  );
}

void main() {
  testWidgets('底部导航选中胶囊撑满整格，不再是细长一条', (tester) async {
    await tester.pumpWidget(
      _wrap(
        KesongBottomNav(
          items: const <KesongNavItem>[
            KesongNavItem(
              label: '发现',
              icon: Icons.explore_outlined,
              activeIcon: Icons.explore_rounded,
            ),
            KesongNavItem(
              label: '我的',
              icon: Icons.favorite_border_rounded,
              activeIcon: Icons.favorite_rounded,
            ),
          ],
          currentIndex: 0,
          onSelect: (_) {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    final selected = find.byType(AnimatedContainer).first;
    final size = tester.getSize(selected);
    expect(size.height, greaterThanOrEqualTo(48));
    expect(size.width, greaterThan(80));
    final container = tester.widget<AnimatedContainer>(selected);
    final decoration = container.decoration as BoxDecoration?;
    expect(decoration?.gradient, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('歌单没有远端封面时生成渐变唱片封面，喜欢歌单用心形', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(
              width: 140,
              height: 140,
              child: KesongPlaylistCover(name: '我喜欢的歌单', isLike: true),
            ),
            SizedBox(width: 12),
            SizedBox(
              width: 42,
              height: 42,
              child: KesongPlaylistCover(name: '默认收藏', radius: 11),
            ),
            SizedBox(width: 12),
            SizedBox(
              width: 42,
              height: 42,
              child: KesongPlaylistCover(name: '   ', radius: 11),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    expect(find.byIcon(Icons.music_note_rounded), findsNWidgets(2));
    expect(find.byType(CustomPaint), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('胶囊标签与分区操作在 360dp 窄屏下触控高度不少于 44pt 且不溢出', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: kesongThemeFor(KesongThemeStyle.jelly, Brightness.dark),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  KesongSectionHeader(
                    title: '账号歌单',
                    subtitle: '我的 2 张 · 收藏 1 张',
                    actionLabel: '新建',
                    onAction: () {},
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      KesongPillChip(
                        key: const ValueKey<String>('chip-dense'),
                        label: '全部',
                        selected: true,
                        dense: true,
                        onTap: () {},
                      ),
                      KesongPillChip(
                        key: const ValueKey<String>('chip-normal'),
                        label: '酷狗音乐',
                        icon: Icons.history_rounded,
                        selected: false,
                        onTap: () {},
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in <String>['chip-dense', 'chip-normal']) {
      final size = tester.getSize(find.byKey(ValueKey<String>(key)));
      expect(size.height, greaterThanOrEqualTo(KesongTouch.minTarget));
      expect(size.width, greaterThanOrEqualTo(KesongTouch.minTarget));
    }
    final action = tester.getSize(
      find.descendant(
        of: find.byType(KesongSectionHeader),
        matching: find.byType(KesongPressable),
      ),
    );
    expect(action.height, greaterThanOrEqualTo(KesongTouch.minTarget));
    expect(action.width, greaterThanOrEqualTo(KesongTouch.minTarget));
    expect(tester.takeException(), isNull);
  });
}
