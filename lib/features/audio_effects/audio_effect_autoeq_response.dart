import 'dart:math' as math;

import 'audio_effect_autoeq.dart';

/// AutoEq 参数滤波级的频响示意（dB），用于音效页曲线预览。
double audioEffectAutoEqResponseDb(
  AudioEffectHeadphoneCorrection correction,
  double frequencyHz, {
  double sampleRate = 48000,
}) {
  if (!frequencyHz.isFinite ||
      frequencyHz <= 0 ||
      !sampleRate.isFinite ||
      sampleRate <= 0) {
    return correction.preampDb;
  }
  var totalDb = correction.preampDb;
  for (final filter in correction.filters) {
    totalDb += _filterResponseDb(filter, frequencyHz, sampleRate);
  }
  return totalDb;
}

List<double> sampleAudioEffectAutoEqResponse(
  AudioEffectHeadphoneCorrection correction, {
  int count = 48,
  double minHz = 20,
  double maxHz = 20000,
  double sampleRate = 48000,
}) {
  final points = count.clamp(2, 256);
  final logMin = math.log(minHz);
  final logMax = math.log(maxHz);
  return List<double>.generate(points, (i) {
    final t = i / (points - 1);
    final freq = math.exp(logMin + (logMax - logMin) * t);
    return audioEffectAutoEqResponseDb(
      correction,
      freq,
      sampleRate: sampleRate,
    );
  }, growable: false);
}

double _filterResponseDb(
  AudioEffectAutoEqFilter filter,
  double frequencyHz,
  double sampleRate,
) {
  final fc = filter.fcHz.clamp(10.0, sampleRate * 0.45).toDouble();
  final w0 = 2 * math.pi * fc / sampleRate;
  final cosW0 = math.cos(w0);
  final sinW0 = math.sin(w0);
  final q = filter.q.clamp(0.05, 40.0).toDouble();
  final a = math.pow(10, filter.gainDb / 40).toDouble();
  final alpha = sinW0 / (2 * q);

  late final double b0, b1, b2, a0, a1, a2;
  switch (filter.type) {
    case AudioEffectFilterType.peak:
      b0 = 1 + alpha * a;
      b1 = -2 * cosW0;
      b2 = 1 - alpha * a;
      a0 = 1 + alpha / a;
      a1 = -2 * cosW0;
      a2 = 1 - alpha / a;
    case AudioEffectFilterType.lowShelf:
      final twoSqrtAAlpha = 2 * math.sqrt(a) * alpha;
      b0 = a * ((a + 1) - (a - 1) * cosW0 + twoSqrtAAlpha);
      b1 = 2 * a * ((a - 1) - (a + 1) * cosW0);
      b2 = a * ((a + 1) - (a - 1) * cosW0 - twoSqrtAAlpha);
      a0 = (a + 1) + (a - 1) * cosW0 + twoSqrtAAlpha;
      a1 = -2 * ((a - 1) + (a + 1) * cosW0);
      a2 = (a + 1) + (a - 1) * cosW0 - twoSqrtAAlpha;
    case AudioEffectFilterType.highShelf:
      final twoSqrtAAlpha = 2 * math.sqrt(a) * alpha;
      b0 = a * ((a + 1) + (a - 1) * cosW0 + twoSqrtAAlpha);
      b1 = -2 * a * ((a - 1) + (a + 1) * cosW0);
      b2 = a * ((a + 1) + (a - 1) * cosW0 - twoSqrtAAlpha);
      a0 = (a + 1) - (a - 1) * cosW0 + twoSqrtAAlpha;
      a1 = 2 * ((a - 1) - (a + 1) * cosW0);
      a2 = (a + 1) - (a - 1) * cosW0 - twoSqrtAAlpha;
  }

  final w = 2 * math.pi * frequencyHz / sampleRate;
  final cosW = math.cos(w);
  final sinW = math.sin(w);
  final cos2W = math.cos(2 * w);
  final sin2W = math.sin(2 * w);

  // 复数 H(z) = (b0 + b1 z^-1 + b2 z^-2) / (a0 + a1 z^-1 + a2 z^-2)，z^-1 = cos - j sin。
  final numRe = b0 + b1 * cosW + b2 * cos2W;
  final numIm = -(b1 * sinW + b2 * sin2W);
  final denRe = a0 + a1 * cosW + a2 * cos2W;
  final denIm = -(a1 * sinW + a2 * sin2W);
  final numMag = math.sqrt(numRe * numRe + numIm * numIm);
  final denMag = math.sqrt(denRe * denRe + denIm * denIm);
  if (numMag <= 0 || denMag <= 0) return 0;
  return 20 * math.log(numMag / denMag) / math.ln10;
}
