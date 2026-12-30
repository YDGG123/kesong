import 'audio_effect_models.dart';

const List<String> kAudioEffectFrequencyLabels = <String>[
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

/// 带正负号的 dB 文案，负号统一用排版减号 `−`。
String formatAudioGainDb(double value) {
  if (value.abs() < 0.05) return '0.0 dB';
  final sign = value > 0 ? '+' : '−';
  return '$sign${value.abs().toStringAsFixed(1)} dB';
}

/// 均衡器频段顶部的紧凑数值，不带 dB 单位。
String formatAudioBandGain(double value) {
  if (value.abs() < 0.05) return '0';
  final sign = value > 0 ? '+' : '−';
  return '$sign${value.abs().toStringAsFixed(1)}';
}

/// 立体声宽度文案：0–150%。
String formatAudioWidthPercent(double width) {
  return '${(width * 100).round()}%';
}

String formatAudioFrequency(int index) {
  if (index < 0 || index >= kAudioEffectFrequencyLabels.length) return '';
  return kAudioEffectFrequencyLabels[index];
}

/// 自定义预设的一行摘要：突出变化最大的频段与宽度。
String audioEffectCurveSummary(AudioEffectCurve curve) {
  var bestIndex = -1;
  var bestValue = 0.0;
  for (var i = 0; i < curve.bands.length; i += 1) {
    final value = curve.bands[i];
    if (value.abs() > bestValue) {
      bestValue = value.abs();
      bestIndex = i;
    }
  }
  final width = formatAudioWidthPercent(curve.stereoWidth);
  if (bestIndex < 0) {
    return '原声曲线 · 宽度 $width';
  }
  final gain = formatAudioGainDb(curve.bands[bestIndex]);
  return '${formatAudioFrequency(bestIndex)} Hz $gain · 宽度 $width';
}
