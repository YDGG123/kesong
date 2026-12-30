import 'dart:convert';

import 'audio_effect_autoeq.dart';
import 'audio_effect_models.dart';

/// 插件音效数据文件（`playback.effects@1`）的格式标识与版本。
const String kAudioEffectPluginDataFormat = 'kesong.audioEffects.data';
const int kAudioEffectPluginDataVersion = 1;

/// 插件音效数据文件大小与数量上限。
const int kAudioEffectPluginDataMaxBytes = 256 * 1024;
const int kAudioEffectPluginDataMaxPacks = 16;
const int kAudioEffectPluginDataMaxPresets = 64;
const int kAudioEffectPluginDataMaxCorrections = 200;
const int kAudioEffectPluginPresetPackNameMaxLength = 32;
const int kAudioEffectPluginCorrectionIdMaxLength = 64;

/// 插件提供的一个只读预设（复用 V1 七字段曲线）。
class AudioEffectPluginPreset {
  const AudioEffectPluginPreset({
    required this.id,
    required this.name,
    required this.curve,
  });

  final String id;
  final String name;
  final AudioEffectCurve curve;
}

/// 插件提供的一个预设包。
class AudioEffectPluginPresetPack {
  const AudioEffectPluginPresetPack({
    required this.id,
    required this.name,
    required this.presets,
  });

  final String id;
  final String name;
  final List<AudioEffectPluginPreset> presets;
}

/// 一个已启用数据插件提供的全部音效数据（只读）。
class AudioEffectPluginData {
  const AudioEffectPluginData({
    required this.pluginId,
    required this.pluginName,
    required this.pluginVersion,
    this.packs = const <AudioEffectPluginPresetPack>[],
    this.corrections = const <AudioEffectHeadphoneCorrection>[],
  });

  final String pluginId;
  final String pluginName;
  final String pluginVersion;
  final List<AudioEffectPluginPresetPack> packs;
  final List<AudioEffectHeadphoneCorrection> corrections;

  int get presetCount =>
      packs.fold<int>(0, (total, pack) => total + pack.presets.length);

  bool get isEmpty => packs.isEmpty && corrections.isEmpty;

  /// 该插件是否提供可展示的预设包。
  bool get hasPresets => packs.any((pack) => pack.presets.isNotEmpty);
}

class AudioEffectPluginDataParseResult {
  const AudioEffectPluginDataParseResult._({this.data, this.error});

  const AudioEffectPluginDataParseResult.valid(AudioEffectPluginData data)
    : this._(data: data);

  const AudioEffectPluginDataParseResult.invalid(String error)
    : this._(error: error);

  final AudioEffectPluginData? data;
  final String? error;

  bool get isValid => data != null;
}

class _PluginDataFormatException implements Exception {
  const _PluginDataFormatException(this.message);

  final String message;
}

Never _failData(String message) => throw _PluginDataFormatException(message);

bool _isFiniteNumber(Object? value) => value is num && value.isFinite;

bool _inRange(num value, double min, double max) =>
    value >= min && value <= max;

AudioEffectCurve _parseCurve(Object? raw, {required String scope}) {
  if (raw is! Map) _failData('$scope缺少曲线数据');
  final rawBands = raw['bands'];
  if (rawBands is! List || rawBands.length != kAudioEffectBandCount) {
    _failData('$scope需要 10 段均衡数据');
  }
  final preamp = raw['preampDb'];
  final autoPreamp = raw['autoPreamp'];
  final bass = raw['bassDb'];
  final treble = raw['trebleDb'];
  final width = raw['stereoWidth'];
  final limiter = raw['limiter'];
  if (!_isFiniteNumber(preamp) ||
      !_isFiniteNumber(bass) ||
      !_isFiniteNumber(treble) ||
      !_isFiniteNumber(width)) {
    _failData('$scope曲线数值无效');
  }
  if (autoPreamp is! bool || limiter is! bool) {
    _failData('$scope曲线数据不完整');
  }
  final bands = <double>[];
  for (final item in rawBands) {
    if (!_isFiniteNumber(item)) _failData('$scope曲线数值无效');
    if (!_inRange(item as num, kAudioEffectMinGainDb, kAudioEffectMaxGainDb)) {
      _failData('$scope曲线数值超出范围');
    }
    bands.add(item.toDouble());
  }
  final preampNum = preamp as num;
  final bassNum = bass as num;
  final trebleNum = treble as num;
  final widthNum = width as num;
  if (!_inRange(preampNum, kAudioEffectMinPreampDb, kAudioEffectMaxPreampDb) ||
      !_inRange(bassNum, kAudioEffectMinGainDb, kAudioEffectMaxGainDb) ||
      !_inRange(trebleNum, kAudioEffectMinGainDb, kAudioEffectMaxGainDb) ||
      !_inRange(widthNum, kAudioEffectMinWidth, kAudioEffectMaxWidth)) {
    _failData('$scope曲线数值超出范围');
  }
  return AudioEffectCurve(
    preampDb: preampNum.toDouble(),
    autoPreamp: autoPreamp,
    bands: bands,
    bassDb: bassNum.toDouble(),
    trebleDb: trebleNum.toDouble(),
    stereoWidth: widthNum.toDouble(),
    limiter: limiter,
  ).normalized();
}

/// 解析并严格校验插件音效数据文件（`effects.data`）。
AudioEffectPluginDataParseResult parseAudioEffectPluginData(
  String raw, {
  required String pluginId,
  required String pluginName,
  required String pluginVersion,
}) {
  try {
    final text = raw.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) _failData('音效数据文件为空');
    if (utf8.encode(text).length > kAudioEffectPluginDataMaxBytes) {
      _failData('音效数据文件超过 256 KB 上限');
    }
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      _failData('音效数据文件不是合法 JSON');
    }
    if (decoded is! Map) _failData('音效数据文件顶层必须是对象');
    if (decoded['format'] != kAudioEffectPluginDataFormat) {
      _failData('音效数据不是可颂音乐插件音效格式');
    }
    if (decoded['version'] != kAudioEffectPluginDataVersion) {
      _failData('不支持的插件音效数据版本');
    }

    final rawPresets = decoded['presets'];
    final rawCorrections = decoded['headphoneCorrections'];
    if (rawPresets != null && rawPresets is! List) {
      _failData('presets 必须是数组');
    }
    if (rawCorrections != null && rawCorrections is! List) {
      _failData('headphoneCorrections 必须是数组');
    }
    final presetList = (rawPresets as List?) ?? const <Object?>[];
    final correctionList = (rawCorrections as List?) ?? const <Object?>[];
    if (presetList.isEmpty && correctionList.isEmpty) {
      _failData('插件没有提供任何音效数据');
    }

    final packs = <AudioEffectPluginPresetPack>[];
    final packNames = <String>{};
    var totalPresets = 0;
    if (presetList.isNotEmpty) {
      if (presetList.length > kAudioEffectPluginDataMaxPacks) {
        _failData('预设包最多 $kAudioEffectPluginDataMaxPacks 个');
      }
      for (var packIndex = 0; packIndex < presetList.length; packIndex += 1) {
        final rawPack = presetList[packIndex];
        if (rawPack is! Map) _failData('第 ${packIndex + 1} 个预设包格式不正确');
        final rawPackName = rawPack['pack'];
        if (rawPackName is! String || rawPackName.trim().isEmpty) {
          _failData('第 ${packIndex + 1} 个预设包缺少名称');
        }
        final packName = rawPackName.trim();
        if (packName.runes.length > kAudioEffectPluginPresetPackNameMaxLength) {
          _failData('预设包名称最多 $kAudioEffectPluginPresetPackNameMaxLength 个字符');
        }
        if (!packNames.add(packName.toLowerCase())) {
          _failData('预设包名称重复：$packName');
        }
        final rawItems = rawPack['items'];
        if (rawItems is! List || rawItems.isEmpty) {
          _failData('预设包「$packName」缺少预设');
        }
        final presets = <AudioEffectPluginPreset>[];
        final itemNames = <String>{};
        for (var itemIndex = 0; itemIndex < rawItems.length; itemIndex += 1) {
          final rawItem = rawItems[itemIndex];
          final scope = '预设包「$packName」第 ${itemIndex + 1} 个预设';
          if (rawItem is! Map) _failData('$scope格式不正确');
          final rawItemName = rawItem['name'];
          if (rawItemName is! String || rawItemName.trim().isEmpty) {
            _failData('$scope缺少名称');
          }
          final itemName = rawItemName.trim();
          if (itemName.runes.length > kAudioEffectMaxPresetNameLength) {
            _failData('$scope名称最多 $kAudioEffectMaxPresetNameLength 个字符');
          }
          if (!itemNames.add(itemName.toLowerCase())) {
            _failData('预设包「$packName」里有同名预设：$itemName');
          }
          totalPresets += 1;
          if (totalPresets > kAudioEffectPluginDataMaxPresets) {
            _failData('插件预设总数最多 $kAudioEffectPluginDataMaxPresets 个');
          }
          final curve = _parseCurve(rawItem['curve'], scope: '$scope：');
          presets.add(
            AudioEffectPluginPreset(
              id: 'plugin:$pluginId:preset:$packIndex:$itemIndex',
              name: itemName,
              curve: curve,
            ),
          );
        }
        packs.add(
          AudioEffectPluginPresetPack(
            id: 'plugin:$pluginId:pack:$packIndex',
            name: packName,
            presets: List<AudioEffectPluginPreset>.unmodifiable(presets),
          ),
        );
      }
    }

    final corrections = <AudioEffectHeadphoneCorrection>[];
    if (correctionList.isNotEmpty) {
      if (correctionList.length > kAudioEffectPluginDataMaxCorrections) {
        _failData('耳机校正最多 $kAudioEffectPluginDataMaxCorrections 条');
      }
      final seenIds = <String>{};
      for (var i = 0; i < correctionList.length; i += 1) {
        final rawItem = correctionList[i];
        if (rawItem is! Map) _failData('第 ${i + 1} 条耳机校正格式不正确');
        final rawId = rawItem['id'];
        String localId;
        if (rawId == null) {
          localId = 'item-${i + 1}';
        } else if (rawId is String && rawId.trim().isNotEmpty) {
          localId = rawId.trim();
          if (localId.length > kAudioEffectPluginCorrectionIdMaxLength) {
            _failData(
              '第 ${i + 1} 条耳机校正 id 最多 $kAudioEffectPluginCorrectionIdMaxLength 个字符',
            );
          }
          if (localId.contains('/') ||
              localId.contains('\\') ||
              localId.contains(':')) {
            _failData('第 ${i + 1} 条耳机校正 id 不能包含 /、\\ 或 :');
          }
        } else {
          _failData('第 ${i + 1} 条耳机校正 id 不正确');
        }
        if (!seenIds.add(localId.toLowerCase())) {
          _failData('耳机校正 id 重复：$localId');
        }
        final parsed = parseAudioEffectAutoEqCorrectionObject(rawItem);
        if (!parsed.isValid) {
          _failData('第 ${i + 1} 条耳机校正无效：${parsed.error}');
        }
        final draft = parsed.draft!;
        corrections.add(
          AudioEffectHeadphoneCorrection(
            id: 'plugin:$pluginId:$localId',
            name: draft.name!,
            brand: draft.brand,
            type: draft.type,
            source: AudioEffectCorrectionSource.plugin,
            preampDb: draft.preampDb,
            filters: draft.filters,
            pluginId: pluginId,
            pluginName: pluginName,
            pluginVersion: pluginVersion,
          ),
        );
      }
    }

    return AudioEffectPluginDataParseResult.valid(
      AudioEffectPluginData(
        pluginId: pluginId,
        pluginName: pluginName,
        pluginVersion: pluginVersion,
        packs: List<AudioEffectPluginPresetPack>.unmodifiable(packs),
        corrections: List<AudioEffectHeadphoneCorrection>.unmodifiable(
          corrections,
        ),
      ),
    );
  } on _PluginDataFormatException catch (error) {
    return AudioEffectPluginDataParseResult.invalid(error.message);
  }
}
