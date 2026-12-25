import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/app_info.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/core/widgets/kesong_buttons.dart';
import 'package:kesong/features/settings/diagnostics_export_sheet.dart';
import 'package:kesong/features/settings/diagnostics_page.dart';
import 'package:kesong/features/update/update_bridge.dart';
import 'package:kesong/features/update/update_controller.dart';
import 'package:kesong/features/update/update_manifest.dart';
import 'package:material_ui/material_ui.dart';

class _FakeUpdateBridge implements UpdateBridge {
  bool failShare = false;
  final List<String> sharedPaths = <String>[];
  final List<String> sharedNames = <String>[];

  @override
  Future<AppVersion> currentVersion() async =>
      const AppVersion(version: '1.0.7', build: 50);

  @override
  Future<String?> currentAbi() async => 'arm64-v8a';

  @override
  Future<void> shareFile(String path, {String? name}) async {
    if (failShare) throw const UpdateException('分享不可用');
    sharedPaths.add(path);
    if (name != null) sharedNames.add(name);
  }

  @override
  Future<void> installApk(String path) async {}

  @override
  Future<void> openInstallPermissionSettings() async {}
}

const KesongLogEnvironment _testEnvironment = KesongLogEnvironment(
  version: '1.0.7',
  channel: '开发通道',
  platform: 'iOS 26.3',
);

Widget _wrap(
  Widget child, {
  _FakeUpdateBridge? bridge,
  DiagnosticsExportFileSaver? saver,
  ThemeData? theme,
}) {
  return ProviderScope(
    overrides: <Override>[
      kesongLogEnvironmentProvider.overrideWithValue(_testEnvironment),
      updateBridgeProvider.overrideWithValue(bridge ?? _FakeUpdateBridge()),
      diagnosticsExportFileSaverProvider.overrideWithValue(
        saver ??
            (String text, String fileName) async =>
                '/tmp/kesong_fake_export/$fileName',
      ),
    ],
    child: MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: theme ?? kesongThemeFor(KesongThemeStyle.cream, Brightness.light),
      home: child,
    ),
  );
}

void _setSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

List<KesongLogEntry> _seedRecentLogs(DateTime now) {
  return <KesongLogEntry>[
    KesongLogEntry(
      at: now.subtract(const Duration(hours: 3)),
      level: KesongLogLevel.info,
      category: 'app',
      event: 'app.start',
      message: '旧日志',
      fields: const <String, Object?>{'version': '1.0.7'},
    ),
    KesongLogEntry(
      at: now.subtract(const Duration(minutes: 20)),
      level: KesongLogLevel.warn,
      category: 'resolve',
      event: 'resolve.race.finish',
      message: '竞速超时',
      attemptId: 'p-warn',
      fields: const <String, Object?>{
        'cancelled': <String>['拾光音源'],
        'elapsedMs': 18000,
      },
    ),
    KesongLogEntry(
      at: now.subtract(const Duration(minutes: 2)),
      level: KesongLogLevel.error,
      category: 'playback',
      event: 'playback.skip',
      message: '晴天 播放失败',
      attemptId: 'p-err',
      fields: const <String, Object?>{'title': '晴天', 'bitrate': null},
    ),
  ];
}

void main() {
  final log = KesongLog.instance;

  setUp(() {
    log.resetForTesting();
  });

  tearDown(() async {
    await log.flush();
    log.resetForTesting();
  });

  group('诊断与日志页', () {
    testWidgets('展示摘要与倒序日志，分类/级别/搜索过滤和空态清空筛选可用', (tester) async {
      _setSurface(tester, const Size(390, 1400));
      log.seedForTesting(_seedRecentLogs(DateTime.now()));

      await tester.pumpWidget(_wrap(const DiagnosticsPage()));
      await tester.pumpAndSettle();

      expect(find.text('诊断与日志'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('diagnostics-summary-count')),
            )
            .data,
        contains('共 3 条'),
      );
      expect(find.text('晴天 播放失败'), findsOneWidget);
      expect(find.text('竞速超时'), findsOneWidget);
      expect(find.text('旧日志'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('晴天 播放失败')).dy,
        lessThan(tester.getTopLeft(find.text('竞速超时')).dy),
      );
      expect(find.textContaining('p-err'), findsOneWidget);

      // 分类筛选：只看取流。
      final resolveChip = find.byKey(
        const ValueKey<String>('diagnostics-category-resolve'),
      );
      await tester.ensureVisible(resolveChip);
      await tester.tap(resolveChip);
      await tester.pumpAndSettle();
      expect(find.text('竞速超时'), findsOneWidget);
      expect(find.text('晴天 播放失败'), findsNothing);
      expect(find.textContaining('当前筛选 1 条'), findsOneWidget);

      // 回到全部分类，再按级别筛选仅错误。
      final allCategoryChip = find.byKey(
        const ValueKey<String>('diagnostics-category-all'),
      );
      await tester.ensureVisible(allCategoryChip);
      await tester.tap(allCategoryChip);
      await tester.pumpAndSettle();
      final errorChip = find.byKey(
        const ValueKey<String>('diagnostics-level-error'),
      );
      await tester.ensureVisible(errorChip);
      await tester.tap(errorChip);
      await tester.pumpAndSettle();
      expect(find.text('晴天 播放失败'), findsOneWidget);
      expect(find.text('旧日志'), findsNothing);
      expect(find.text('竞速超时'), findsNothing);

      final allLevelChip = find.byKey(
        const ValueKey<String>('diagnostics-level-all'),
      );
      await tester.ensureVisible(allLevelChip);
      await tester.tap(allLevelChip);
      await tester.pumpAndSettle();

      // 搜索命中消息、事件与字段。
      await tester.enterText(find.byType(TextField), '晴天');
      await tester.pumpAndSettle();
      expect(find.text('晴天 播放失败'), findsOneWidget);
      expect(find.text('旧日志'), findsNothing);

      await tester.enterText(find.byType(TextField), '不存在的事件');
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的日志'), findsOneWidget);
      await tester.tap(find.text('清空筛选'));
      await tester.pumpAndSettle();
      expect(find.text('旧日志'), findsOneWidget);

      // 清空先二次确认，取消后不丢日志，确认后清空并显示空态。
      await tester.tap(find.byKey(const ValueKey<String>('diagnostics-clear')));
      await tester.pumpAndSettle();
      expect(find.text('清空诊断日志？'), findsOneWidget);
      final confirmDialog = find.byType(AlertDialog);
      await tester.tap(
        find.descendant(of: confirmDialog, matching: find.text('取消')),
      );
      await tester.pumpAndSettle();
      expect(log.entries.length, 3);

      await tester.tap(find.byKey(const ValueKey<String>('diagnostics-clear')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: confirmDialog, matching: find.text('清空')),
      );
      await tester.pumpAndSettle();
      expect(log.entries, isEmpty);
      expect(find.text('还没有诊断日志'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('diagnostics-summary-count')),
            )
            .data,
        contains('共 0 条'),
      );
    });

    testWidgets('长日志可展开收起，窄屏 320dp 不溢出', (tester) async {
      _setSurface(tester, const Size(320, 640));
      log.seedForTesting(<KesongLogEntry>[
        KesongLogEntry(
          at: DateTime.now(),
          level: KesongLogLevel.error,
          category: 'resolve',
          event: 'resolve.failed',
          message: '所有音源都放不了：${'很长的错误说明' * 20}',
          attemptId: 'p-long',
          fields: <String, Object?>{
            'trace': List<String>.generate(8, (i) => '第 $i 步失败'),
          },
        ),
      ]);

      await tester.pumpWidget(_wrap(const DiagnosticsPage()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('展开详情'), findsOneWidget);

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('展开详情'));
      await tester.pumpAndSettle();
      expect(find.text('收起详情'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('复制当前筛选结果到剪贴板', (tester) async {
      _setSurface(tester, const Size(390, 844));
      log.seedForTesting(_seedRecentLogs(DateTime.now()));
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(_wrap(const DiagnosticsPage()));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('diagnostics-copy')));
      await tester.pumpAndSettle();

      expect(copied, isNotNull);
      expect(copied, contains('可颂音乐诊断日志'));
      expect(copied, contains('日志条数：3'));
      expect(copied, contains('晴天 播放失败'));
      expect(find.text('已复制 3 条日志，可直接粘贴发送'), findsOneWidget);
    });
  });

  group('导出时间段', () {
    testWidgets('预设最近 1 小时/15 分钟/全部按时间过滤并只导出所选范围', (tester) async {
      _setSurface(tester, const Size(390, 1400));
      final bridge = _FakeUpdateBridge();
      final saved = <String, String>{};
      log.seedForTesting(_seedRecentLogs(DateTime.now()));

      await tester.pumpWidget(
        _wrap(
          const DiagnosticsPage(),
          bridge: bridge,
          saver: (String text, String fileName) async {
            saved[fileName] = text;
            return '/tmp/kesong_fake_export/$fileName';
          },
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('diagnostics-export')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('diagnostics-export-title')),
        findsOneWidget,
      );
      expect(find.text('这个时间段内有 3 条日志'), findsOneWidget);
      final submit = find.byKey(
        const ValueKey<String>('diagnostics-export-submit'),
      );
      expect(tester.widget<KesongPrimaryButton>(submit).enabled, isTrue);

      await tester.tap(
        find.byKey(const ValueKey<String>('diagnostics-preset-1h')),
      );
      await tester.pumpAndSettle();
      expect(find.text('这个时间段内有 2 条日志'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('diagnostics-preset-15m')),
      );
      await tester.pumpAndSettle();
      expect(find.text('这个时间段内有 1 条日志'), findsOneWidget);

      await tester.tap(submit);
      await tester.pumpAndSettle();

      expect(bridge.sharedPaths, hasLength(1));
      expect(bridge.sharedNames.single, startsWith('kesong-log-'));
      expect(bridge.sharedNames.single, endsWith('.txt'));
      expect(bridge.sharedPaths.single, contains(bridge.sharedNames.single));
      final exported = saved[bridge.sharedNames.single]!;
      expect(exported, contains('日志条数：1'));
      expect(exported, contains('晴天 播放失败'));
      expect(exported, isNot(contains('竞速超时')));
      expect(exported, isNot(contains('旧日志')));
      expect(exported, contains('应用版本：1.0.7 · 开发通道'));
      expect(find.text('已生成诊断日志（1 条）'), findsOneWidget);
    });

    testWidgets('自定义时间段：开始晚于结束禁用导出；时间段内无日志也禁用', (tester) async {
      _setSurface(tester, const Size(390, 844));
      final now = DateTime(2026, 12, 23, 12, 0, 0);
      log.seedForTesting(<KesongLogEntry>[
        KesongLogEntry(
          at: now.subtract(const Duration(hours: 3)),
          level: KesongLogLevel.info,
          category: 'app',
          event: 'app.start',
          message: '三小时前的日志',
        ),
        KesongLogEntry(
          at: now.subtract(const Duration(minutes: 5)),
          level: KesongLogLevel.info,
          category: 'app',
          event: 'app.resume',
          message: '五分钟前的日志',
        ),
      ]);

      // 开始晚于结束：提示错误并禁用导出。
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: DiagnosticsExportSheet(
              key: const ValueKey<String>('sheet-invalid'),
              environment: _testEnvironment,
              now: () => now,
              initialPreset: DiagnosticsExportPreset.custom,
              initialCustomStart: now.add(const Duration(hours: 1)),
              initialCustomEnd: now,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('开始时间不能晚于结束时间'), findsOneWidget);
      final submit = find.byKey(
        const ValueKey<String>('diagnostics-export-submit'),
      );
      expect(tester.widget<KesongPrimaryButton>(submit).enabled, isFalse);
      expect(
        find.byKey(const ValueKey<String>('diagnostics-custom-start')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('diagnostics-custom-end')),
        findsOneWidget,
      );

      // 自定义区间只包括三小时前那一条。
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: DiagnosticsExportSheet(
              key: const ValueKey<String>('sheet-one'),
              environment: _testEnvironment,
              now: () => now,
              initialPreset: DiagnosticsExportPreset.custom,
              initialCustomStart: now.subtract(const Duration(hours: 4)),
              initialCustomEnd: now.subtract(const Duration(hours: 2)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('这个时间段内有 1 条日志'), findsOneWidget);
      expect(tester.widget<KesongPrimaryButton>(submit).enabled, isTrue);

      // 自定义区间没有任何日志。
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: DiagnosticsExportSheet(
              key: const ValueKey<String>('sheet-empty'),
              environment: _testEnvironment,
              now: () => now,
              initialPreset: DiagnosticsExportPreset.custom,
              initialCustomStart: now.subtract(const Duration(days: 2)),
              initialCustomEnd: now.subtract(const Duration(days: 1)),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('这个时间段没有日志'), findsOneWidget);
      expect(tester.widget<KesongPrimaryButton>(submit).enabled, isFalse);
    });

    testWidgets('自定义时间行打开中文日期时间选择器，取消后不改时间', (tester) async {
      _setSurface(tester, const Size(390, 844));
      final now = DateTime(2026, 12, 23, 12, 0, 0);
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: DiagnosticsExportSheet(
              environment: _testEnvironment,
              now: () => now,
              initialPreset: DiagnosticsExportPreset.custom,
              initialCustomStart: now.subtract(const Duration(hours: 1)),
              initialCustomEnd: now,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('diagnostics-custom-start')),
      );
      await tester.pumpAndSettle();
      expect(find.text('选择开始日期'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(DatePickerDialog),
          matching: find.text('取消'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2026-12-23 11:00:00'), findsOneWidget);
    });

    testWidgets('系统分享不可用时自动复制到剪贴板并提示', (tester) async {
      _setSurface(tester, const Size(390, 844));
      final bridge = _FakeUpdateBridge()..failShare = true;
      log.seedForTesting(_seedRecentLogs(DateTime.now()));
      String? copied;
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await tester.pumpWidget(_wrap(const DiagnosticsPage(), bridge: bridge));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('diagnostics-export')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('diagnostics-export-submit')),
      );
      await tester.pumpAndSettle();

      expect(bridge.sharedPaths, isEmpty);
      expect(copied, isNotNull);
      expect(copied, contains('可颂音乐诊断日志'));
      expect(copied, contains('晴天 播放失败'));
      expect(find.textContaining('系统分享不可用，已复制 3 条日志到剪贴板'), findsOneWidget);
    });

    testWidgets('导出日志弹层在四套主题与亮暗模式下都是不透明面板', (tester) async {
      _setSurface(tester, const Size(390, 844));
      log.seedForTesting(_seedRecentLogs(DateTime.now()));
      for (final style in KesongThemeStyle.values) {
        for (final brightness in <Brightness>[
          Brightness.light,
          Brightness.dark,
        ]) {
          final theme = kesongThemeFor(style, brightness);
          final colors = theme.extension<KesongColors>()!;
          await tester.pumpWidget(_wrap(const DiagnosticsPage(), theme: theme));
          await tester.pumpAndSettle();
          await tester.tap(
            find.byKey(const ValueKey<String>('diagnostics-export')),
          );
          await tester.pumpAndSettle();
          final panel = tester.widget<Container>(
            find.byKey(
              const ValueKey<String>('diagnostics-export-sheet-panel'),
            ),
          );
          final decoration = panel.decoration! as BoxDecoration;
          expect(
            decoration.color,
            colors.surfaceSolid,
            reason: '$style/$brightness',
          );
          expect(decoration.color!.a, 1.0, reason: '$style/$brightness');
          await tester.tap(find.text('取消'));
          await tester.pumpAndSettle();
        }
      }
    });

    testWidgets('奶油烘焙主题下页面背景使用主题底色而非透明', (tester) async {
      _setSurface(tester, const Size(390, 844));
      await tester.pumpWidget(_wrap(const DiagnosticsPage()));
      await tester.pumpAndSettle();

      final context = tester.element(find.byType(DiagnosticsPage));
      final scaffold = tester.widget<Scaffold>(
        find.descendant(
          of: find.byType(DiagnosticsPage),
          matching: find.byType(Scaffold),
        ),
      );
      expect(scaffold.backgroundColor, KesongColors.of(context).bg);
      expect(scaffold.backgroundColor, isNot(Colors.transparent));
    });
  });
}
