import 'dart:convert';

/// 可颂音乐耳机校正分享格式标识与版本（`.json` 导入使用）。
const String kAudioEffectAutoEqShareFormat =
    'kesong.audioEffects.headphoneCorrection';
const int kAudioEffectAutoEqShareVersion = 1;

/// 内置 AutoEq 数据文件格式标识与版本。
const String kBuiltInAudioEffectAutoEqFormat =
    'kesong.audioEffects.autoeqBuiltin';
const int kBuiltInAudioEffectAutoEqVersion = 1;

/// AutoEq 耳机校正的数据边界。
const int kAudioEffectAutoEqMaxNameLength = 32;
const int kAudioEffectAutoEqMaxBrandLength = 32;
const int kAudioEffectAutoEqMaxFilters = 10;
const double kAudioEffectAutoEqMinPreampDb = -24;
const double kAudioEffectAutoEqMaxPreampDb = 0;
const double kAudioEffectAutoEqMinFcHz = 20;
const double kAudioEffectAutoEqMaxFcHz = 20000;
const double kAudioEffectAutoEqMinGainDb = -18;
const double kAudioEffectAutoEqMaxGainDb = 18;
const double kAudioEffectAutoEqMinQ = 0.1;
const double kAudioEffectAutoEqMaxQ = 20;

/// 单次导入文本 / `.json` 允许的最大字符数（64 KB 左右）。
const int kAudioEffectAutoEqImportMaxChars = 64 * 1024;

/// 支持的 AutoEq 滤波器类型（与 ParametricEQ 文本一一对应）。
enum AudioEffectFilterType {
  peak('PK'),
  lowShelf('LSC'),
  highShelf('HSC');

  const AudioEffectFilterType(this.code);

  final String code;

  static AudioEffectFilterType? tryParse(Object? raw) {
    if (raw is! String) return null;
    switch (raw.trim().toUpperCase()) {
      case 'PK':
        return AudioEffectFilterType.peak;
      case 'LSC':
        return AudioEffectFilterType.lowShelf;
      case 'HSC':
        return AudioEffectFilterType.highShelf;
    }
    return null;
  }
}

/// 耳机佩戴类型，仅用于列表标签展示。
enum AudioEffectHeadphoneType {
  overEar('over-ear', '头戴'),
  inEar('in-ear', '入耳');

  const AudioEffectHeadphoneType(this.code, this.label);

  final String code;
  final String label;

  static AudioEffectHeadphoneType? tryParse(Object? raw) {
    if (raw is! String) return null;
    switch (raw.trim().toLowerCase()) {
      case 'over-ear':
      case 'overear':
      case 'over_ear':
        return AudioEffectHeadphoneType.overEar;
      case 'in-ear':
      case 'inear':
      case 'in_ear':
        return AudioEffectHeadphoneType.inEar;
    }
    return null;
  }
}

/// 耳机校正来源。
enum AudioEffectCorrectionSource {
  builtIn('builtin'),
  plugin('plugin'),
  imported('imported');

  const AudioEffectCorrectionSource(this.code);

  final String code;

  String get label => switch (this) {
    AudioEffectCorrectionSource.builtIn => '内置',
    AudioEffectCorrectionSource.plugin => '插件',
    AudioEffectCorrectionSource.imported => '导入',
  };

  static AudioEffectCorrectionSource fromCode(Object? raw) {
    return switch (raw) {
      'plugin' => AudioEffectCorrectionSource.plugin,
      'imported' => AudioEffectCorrectionSource.imported,
      _ => AudioEffectCorrectionSource.builtIn,
    };
  }
}

/// 一段 AutoEq 参数滤波器（原始 Fc / Gain / Q）。
class AudioEffectAutoEqFilter {
  const AudioEffectAutoEqFilter({
    required this.type,
    required this.fcHz,
    required this.gainDb,
    required this.q,
  });

  final AudioEffectFilterType type;
  final double fcHz;
  final double gainDb;
  final double q;

  Map<String, Object?> toJson() => <String, Object?>{
    'type': type.code,
    'fcHz': fcHz,
    'gainDb': gainDb,
    'q': q,
  };

  bool sameAs(AudioEffectAutoEqFilter other, {double epsilon = 1e-6}) {
    return type == other.type &&
        (fcHz - other.fcHz).abs() <= epsilon &&
        (gainDb - other.gainDb).abs() <= epsilon &&
        (q - other.q).abs() <= epsilon;
  }
}

/// 一条完整的耳机校正（内置 / 插件 / 本机导入）。
class AudioEffectHeadphoneCorrection {
  const AudioEffectHeadphoneCorrection({
    required this.id,
    required this.name,
    required this.type,
    required this.preampDb,
    required this.filters,
    required this.source,
    this.brand,
    this.pluginId,
    this.pluginName,
    this.pluginVersion,
    this.autoEqModel,
    this.importedAt,
    this.rawName,
  });

  final String id;
  final String name;
  final String? brand;
  final AudioEffectHeadphoneType type;
  final AudioEffectCorrectionSource source;
  final double preampDb;
  final List<AudioEffectAutoEqFilter> filters;

  /// 插件来源的插件 id / 名称 / 版本。
  final String? pluginId;
  final String? pluginName;
  final String? pluginVersion;

  /// 内置数据对应的 AutoEq 型号路径（用于追溯与署名）。
  final String? autoEqModel;

  /// 本机导入时间（毫秒时间戳）与导入时的原始名称。
  final int? importedAt;
  final String? rawName;

  String get sourceLabel => source.label;

  String get summary =>
      '${filters.length} 段 · 预衰减 ${preampDb.toStringAsFixed(1)} dB';

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    if (brand != null && brand!.isNotEmpty) 'brand': brand,
    'type': type.code,
    'source': source.code,
    'preampDb': preampDb,
    if (pluginId != null) 'pluginId': pluginId,
    if (pluginName != null) 'pluginName': pluginName,
    if (pluginVersion != null) 'pluginVersion': pluginVersion,
    if (autoEqModel != null) 'autoEqModel': autoEqModel,
    'filters': filters.map((filter) => filter.toJson()).toList(growable: false),
  };
}

/// 解析出来的耳机校正草稿（尚未分配本机 id / 来源）。
class AudioEffectAutoEqDraft {
  const AudioEffectAutoEqDraft({
    this.name,
    this.brand,
    required this.type,
    required this.preampDb,
    required this.filters,
  });

  final String? name;
  final String? brand;
  final AudioEffectHeadphoneType type;
  final double preampDb;
  final List<AudioEffectAutoEqFilter> filters;
}

class AudioEffectAutoEqParseResult {
  const AudioEffectAutoEqParseResult._({this.draft, this.error});

  const AudioEffectAutoEqParseResult.valid(AudioEffectAutoEqDraft draft)
    : this._(draft: draft);

  const AudioEffectAutoEqParseResult.invalid(String error)
    : this._(error: error);

  final AudioEffectAutoEqDraft? draft;
  final String? error;

  bool get isValid => draft != null;
}

class _AutoEqFormatException implements Exception {
  const _AutoEqFormatException(this.message);

  final String message;
}

Never _fail(String message) => throw _AutoEqFormatException(message);

bool _isFiniteNum(Object? value) => value is num && value.isFinite;

bool _inRange(num value, double min, double max) =>
    value >= min && value <= max;

String _clipForError(String text) {
  final trimmed = text.trim();
  final runes = trimmed.runes.toList();
  if (runes.length <= 36) return trimmed;
  return '${String.fromCharCodes(runes.take(36))}…';
}

AudioEffectHeadphoneType _parseHeadphoneType(
  Object? raw, {
  bool required = false,
}) {
  if (raw == null) {
    if (required) _fail('缺少耳机类型（over-ear / in-ear）');
    return AudioEffectHeadphoneType.overEar;
  }
  final type = AudioEffectHeadphoneType.tryParse(raw);
  if (type == null) _fail('耳机类型仅支持 over-ear / in-ear');
  return type;
}

double _parsePreamp(Object? raw) {
  if (!_isFiniteNum(raw)) _fail('预衰减必须是有效数字');
  final value = (raw as num).toDouble();
  if (!_inRange(
    value,
    kAudioEffectAutoEqMinPreampDb,
    kAudioEffectAutoEqMaxPreampDb,
  )) {
    _fail('预衰减需在 −24 至 0 dB 之间');
  }
  return value;
}

List<AudioEffectAutoEqFilter> _parseFilters(Object? raw) {
  if (raw is! List) _fail('缺少滤波器列表');
  if (raw.isEmpty) _fail('至少需要 1 段滤波器');
  if (raw.length > kAudioEffectAutoEqMaxFilters) {
    _fail('最多支持 $kAudioEffectAutoEqMaxFilters 段滤波器');
  }
  final result = <AudioEffectAutoEqFilter>[];
  for (var i = 0; i < raw.length; i += 1) {
    final item = raw[i];
    if (item is! Map) _fail('第 ${i + 1} 段滤波器格式不正确');
    final typeRaw = item['type'];
    final type = AudioEffectFilterType.tryParse(typeRaw);
    if (type == null) {
      _fail('不支持的滤波器类型：${typeRaw ?? '缺失'}（仅支持 PK / LSC / HSC）');
    }
    final fc = item['fcHz'];
    final gain = item['gainDb'];
    final q = item['q'];
    if (!_isFiniteNum(fc)) _fail('第 ${i + 1} 段缺少有效的中心频率 Fc');
    if (!_isFiniteNum(gain)) _fail('第 ${i + 1} 段缺少有效的增益 Gain');
    if (!_isFiniteNum(q)) _fail('第 ${i + 1} 段缺少有效的 Q 值');
    final fcValue = (fc as num).toDouble();
    final gainValue = (gain as num).toDouble();
    final qValue = (q as num).toDouble();
    if (!_inRange(
      fcValue,
      kAudioEffectAutoEqMinFcHz,
      kAudioEffectAutoEqMaxFcHz,
    )) {
      _fail('第 ${i + 1} 段中心频率超出范围（20–20000 Hz）');
    }
    if (!_inRange(
      gainValue,
      kAudioEffectAutoEqMinGainDb,
      kAudioEffectAutoEqMaxGainDb,
    )) {
      _fail('第 ${i + 1} 段增益超出范围（−18 至 +18 dB）');
    }
    if (!_inRange(qValue, kAudioEffectAutoEqMinQ, kAudioEffectAutoEqMaxQ)) {
      _fail('第 ${i + 1} 段 Q 值超出范围（0.1–20）');
    }
    result.add(
      AudioEffectAutoEqFilter(
        type: type,
        fcHz: fcValue,
        gainDb: gainValue,
        q: qValue,
      ),
    );
  }
  return List<AudioEffectAutoEqFilter>.unmodifiable(result);
}

/// 解析单个耳机校正对象（不含分享格式包装），用于内置数据、插件数据与 JSON 导入。
AudioEffectAutoEqParseResult parseAudioEffectAutoEqCorrectionObject(
  Object? raw, {
  bool requireName = true,
}) {
  try {
    if (raw is! Map) _fail('耳机校正必须是 JSON 对象');
    final rawName = raw['name'];
    String? name;
    if (rawName != null) {
      if (rawName is! String) _fail('耳机校正名称必须是字符串');
      final trimmed = rawName.trim();
      if (trimmed.isEmpty) {
        if (requireName) _fail('耳机校正名称不能为空');
      } else {
        if (trimmed.runes.length > kAudioEffectAutoEqMaxNameLength) {
          _fail('耳机校正名称最多 $kAudioEffectAutoEqMaxNameLength 个字符');
        }
        name = trimmed;
      }
    } else if (requireName) {
      _fail('缺少耳机校正名称');
    }
    final rawBrand = raw['brand'];
    String? brand;
    if (rawBrand != null) {
      if (rawBrand is! String) _fail('品牌字段必须是字符串');
      final trimmed = rawBrand.trim();
      if (trimmed.isNotEmpty) {
        if (trimmed.runes.length > kAudioEffectAutoEqMaxBrandLength) {
          _fail('品牌名称最多 $kAudioEffectAutoEqMaxBrandLength 个字符');
        }
        brand = trimmed;
      }
    }
    final type = _parseHeadphoneType(raw['type']);
    if (raw['preampDb'] == null) _fail('缺少 Preamp 预衰减');
    final preamp = _parsePreamp(raw['preampDb']);
    final filters = _parseFilters(raw['filters']);
    return AudioEffectAutoEqParseResult.valid(
      AudioEffectAutoEqDraft(
        name: name,
        brand: brand,
        type: type,
        preampDb: preamp,
        filters: filters,
      ),
    );
  } on _AutoEqFormatException catch (error) {
    return AudioEffectAutoEqParseResult.invalid(error.message);
  }
}

/// 宽松解析 ParametricEQ 文本（AutoEq / EqualizerAPO 导出格式）。
AudioEffectAutoEqParseResult _parseParametricEqText(String text) {
  try {
    if (RegExp(r'\bGraphicEQ\b', caseSensitive: false).hasMatch(text)) {
      _fail('暂不支持 GraphicEQ，请导入 ParametricEQ 参数');
    }
    final preampPattern = RegExp(
      r'^preamp\s*:\s*([+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?)\s*db$',
      caseSensitive: false,
    );
    final filterPattern = RegExp(
      r'^filter\s+(\d+)\s*:\s*(on|off)\s+([A-Za-z0-9]+)\s+fc\s+'
      r'([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*hz\s+gain\s+'
      r'([+-]?(?:\d+(?:\.\d*)?|\.\d+))\s*db'
      r'(?:\s+q\s+([+-]?(?:\d+(?:\.\d*)?|\.\d+)))?$',
      caseSensitive: false,
    );
    double? preamp;
    final filters = <AudioEffectAutoEqFilter>[];
    final seenIndexes = <int>{};
    for (final rawLine in text.split(RegExp(r'\r?\n'))) {
      final line = rawLine.split('#').first.trim();
      if (line.isEmpty) continue;
      final preampMatch = preampPattern.firstMatch(line);
      if (preampMatch != null) {
        if (preamp != null) _fail('Preamp 只能声明一行');
        final value = double.tryParse(preampMatch.group(1)!);
        if (value == null || !value.isFinite) _fail('Preamp 数值无效');
        preamp = _parsePreamp(value);
        continue;
      }
      final filterMatch = filterPattern.firstMatch(line);
      if (filterMatch != null) {
        final index = int.parse(filterMatch.group(1)!);
        if (!seenIndexes.add(index)) _fail('滤波器序号重复：Filter $index');
        final enabled = filterMatch.group(2)!.toLowerCase() == 'on';
        if (!enabled) _fail('仅支持启用（ON）的滤波器');
        final typeRaw = filterMatch.group(3)!;
        final type = AudioEffectFilterType.tryParse(typeRaw);
        if (type == null) {
          _fail('不支持的滤波器类型：$typeRaw（仅支持 PK / LSC / HSC）');
        }
        final fc = double.tryParse(filterMatch.group(4)!);
        final gain = double.tryParse(filterMatch.group(5)!);
        final q = filterMatch.group(6) == null
            ? null
            : double.tryParse(filterMatch.group(6)!);
        if (fc == null || !fc.isFinite) {
          _fail('第 ${filters.length + 1} 段中心频率无效');
        }
        if (gain == null || !gain.isFinite) {
          _fail('第 ${filters.length + 1} 段增益无效');
        }
        if (q == null || !q.isFinite) {
          _fail('第 ${filters.length + 1} 段缺少有效的 Q 值');
        }
        if (!_inRange(
          fc,
          kAudioEffectAutoEqMinFcHz,
          kAudioEffectAutoEqMaxFcHz,
        )) {
          _fail('第 ${filters.length + 1} 段中心频率超出范围（20–20000 Hz）');
        }
        if (!_inRange(
          gain,
          kAudioEffectAutoEqMinGainDb,
          kAudioEffectAutoEqMaxGainDb,
        )) {
          _fail('第 ${filters.length + 1} 段增益超出范围（−18 至 +18 dB）');
        }
        if (!_inRange(q, kAudioEffectAutoEqMinQ, kAudioEffectAutoEqMaxQ)) {
          _fail('第 ${filters.length + 1} 段 Q 值超出范围（0.1–20）');
        }
        filters.add(
          AudioEffectAutoEqFilter(type: type, fcHz: fc, gainDb: gain, q: q),
        );
        if (filters.length > kAudioEffectAutoEqMaxFilters) {
          _fail('最多支持 $kAudioEffectAutoEqMaxFilters 段滤波器');
        }
        continue;
      }
      if (line.toLowerCase().startsWith('filter')) {
        _fail('无法识别的滤波器行：${_clipForError(line)}');
      }
      if (line.toLowerCase().startsWith('preamp')) {
        _fail('无法识别的 Preamp 行：${_clipForError(line)}');
      }
      _fail('无法识别的行：${_clipForError(line)}');
    }
    if (preamp == null) _fail('缺少 Preamp 预衰减');
    if (filters.isEmpty) _fail('至少需要 1 段滤波器');
    return AudioEffectAutoEqParseResult.valid(
      AudioEffectAutoEqDraft(
        type: AudioEffectHeadphoneType.overEar,
        preampDb: preamp,
        filters: List<AudioEffectAutoEqFilter>.unmodifiable(filters),
      ),
    );
  } on _AutoEqFormatException catch (error) {
    return AudioEffectAutoEqParseResult.invalid(error.message);
  }
}

/// 解析导入内容：支持 ParametricEQ 文本或可颂音乐耳机校正 `.json`。
AudioEffectAutoEqParseResult parseAudioEffectAutoEqInput(String raw) {
  final text = raw.replaceFirst('\uFEFF', '').trim();
  if (text.isEmpty) {
    return const AudioEffectAutoEqParseResult.invalid(
      '请粘贴 AutoEq ParametricEQ 参数或选择 .json 文件',
    );
  }
  if (text.length > kAudioEffectAutoEqImportMaxChars) {
    return const AudioEffectAutoEqParseResult.invalid('耳机校正数据过大，无法导入');
  }
  if (!text.startsWith('{')) {
    return _parseParametricEqText(text);
  }
  Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return const AudioEffectAutoEqParseResult.invalid('不是有效的耳机校正文件');
  }
  if (decoded is! Map) {
    return const AudioEffectAutoEqParseResult.invalid('不是有效的耳机校正文件');
  }
  if (decoded['format'] != kAudioEffectAutoEqShareFormat) {
    return const AudioEffectAutoEqParseResult.invalid('不是可颂音乐耳机校正文件');
  }
  final version = decoded['version'];
  if (version is! int) {
    return const AudioEffectAutoEqParseResult.invalid('耳机校正数据缺少版本信息');
  }
  if (version != kAudioEffectAutoEqShareVersion) {
    return const AudioEffectAutoEqParseResult.invalid('不支持的耳机校正版本');
  }
  return parseAudioEffectAutoEqCorrectionObject(decoded);
}

/// 把耳机校正编码为可分享 / 导入的 `.json`。
String encodeAudioEffectAutoEqShare({
  required String name,
  String? brand,
  AudioEffectHeadphoneType type = AudioEffectHeadphoneType.overEar,
  required double preampDb,
  required List<AudioEffectAutoEqFilter> filters,
}) {
  final payload = <String, Object?>{
    'format': kAudioEffectAutoEqShareFormat,
    'version': kAudioEffectAutoEqShareVersion,
    'name': name.trim(),
    if (brand != null && brand.trim().isNotEmpty) 'brand': brand.trim(),
    'type': type.code,
    'preampDb': preampDb,
    'filters': filters.map((filter) => filter.toJson()).toList(growable: false),
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

/// 导出文件名：`kesong-headphone-<安全名称>.json`。
String buildAudioEffectAutoEqExportFileName(String rawName) {
  var safe = rawName
      .trim()
      .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
      .replaceAll(RegExp(r'_+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (safe.isEmpty) safe = 'correction';
  final runes = safe.runes.toList();
  if (runes.length > 40) {
    safe = String.fromCharCodes(runes.take(40));
  }
  return 'kesong-headphone-$safe.json';
}

/// 解析内置 AutoEq 数据文件（`assets/audio_effects/autoeq_builtin.json`）。
List<AudioEffectHeadphoneCorrection> parseBuiltInAutoEqCorrections(String raw) {
  Object? decoded;
  try {
    decoded = jsonDecode(raw);
  } on FormatException {
    throw const FormatException('内置 AutoEq 数据不是合法 JSON');
  }
  if (decoded is! Map) {
    throw const FormatException('内置 AutoEq 数据顶层必须是对象');
  }
  if (decoded['format'] != kBuiltInAudioEffectAutoEqFormat) {
    throw const FormatException('内置 AutoEq 数据格式标识不正确');
  }
  if (decoded['version'] != kBuiltInAudioEffectAutoEqVersion) {
    throw const FormatException('内置 AutoEq 数据版本不受支持');
  }
  final rawItems = decoded['items'];
  if (rawItems is! List || rawItems.isEmpty) {
    throw const FormatException('内置 AutoEq 数据缺少 items');
  }
  final result = <AudioEffectHeadphoneCorrection>[];
  final seenIds = <String>{};
  for (var i = 0; i < rawItems.length; i += 1) {
    final item = rawItems[i];
    if (item is! Map) {
      throw FormatException('内置 AutoEq 第 ${i + 1} 条不是对象');
    }
    final rawId = item['id'];
    if (rawId is! String || rawId.trim().isEmpty) {
      throw FormatException('内置 AutoEq 第 ${i + 1} 条缺少 id');
    }
    final slug = rawId.trim();
    final id = 'builtin:$slug';
    if (!seenIds.add(id)) {
      throw FormatException('内置 AutoEq id 重复：$slug');
    }
    final parsed = parseAudioEffectAutoEqCorrectionObject(item);
    if (!parsed.isValid) {
      throw FormatException('内置 AutoEq 第 ${i + 1} 条无效：${parsed.error}');
    }
    final draft = parsed.draft!;
    final model = item['autoEqModel'];
    result.add(
      AudioEffectHeadphoneCorrection(
        id: id,
        name: draft.name!,
        brand: draft.brand,
        type: draft.type,
        source: AudioEffectCorrectionSource.builtIn,
        preampDb: draft.preampDb,
        filters: draft.filters,
        autoEqModel: model is String && model.trim().isNotEmpty
            ? model.trim()
            : null,
      ),
    );
  }
  return List<AudioEffectHeadphoneCorrection>.unmodifiable(result);
}
