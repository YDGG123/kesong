import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/audio_effects/audio_effect_autoeq.dart';
import 'package:kesong/features/audio_effects/audio_effect_models.dart';
import 'package:kesong/features/audio_effects/audio_effect_plugin_data.dart';
import 'package:kesong/features/audio_effects/audio_effects_autoeq_sheets.dart';
import 'package:kesong/features/audio_effects/audio_effects_autoeq_widgets.dart';
import 'package:kesong/features/audio_effects/audio_effects_bridge.dart';
import 'package:kesong/features/audio_effects/audio_effects_controller.dart';
import 'package:kesong/features/audio_effects/audio_effects_page.dart';
import 'package:kesong/features/audio_effects/audio_effects_sheets.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';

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

class _FakePluginManager extends PluginManagerNotifier {
  _FakePluginManager(this.initial);

  final PluginManagerState initial;

  @override
  PluginManagerState build() => initial;

  void emit(PluginManagerState next) {
    state = next;
  }
}

AudioEffectHeadphoneCorrection _builtIn(
  String id,
  String name, {
  double preampDb = -4.0,
}) {
  return AudioEffectHeadphoneCorrection(
    id: id,
    name: name,
    brand: name.split(' ').first,
    type: AudioEffectHeadphoneType.overEar,
    source: AudioEffectCorrectionSource.builtIn,
    preampDb: preampDb,
    filters: const <AudioEffectAutoEqFilter>[
      AudioEffectAutoEqFilter(
        type: AudioEffectFilterType.lowShelf,
        fcHz: 105,
        gainDb: 3.2,
        q: 0.71,
      ),
      AudioEffectAutoEqFilter(
        type: AudioEffectFilterType.peak,
        fcHz: 1800,
        gainDb: -2.0,
        q: 1.4,
      ),
      AudioEffectAutoEqFilter(
        type: AudioEffectFilterType.highShelf,
        fcHz: 10000,
        gainDb: -1.5,
        q: 0.71,
      ),
    ],
  );
}

AudioEffectPluginData _pluginData() {
  return AudioEffectPluginData(
    pluginId: 'autoeq-ext',
    pluginName: 'AutoEq 扩展包',
    pluginVersion: '1.2.0',
    packs: const <AudioEffectPluginPresetPack>[
      AudioEffectPluginPresetPack(
        id: 'plugin:autoeq-ext:pack:0',
        name: '工作室包',
        presets: <AudioEffectPluginPreset>[
          AudioEffectPluginPreset(
            id: 'plugin:autoeq-ext:preset:0:0',
            name: '深夜人声',
            curve: AudioEffectCurve(
              bands: <double>[1, 1, 2, 2, 0, -1, -1, 0, 0, 0],
              bassDb: 1.0,
              trebleDb: -1.0,
            ),
          ),
        ],
      ),
    ],
    corrections: const <AudioEffectHeadphoneCorrection>[
      AudioEffectHeadphoneCorrection(
        id: 'plugin:autoeq-ext:hifiman-edition-xs',
        name: 'HiFiMAN Edition XS',
        brand: 'HiFiMAN',
        type: AudioEffectHeadphoneType.overEar,
        source: AudioEffectCorrectionSource.plugin,
        preampDb: -6.7,
        pluginId: 'autoeq-ext',
        pluginName: 'AutoEq 扩展包',
        pluginVersion: '1.2.0',
        filters: <AudioEffectAutoEqFilter>[
          AudioEffectAutoEqFilter(
            type: AudioEffectFilterType.peak,
            fcHz: 1800,
            gainDb: -2.0,
            q: 1.4,
          ),
        ],
      ),
    ],
  );
}

class _Harness {
  _Harness({
    bool withPluginData = true,
    bool masterEnabled = true,
    AudioEffectPresetPickedFile? pickerResult,
  }) : store = MemoryKeyValueStore(),
       bridge = _FakeBridge() {
    pluginManager = _FakePluginManager(
      PluginManagerState(
        bootstrapped: true,
        effectsData: withPluginData
            ? <String, AudioEffectPluginData>{'autoeq-ext': _pluginData()}
            : const <String, AudioEffectPluginData>{},
      ),
    );
    container = ProviderContainer(
      overrides: <Override>[
        keyValueStoreProvider.overrideWithValue(store),
        audioEffectsBridgeProvider.overrideWithValue(bridge),
        initialAppSettingsProvider.overrideWithValue(
          AppSettings(audioEffectsEnabled: masterEnabled),
        ),
        audioEffectBuiltInAutoEqLoaderProvider.overrideWithValue(
          () async => <AudioEffectHeadphoneCorrection>[
            _builtIn('builtin:sony', 'Sony WH-1000XM5'),
            _builtIn('builtin:hd600', 'Sennheiser HD 600', preampDb: -3.5),
          ],
        ),
        pluginManagerProvider.overrideWith(() => pluginManager),
        audioEffectsAutoEqFilePickerProvider.overrideWithValue(
          () async => pickerResult,
        ),
      ],
    );
  }

  final MemoryKeyValueStore store;
  final _FakeBridge bridge;
  late final _FakePluginManager pluginManager;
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
  Size size = const Size(390, 844),
}) async {
  _setSize(tester, size);
  await h.ready();
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: h.container,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: kesongLightTheme,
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
  position.jumpTo(0);
  await tester.pump(const Duration(milliseconds: 80));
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

Future<void> _settleSheet(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pump(const Duration(milliseconds: 250));
}

const String _sampleParametricEq = '''
Preamp: -6.2 dB
Filter 1: ON LSC Fc 105 Hz Gain 4.0 dB Q 0.71
Filter 2: ON PK Fc 1800 Hz Gain -2.5 dB Q 1.41
Filter 3: ON HSC Fc 10000 Hz Gain -1.5 dB Q 0.71
''';

const String _sampleShareJson = '''
{
  "format": "kesong.audioEffects.headphoneCorrection",
  "version": 1,
  "name": "文件导入耳机",
  "brand": "TestAudio",
  "type": "in-ear",
  "preampDb": -5.0,
  "filters": [
    {"type": "PK", "fcHz": 3000, "gainDb": 3.0, "q": 1.2}
  ]
}
''';

void main() {
  testWidgets('竖屏：耳机校正卡片、选择弹层搜索筛选、即时应用、开关与详情', (tester) async {
    final h = _Harness();
    await _pumpPage(tester, h);
    final selectCard = find.byKey(
      const ValueKey<String>('audio-effects-autoeq-select'),
    );
    await _scrollTo(tester, selectCard);
    expect(find.text('耳机校正'), findsOneWidget);
    expect(find.text('未选择 · 按耳机型号自动补偿频响'), findsOneWidget);

    await tester.tap(selectCard);
    await _settleSheet(tester);
    expect(find.text('按耳机型号补偿频响 · AutoEq'), findsOneWidget);
    expect(find.text('内置精选'), findsOneWidget);
    expect(find.text('来自「AutoEq 扩展包」'), findsOneWidget);
    expect(find.text('1.2.0 · 1 款耳机校正'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('autoeq-import-entry')),
      findsOneWidget,
    );

    // 搜索过滤：只保留 Sony，插件分组消失。
    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-picker-search')),
      'sony',
    );
    await tester.pump();
    expect(find.text('Sony WH-1000XM5'), findsOneWidget);
    expect(find.text('HiFiMAN Edition XS'), findsNothing);
    expect(find.text('来自「AutoEq 扩展包」'), findsNothing);

    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-picker-search')),
      '',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('autoeq-filter-plugin')),
    );
    await tester.pump();
    expect(find.text('内置精选'), findsNothing);
    expect(find.text('HiFiMAN Edition XS'), findsOneWidget);
    expect(find.textContaining('来自「AutoEq 扩展包'), findsWidgets);

    await tester.tap(
      find.byKey(
        const ValueKey<String>(
          'autoeq-row-plugin:autoeq-ext:hifiman-edition-xs',
        ),
      ),
    );
    await _settleSheet(tester);
    expect(h.state.selectedAutoEqId, 'plugin:autoeq-ext:hifiman-edition-xs');
    expect(h.state.autoEqEnabled, isTrue);
    expect(find.text('HiFiMAN Edition XS'), findsOneWidget);
    expect(find.text('插件'), findsOneWidget);
    expect(find.text('已开启 · AutoEq 频响补偿'), findsOneWidget);

    // 卡片内开关只切换校正状态。
    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-switch')),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(h.state.autoEqEnabled, isFalse);
    expect(find.text('已关闭 · AutoEq 频响补偿'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-switch')),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(h.state.autoEqEnabled, isTrue);

    // 打开详情：参数只读展示、详情内开关与关闭。
    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-open-detail')),
    );
    await _settleSheet(tester);
    expect(find.text('校正已开启'), findsOneWidget);
    expect(find.text('ParametricEQ 参数'), findsOneWidget);
    expect(find.text('前级'), findsOneWidget);
    expect(find.text('PK'), findsOneWidget);
    expect(find.textContaining('-6.7 dB'), findsWidgets);
    expect(find.textContaining('1800 Hz'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('autoeq-detail-switch')),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(h.state.autoEqEnabled, isFalse);
    expect(find.text('校正已关闭'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-detail-close')));
    await _settleSheet(tester);
    expect(find.text('校正已开启'), findsNothing);
  });

  testWidgets('竖屏：音效总开关关闭时耳机校正提示未生效并视觉降档，打开总开关后恢复', (tester) async {
    final h = _Harness(masterEnabled: false);
    await _pumpPage(tester, h);
    h.controller.selectAutoEq('builtin:sony');
    await tester.pump();
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('audio-effects-autoeq-open-detail')),
    );
    expect(find.text('总开关关闭 · 校正未生效'), findsOneWidget);
    expect(find.text('已开启 · AutoEq 频响补偿'), findsNothing);
    final inactiveBars = tester.widget<AutoEqSparkBars>(
      find.byType(AutoEqSparkBars),
    );
    expect(inactiveBars.active, isFalse);

    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-open-detail')),
    );
    await _settleSheet(tester);
    expect(find.text('总开关关闭，校正未生效'), findsOneWidget);
    expect(find.text('打开音效总开关后生效'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-detail-close')));
    await _settleSheet(tester);

    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('audio-effects-master-switch')),
    );
    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-master-switch')),
    );
    await tester.pump(const Duration(milliseconds: 150));
    expect(h.state.enabled, isTrue);
    await _scrollTo(
      tester,
      find.byKey(const ValueKey<String>('audio-effects-autoeq-open-detail')),
    );
    expect(find.text('已开启 · AutoEq 频响补偿'), findsOneWidget);
    final activeBars = tester.widget<AutoEqSparkBars>(
      find.byType(AutoEqSparkBars),
    );
    expect(activeBars.active, isTrue);

    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-open-detail')),
    );
    await _settleSheet(tester);
    expect(find.text('校正已开启'), findsOneWidget);
    expect(find.text('总开关关闭，校正未生效'), findsNothing);
  });

  testWidgets('竖屏：粘贴导入校验、重名覆盖提示与文件导入即时应用', (tester) async {
    final h = _Harness(
      withPluginData: false,
      pickerResult: const AudioEffectPresetPickedFile(
        name: 'file.json',
        text: _sampleShareJson,
      ),
    );
    await _pumpPage(tester, h);
    final selectCard = find.byKey(
      const ValueKey<String>('audio-effects-autoeq-select'),
    );
    await _scrollTo(tester, selectCard);
    await tester.tap(selectCard);
    await _settleSheet(tester);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-import-entry')));
    await _settleSheet(tester);
    expect(find.text('粘贴 ParametricEQ.txt 或选择 .json 文件'), findsOneWidget);

    // 非法 GraphicEQ：展示中文原因，提交按钮不可用。
    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-import-text-field')),
      'Preamp: -2 dB\nGraphicEQ: 20 0; 100 1; 1000 0',
    );
    await tester.pump();
    expect(find.textContaining('GraphicEQ'), findsWidgets);
    expect(
      find.byKey(const ValueKey<String>('autoeq-import-name-field')),
      findsNothing,
    );

    // 粘贴合法文本：预览统计、填写名称、同名覆盖提示。
    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-import-text-field')),
      _sampleParametricEq,
    );
    await tester.pump();
    expect(find.textContaining('已识别 3 段滤波'), findsOneWidget);
    expect(find.textContaining('LSC ×1 · PK ×1 · HSC ×1'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('autoeq-import-name-field')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-import-name-field')),
      'Sony WH-1000XM5',
    );
    await tester.pump();
    expect(find.text('已有同名的内置耳机校正，请换一个名称'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-import-name-field')),
      '我的导入耳机',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('autoeq-import-submit')),
    );
    await _settleSheet(tester);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(h.state.importedAutoEq.length, 1);
    expect(h.state.selectedAutoEq?.name, '我的导入耳机');
    expect(find.text('我的导入耳机'), findsWidgets);
    expect(find.text('导入'), findsWidgets);
    expect(find.text('已导入并启用「我的导入耳机」'), findsOneWidget);

    // 文件导入：从详情「更换耳机」回到选择弹层再进入导入，读取 .json 自动带出名称，直接应用。
    final openDetail = find.byKey(
      const ValueKey<String>('audio-effects-autoeq-open-detail'),
    );
    await _scrollTo(tester, openDetail);
    await tester.tap(openDetail);
    await _settleSheet(tester);
    await tester.tap(
      find.byKey(const ValueKey<String>('autoeq-detail-replace')),
    );
    await _settleSheet(tester);
    expect(find.text('按耳机型号补偿频响 · AutoEq'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-import-entry')));
    await _settleSheet(tester);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-import-file')));
    await _settleSheet(tester);
    expect(find.textContaining('文件导入耳机'), findsWidgets);
    await tester.tap(
      find.byKey(const ValueKey<String>('autoeq-import-submit')),
    );
    await _settleSheet(tester);
    await tester.pump(const Duration(milliseconds: 500));
    expect(h.state.importedAutoEq.length, 2);
    expect(h.state.selectedAutoEq?.name, '文件导入耳机');
    expect(find.text('文件导入耳机'), findsWidgets);
  });

  testWidgets('竖屏：剪贴板粘贴导入同步文本并可提交', (tester) async {
    final h = _Harness(withPluginData: false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.getData') {
            return <String, Object?>{'text': _sampleParametricEq};
          }
          if (call.method == 'Clipboard.setData') return null;
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await _pumpPage(tester, h);
    final selectCard = find.byKey(
      const ValueKey<String>('audio-effects-autoeq-select'),
    );
    await _scrollTo(tester, selectCard);
    await tester.tap(selectCard);
    await _settleSheet(tester);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-import-entry')));
    await _settleSheet(tester);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-import-paste')));
    await _settleSheet(tester);
    final textField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('autoeq-import-text-field')),
    );
    expect(textField.controller?.text, _sampleParametricEq);
    expect(find.textContaining('已识别 3 段滤波'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey<String>('autoeq-import-name-field')),
      '粘贴导入耳机',
    );
    await tester.pump();
    await tester.tap(
      find.byKey(const ValueKey<String>('autoeq-import-submit')),
    );
    await _settleSheet(tester);
    await tester.pump(const Duration(milliseconds: 400));
    expect(h.state.importedAutoEq.single.name, '粘贴导入耳机');
    expect(h.state.selectedAutoEq?.name, '粘贴导入耳机');
  });

  testWidgets('竖屏：详情弹层可删除导入并回退，插件预设包弹层可应用与停用回退提示', (tester) async {
    final h = _Harness();
    await _pumpPage(tester, h);
    // 先选内置作为删除导入后的回退目标。
    expect(h.controller.selectAutoEq('builtin:sony'), isTrue);
    expect(
      h.controller.importAutoEq(rawText: _sampleParametricEq, rawName: '临时导入'),
      isNull,
    );
    await tester.pump();
    final detailButton = find.byKey(
      const ValueKey<String>('audio-effects-autoeq-open-detail'),
    );
    await _scrollTo(tester, detailButton);
    await tester.tap(detailButton);
    await _settleSheet(tester);
    final deleteButton = find.byKey(
      const ValueKey<String>('autoeq-delete-import'),
    );
    await tester.ensureVisible(deleteButton);
    await tester.pump();
    await tester.tap(deleteButton);
    await _settleSheet(tester);
    expect(find.text('删除导入的耳机校正？'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await _settleSheet(tester);
    expect(h.state.importedAutoEq, isEmpty);
    expect(h.state.selectedAutoEqId, 'builtin:sony');
    expect(find.text('Sony WH-1000XM5'), findsOneWidget);
    expect(find.textContaining('已回退到「Sony WH-1000XM5」'), findsOneWidget);

    // 插件预设包入口：仅当插件提供预设时显示。
    final packsChip = find.byKey(
      const ValueKey<String>('audio-effects-plugin-packs-chip'),
    );
    await _scrollTo(tester, packsChip);
    await tester.tap(packsChip);
    await _settleSheet(tester);
    expect(find.text('插件预设'), findsOneWidget);
    expect(find.text('来自已启用的音效数据插件 · 只读提供'), findsOneWidget);
    expect(find.text('工作室包'), findsOneWidget);
    expect(find.textContaining('来自「AutoEq 扩展包」1.2.0 · 1 个预设'), findsOneWidget);
    final chip = find.byKey(
      const ValueKey<String>('plugin-preset-plugin:autoeq-ext:preset:0:0'),
    );
    expect(chip, findsOneWidget);
    await tester.tap(chip);
    await tester.pump(const Duration(milliseconds: 150));
    expect(h.state.activePluginPresetId, 'plugin:autoeq-ext:preset:0:0');
    expect(h.state.curve.bassDb, 1.0);
    await tester.tap(
      find.byKey(const ValueKey<String>('plugin-presets-close')),
    );
    await _settleSheet(tester);
    // 主视觉显示插件预设名。
    await _scrollTo(tester, find.textContaining('插件预设 · '));
    expect(find.text('深夜人声'), findsWidgets);
    expect(find.textContaining('插件预设 · '), findsOneWidget);

    // 插件停用后自动回退并轻提示。
    h.pluginManager.emit(const PluginManagerState(bootstrapped: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(h.state.activePluginPresetId, isNull);
    expect(find.textContaining('所选插件预设已停用，已切回「原声」'), findsOneWidget);
    // 没有预设包时入口隐藏。
    expect(
      find.byKey(const ValueKey<String>('audio-effects-plugin-packs-chip')),
      findsNothing,
    );
  });

  testWidgets('横屏：紧凑耳机校正行显示型号与参数，可打开详情且不溢出', (tester) async {
    final h = _Harness();
    await _pumpPage(tester, h, size: const Size(926, 428));
    await _scrollToCompact(tester);
    final compact = find.byKey(
      const ValueKey<String>('audio-effects-autoeq-compact'),
    );
    expect(compact, findsOneWidget);
    expect(find.text('未选择 · 按耳机型号自动补偿频响'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-compact-change')),
    );
    await _settleSheet(tester);
    expect(find.text('内置精选'), findsOneWidget);
    final sonyRow = find.byKey(
      const ValueKey<String>('autoeq-row-builtin:sony'),
    );
    await tester.ensureVisible(sonyRow);
    await tester.pump(const Duration(milliseconds: 120));
    await tester.tap(sonyRow);
    await _settleSheet(tester);
    expect(h.state.selectedAutoEqId, 'builtin:sony');
    expect(
      find.textContaining('已开启 · Sony WH-1000XM5 · 3 段 · 预衰减 -4 dB'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);

    await tester.tap(compact);
    await _settleSheet(tester);
    expect(find.text('校正已开启'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey<String>('autoeq-detail-close')));
    await _settleSheet(tester);
  });

  testWidgets('横屏：音效总开关关闭时紧凑行提示未生效且不显示响应柱', (tester) async {
    final h = _Harness(masterEnabled: false);
    await _pumpPage(tester, h, size: const Size(926, 428));
    h.controller.selectAutoEq('builtin:sony');
    await tester.pump();
    await _scrollToCompact(tester);
    expect(find.textContaining('Sony WH-1000XM5 · 总开关关闭未生效'), findsOneWidget);
    expect(find.byType(AutoEqSparkBars), findsNothing);
    await tester.tap(
      find.byKey(const ValueKey<String>('audio-effects-autoeq-compact')),
    );
    await _settleSheet(tester);
    expect(find.text('总开关关闭，校正未生效'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('AutoEq 数字格式化保留整数末尾 0 并去掉多余小数位', () {
    expect(formatAutoEqNumber(1800, maxDecimals: 0), '1800');
    expect(formatAutoEqNumber(10000, maxDecimals: 0), '10000');
    expect(formatAutoEqNumber(105, maxDecimals: 0), '105');
    expect(formatAutoEqNumber(20, maxDecimals: 0), '20');
    expect(formatAutoEqNumber(-4.0, maxDecimals: 1), '-4');
    expect(formatAutoEqNumber(-6.7, maxDecimals: 1), '-6.7');
    expect(formatAutoEqNumber(1.40, maxDecimals: 2), '1.4');
    expect(formatAutoEqNumber(-0.0, maxDecimals: 1), '0');
  });
}

Future<void> _scrollToCompact(WidgetTester tester) async {
  final compact = find.byKey(
    const ValueKey<String>('audio-effects-autoeq-compact'),
  );
  if (compact.evaluate().isNotEmpty) {
    await tester.ensureVisible(compact);
    await tester.pump(const Duration(milliseconds: 120));
    return;
  }
  final scrollable = find
      .descendant(
        of: find.byKey(const ValueKey<String>('audio-effects-landscape-left')),
        matching: find.byType(Scrollable),
      )
      .first;
  final position = tester.state<ScrollableState>(scrollable).position;
  for (var i = 0; i < 20 && compact.evaluate().isEmpty; i += 1) {
    final next = (position.pixels + 220).clamp(0.0, position.maxScrollExtent);
    if ((next - position.pixels).abs() < 0.5) break;
    position.jumpTo(next);
    await tester.pump(const Duration(milliseconds: 120));
  }
  if (compact.evaluate().isNotEmpty) {
    await tester.ensureVisible(compact);
    await tester.pump(const Duration(milliseconds: 120));
  }
}
