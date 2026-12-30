import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/features/player/data/poster_share.dart';
import 'package:kesong/features/player/models/lyric.dart';
import 'package:kesong/features/player/models/poster_style.dart';
import 'package:kesong/features/player/widgets/cover_art.dart';
import 'package:kesong/features/player/widgets/cover_palette.dart';
import 'package:kesong/features/player/widgets/lyric_poster.dart';
import 'package:kesong/features/player/widgets/lyric_poster_sheet.dart';

import 'support/fakes.dart';

const CoverPalette _palette = CoverPalette(
  primary: Color(0xFFE5896F),
  secondary: Color(0xFFA8C3B4),
);

const CoverPalette _otherPalette = CoverPalette(
  primary: Color(0xFF7E97C9),
  secondary: Color(0xFFD8B36A),
);

class _FakePosterShare implements PosterShareService {
  final List<({String name, Uint8List bytes})> saved =
      <({String name, Uint8List bytes})>[];
  final List<({String name, Uint8List bytes})> shared =
      <({String name, Uint8List bytes})>[];
  Object? saveError;
  Object? shareError;

  @override
  Future<void> saveImage(Uint8List bytes, {required String name}) async {
    final error = saveError;
    if (error != null) throw error;
    saved.add((name: name, bytes: bytes));
  }

  @override
  Future<void> shareImage(Uint8List bytes, {required String name}) async {
    final error = shareError;
    if (error != null) throw error;
    shared.add((name: name, bytes: bytes));
  }
}

LyricDocument _threeLines() => const LyricDocument(
  lines: <LyricLine>[
    LyricLine(time: 0, end: 6, text: '还记得你说家是唯一的城堡'),
    LyricLine(time: 6, end: 12, text: '随着稻香河流继续奔跑'),
    LyricLine(time: 12, end: 18, text: '微微笑 小时候的梦我知道'),
  ],
  wordLevel: false,
);

class _SheetResult {
  const _SheetResult(this.share);
  final _FakePosterShare share;
}

Future<_SheetResult> _pumpSheet(
  WidgetTester tester, {
  LyricDocument? lyric,
  int initialIndex = 1,
  Uint8List? bytes,
  Object? exportError,
  Object? saveError,
}) async {
  tester.view.physicalSize = const Size(390 * 3, 844 * 3);
  tester.view.devicePixelRatio = 3.0;
  final share = _FakePosterShare()..saveError = saveError;
  final container = ProviderContainer(
    overrides: [
      posterShareServiceProvider.overrideWithValue(share),
      posterExporterProvider.overrideWith(
        (ref) => (key) async {
          final error = exportError;
          if (error != null) throw error;
          return bytes ?? Uint8List.fromList(<int>[1, 2, 3, 4]);
        },
      ),
    ],
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    container.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  late BuildContext hostContext;
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kesongLightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) {
              hostContext = context;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    ),
  );
  unawaited(
    showLyricPosterSheet(
      hostContext,
      track: kTrackA,
      lyric: lyric ?? _threeLines(),
      initialIndex: initialIndex,
      palette: _palette,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 420));
  return _SheetResult(share);
}

void main() {
  group('海报纯函数', () {
    test('字号按歌词长度分档，覆盖边界', () {
      expect(posterLyricFontSize('短句'), 29);
      expect(posterLyricFontSize('一二三四五六七八九十一二'), 29);
      expect(posterLyricFontSize('一二三四五六七八九十一二三'), 25);
      expect(posterLyricFontSize('一二三四五六七八九十一二三四五六七八九十'), 25);
      expect(posterLyricFontSize('一' * 21), 21);
      expect(posterLyricFontSize('一' * 32), 21);
      expect(posterLyricFontSize('一' * 33), 18);
      expect(posterLyricFontSize('一' * 48), 18);
      expect(posterLyricFontSize('一' * 49), 15.5);
      expect(posterLyricFontSize('  ${'一' * 12}  '), 29);
      // 长句等分断行，不留下孤字；短句与英文保持原样。
      expect(posterBalancedLyric('跌倒了就不敢继续往前走'), '跌倒了就不敢\n继续往前走');
      expect(posterBalancedLyric('短句'), '短句');
      expect(
        posterBalancedLyric(
          'This is a long English line that should wrap naturally',
        ),
        'This is a long English line that should wrap naturally',
      );
      final balanced = posterBalancedLyric('一' * 21);
      expect(
        balanced.split('\n').map((line) => line.runes.length).toList(),
        <int>[11, 10],
      );
      // 有空格时优先在意群处换行，不把「反反复复」这类词拆到两行。
      expect(posterBalancedLyric('我也不想这样 反反复复 忽冷忽热'), '我也不想这样\n反反复复 忽冷忽热');
    });

    test('选句下标越界自动收敛', () {
      expect(posterLyricIndex(-1, 3), 0);
      expect(posterLyricIndex(0, 3), 0);
      expect(posterLyricIndex(2, 3), 2);
      expect(posterLyricIndex(99, 3), 2);
      expect(posterLyricIndex(5, 0), 0);
      expect(posterLyricIndex(-5, 0), 0);
    });

    test('文件名清理非法字符、空白与过长标题，并带时间戳', () {
      final name = posterFileName(
        '  稻香 / 周杰伦？*  ',
        now: DateTime(2026, 12, 17, 9, 5, 3),
      );
      expect(name, '可颂音乐_稻香_周杰伦_20261217_090503.png');
      final empty = posterFileName(
        ' . / \\ ',
        now: DateTime(2026, 1, 2, 3, 4, 5),
      );
      expect(empty, '可颂音乐_歌词海报_20260102_030405.png');
      final long = posterFileName('一' * 40, now: DateTime(2026, 12, 17));
      expect(long, '可颂音乐_${'一' * 24}_20261217_000000.png');
    });

    test('海报选句跳过标题与制作名单，把当前句顺延到下一句真歌词', () {
      const doc = LyricDocument(
        lines: <LyricLine>[
          LyricLine(time: 0, end: 2, text: '稻香 - 周杰伦 (Jay Chou)'),
          LyricLine(time: 2, end: 4, text: '词：周杰伦'),
          LyricLine(time: 4, end: 6, text: '曲：周杰伦'),
          LyricLine(time: 6, end: 8, text: '编曲：黄雨勋'),
          LyricLine(time: 8, end: 12, text: '对这个世界如果你有太多的抱怨'),
          LyricLine(time: 12, end: 16, text: '跌倒了就不敢继续往前走'),
        ],
        wordLevel: false,
      );
      final lines = posterLyricLines(doc, title: '稻香', artist: '周杰伦');
      expect(lines.map((line) => line.text).toList(), <String>[
        '对这个世界如果你有太多的抱怨',
        '跌倒了就不敢继续往前走',
      ]);
      expect(posterMappedInitialIndex(doc.lines, lines, -1), 0);
      expect(posterMappedInitialIndex(doc.lines, lines, 2), 0);
      expect(posterMappedInitialIndex(doc.lines, lines, 4), 0);
      expect(posterMappedInitialIndex(doc.lines, lines, 5), 1);
      expect(posterMappedInitialIndex(doc.lines, lines, 99), 1);

      const creditsOnly = LyricDocument(
        lines: <LyricLine>[
          LyricLine(time: 0, end: 2, text: '词：某人'),
          LyricLine(time: 2, end: 4, text: '曲：某人'),
        ],
        wordLevel: false,
      );
      expect(posterLyricLines(creditsOnly).length, 2);
      expect(isPosterCreditLine('Producer: Someone'), isTrue);
      expect(isPosterCreditLine('Composer：Someone'), isTrue);
      expect(isPosterCreditLine('演唱：某人'), isTrue);
      expect(isPosterCreditLine('哪怕歌词里出现 作曲 两个字也没关系'), isFalse);
    });

    test('三种风格色卡彼此区分，封面氛围跟随封面主色', () {
      final cream = posterSwatchFor(PosterStyle.cream, _palette);
      final midnight = posterSwatchFor(PosterStyle.midnight, _palette);
      final tintA = posterSwatchFor(PosterStyle.coverTint, _palette);
      final tintB = posterSwatchFor(PosterStyle.coverTint, _otherPalette);
      expect(cream.start, isNot(midnight.start));
      expect(midnight.ink, isNot(cream.ink));
      expect(tintA.start, isNot(tintB.start));
      expect(tintA.end, isNot(tintB.end));
      expect(posterSwatchFor(PosterStyle.coverTint, null).start, isNotNull);
      // 海报配色直接取可颂设计令牌：奶油手账=奶油浅色，夜色黑胶=午夜青提。
      expect(cream.start, KesongColors.light.bg);
      expect(cream.end, KesongColors.light.bgGlow);
      expect(cream.ink, KesongColors.light.ink);
      expect(midnight.start, KesongColors.jellyDark.bg);
      expect(midnight.ink, KesongColors.jellyDark.ink);
      expect(tintA.ink, KesongColors.jellyLight.ink);
    });
  });

  group('LyricPoster 画布', () {
    testWidgets('三种风格在亮/暗主题、大字号与超长歌词下都不溢出', (tester) async {
      const longLyric = '这是一句很长很长的歌词用来验证海报在超长歌词和系统大字号下都不会溢出布局还能完整排版并保留完整信息';
      for (final theme in <ThemeData>[kesongLightTheme, kesongDarkTheme]) {
        for (final style in PosterStyle.values) {
          await tester.pumpWidget(
            MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: theme,
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(300, 400),
                  textScaler: TextScaler.linear(2.0),
                ),
                child: Scaffold(
                  body: Center(
                    child: SizedBox(
                      width: 300,
                      child: LyricPoster(
                        style: style,
                        track: kTrackA,
                        lyric: longLyric,
                        palette: _palette,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          expect(tester.takeException(), isNull);
          expect(find.text('稻香'), findsOneWidget);
          expect(find.text('周杰伦'), findsOneWidget);
          expect(find.text('可颂音乐'), findsWidgets);
          expect(find.text('可颂音乐 · 耳朵的小面包房'), findsOneWidget);
          expect(find.text(posterBalancedLyric(longLyric)), findsOneWidget);
          final size = tester.getSize(find.byType(LyricPoster));
          expect(size.width, 300);
          expect(size.height, 400);
        }
      }
    });

    testWidgets('封面氛围切歌换封面色板时背景重绘，不保留上一首配色', (tester) async {
      Future<CustomPainter> pumpFor(CoverPalette palette) async {
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: kesongLightTheme,
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  child: LyricPoster(
                    style: PosterStyle.coverTint,
                    track: kTrackA,
                    lyric: '随着稻香河流继续奔跑',
                    palette: palette,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        return tester
            .widgetList<CustomPaint>(find.byType(CustomPaint))
            .map((widget) => widget.painter)
            .whereType<CustomPainter>()
            .firstWhere(
              (painter) => painter.runtimeType.toString().contains(
                '_CoverTintBackdropPainter',
              ),
            );
      }

      final before = await pumpFor(_palette);
      final after = await pumpFor(_otherPalette);
      expect(after.shouldRepaint(before), isTrue);
      expect(before.shouldRepaint(after), isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('1x 屏幕也按至少 2x 解码海报封面，保证 1080 导出清晰', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(300, 400),
              devicePixelRatio: 1,
            ),
            child: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 300,
                  child: LyricPoster(
                    style: PosterStyle.cream,
                    track: kTrackA,
                    lyric: '随着稻香河流继续奔跑',
                    palette: _palette,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final coverContext = tester.element(find.byType(KesongCoverArt));
      expect(MediaQuery.devicePixelRatioOf(coverContext), 2);
    });

    testWidgets('空歌词使用兜底句，仍保持完整画布', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: kesongLightTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                child: LyricPoster(
                  style: PosterStyle.midnight,
                  track: kTrackA,
                  lyric: '   ',
                  palette: _palette,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(
        find.text(posterBalancedLyric(kPosterFallbackLyric)),
        findsOneWidget,
      );
      expect(
        tester.getSize(find.byType(LyricPoster)).height,
        closeTo(346.67, 0.1),
      );
    });
  });

  group('歌词海报面板', () {
    testWidgets('打开时定位到当前句，可换风格与切换歌词句', (tester) async {
      await _pumpSheet(tester, initialIndex: 1);

      expect(find.byKey(const Key('lyric-poster-sheet')), findsOneWidget);
      expect(find.text('歌词海报'), findsOneWidget);
      expect(find.text('选一句歌词，做成此刻的纪念'), findsOneWidget);
      expect(find.text('第 2 / 3 句'), findsOneWidget);
      expect(find.text('随着稻香河流继续奔跑'), findsWidgets);
      expect(find.bySemanticsLabel('歌词海报预览：奶油手账'), findsOneWidget);
      expect(find.bySemanticsLabel('海报风格：奶油手账，已选中'), findsOneWidget);

      await tester.tap(find.text('夜色黑胶'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.bySemanticsLabel('歌词海报预览：夜色黑胶'), findsOneWidget);
      expect(find.bySemanticsLabel('海报风格：夜色黑胶，已选中'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('下一句歌词'));
      await tester.pump();
      expect(find.text('第 3 / 3 句'), findsOneWidget);
      expect(find.text('微微笑 小时候的梦我知道'), findsWidgets);
      expect(find.bySemanticsLabel('海报风格：夜色黑胶，已选中'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('上一句歌词'));
      await tester.pump();
      expect(find.text('第 2 / 3 句'), findsOneWidget);

      await tester.tap(find.text('封面氛围'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.bySemanticsLabel('歌词海报预览：封面氛围'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('当前句落在制作名单时海报自动跳到下一句真歌词', (tester) async {
      const doc = LyricDocument(
        lines: <LyricLine>[
          LyricLine(time: 0, end: 2, text: '稻香 - 周杰伦 (Jay Chou)'),
          LyricLine(time: 2, end: 4, text: '词：周杰伦'),
          LyricLine(time: 4, end: 6, text: '曲：周杰伦'),
          LyricLine(time: 8, end: 12, text: '对这个世界如果你有太多的抱怨'),
          LyricLine(time: 12, end: 16, text: '跌倒了就不敢继续往前走'),
        ],
        wordLevel: false,
      );
      await _pumpSheet(tester, lyric: doc, initialIndex: 2);
      expect(find.text('第 1 / 2 句'), findsOneWidget);
      expect(find.text('对这个世界如果你有太多的抱怨'), findsWidgets);
      expect(find.text('曲：周杰伦'), findsNothing);
    });

    testWidgets('保存与分享把导出的 PNG 字节和文件名交给原生服务', (tester) async {
      final result = await _pumpSheet(tester);
      final share = result.share;

      await tester.tap(find.text('保存到相册'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(share.saved, hasLength(1));
      expect(share.saved.single.bytes, <int>[1, 2, 3, 4]);
      expect(
        share.saved.single.name,
        matches(RegExp(r'^可颂音乐_稻香_\d{8}_\d{6}\.png$')),
      );
      expect(find.text('海报已保存到相册'), findsOneWidget);

      await tester.tap(find.text('分享'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(share.shared, hasLength(1));
      expect(share.shared.single.bytes, <int>[1, 2, 3, 4]);
      expect(share.shared.single.name, share.saved.single.name);
      expect(find.text('已打开分享面板'), findsOneWidget);
    });

    testWidgets('原生保存失败时展示明确原因且不误报成功', (tester) async {
      final result = await _pumpSheet(
        tester,
        saveError: const PosterShareException('没有相册权限，请在系统设置中允许可颂添加照片'),
      );
      await tester.tap(find.text('保存到相册'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(result.share.saved, isEmpty);
      expect(find.text('保存失败：没有相册权限，请在系统设置中允许可颂添加照片'), findsOneWidget);
      expect(find.text('海报已保存到相册'), findsNothing);
    });

    testWidgets('导出失败时提示稍后重试并恢复按钮', (tester) async {
      final result = await _pumpSheet(
        tester,
        exportError: const PosterExportException('海报还没准备好，请稍后再试'),
      );
      await tester.tap(find.text('保存到相册'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(result.share.saved, isEmpty);
      expect(find.text('海报还没准备好，请稍后再试'), findsOneWidget);
      expect(find.text('保存到相册'), findsOneWidget);
    });

    testWidgets('没有歌词时用兜底句且不显示选句控件', (tester) async {
      final result = await _pumpSheet(
        tester,
        lyric: const LyricDocument.empty(),
        initialIndex: 0,
      );
      expect(
        find.text(posterBalancedLyric(kPosterFallbackLyric)),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('下一句歌词'), findsNothing);
      expect(find.bySemanticsLabel('上一句歌词'), findsNothing);
      await tester.tap(find.text('保存到相册'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(result.share.saved, hasLength(1));
    });

    testWidgets('只有一句歌词时不显示选句控件', (tester) async {
      await _pumpSheet(
        tester,
        lyric: const LyricDocument(
          lines: <LyricLine>[LyricLine(time: 0, end: 5, text: '只有一句也好听')],
          wordLevel: false,
        ),
        initialIndex: 0,
      );
      expect(find.text('只有一句也好听'), findsWidgets);
      expect(find.bySemanticsLabel('下一句歌词'), findsNothing);
    });
  });
}
