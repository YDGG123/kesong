import 'dart:convert';

import 'audio_effect_models.dart';

/// 可颂音乐音效预设分享格式标识与版本。
const String kAudioEffectPresetShareFormat = 'kesong.audioEffects.preset';
const int kAudioEffectPresetShareVersion = 1;

/// 分享文本 / 导入文件允许的最大字符数（64 KB 左右）。
const int kAudioEffectPresetShareMaxChars = 64 * 1024;

/// 从分享文本或 `.json` 文件解析出的预设草稿（尚未检查重名与容量）。
class AudioEffectPresetDraft {
  const AudioEffectPresetDraft({required this.name, required this.curve});

  final String name;
  final AudioEffectCurve curve;
}

/// 解析结果：成功时 [draft] 非空，失败时 [error] 为可直接展示的原因。
class AudioEffectPresetParseResult {
  const AudioEffectPresetParseResult._({this.draft, this.error});

  const AudioEffectPresetParseResult.valid(AudioEffectPresetDraft draft)
    : this._(draft: draft);

  const AudioEffectPresetParseResult.invalid(String error)
    : this._(error: error);

  final AudioEffectPresetDraft? draft;
  final String? error;

  bool get isValid => draft != null;
}

bool _isFiniteNum(Object? value) => value is num && value.isFinite;

bool _inRange(num value, double min, double max) =>
    value >= min && value <= max;

/// 把自定义预设编码为版本化 JSON 分享文本（只包含名称与曲线，不含账号/本机信息）。
String encodeAudioEffectPresetShare({
  required String name,
  required AudioEffectCurve curve,
}) {
  final normalized = curve.normalized();
  final payload = <String, Object?>{
    'format': kAudioEffectPresetShareFormat,
    'version': kAudioEffectPresetShareVersion,
    'name': name.trim(),
    'curve': <String, Object?>{
      'preampDb': normalized.preampDb,
      'autoPreamp': normalized.autoPreamp,
      'bands': normalized.bands,
      'bassDb': normalized.bassDb,
      'trebleDb': normalized.trebleDb,
      'stereoWidth': normalized.stereoWidth,
      'limiter': normalized.limiter,
    },
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// 导出文件名：`kesong-effect-<安全名称>.json`。
String buildAudioEffectPresetExportFileName(String rawName) {
  var safe = rawName
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (safe.isEmpty) safe = 'preset';
  final runes = safe.runes.toList();
  if (runes.length > 40) {
    safe = String.fromCharCodes(runes.take(40));
  }
  return 'kesong-effect-$safe.json';
}

/// 严格解析分享文本 / JSON 文件；字段缺失、类型不符或越界都返回具体原因。
AudioEffectPresetParseResult parseAudioEffectPresetShare(String raw) {
  final text = raw.replaceFirst('\uFEFF', '').trim();
  if (text.isEmpty) {
    return const AudioEffectPresetParseResult.invalid('请粘贴分享文本或选择 .json 文件');
  }
  if (text.length > kAudioEffectPresetShareMaxChars) {
    return const AudioEffectPresetParseResult.invalid('预设数据过大，无法导入');
  }

  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return const AudioEffectPresetParseResult.invalid('不是有效的预设分享内容');
  }
  if (decoded is! Map) {
    return const AudioEffectPresetParseResult.invalid('不是有效的预设分享内容');
  }
  if (decoded['format'] != kAudioEffectPresetShareFormat) {
    return const AudioEffectPresetParseResult.invalid('不是可颂音乐音效预设分享内容');
  }
  final version = decoded['version'];
  if (version is! int) {
    return const AudioEffectPresetParseResult.invalid('预设数据缺少版本信息');
  }
  if (version != kAudioEffectPresetShareVersion) {
    return const AudioEffectPresetParseResult.invalid('不支持的预设版本');
  }

  final rawName = decoded['name'];
  if (rawName is! String) {
    return const AudioEffectPresetParseResult.invalid('预设数据缺少名称');
  }
  final name = rawName.trim();
  if (name.isEmpty) {
    return const AudioEffectPresetParseResult.invalid('预设名称不能为空');
  }
  if (name.runes.length > kAudioEffectMaxPresetNameLength) {
    return const AudioEffectPresetParseResult.invalid(
      '预设名称最多 $kAudioEffectMaxPresetNameLength 个字符',
    );
  }

  final rawCurve = decoded['curve'];
  if (rawCurve is! Map) {
    return const AudioEffectPresetParseResult.invalid('预设曲线数据不完整');
  }
  final rawBands = rawCurve['bands'];
  if (rawBands is! List || rawBands.length != kAudioEffectBandCount) {
    return const AudioEffectPresetParseResult.invalid('预设曲线需要 10 段均衡数据');
  }
  final preamp = rawCurve['preampDb'];
  final autoPreamp = rawCurve['autoPreamp'];
  final bass = rawCurve['bassDb'];
  final treble = rawCurve['trebleDb'];
  final width = rawCurve['stereoWidth'];
  final limiter = rawCurve['limiter'];
  if (!_isFiniteNum(preamp) ||
      !_isFiniteNum(bass) ||
      !_isFiniteNum(treble) ||
      !_isFiniteNum(width)) {
    return const AudioEffectPresetParseResult.invalid('预设曲线数值无效');
  }
  if (autoPreamp is! bool || limiter is! bool) {
    return const AudioEffectPresetParseResult.invalid('预设曲线数据不完整');
  }
  final bands = <double>[];
  for (final item in rawBands) {
    if (!_isFiniteNum(item)) {
      return const AudioEffectPresetParseResult.invalid('预设曲线数值无效');
    }
    if (!_inRange(item as num, kAudioEffectMinGainDb, kAudioEffectMaxGainDb)) {
      return const AudioEffectPresetParseResult.invalid('预设曲线数值超出范围');
    }
    bands.add((item).toDouble());
  }
  final preampNum = preamp as num;
  final bassNum = bass as num;
  final trebleNum = treble as num;
  final widthNum = width as num;
  if (!_inRange(preampNum, kAudioEffectMinPreampDb, kAudioEffectMaxPreampDb) ||
      !_inRange(bassNum, kAudioEffectMinGainDb, kAudioEffectMaxGainDb) ||
      !_inRange(trebleNum, kAudioEffectMinGainDb, kAudioEffectMaxGainDb) ||
      !_inRange(widthNum, kAudioEffectMinWidth, kAudioEffectMaxWidth)) {
    return const AudioEffectPresetParseResult.invalid('预设曲线数值超出范围');
  }

  final curve = AudioEffectCurve(
    preampDb: preampNum.toDouble(),
    autoPreamp: autoPreamp,
    bands: bands,
    bassDb: bassNum.toDouble(),
    trebleDb: trebleNum.toDouble(),
    stereoWidth: widthNum.toDouble(),
    limiter: limiter,
  ).normalized();
  return AudioEffectPresetParseResult.valid(
    AudioEffectPresetDraft(name: name, curve: curve),
  );
}
