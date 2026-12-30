import 'dart:convert';

import 'audio_effect_autoeq.dart';

/// 音效 V1 的固定 10 段频点（Hz）。内部使用通用段数组，为 V1.1 参数 EQ / AutoEq 预留。
const List<double> kAudioEffectBandFrequencies = <double>[
  31,
  62,
  125,
  250,
  500,
  1000,
  2000,
  4000,
  8000,
  16000,
];

const int kAudioEffectBandCount = 10;
const double kAudioEffectMinGainDb = -12;
const double kAudioEffectMaxGainDb = 12;
const double kAudioEffectMinPreampDb = -12;
const double kAudioEffectMaxPreampDb = 6;
const double kAudioEffectMinWidth = 0;
const double kAudioEffectMaxWidth = 1.5;
const int kAudioEffectMaxCustomPresets = 20;
const int kAudioEffectMaxPresetNameLength = 12;

double _clampDouble(double value, double min, double max, double fallback) {
  if (!value.isFinite) return fallback;
  return value.clamp(min, max).toDouble();
}

double normalizeEffectGainDb(double value) {
  final clamped = _clampDouble(
    value,
    kAudioEffectMinGainDb,
    kAudioEffectMaxGainDb,
    0,
  );
  return (clamped * 10).roundToDouble() / 10;
}

double normalizeEffectPreampDb(double value) {
  final clamped = _clampDouble(
    value,
    kAudioEffectMinPreampDb,
    kAudioEffectMaxPreampDb,
    0,
  );
  return (clamped * 10).roundToDouble() / 10;
}

double normalizeEffectWidth(double value) {
  final clamped = _clampDouble(
    value,
    kAudioEffectMinWidth,
    kAudioEffectMaxWidth,
    1.0,
  );
  return (clamped * 100).roundToDouble() / 100;
}

/// 实际下发给共享 C++ DSP 核的曲线参数（不含 enabled / preset 标识）。
class AudioEffectCurve {
  const AudioEffectCurve({
    this.preampDb = 0,
    this.autoPreamp = true,
    this.bands = const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    this.bassDb = 0,
    this.trebleDb = 0,
    this.stereoWidth = 1.0,
    this.limiter = true,
  });

  final double preampDb;
  final bool autoPreamp;
  final List<double> bands;
  final double bassDb;
  final double trebleDb;
  final double stereoWidth;
  final bool limiter;

  AudioEffectCurve copyWith({
    double? preampDb,
    bool? autoPreamp,
    List<double>? bands,
    double? bassDb,
    double? trebleDb,
    double? stereoWidth,
    bool? limiter,
  }) {
    return AudioEffectCurve(
      preampDb: preampDb ?? this.preampDb,
      autoPreamp: autoPreamp ?? this.autoPreamp,
      bands: bands ?? this.bands,
      bassDb: bassDb ?? this.bassDb,
      trebleDb: trebleDb ?? this.trebleDb,
      stereoWidth: stereoWidth ?? this.stereoWidth,
      limiter: limiter ?? this.limiter,
    );
  }

  /// 统一夹取并归一化，UI 与本地存储都只接受规范化后的曲线。
  AudioEffectCurve normalized() {
    final source = bands.length == kAudioEffectBandCount
        ? bands
        : const <double>[0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    return AudioEffectCurve(
      preampDb: normalizeEffectPreampDb(preampDb),
      autoPreamp: autoPreamp,
      bands: List<double>.unmodifiable(
        List<double>.generate(kAudioEffectBandCount, (i) {
          return normalizeEffectGainDb(source[i]);
        }),
      ),
      bassDb: normalizeEffectGainDb(bassDb),
      trebleDb: normalizeEffectGainDb(trebleDb),
      stereoWidth: normalizeEffectWidth(stereoWidth),
      limiter: limiter,
    );
  }

  /// 自动前级：−max(0, 所有频段与低/高架中的最大正增益)。
  double get autoPreampDb {
    var maxGain = 0.0;
    for (final gain in bands) {
      if (gain > maxGain) maxGain = gain;
    }
    if (bassDb > maxGain) maxGain = bassDb;
    if (trebleDb > maxGain) maxGain = trebleDb;
    return -maxGain;
  }

  /// 实际生效的前级增益（用户前级 + 自动前级，夹取到 -24..+12 dB）。
  double get effectivePreampDb {
    final raw = preampDb + (autoPreamp ? autoPreampDb : 0.0);
    return raw.clamp(-24.0, 12.0).toDouble();
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'preampDb': preampDb,
    'autoPreamp': autoPreamp,
    'bands': bands,
    'bassDb': bassDb,
    'trebleDb': trebleDb,
    'stereoWidth': stereoWidth,
    'limiter': limiter,
  };

  /// 宽容解析；结构不合法时返回 null，由调用方回退默认曲线。
  static AudioEffectCurve? tryParse(Object? json) {
    if (json is! Map) return null;
    final rawBands = json['bands'];
    if (rawBands is! List || rawBands.length != kAudioEffectBandCount) {
      return null;
    }
    final parsedBands = <double>[];
    for (final item in rawBands) {
      if (item is! num || !item.isFinite) return null;
      parsedBands.add(item.toDouble());
    }
    final preamp = json['preampDb'];
    final bass = json['bassDb'];
    final treble = json['trebleDb'];
    final width = json['stereoWidth'];
    if (preamp is! num ||
        !preamp.isFinite ||
        bass is! num ||
        !bass.isFinite ||
        treble is! num ||
        !treble.isFinite ||
        width is! num ||
        !width.isFinite) {
      return null;
    }
    return AudioEffectCurve(
      preampDb: preamp.toDouble(),
      autoPreamp: json['autoPreamp'] is bool
          ? json['autoPreamp'] as bool
          : true,
      bands: parsedBands,
      bassDb: bass.toDouble(),
      trebleDb: treble.toDouble(),
      stereoWidth: width.toDouble(),
      limiter: json['limiter'] is bool ? json['limiter'] as bool : true,
    ).normalized();
  }

  bool sameAs(AudioEffectCurve other, {double epsilon = 1e-6}) {
    if ((preampDb - other.preampDb).abs() > epsilon ||
        autoPreamp != other.autoPreamp ||
        (bassDb - other.bassDb).abs() > epsilon ||
        (trebleDb - other.trebleDb).abs() > epsilon ||
        (stereoWidth - other.stereoWidth).abs() > epsilon ||
        limiter != other.limiter ||
        bands.length != other.bands.length) {
      return false;
    }
    for (var i = 0; i < bands.length; i += 1) {
      if ((bands[i] - other.bands[i]).abs() > epsilon) return false;
    }
    return true;
  }

  @override
  bool operator ==(Object other) {
    return other is AudioEffectCurve && sameAs(other);
  }

  @override
  int get hashCode => Object.hash(
    preampDb,
    autoPreamp,
    Object.hashAll(bands),
    bassDb,
    trebleDb,
    stereoWidth,
    limiter,
  );
}

/// 命名预设（内置 12 个 + 用户自定义最多 20 个）。
class AudioEffectPreset {
  const AudioEffectPreset({
    required this.id,
    required this.name,
    required this.curve,
    this.builtIn = false,
  });

  final String id;
  final String name;
  final AudioEffectCurve curve;
  final bool builtIn;

  AudioEffectPreset copyWith({String? name, AudioEffectCurve? curve}) {
    return AudioEffectPreset(
      id: id,
      name: name ?? this.name,
      curve: curve ?? this.curve,
      builtIn: builtIn,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    ...curve.toJson(),
  };

  static AudioEffectPreset? tryParseCustom(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.trim().isEmpty) return null;
    if (name is! String || name.trim().isEmpty) return null;
    final trimmed = name.trim();
    if (trimmed.runes.length > kAudioEffectMaxPresetNameLength) return null;
    final curve = AudioEffectCurve.tryParse(json);
    if (curve == null) return null;
    return AudioEffectPreset(id: id, name: trimmed, curve: curve);
  }
}

/// 下发给原生通道的配置。
class AudioEffectConfig {
  const AudioEffectConfig({
    required this.revision,
    required this.enabled,
    required this.curve,
    this.autoEqEnabled = false,
    this.autoEq,
  });

  final int revision;
  final bool enabled;
  final AudioEffectCurve curve;

  /// 耳机校正（AutoEq 参数滤波级）是否启用；未选择校正时始终按关闭下发。
  final bool autoEqEnabled;
  final AudioEffectHeadphoneCorrection? autoEq;

  Map<String, Object?> toNativeMap() {
    final correction = autoEq;
    return <String, Object?>{
      'revision': revision,
      'enabled': enabled,
      'preampDb': curve.preampDb,
      'autoPreamp': curve.autoPreamp,
      'bands': curve.bands,
      'bassDb': curve.bassDb,
      'trebleDb': curve.trebleDb,
      'stereoWidth': curve.stereoWidth,
      'limiter': curve.limiter,
      'autoEq': <String, Object?>{
        'enabled': autoEqEnabled && correction != null,
        'preampDb': correction?.preampDb ?? 0.0,
        'filters':
            correction?.filters
                .map((filter) => filter.toJson())
                .toList(growable: false) ??
            const <Object?>[],
      },
    };
  }

  String encode() => jsonEncode(toNativeMap());
}
