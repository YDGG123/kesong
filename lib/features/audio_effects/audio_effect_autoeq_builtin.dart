import 'package:flutter/services.dart';

import 'audio_effect_autoeq.dart';

/// 随 App 打包的内置 AutoEq 耳机校正数据（MIT，来源见文件内 source / license）。
const String kBuiltInAudioEffectAutoEqAsset =
    'assets/audio_effects/autoeq_builtin.json';

List<AudioEffectHeadphoneCorrection>? _cachedBuiltInCorrections;

Future<List<AudioEffectHeadphoneCorrection>>
loadBuiltInAudioEffectAutoEqCorrections() async {
  final cached = _cachedBuiltInCorrections;
  if (cached != null) return cached;
  final raw = await rootBundle.loadString(kBuiltInAudioEffectAutoEqAsset);
  final parsed = parseBuiltInAutoEqCorrections(raw);
  _cachedBuiltInCorrections = parsed;
  return parsed;
}
