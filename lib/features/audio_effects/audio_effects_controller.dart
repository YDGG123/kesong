import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/state/app_settings.dart';
import '../../core/storage/key_value_store.dart';
import '../plugins/manager/plugin_manager.dart';
import 'audio_effect_autoeq.dart';
import 'audio_effect_autoeq_builtin.dart';
import 'audio_effect_models.dart';
import 'audio_effect_plugin_data.dart';
import 'audio_effect_presets.dart';
import 'audio_effects_bridge.dart';

const String kAudioEffectsCustomPresetsKey = 'kesong.audioEffects.custom.v1';
const String kAudioEffectsDraftKey = 'kesong.audioEffects.draft.v1';
const String kAudioEffectsAutoEqKey = 'kesong.audioEffects.autoeq.v1';
const String kAudioEffectsFlatPresetId = 'flat';
const int kAudioEffectsAutoEqStateVersion = 1;

/// 内置 AutoEq 数据加载器；测试可覆盖为离线夹具。
final audioEffectBuiltInAutoEqLoaderProvider =
    Provider<Future<List<AudioEffectHeadphoneCorrection>> Function()>(
      (ref) => loadBuiltInAudioEffectAutoEqCorrections,
    );

const Object _kUnset = Object();

/// 音效页面状态。
class AudioEffectsState {
  const AudioEffectsState({
    required this.enabled,
    required this.activePresetId,
    required this.curve,
    this.activePluginPresetId,
    this.customPresets = const <AudioEffectPreset>[],
    this.builtInAutoEq = const <AudioEffectHeadphoneCorrection>[],
    this.importedAutoEq = const <AudioEffectHeadphoneCorrection>[],
    this.pluginData = const <String, AudioEffectPluginData>{},
    this.autoEqEnabled = false,
    this.selectedAutoEqId,
    this.lastBuiltInAutoEqId,
    this.autoEqNotice,
    this.autoEqNoticeSeq = 0,
    this.loaded = false,
    this.nativeApplied = false,
    this.nativeAttached = false,
    this.revision = 0,
  });

  final bool enabled;
  final String activePresetId;
  final AudioEffectCurve curve;

  /// 当前选中的插件预设 id（只读插件数据，不占自定义 20 个名额）。
  final String? activePluginPresetId;
  final List<AudioEffectPreset> customPresets;

  /// 内置 24 款 AutoEq 耳机校正。
  final List<AudioEffectHeadphoneCorrection> builtInAutoEq;

  /// 本机导入的耳机校正。
  final List<AudioEffectHeadphoneCorrection> importedAutoEq;

  /// 已启用音效数据插件提供的只读数据（按插件 id）。
  final Map<String, AudioEffectPluginData> pluginData;

  final bool autoEqEnabled;
  final String? selectedAutoEqId;

  /// 最近一次选中的内置耳机校正，用于插件停用后的回退。
  final String? lastBuiltInAutoEqId;
  final String? autoEqNotice;
  final int autoEqNoticeSeq;

  final bool loaded;
  final bool nativeApplied;
  final bool nativeAttached;
  final int revision;

  List<AudioEffectPreset> get allPresets => <AudioEffectPreset>[
    ...kBuiltInAudioEffectPresets,
    ...customPresets,
  ];

  AudioEffectPreset? get activePreset {
    for (final preset in allPresets) {
      if (preset.id == activePresetId) return preset;
    }
    return null;
  }

  List<AudioEffectPluginPreset> get pluginPresets {
    final result = <AudioEffectPluginPreset>[];
    for (final data in pluginData.values) {
      for (final pack in data.packs) {
        result.addAll(pack.presets);
      }
    }
    return List<AudioEffectPluginPreset>.unmodifiable(result);
  }

  AudioEffectPluginPreset? pluginPresetById(String id) {
    for (final preset in pluginPresets) {
      if (preset.id == id) return preset;
    }
    return null;
  }

  AudioEffectPreset? get activePluginPreset {
    final id = activePluginPresetId;
    if (id == null) return null;
    for (final preset in pluginPresets) {
      if (preset.id == id) {
        return AudioEffectPreset(
          id: preset.id,
          name: preset.name,
          curve: preset.curve,
        );
      }
    }
    return null;
  }

  bool get hasPluginPresets => pluginData.values.any((data) => data.hasPresets);

  List<AudioEffectHeadphoneCorrection> get pluginAutoEq {
    final result = <AudioEffectHeadphoneCorrection>[];
    for (final data in pluginData.values) {
      result.addAll(data.corrections);
    }
    return result;
  }

  List<AudioEffectHeadphoneCorrection> get allAutoEqCorrections =>
      <AudioEffectHeadphoneCorrection>[
        ...builtInAutoEq,
        ...pluginAutoEq,
        ...importedAutoEq,
      ];

  AudioEffectHeadphoneCorrection? autoEqById(String? id) {
    if (id == null) return null;
    for (final correction in allAutoEqCorrections) {
      if (correction.id == id) return correction;
    }
    return null;
  }

  AudioEffectHeadphoneCorrection? get selectedAutoEq =>
      autoEqById(selectedAutoEqId);

  /// 当前曲线是否已经偏离选中的命名预设（含插件只读预设）。
  bool get dirty {
    final pluginPreset = activePluginPreset;
    if (pluginPreset != null) return !curve.sameAs(pluginPreset.curve);
    final preset = activePreset;
    return preset == null || !curve.sameAs(preset.curve);
  }

  AudioEffectsState copyWith({
    bool? enabled,
    String? activePresetId,
    AudioEffectCurve? curve,
    Object? activePluginPresetId = _kUnset,
    List<AudioEffectPreset>? customPresets,
    List<AudioEffectHeadphoneCorrection>? builtInAutoEq,
    List<AudioEffectHeadphoneCorrection>? importedAutoEq,
    Map<String, AudioEffectPluginData>? pluginData,
    bool? autoEqEnabled,
    Object? selectedAutoEqId = _kUnset,
    Object? lastBuiltInAutoEqId = _kUnset,
    Object? autoEqNotice = _kUnset,
    int? autoEqNoticeSeq,
    bool? loaded,
    bool? nativeApplied,
    bool? nativeAttached,
    int? revision,
  }) {
    return AudioEffectsState(
      enabled: enabled ?? this.enabled,
      activePresetId: activePresetId ?? this.activePresetId,
      curve: curve ?? this.curve,
      activePluginPresetId: identical(activePluginPresetId, _kUnset)
          ? this.activePluginPresetId
          : activePluginPresetId as String?,
      customPresets: customPresets ?? this.customPresets,
      builtInAutoEq: builtInAutoEq ?? this.builtInAutoEq,
      importedAutoEq: importedAutoEq ?? this.importedAutoEq,
      pluginData: pluginData ?? this.pluginData,
      autoEqEnabled: autoEqEnabled ?? this.autoEqEnabled,
      selectedAutoEqId: identical(selectedAutoEqId, _kUnset)
          ? this.selectedAutoEqId
          : selectedAutoEqId as String?,
      lastBuiltInAutoEqId: identical(lastBuiltInAutoEqId, _kUnset)
          ? this.lastBuiltInAutoEqId
          : lastBuiltInAutoEqId as String?,
      autoEqNotice: identical(autoEqNotice, _kUnset)
          ? this.autoEqNotice
          : autoEqNotice as String?,
      autoEqNoticeSeq: autoEqNoticeSeq ?? this.autoEqNoticeSeq,
      loaded: loaded ?? this.loaded,
      nativeApplied: nativeApplied ?? this.nativeApplied,
      nativeAttached: nativeAttached ?? this.nativeAttached,
      revision: revision ?? this.revision,
    );
  }
}

final audioEffectsControllerProvider =
    NotifierProvider<AudioEffectsController, AudioEffectsState>(
      AudioEffectsController.new,
    );

/// 音效控制器：管理草稿曲线、内置/自定义/插件预设、耳机校正、持久化和原生同步。
class AudioEffectsController extends Notifier<AudioEffectsState> {
  late final Completer<void> _readyCompleter;
  Future<void>? _saveLoopFuture;
  bool _draftDirty = false;
  bool _customDirty = false;
  bool _autoEqDirty = false;
  bool _hydrated = false;
  bool _disposed = false;
  bool _pluginBootstrapped = false;
  int _revisionCounter = 0;
  int _pushSequence = 0;

  @override
  AudioEffectsState build() {
    _readyCompleter = Completer<void>();
    ref.onDispose(() {
      _disposed = true;
      if (!_readyCompleter.isCompleted) _readyCompleter.complete();
    });
    _revisionCounter = DateTime.now().millisecondsSinceEpoch & 0x3fffffff;
    if (_revisionCounter <= 0) _revisionCounter = 1;
    final settings = ref.read(appSettingsProvider);
    final seedPreset =
        findBuiltInAudioEffectPreset(settings.audioEffectPresetId) ??
        kBuiltInAudioEffectPresets.first;
    final pluginState = ref.read(pluginManagerProvider);
    _pluginBootstrapped = pluginState.bootstrapped;
    final initial = AudioEffectsState(
      enabled: settings.audioEffectsEnabled,
      activePresetId: seedPreset.id,
      curve: seedPreset.curve,
      pluginData: pluginState.effectsData,
    );
    ref.listen<PluginManagerState>(pluginManagerProvider, (previous, next) {
      _applyPluginSnapshot(next.effectsData, bootstrapped: next.bootstrapped);
    });
    unawaited(_hydrate());
    return initial;
  }

  /// 首帧异步读取自定义预设、草稿与耳机校正完成后完成；测试/启动流程可等待它。
  Future<void> get ready => _readyCompleter.future;

  Future<void> _hydrate() async {
    if (_hydrated) return;
    _hydrated = true;
    if (_disposed) return;
    final store = ref.read(keyValueStoreProvider);
    final settings = ref.read(appSettingsProvider);

    var custom = <AudioEffectPreset>[];
    try {
      final raw = await store.getString(kAudioEffectsCustomPresetsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        final entries = decoded is List
            ? decoded
            : (decoded is Map && decoded['presets'] is List
                  ? decoded['presets'] as List
                  : const <Object?>[]);
        final ids = <String>{};
        final names = <String>{};
        for (final entry in entries) {
          final preset = AudioEffectPreset.tryParseCustom(entry);
          if (preset == null) continue;
          if (ids.contains(preset.id) || names.contains(preset.name)) continue;
          if (custom.length >= kAudioEffectMaxCustomPresets) break;
          ids.add(preset.id);
          names.add(preset.name);
          custom.add(preset);
        }
      }
    } on Object {
      custom = <AudioEffectPreset>[];
    }
    if (_disposed) return;

    AudioEffectCurve? draftCurve;
    String? draftPresetId;
    String? draftPluginPresetId;
    try {
      final raw = await store.getString(kAudioEffectsDraftKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          draftCurve = AudioEffectCurve.tryParse(decoded['curve']);
          final rawPresetId = decoded['presetId'];
          if (rawPresetId is String) draftPresetId = rawPresetId;
          final rawPluginPresetId = decoded['pluginPresetId'];
          if (rawPluginPresetId is String && rawPluginPresetId.isNotEmpty) {
            draftPluginPresetId = rawPluginPresetId;
          }
        }
      }
    } on Object {
      draftCurve = null;
      draftPresetId = null;
      draftPluginPresetId = null;
    }

    var builtInAutoEq = <AudioEffectHeadphoneCorrection>[];
    try {
      builtInAutoEq = await ref.read(audioEffectBuiltInAutoEqLoaderProvider)();
    } on Object {
      builtInAutoEq = const <AudioEffectHeadphoneCorrection>[];
    }
    if (_disposed) return;

    var importedAutoEq = <AudioEffectHeadphoneCorrection>[];
    var storedAutoEqEnabled = false;
    String? storedAutoEqSelectedId;
    String? storedLastBuiltInId;
    try {
      final raw = await store.getString(kAudioEffectsAutoEqKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          storedAutoEqEnabled = decoded['enabled'] == true;
          final rawSelected = decoded['selectedId'];
          if (rawSelected is String && rawSelected.trim().isNotEmpty) {
            storedAutoEqSelectedId = rawSelected.trim();
          }
          final rawLastBuiltIn = decoded['lastBuiltInId'];
          if (rawLastBuiltIn is String && rawLastBuiltIn.trim().isNotEmpty) {
            storedLastBuiltInId = rawLastBuiltIn.trim();
          }
          final rawImported = decoded['imported'];
          if (rawImported is List) {
            final seenIds = <String>{};
            for (final entry in rawImported) {
              final parsed = _parseImportedAutoEq(entry);
              if (parsed == null) continue;
              if (!seenIds.add(parsed.id)) continue;
              importedAutoEq.add(parsed);
            }
          }
        }
      }
    } on Object {
      importedAutoEq = <AudioEffectHeadphoneCorrection>[];
    }

    final all = <AudioEffectPreset>[...kBuiltInAudioEffectPresets, ...custom];
    AudioEffectPreset? selected;
    for (final preset in all) {
      if (preset.id == settings.audioEffectPresetId) {
        selected = preset;
        break;
      }
    }
    if (selected == null && draftPresetId != null) {
      for (final preset in all) {
        if (preset.id == draftPresetId) {
          selected = preset;
          break;
        }
      }
    }
    selected ??= kBuiltInAudioEffectPresets.first;
    final activeId = selected.id;
    var curve = draftCurve ?? selected.curve;
    if (_disposed) return;

    final pluginState = ref.read(pluginManagerProvider);
    _pluginBootstrapped = pluginState.bootstrapped;
    final pluginData = pluginState.effectsData;
    String? notice;
    if (draftPluginPresetId != null && _pluginBootstrapped) {
      var found = false;
      for (final data in pluginData.values) {
        for (final pack in data.packs) {
          for (final preset in pack.presets) {
            if (preset.id == draftPluginPresetId) {
              found = true;
              break;
            }
          }
          if (found) break;
        }
        if (found) break;
      }
      if (!found) {
        draftPluginPresetId = null;
        curve = selected.curve.normalized();
        notice = '所选插件预设已停用，已切回「${selected.name}」';
      }
    }

    final builtInIds = <String>{for (final item in builtInAutoEq) item.id};
    if (storedLastBuiltInId != null &&
        !builtInIds.contains(storedLastBuiltInId)) {
      storedLastBuiltInId = null;
    }
    String? selectedAutoEqId = storedAutoEqSelectedId;
    var autoEqEnabled = storedAutoEqEnabled && selectedAutoEqId != null;
    if (selectedAutoEqId != null) {
      final known = _lookupAutoEq(
        selectedAutoEqId,
        builtInAutoEq: builtInAutoEq,
        pluginData: pluginData,
        importedAutoEq: importedAutoEq,
      );
      if (known == null) {
        if (_pluginBootstrapped) {
          final target = _lookupBuiltIn(storedLastBuiltInId, builtInAutoEq);
          selectedAutoEqId = target?.id;
          autoEqEnabled = target != null ? autoEqEnabled : false;
          final autoEqNotice = target != null
              ? '所选耳机校正已不可用，已回退到「${target.name}」'
              : '所选耳机校正已不可用，已取消选择';
          notice = notice == null ? autoEqNotice : '$notice；$autoEqNotice';
        }
        // 插件尚未完成启动时先保留 id，等 effectsData 到达后再解析或回退。
      } else if (known.source == AudioEffectCorrectionSource.builtIn) {
        storedLastBuiltInId = known.id;
      }
    } else {
      autoEqEnabled = false;
    }

    state = state.copyWith(
      activePresetId: activeId,
      activePluginPresetId: draftPluginPresetId,
      curve: curve,
      customPresets: List<AudioEffectPreset>.unmodifiable(custom),
      builtInAutoEq: List<AudioEffectHeadphoneCorrection>.unmodifiable(
        builtInAutoEq,
      ),
      importedAutoEq: List<AudioEffectHeadphoneCorrection>.unmodifiable(
        importedAutoEq,
      ),
      pluginData: pluginData,
      autoEqEnabled: autoEqEnabled,
      selectedAutoEqId: selectedAutoEqId,
      lastBuiltInAutoEqId: storedLastBuiltInId,
      loaded: true,
    );
    if (notice != null) _publishNotice(notice);
    await _pushConfig();
    if (_disposed || _readyCompleter.isCompleted) {
      if (!_readyCompleter.isCompleted) _readyCompleter.complete();
      return;
    }
    _readyCompleter.complete();
  }

  AudioEffectHeadphoneCorrection? _lookupBuiltIn(
    String? id,
    List<AudioEffectHeadphoneCorrection> builtIns,
  ) {
    if (id == null) return null;
    for (final item in builtIns) {
      if (item.id == id && item.source == AudioEffectCorrectionSource.builtIn) {
        return item;
      }
    }
    return null;
  }

  AudioEffectHeadphoneCorrection? _lookupAutoEq(
    String? id, {
    List<AudioEffectHeadphoneCorrection>? builtInAutoEq,
    Map<String, AudioEffectPluginData>? pluginData,
    List<AudioEffectHeadphoneCorrection>? importedAutoEq,
  }) {
    if (id == null) return null;
    final builtIns = builtInAutoEq ?? state.builtInAutoEq;
    for (final item in builtIns) {
      if (item.id == id) return item;
    }
    final plugins = pluginData ?? state.pluginData;
    for (final data in plugins.values) {
      for (final item in data.corrections) {
        if (item.id == id) return item;
      }
    }
    final imported = importedAutoEq ?? state.importedAutoEq;
    for (final item in imported) {
      if (item.id == id) return item;
    }
    return null;
  }

  void _publishNotice(String message) {
    state = state.copyWith(
      autoEqNotice: message,
      autoEqNoticeSeq: state.autoEqNoticeSeq + 1,
    );
  }

  void clearAutoEqNotice() {
    if (state.autoEqNotice == null) return;
    state = state.copyWith(autoEqNotice: null);
  }

  bool _samePluginData(
    Map<String, AudioEffectPluginData> a,
    Map<String, AudioEffectPluginData> b,
  ) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!identical(entry.value, b[entry.key])) return false;
    }
    return true;
  }

  void _applyPluginSnapshot(
    Map<String, AudioEffectPluginData> nextData, {
    required bool bootstrapped,
  }) {
    if (_disposed || !state.loaded) return;
    _pluginBootstrapped = bootstrapped;
    final dataChanged = !_samePluginData(state.pluginData, nextData);
    var changed = false;
    var configDirty = false;
    final notices = <String>[];

    var activePluginPresetId = state.activePluginPresetId;
    var activePresetId = state.activePresetId;
    var curve = state.curve;
    if (activePluginPresetId != null) {
      AudioEffectPluginPreset? found;
      for (final data in nextData.values) {
        for (final pack in data.packs) {
          for (final preset in pack.presets) {
            if (preset.id == activePluginPresetId) {
              found = preset;
              break;
            }
          }
          if (found != null) break;
        }
        if (found != null) break;
      }
      if (found == null && bootstrapped) {
        final base = _findBasePreset(activePresetId);
        activePluginPresetId = null;
        activePresetId = base.id;
        curve = base.curve.normalized();
        changed = true;
        configDirty = true;
        notices.add('所选插件预设已停用，已切回「${base.name}」');
      }
    }

    var selectedAutoEqId = state.selectedAutoEqId;
    var autoEqEnabled = state.autoEqEnabled;
    if (selectedAutoEqId != null) {
      final known = _lookupAutoEq(selectedAutoEqId, pluginData: nextData);
      if (known == null && bootstrapped) {
        final target = _lookupBuiltIn(
          state.lastBuiltInAutoEqId,
          state.builtInAutoEq,
        );
        selectedAutoEqId = target?.id;
        autoEqEnabled = target != null ? autoEqEnabled : false;
        changed = true;
        configDirty = true;
        notices.add(
          target != null
              ? '所选耳机校正来自已停用的插件，已回退到「${target.name}」'
              : '所选耳机校正来自已停用的插件，已取消选择',
        );
      }
    }

    if (dataChanged || changed) {
      state = state.copyWith(
        pluginData: nextData,
        activePluginPresetId: activePluginPresetId,
        activePresetId: activePresetId,
        curve: curve,
        selectedAutoEqId: selectedAutoEqId,
        autoEqEnabled: autoEqEnabled,
      );
      if (changed) {
        _syncSettings(presetId: activePresetId);
        _draftDirty = true;
        _scheduleSave();
        _autoEqDirty = true;
        _scheduleSave();
      }
      if (configDirty || dataChanged) unawaited(_pushConfig());
      if (notices.isNotEmpty) _publishNotice(notices.join('；'));
    }
  }

  AudioEffectPreset _findBasePreset(String id) {
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.id == id) return preset;
    }
    for (final preset in state.customPresets) {
      if (preset.id == id) return preset;
    }
    return kBuiltInAudioEffectPresets.first;
  }

  AudioEffectCurve _normalized(AudioEffectCurve curve) => curve.normalized();

  void _syncSettings({bool? enabled, String? presetId}) {
    final curve = state.curve;
    ref
        .read(appSettingsProvider.notifier)
        .syncAudioEffectSettings(
          enabled: enabled ?? state.enabled,
          presetId: presetId ?? state.activePresetId,
          width: curve.stereoWidth,
          limiter: curve.limiter,
        );
  }

  void _scheduleSave() {
    _saveLoopFuture ??= _runSaveLoop();
  }

  Future<void> _runSaveLoop() async {
    final store = ref.read(keyValueStoreProvider);
    while (!_disposed && (_draftDirty || _customDirty || _autoEqDirty)) {
      if (_draftDirty) {
        _draftDirty = false;
        final snapshot = <String, Object?>{
          'version': 1,
          'presetId': state.activePresetId,
          if (state.activePluginPresetId != null)
            'pluginPresetId': state.activePluginPresetId,
          'curve': state.curve.toJson(),
        };
        try {
          await store.setString(kAudioEffectsDraftKey, jsonEncode(snapshot));
        } on Object {
          // 存储失败不阻塞播放；下次调整会再次尝试。
        }
      }
      if (_customDirty) {
        _customDirty = false;
        final snapshot = <String, Object?>{
          'version': 1,
          'presets': state.customPresets.map((p) => p.toJson()).toList(),
        };
        try {
          await store.setString(
            kAudioEffectsCustomPresetsKey,
            jsonEncode(snapshot),
          );
        } on Object {
          // 同上。
        }
      }
      if (_autoEqDirty) {
        _autoEqDirty = false;
        final snapshot = <String, Object?>{
          'version': kAudioEffectsAutoEqStateVersion,
          'enabled': state.autoEqEnabled,
          'selectedId': state.selectedAutoEqId,
          'lastBuiltInId': state.lastBuiltInAutoEqId,
          'imported': state.importedAutoEq
              .map(_importedAutoEqToStorage)
              .toList(growable: false),
        };
        try {
          await store.setString(kAudioEffectsAutoEqKey, jsonEncode(snapshot));
        } on Object {
          // 同上。
        }
      }
    }
    _saveLoopFuture = null;
  }

  Map<String, Object?> _importedAutoEqToStorage(
    AudioEffectHeadphoneCorrection correction,
  ) {
    return <String, Object?>{
      'id': correction.id,
      'name': correction.name,
      if (correction.rawName != null) 'rawName': correction.rawName,
      if (correction.brand != null) 'brand': correction.brand,
      'type': correction.type.code,
      'preampDb': correction.preampDb,
      if (correction.importedAt != null) 'importedAt': correction.importedAt,
      'filters': correction.filters
          .map((filter) => filter.toJson())
          .toList(growable: false),
    };
  }

  AudioEffectHeadphoneCorrection? _parseImportedAutoEq(Object? raw) {
    if (raw is! Map) return null;
    final idRaw = raw['id'];
    if (idRaw is! String || idRaw.trim().isEmpty) return null;
    final id = idRaw.trim();
    if (id.length > 80 ||
        id.contains('/') ||
        id.contains('\\') ||
        id.contains(':')) {
      return null;
    }
    final parsed = parseAudioEffectAutoEqCorrectionObject(raw);
    if (!parsed.isValid) return null;
    final draft = parsed.draft!;
    if (draft.name == null) return null;
    final rawNameRaw = raw['rawName'];
    final importedAtRaw = raw['importedAt'];
    return AudioEffectHeadphoneCorrection(
      id: id,
      name: draft.name!,
      brand: draft.brand,
      type: draft.type,
      source: AudioEffectCorrectionSource.imported,
      preampDb: draft.preampDb,
      filters: draft.filters,
      importedAt: importedAtRaw is int ? importedAtRaw : null,
      rawName: rawNameRaw is String && rawNameRaw.trim().isNotEmpty
          ? rawNameRaw.trim()
          : draft.name,
    );
  }

  /// 等待当前排队中的本地保存完成（测试与退出前使用）。
  Future<void> flush() async {
    while (_saveLoopFuture != null) {
      await _saveLoopFuture;
    }
  }

  Future<AudioEffectsNativeResult?> _pushConfig() async {
    if (_disposed) return null;
    final sequence = ++_pushSequence;
    _revisionCounter = (_revisionCounter + 1) & 0x7fffffff;
    if (_revisionCounter == 0) _revisionCounter = 1;
    final config = AudioEffectConfig(
      revision: _revisionCounter,
      enabled: state.enabled,
      curve: state.curve,
      autoEqEnabled: state.autoEqEnabled,
      autoEq: state.selectedAutoEq,
    );
    state = state.copyWith(revision: config.revision);
    final result = await ref.read(audioEffectsBridgeProvider).setConfig(config);
    if (_disposed) return null;
    if (sequence == _pushSequence && state.loaded) {
      state = state.copyWith(
        nativeApplied: result.applied,
        nativeAttached: result.attached,
      );
    }
    return result;
  }

  void setEnabled(bool enabled) {
    if (state.enabled == enabled) return;
    state = state.copyWith(enabled: enabled);
    _syncSettings(enabled: enabled);
    unawaited(_pushConfig());
  }

  void setAutoPreamp(bool value) {
    if (state.curve.autoPreamp == value) return;
    _updateCurve(state.curve.copyWith(autoPreamp: value));
  }

  void setLimiter(bool value) {
    if (state.curve.limiter == value) return;
    _updateCurve(state.curve.copyWith(limiter: value));
  }

  void setPreampDb(double value) {
    _updateCurve(
      state.curve.copyWith(preampDb: normalizeEffectPreampDb(value)),
    );
  }

  void setBandDb(int index, double value) {
    if (index < 0 || index >= kAudioEffectBandCount) return;
    final bands = List<double>.of(state.curve.bands);
    bands[index] = normalizeEffectGainDb(value);
    _updateCurve(state.curve.copyWith(bands: bands));
  }

  void setBassDb(double value) {
    _updateCurve(state.curve.copyWith(bassDb: normalizeEffectGainDb(value)));
  }

  void setTrebleDb(double value) {
    _updateCurve(state.curve.copyWith(trebleDb: normalizeEffectGainDb(value)));
  }

  void setStereoWidth(double value) {
    _updateCurve(
      state.curve.copyWith(stereoWidth: normalizeEffectWidth(value)),
    );
  }

  /// 把 10 段均衡频段全部归零，保留搁架、声场宽度、前级与限幅设置。
  void resetEqBands() {
    if (state.curve.bands.every((gain) => gain.abs() < 1e-6)) return;
    _updateCurve(
      state.curve.copyWith(bands: const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
    );
  }

  void _updateCurve(AudioEffectCurve next) {
    final normalized = _normalized(next);
    if (state.curve.sameAs(normalized)) return;
    state = state.copyWith(curve: normalized);
    _syncSettings();
    _draftDirty = true;
    _scheduleSave();
    unawaited(_pushConfig());
  }

  /// 选择内置 / 自定义预设：用预设曲线覆盖当前草稿并退出插件预设状态。
  bool selectPreset(String id) {
    AudioEffectPreset? preset;
    for (final item in state.allPresets) {
      if (item.id == id) {
        preset = item;
        break;
      }
    }
    if (preset == null) return false;
    final curve = _normalized(preset.curve);
    state = state.copyWith(
      activePresetId: preset.id,
      activePluginPresetId: null,
      curve: curve,
    );
    _syncSettings(presetId: preset.id);
    _draftDirty = true;
    _scheduleSave();
    unawaited(_pushConfig());
    return true;
  }

  /// 选择插件只读预设：只覆盖当前曲线，不占本机自定义名额。
  bool selectPluginPreset(String id) {
    final preset = state.pluginPresetById(id);
    if (preset == null) return false;
    final curve = _normalized(preset.curve);
    state = state.copyWith(activePluginPresetId: preset.id, curve: curve);
    _syncSettings();
    _draftDirty = true;
    _scheduleSave();
    unawaited(_pushConfig());
    return true;
  }

  bool resetToFlat() => selectPreset(kAudioEffectsFlatPresetId);

  /// 把当前曲线恢复成当前选中预设的原始曲线。
  bool revertToPreset() {
    final pluginId = state.activePluginPresetId;
    if (pluginId != null && state.pluginPresetById(pluginId) != null) {
      return selectPluginPreset(pluginId);
    }
    final id = state.activePresetId;
    if (!state.allPresets.any((p) => p.id == id)) {
      return selectPreset(kAudioEffectsFlatPresetId);
    }
    return selectPreset(id);
  }

  /// 保存当前曲线为自定义预设。返回 null 表示成功，否则返回给用户看的原因。
  String? saveCustomPreset(String rawName) {
    final name = rawName.trim();
    if (name.isEmpty) return '请输入预设名称';
    if (name.runes.length > kAudioEffectMaxPresetNameLength) {
      return '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.name.toLowerCase() == lower) return '名称与内置预设重复';
    }
    final curve = _normalized(state.curve);
    final existingIndex = state.customPresets.indexWhere(
      (p) => p.name.toLowerCase() == lower,
    );
    final custom = List<AudioEffectPreset>.of(state.customPresets);
    String id;
    if (existingIndex >= 0) {
      final existing = custom[existingIndex];
      id = existing.id;
      custom[existingIndex] = existing.copyWith(name: name, curve: curve);
    } else {
      if (custom.length >= kAudioEffectMaxCustomPresets) {
        return '最多保存 $kAudioEffectMaxCustomPresets 个自定义预设';
      }
      final usedIds = <String>{
        for (final p in kBuiltInAudioEffectPresets) p.id,
        for (final p in custom) p.id,
      };
      var seed = DateTime.now().microsecondsSinceEpoch;
      do {
        id = 'custom_$seed';
        seed += 1;
      } while (usedIds.contains(id));
      custom.add(AudioEffectPreset(id: id, name: name, curve: curve));
    }
    state = state.copyWith(
      activePresetId: id,
      activePluginPresetId: null,
      curve: curve,
      customPresets: List<AudioEffectPreset>.unmodifiable(custom),
    );
    _syncSettings(presetId: id);
    _customDirty = true;
    _draftDirty = true;
    _scheduleSave();
    unawaited(_pushConfig());
    return null;
  }

  /// 导入一个自定义预设（校验名称与数量；同名自定义预设会被覆盖）。
  String? importCustomPreset({
    required String rawName,
    required AudioEffectCurve curve,
  }) {
    final name = rawName.trim();
    if (name.isEmpty) return '请输入预设名称';
    if (name.runes.length > kAudioEffectMaxPresetNameLength) {
      return '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.name.toLowerCase() == lower) return '名称与内置预设重复';
    }
    final normalized = _normalized(curve);
    final existingIndex = state.customPresets.indexWhere(
      (p) => p.name.toLowerCase() == lower,
    );
    final custom = List<AudioEffectPreset>.of(state.customPresets);
    String id;
    if (existingIndex >= 0) {
      final existing = custom[existingIndex];
      id = existing.id;
      custom[existingIndex] = existing.copyWith(name: name, curve: normalized);
    } else {
      if (custom.length >= kAudioEffectMaxCustomPresets) {
        return '最多保存 $kAudioEffectMaxCustomPresets 个自定义预设';
      }
      final usedIds = <String>{
        for (final p in kBuiltInAudioEffectPresets) p.id,
        for (final p in custom) p.id,
      };
      var seed = DateTime.now().microsecondsSinceEpoch;
      do {
        id = 'custom_$seed';
        seed += 1;
      } while (usedIds.contains(id));
      custom.add(AudioEffectPreset(id: id, name: name, curve: normalized));
    }
    state = state.copyWith(
      activePresetId: id,
      activePluginPresetId: null,
      curve: normalized,
      customPresets: List<AudioEffectPreset>.unmodifiable(custom),
    );
    _syncSettings(presetId: id);
    _customDirty = true;
    _draftDirty = true;
    _scheduleSave();
    unawaited(_pushConfig());
    return null;
  }

  /// 重命名一个自定义预设。返回 null 表示成功，否则返回给用户看的错误原因。
  String? renameCustomPreset(String id, String rawName) {
    final index = state.customPresets.indexWhere((p) => p.id == id);
    if (index < 0) return '预设不存在';
    final name = rawName.trim();
    if (name.isEmpty) return '请输入预设名称';
    if (name.runes.length > kAudioEffectMaxPresetNameLength) {
      return '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final preset in kBuiltInAudioEffectPresets) {
      if (preset.name.toLowerCase() == lower) return '名称与内置预设重复';
    }
    for (final preset in state.customPresets) {
      if (preset.id == id) continue;
      if (preset.name.toLowerCase() == lower) return '已有同名自定义预设';
    }
    final existing = state.customPresets[index];
    if (existing.name == name) return null;
    final custom = List<AudioEffectPreset>.of(state.customPresets);
    custom[index] = existing.copyWith(name: name);
    state = state.copyWith(
      customPresets: List<AudioEffectPreset>.unmodifiable(custom),
    );
    _customDirty = true;
    _scheduleSave();
    return null;
  }

  bool deleteCustomPreset(String id) {
    final index = state.customPresets.indexWhere((p) => p.id == id);
    if (index < 0) return false;
    final custom = List<AudioEffectPreset>.of(state.customPresets)
      ..removeAt(index);
    final deletingActive = state.activePresetId == id;
    final flat = kBuiltInAudioEffectPresets.first;
    state = state.copyWith(
      customPresets: List<AudioEffectPreset>.unmodifiable(custom),
      activePresetId: deletingActive ? flat.id : state.activePresetId,
      activePluginPresetId: deletingActive ? null : state.activePluginPresetId,
      curve: deletingActive ? flat.curve : state.curve,
    );
    if (deletingActive) {
      _syncSettings(presetId: flat.id);
      _draftDirty = true;
      unawaited(_pushConfig());
    }
    _customDirty = true;
    _scheduleSave();
    return true;
  }

  // ---------- AutoEq 耳机校正 ----------

  /// 选择耳机校正并自动启用；传入 null 表示取消选择。
  bool selectAutoEq(String? id) {
    if (id == null) {
      if (state.selectedAutoEqId == null && !state.autoEqEnabled) return true;
      state = state.copyWith(selectedAutoEqId: null, autoEqEnabled: false);
      _markAutoEqDirty();
      unawaited(_pushConfig());
      return true;
    }
    final correction = state.autoEqById(id);
    if (correction == null) return false;
    final isBuiltIn = correction.source == AudioEffectCorrectionSource.builtIn;
    state = state.copyWith(
      selectedAutoEqId: correction.id,
      autoEqEnabled: true,
      lastBuiltInAutoEqId: isBuiltIn
          ? correction.id
          : state.lastBuiltInAutoEqId,
    );
    _markAutoEqDirty();
    unawaited(_pushConfig());
    return true;
  }

  /// 只控制耳机校正开关，不影响音效主开关与已选耳机。
  void setAutoEqEnabled(bool enabled) {
    if (state.selectedAutoEqId == null) return;
    if (state.autoEqEnabled == enabled) return;
    state = state.copyWith(autoEqEnabled: enabled);
    _markAutoEqDirty();
    unawaited(_pushConfig());
  }

  void _markAutoEqDirty() {
    _autoEqDirty = true;
    _scheduleSave();
  }

  /// 导入 ParametricEQ 文本或可颂 `.json`；返回 null 表示成功，否则为中文原因。
  String? importAutoEq({
    required String rawText,
    String? rawName,
    bool overwrite = false,
  }) {
    final parsed = parseAudioEffectAutoEqInput(rawText);
    if (!parsed.isValid) return parsed.error ?? '无法识别耳机校正数据';
    final draft = parsed.draft!;
    final name = (rawName ?? draft.name ?? '').trim();
    if (name.isEmpty) return '请输入耳机校正名称';
    if (name.runes.length > kAudioEffectAutoEqMaxNameLength) {
      return '耳机校正名称最多 $kAudioEffectAutoEqMaxNameLength 个字符';
    }
    final lower = name.toLowerCase();
    for (final item in state.builtInAutoEq) {
      if (item.name.toLowerCase() == lower) return '已有同名的内置耳机校正，请换一个名称';
    }
    for (final data in state.pluginData.values) {
      for (final item in data.corrections) {
        if (item.name.toLowerCase() == lower) {
          return '已有同名的插件耳机校正，请换一个名称';
        }
      }
    }
    final existingIndex = state.importedAutoEq.indexWhere(
      (item) => item.name.toLowerCase() == lower,
    );
    if (existingIndex >= 0 && !overwrite) {
      return '已有同名导入「${state.importedAutoEq[existingIndex].name}」，可改名保留两份或覆盖';
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    String id;
    if (existingIndex >= 0) {
      id = state.importedAutoEq[existingIndex].id;
    } else {
      final usedIds = <String>{
        for (final item in state.importedAutoEq) item.id,
      };
      var seed = now;
      do {
        id = 'imported_$seed';
        seed += 1;
      } while (usedIds.contains(id));
    }
    final correction = AudioEffectHeadphoneCorrection(
      id: id,
      name: name,
      brand: draft.brand,
      type: draft.type,
      source: AudioEffectCorrectionSource.imported,
      preampDb: draft.preampDb,
      filters: draft.filters,
      importedAt: now,
      rawName: (draft.name ?? name).trim(),
    );
    final imported = List<AudioEffectHeadphoneCorrection>.of(
      state.importedAutoEq,
    );
    if (existingIndex >= 0) {
      imported[existingIndex] = correction;
    } else {
      imported.add(correction);
    }
    state = state.copyWith(
      importedAutoEq: List<AudioEffectHeadphoneCorrection>.unmodifiable(
        imported,
      ),
      selectedAutoEqId: correction.id,
      autoEqEnabled: true,
    );
    _markAutoEqDirty();
    unawaited(_pushConfig());
    return null;
  }

  /// 删除一条本机导入的耳机校正；若正在使用，回退到最近内置或取消选择。
  bool deleteImportedAutoEq(String id) {
    final index = state.importedAutoEq.indexWhere((item) => item.id == id);
    if (index < 0) return false;
    final imported = List<AudioEffectHeadphoneCorrection>.of(
      state.importedAutoEq,
    )..removeAt(index);
    final deletingActive = state.selectedAutoEqId == id;
    AudioEffectHeadphoneCorrection? target;
    if (deletingActive) {
      target = _lookupBuiltIn(state.lastBuiltInAutoEqId, state.builtInAutoEq);
    }
    state = state.copyWith(
      importedAutoEq: List<AudioEffectHeadphoneCorrection>.unmodifiable(
        imported,
      ),
      selectedAutoEqId: deletingActive ? target?.id : state.selectedAutoEqId,
      autoEqEnabled: deletingActive
          ? target != null && state.autoEqEnabled
          : state.autoEqEnabled,
    );
    _markAutoEqDirty();
    if (deletingActive) {
      _publishNotice(
        target != null ? '已删除导入的耳机校正，已回退到「${target.name}」' : '已删除导入的耳机校正，已取消选择',
      );
      unawaited(_pushConfig());
    }
    return true;
  }
}
