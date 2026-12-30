import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/app_info.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/audio_effects/audio_effect_models.dart';
import 'package:kesong/features/audio_effects/audio_effect_preset_codec.dart';
import 'package:kesong/features/audio_effects/audio_effect_presets.dart';
import 'package:kesong/features/audio_effects/audio_effects_bridge.dart';
import 'package:kesong/features/audio_effects/audio_effects_controller.dart';
import 'package:kesong/features/audio_effects/audio_effects_page.dart';
import 'package:kesong/features/audio_effects/audio_effects_sheets.dart';
import 'package:kesong/features/update/update_bridge.dart';
import 'package:kesong/features/update/update_controller.dart';
import 'package:kesong/features/update/update_manifest.dart';

class _FakeBridge implements AudioEffectsBridge {
  final List<AudioEffectConfig> configs = <AudioEffectConfig>[];

  @override
  Future<AudioEffectsNativeResult> setConfig(AudioEffectConfig config) async {
    configs.add(config);
    return const AudioEffectsNativeResult(applied: true, attached: true);
  }

  @override
  Future<AudioEffectsNativeResult> getState() async =>
      const AudioEffectsNativeResult(applied: true, attached: true);
}

class _FakeUpdateBridge implements UpdateBridge {
  final List<(String, String?)> shared = <(String, String?)>[];
  bool failShare = false;

  @override
  Future<AppVersion> currentVersion() async =>
      const AppVersion(version: '1.0.15', build: 110);

  @override
  Future<String?> currentAbi() async => 'arm64-v8a';

  @override
  Future<void> shareFile(String path, {String? name}) async {
    if (failShare) throw const UpdateException('系统分享不可用');
    shared.add((path, name));
  }

  @override
  Future<void> installApk(String path) async {}

  @override
  Future<void> openInstallPermissionSettings() async {}
}

class _Harness {
  _Harness({
    AppSettings settings = const AppSettings(),
    List<Override> overrides = const <Override>[],
  }) : store = MemoryKeyValueStore(),
       bridge = _FakeBridge() {
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        audioEffectsBridgeProvider.overrideWithValue(bridge),
        initialAppSettingsProvider.overrideWithValue(settings),
        ...overrides,
      ],
    );
  }

  final MemoryKeyValueStore store;
  final _FakeBridge bridge;
  late final ProviderContainer container;

  AudioEffectsController get controller =>
      container.read(audioEffectsControllerProvider.notifier);
  AudioEffectsState get state => container.read(audioEffectsControllerProvider);

  Future<void> ready() => controller.ready;

  void dispose() => container.dispose();
}

void _setSize(WidgetTester tester, Size size) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = size * 2;
}

Future<void> _pumpPage(
  WidgetTester tester,
  _Harness h, {
  required Size size,
  ThemeData? theme,
}) async {
  _setSize(tester, size);
  await h.ready();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? kesongLightTheme,
        home: const AudioEffectsPage(),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    h.dispose();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final scrollable = find
      .descendant(
        of: find.byKey(const ValueKey<String>('audio-effects-scroll')),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  for (var i = 0; i < 16 && target.evaluate().isEmpty; i += 1) {
    final next = (position.pixels + 260).clamp(0.0, position.maxScrollExtent);
    if ((next - position.pixels).abs() < 0.5) break;
    position.jumpTo(next);
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(target, findsOneWidget);
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 120));
}

void main() {
  group('音效页竖屏', () {
    testWidgets('主开关、预设切换、10 段推子、重置与底部栏联动', (tester) async {
      final h = _Harness();
      await _pumpPage(tester, h, size: const Size(390, 844));

      expect(
        find.byKey(const ValueKey<String>('audio-effects-page')),
        findsOneWidget,
      );
      expect(find.text('10 段均衡 · 声场与输出'), findsOneWidget);
      expect(find.text('当前预设 · 已关闭'), findsOneWidget);
      expect(find.text('4 / 12 · 默认收起'), findsOneWidget);
      for (final preset in kBuiltInAudioEffectPresets.take(4)) {
        expect(
          find.byKey(ValueKey<String>('audio-effects-preset-${preset.id}')),
          findsOneWidget,
        );
      }
      for (final preset in kBuiltInAudioEffectPresets.skip(4)) {
        expect(
          find.byKey(ValueKey<String>('audio-effects-preset-${preset.id}')),
          findsNothing,
        );
      }
      expect(find.text('原声'), findsWidgets);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-master-switch')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(h.state.enabled, isTrue);
      expect(find.text('当前预设 · 已开启'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-preset-pop')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(h.state.activePresetId, 'pop');
      expect(h.state.dirty, isFalse);
      expect(find.text('当前预设 · 已开启'), findsOneWidget);
      expect(find.text('流行'), findsWidgets);

      await _scrollTo(
        tester,
        find.byKey(const ValueKey<String>('audio-effects-band-2')),
      );
      final band = find.byKey(const ValueKey<String>('audio-effects-band-2'));
      final before = h.state.curve.bands[2];
      final rect = tester.getRect(band);
      await tester.dragFrom(rect.center, const Offset(0, -42));
      await tester.pump(const Duration(milliseconds: 160));
      expect(h.state.curve.bands[2], greaterThan(before));
      expect(h.state.dirty, isTrue);

      final resetButton = find.byKey(
        const ValueKey<String>('audio-effects-eq-reset'),
      );
      await tester.ensureVisible(resetButton);
      await tester.pump(const Duration(milliseconds: 120));
      await tester.tap(resetButton);
      await tester.pump(const Duration(milliseconds: 160));
      expect(h.state.curve.bands, everyElement(0));
      // 手动改动后重置，相对流行预设仍然算脏。
      expect(h.state.dirty, isTrue);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-save-preset-button')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-save-sheet')),
        findsOneWidget,
      );
      // 空名不可保存。
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-save-confirm')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('audio-effects-save-sheet')),
        findsOneWidget,
      );
      // 内置重名给出提示并禁止保存。
      await tester.enterText(
        find.byKey(const ValueKey<String>('audio-effects-save-name-field')),
        '原声',
      );
      await tester.pump();
      expect(find.textContaining('与内置预设重复'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey<String>('audio-effects-save-name-field')),
        '我的夜曲',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-save-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.state.customPresets.map((p) => p.name), contains('我的夜曲'));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-save-sheet')),
        findsNothing,
      );
      expect(find.text('已保存为预设「我的夜曲」'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('自定义预设可重命名与删除，长名字在 320dp 窄屏不溢出', (tester) async {
      final h = _Harness();
      await _pumpPage(tester, h, size: const Size(390, 844));
      expect(h.controller.saveCustomPreset('我的夜曲'), isNull);
      final id = h.state.customPresets.first.id;
      h.controller.selectPreset(id);
      await tester.pump(const Duration(milliseconds: 200));

      await _scrollTo(tester, find.byTooltip('重命名「我的夜曲」'));
      await tester.tap(find.byTooltip('重命名「我的夜曲」'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-rename-dialog')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('audio-effects-rename-field')),
        '原声',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-rename-confirm')),
      );
      await tester.pump();
      expect(find.text('名称与内置预设重复'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('audio-effects-rename-dialog')),
        findsOneWidget,
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('audio-effects-rename-field')),
        '私藏夜曲',
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-rename-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(h.state.customPresets.first.name, '私藏夜曲');
      expect(h.state.activePreset?.name, '私藏夜曲');

      await _scrollTo(tester, find.byTooltip('删除「私藏夜曲」'));
      await tester.tap(find.byTooltip('删除「私藏夜曲」'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('删除自定义预设？'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, '删除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(h.state.customPresets, isEmpty);
      expect(h.state.activePresetId, 'flat');
      expect(tester.takeException(), isNull);
    });

    testWidgets('320dp 窄屏 + 12 字自定义预设名 + 深色琉璃主题不溢出', (tester) async {
      final h = _Harness();
      await h.ready();
      expect(h.controller.saveCustomPreset('十二个字的超长预设名字呀'), isNull);
      h.controller.selectPreset(h.state.customPresets.first.id);
      h.controller.setEnabled(true);
      await _pumpPage(
        tester,
        h,
        size: const Size(320, 640),
        theme: kesongDarkTheme,
      );
      expect(find.text('十二个字的超长预设名字呀'), findsWidgets);
      expect(tester.takeException(), isNull);

      // 滚动到底部，保证管理卡和底部按钮都不溢出。
      await tester.drag(
        find.byKey(const ValueKey<String>('audio-effects-scroll')),
        const Offset(0, -1600),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('自定义预设'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('音效页横屏', () {
    testWidgets('926x428 双栏：预设、推子与顶栏保存动作可用且无溢出', (tester) async {
      final h = _Harness();
      await _pumpPage(tester, h, size: const Size(926, 428));

      expect(
        find.byKey(const ValueKey<String>('audio-effects-page-landscape')),
        findsOneWidget,
      );
      expect(find.text('10 段均衡 · 声场与输出 · 原声'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('audio-effects-preset-rock')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('audio-effects-band-0')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('audio-effects-save-preset-button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('audio-effects-revert-button')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-preset-rock')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(h.state.activePresetId, 'rock');
      expect(find.text('10 段均衡 · 声场与输出 · 摇滚'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-master-switch')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(h.state.enabled, isTrue);

      // 右栏独立滚动，仍能看到声场与输出里的开关。
      final outputScroll = find
          .descendant(
            of: find.byKey(
              const ValueKey<String>('audio-effects-landscape-output-scroll'),
            ),
            matching: find.byType(Scrollable),
          )
          .first;
      final outputPosition = tester
          .state<ScrollableState>(outputScroll)
          .position;
      outputPosition.jumpTo(outputPosition.maxScrollExtent);
      await tester.pump(const Duration(milliseconds: 160));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-limiter-switch')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    for (final size in <Size>[const Size(844, 390), const Size(568, 320)]) {
      testWidgets(
        '${size.width.toInt()}x${size.height.toInt()} 窄/矮横屏自动改单列滚动且不溢出',
        (tester) async {
          final h = _Harness();
          await _pumpPage(tester, h, size: size);
          expect(
            find.byKey(const ValueKey<String>('audio-effects-page-landscape')),
            findsOneWidget,
          );
          expect(find.text('音效'), findsWidgets);
          expect(
            find.byKey(const ValueKey<String>('audio-effects-band-3')),
            findsWidgets,
          );
          for (final key in const <String>[
            'audio-effects-landscape-scroll',
            'audio-effects-landscape-left',
          ]) {
            final scroll = find
                .descendant(
                  of: find.byKey(ValueKey<String>(key)),
                  matching: find.byType(Scrollable),
                )
                .first;
            final position = tester.state<ScrollableState>(scroll).position;
            position.jumpTo(
              (position.pixels + 220).clamp(0.0, position.maxScrollExtent),
            );
            await tester.pump(const Duration(milliseconds: 160));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  group('预设折叠与导入分享', () {
    testWidgets('默认只显示前 4 个预设，可展开 12 个再收起，折叠区外选中仍在主卡显示', (tester) async {
      final h = _Harness();
      await _pumpPage(tester, h, size: const Size(390, 844));

      final toggle = find.byKey(
        const ValueKey<String>('audio-effects-presets-toggle'),
      );
      expect(toggle, findsOneWidget);
      expect(find.text('4 / 12 · 默认收起'), findsOneWidget);
      expect(find.text('展开 12'), findsOneWidget);

      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('12 / 12 · 已展开'), findsOneWidget);
      expect(find.text('收起'), findsOneWidget);
      for (final preset in kBuiltInAudioEffectPresets) {
        expect(
          find.byKey(ValueKey<String>('audio-effects-preset-${preset.id}')),
          findsOneWidget,
        );
      }

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-preset-cinema')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(h.state.activePresetId, 'cinema');
      expect(find.text('电影感'), findsWidgets);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-presets-toggle')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('4 / 12 · 默认收起'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('audio-effects-preset-cinema')),
        findsNothing,
      );
      // 折叠后当前预设不在网格里，但顶部主卡仍显示名称。
      expect(find.text('电影感'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('从我的行「导入」粘贴分享文本：校验、导入、同名覆盖与改名保留', (tester) async {
      final clipboard = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map;
              clipboard.add(args['text'] as String);
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return <String, Object?>{
                'text': clipboard.isEmpty ? '' : clipboard.last,
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final h = _Harness();
      await _pumpPage(tester, h, size: const Size(390, 844));
      final importChip = find.byKey(
        const ValueKey<String>('audio-effects-import-chip'),
      );
      await _scrollTo(tester, importChip);
      await tester.tap(importChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-import-sheet')),
        findsOneWidget,
      );

      final textField = find.byKey(
        const ValueKey<String>('audio-effects-import-text-field'),
      );
      await tester.enterText(textField, 'hello');
      await tester.pump();
      expect(find.text('不是有效的预设分享内容'), findsOneWidget);

      final shared = encodeAudioEffectPresetShare(
        name: '朋友的夜曲',
        curve: kBuiltInAudioEffectPresets[7].curve,
      );
      await tester.enterText(textField, shared);
      await tester.pump();
      expect(find.text('已识别预设'), findsOneWidget);
      final nameField = find.byKey(
        const ValueKey<String>('audio-effects-import-name-field'),
      );
      expect(tester.widget<TextField>(nameField).controller!.text, '朋友的夜曲');
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-import-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.state.customPresets.single.name, '朋友的夜曲');
      expect(h.state.activePresetId, h.state.customPresets.single.id);
      expect(
        find.byKey(const ValueKey<String>('audio-effects-import-sheet')),
        findsNothing,
      );
      expect(find.text('已导入预设「朋友的夜曲」'), findsOneWidget);

      // 同名导入提示覆盖；改个名字则保留两份。
      await _scrollTo(tester, importChip);
      await tester.tap(importChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      final newer = encodeAudioEffectPresetShare(
        name: '朋友的夜曲',
        curve: kBuiltInAudioEffectPresets[11].curve,
      );
      await tester.enterText(textField, newer);
      await tester.pump();
      expect(find.textContaining('已有同名自定义预设「朋友的夜曲」'), findsOneWidget);
      expect(find.text('覆盖导入'), findsOneWidget);
      await tester.enterText(nameField, '朋友的夜曲 2');
      await tester.pump();
      expect(find.textContaining('已有同名自定义预设'), findsNothing);
      expect(find.text('导入预设'), findsWidgets);
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-import-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        h.state.customPresets.map((p) => p.name),
        containsAll(<String>['朋友的夜曲', '朋友的夜曲 2']),
      );
      expect(
        h.state.customPresets
            .firstWhere((p) => p.name == '朋友的夜曲 2')
            .curve
            .bands,
        kBuiltInAudioEffectPresets[11].curve.bands,
      );

      // 再次同名导入并选择覆盖，保留原 id 且更新曲线。
      final originalId = h.state.customPresets
          .firstWhere((p) => p.name == '朋友的夜曲')
          .id;
      await _scrollTo(tester, importChip);
      await tester.tap(importChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(
        textField,
        encodeAudioEffectPresetShare(
          name: '朋友的夜曲',
          curve: kBuiltInAudioEffectPresets[9].curve,
        ),
      );
      await tester.pump();
      expect(find.text('覆盖导入'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-import-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final overwritten = h.state.customPresets.firstWhere(
        (p) => p.name == '朋友的夜曲',
      );
      expect(overwritten.id, originalId);
      expect(
        overwritten.curve.bands,
        kBuiltInAudioEffectPresets[9].curve.bands,
      );
      expect(find.text('已覆盖导入预设「朋友的夜曲」'), findsOneWidget);

      // 内置重名被拦截并说明原因。
      await _scrollTo(tester, importChip);
      await tester.tap(importChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(
        textField,
        encodeAudioEffectPresetShare(
          name: '流行',
          curve: kBuiltInAudioEffectPresets[1].curve,
        ),
      );
      await tester.pump();
      expect(find.text('名称与内置预设重复，换一个名字试试'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-import-confirm')),
      );
      await tester.pump();
      expect(h.state.customPresets.length, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('选择 .json 文件导入：成功读取与异常提示', (tester) async {
      var pickError = false;
      final picked = AudioEffectPresetPickedFile(
        name: 'friend-effect.json',
        text: encodeAudioEffectPresetShare(
          name: '文件预设',
          curve: kBuiltInAudioEffectPresets[8].curve,
        ),
      );
      final h = _Harness(
        overrides: [
          audioEffectsPresetFilePickerProvider.overrideWithValue(() async {
            if (pickError) {
              throw const AudioEffectPresetPickException('预设文件过大，最大 64 KB');
            }
            return picked;
          }),
        ],
      );
      await _pumpPage(tester, h, size: const Size(390, 844));
      final importChip = find.byKey(
        const ValueKey<String>('audio-effects-import-chip'),
      );
      await _scrollTo(tester, importChip);
      await tester.tap(importChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final pickButton = find.byKey(
        const ValueKey<String>('audio-effects-import-pick-file'),
      );
      await tester.tap(pickButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('已读取 friend-effect.json'), findsOneWidget);
      expect(find.text('已识别预设'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(
              find.byKey(
                const ValueKey<String>('audio-effects-import-name-field'),
              ),
            )
            .controller!
            .text,
        '文件预设',
      );

      // 选择器抛错时清掉旧文本并展示具体原因。
      pickError = true;
      await tester.tap(pickButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('预设文件过大，最大 64 KB'), findsOneWidget);
      expect(find.text('已识别预设'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('分享预设：复制分享文本、导出 .json 走系统分享、导出失败回退复制', (tester) async {
      String? copied;
      final update = _FakeUpdateBridge();
      final written = <(String, String)>[];
      final clipboard = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              final args = call.arguments as Map;
              copied = args['text'] as String;
              clipboard.add(copied!);
              return null;
            }
            if (call.method == 'Clipboard.getData') {
              return <String, Object?>{
                'text': clipboard.isEmpty ? '' : clipboard.last,
              };
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null);
      });

      final h = _Harness(
        overrides: [
          updateBridgeProvider.overrideWithValue(update),
          audioEffectsPresetFileWriterProvider.overrideWithValue((
            text,
            fileName,
          ) async {
            written.add((text, fileName));
            return '/tmp/kesong_effects_export/$fileName';
          }),
        ],
      );
      await _pumpPage(tester, h, size: const Size(390, 844));
      expect(h.controller.saveCustomPreset('通勤耳塞'), isNull);
      final id = h.state.customPresets.first.id;
      await tester.pump(const Duration(milliseconds: 200));

      // 从自定义管理卡片行内分享按钮进入分享弹层。
      final shareButton = find.byKey(
        ValueKey<String>('audio-effects-share-preset-$id'),
      );
      await _scrollTo(tester, shareButton);
      await tester.tap(shareButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-share-sheet')),
        findsOneWidget,
      );
      expect(find.text('通勤耳塞'), findsWidgets);
      expect(find.textContaining('不含账号与本机信息'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-share-copy-text')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(copied, isNotNull);
      final decoded = parseAudioEffectPresetShare(copied!);
      expect(decoded.isValid, isTrue);
      expect(decoded.draft!.name, '通勤耳塞');
      expect(find.text('已复制分享文本'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-share-export-file')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(written, hasLength(1));
      expect(written.single.$2, 'kesong-effect-通勤耳塞.json');
      expect(written.single.$1, contains(kAudioEffectPresetShareFormat));
      expect(update.shared, hasLength(1));
      expect(
        update.shared.single.$1,
        '/tmp/kesong_effects_export/kesong-effect-通勤耳塞.json',
      );
      expect(update.shared.single.$2, 'kesong-effect-通勤耳塞.json');
      expect(find.text('已导出 kesong-effect-通勤耳塞.json'), findsOneWidget);

      // 系统分享失败时回退复制文本。
      update.failShare = true;
      copied = null;
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-share-export-file')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(copied, isNotNull);
      expect(find.text('系统分享不可用，已复制分享文本'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('管理弹层提供导入入口与行内分享入口', (tester) async {
      final h = _Harness(
        overrides: [
          updateBridgeProvider.overrideWithValue(_FakeUpdateBridge()),
        ],
      );
      await _pumpPage(tester, h, size: const Size(390, 844));
      expect(h.controller.saveCustomPreset('通勤耳塞'), isNull);
      final id = h.state.customPresets.first.id;
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('管理自定义'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-manage-sheet')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('audio-effects-manage-import-entry')),
        findsOneWidget,
      );
      final manageShare = find.byKey(
        ValueKey<String>('audio-effects-manage-share-$id'),
      );
      expect(manageShare, findsOneWidget);
      await tester.tap(manageShare);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-share-sheet')),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.text('管理自定义'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(
        find.byKey(const ValueKey<String>('audio-effects-manage-import-entry')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-import-sheet')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('320dp 窄屏导入与分享弹层不溢出', (tester) async {
      final h = _Harness(
        overrides: [
          updateBridgeProvider.overrideWithValue(_FakeUpdateBridge()),
        ],
      );
      await h.ready();
      expect(h.controller.saveCustomPreset('十二个字的超长预设名字呀'), isNull);
      final id = h.state.customPresets.first.id;
      await _pumpPage(tester, h, size: const Size(320, 640));

      final importChip = find.byKey(
        const ValueKey<String>('audio-effects-import-chip'),
      );
      await _scrollTo(tester, importChip);
      await tester.tap(importChip);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      await tester.enterText(
        find.byKey(const ValueKey<String>('audio-effects-import-text-field')),
        encodeAudioEffectPresetShare(
          name: '窄屏导入预设',
          curve: kBuiltInAudioEffectPresets[9].curve,
        ),
      );
      await tester.pump();
      expect(find.text('已识别预设'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final shareButton = find.byKey(
        ValueKey<String>('audio-effects-share-preset-$id'),
      );
      await _scrollTo(tester, shareButton);
      await tester.tap(shareButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-share-sheet')),
        findsOneWidget,
      );
      expect(find.text('十二个字的超长预设名字呀'), findsWidgets);
      expect(tester.takeException(), isNull);
    });

    testWidgets('568x320 窄横屏左栏默认收起且展开 12 个预设不溢出', (tester) async {
      final h = _Harness();
      await _pumpPage(tester, h, size: const Size(568, 320));
      expect(
        find.byKey(const ValueKey<String>('audio-effects-preset-rock')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('audio-effects-preset-cinema')),
        findsNothing,
      );
      final toggle = find.byKey(
        const ValueKey<String>('audio-effects-presets-toggle'),
      );
      await tester.tap(toggle);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('收起'), findsOneWidget);
      for (final preset in kBuiltInAudioEffectPresets) {
        expect(
          find.byKey(ValueKey<String>('audio-effects-preset-${preset.id}')),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
    });
  });
}
