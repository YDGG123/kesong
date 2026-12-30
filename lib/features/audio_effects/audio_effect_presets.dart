import 'audio_effect_models.dart';

/// 12 个内置预设（后 4 个为 V1.1 预备首版曲线，待试听微调；id 与名称保持稳定）。
const List<AudioEffectPreset> kBuiltInAudioEffectPresets = <AudioEffectPreset>[
  AudioEffectPreset(
    id: 'flat',
    name: '原声',
    builtIn: true,
    curve: AudioEffectCurve(),
  ),
  AudioEffectPreset(
    id: 'pop',
    name: '流行',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[1.5, 2.5, 2.5, 0.5, -0.5, 1.0, 2.0, 2.5, 2.0, 1.5],
      bassDb: 2.0,
      trebleDb: 2.0,
      stereoWidth: 1.05,
    ),
  ),
  AudioEffectPreset(
    id: 'rock',
    name: '摇滚',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[3.0, 2.5, 1.5, 0.0, -1.5, -0.5, 1.0, 2.0, 2.5, 2.0],
      bassDb: 3.0,
      trebleDb: 2.0,
      stereoWidth: 1.15,
    ),
  ),
  AudioEffectPreset(
    id: 'vocal',
    name: '人声',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[0.0, 0.0, 0.5, 2.0, 3.0, 3.5, 2.5, 1.0, 0.0, -0.5],
      bassDb: 0.5,
      trebleDb: 0.0,
      stereoWidth: 0.95,
    ),
  ),
  AudioEffectPreset(
    id: 'bass',
    name: '重低音',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[5.0, 5.0, 4.0, 2.0, 0.5, 0.0, 0.0, 0.0, 0.5, 0.5],
      bassDb: 4.0,
      trebleDb: 0.5,
      stereoWidth: 1.05,
    ),
  ),
  AudioEffectPreset(
    id: 'electronic',
    name: '电子',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[4.0, 4.5, 2.5, 0.5, -1.0, 0.5, 2.0, 3.0, 3.5, 3.0],
      bassDb: 3.5,
      trebleDb: 3.0,
      stereoWidth: 1.25,
    ),
  ),
  AudioEffectPreset(
    id: 'jazz',
    name: '爵士',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[1.5, 1.5, 1.0, 1.5, 1.0, 0.5, 1.0, 1.5, 2.0, 1.5],
      bassDb: 1.5,
      trebleDb: 1.5,
      stereoWidth: 1.10,
    ),
  ),
  AudioEffectPreset(
    id: 'night',
    name: '夜间',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[2.0, 2.5, 2.0, 1.0, 0.0, -0.5, -0.5, -1.0, -2.0, -2.5],
      bassDb: 2.0,
      trebleDb: -1.5,
      stereoWidth: 0.90,
    ),
  ),
  AudioEffectPreset(
    id: 'clearVocal',
    name: '清澈人声',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[-0.5, -0.5, 0.0, 0.5, 1.5, 2.5, 3.0, 2.5, 2.0, 1.5],
      bassDb: 0.0,
      trebleDb: 1.0,
      stereoWidth: 1.08,
    ),
  ),
  AudioEffectPreset(
    id: 'cinema',
    name: '电影感',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[3.5, 4.0, 2.5, 0.5, -1.0, 0.0, 1.5, 2.0, 2.5, 2.0],
      bassDb: 3.0,
      trebleDb: 2.0,
      stereoWidth: 1.25,
    ),
  ),
  AudioEffectPreset(
    id: 'acg',
    name: 'ACG',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[2.5, 3.0, 2.0, 0.5, 0.0, 1.0, 2.5, 3.0, 3.5, 3.0],
      bassDb: 2.0,
      trebleDb: 3.0,
      stereoWidth: 1.15,
    ),
  ),
  AudioEffectPreset(
    id: 'warm',
    name: '暖声',
    builtIn: true,
    curve: AudioEffectCurve(
      bands: <double>[2.0, 2.5, 2.0, 1.5, 0.5, 0.0, 0.0, -0.5, -1.0, -1.5],
      bassDb: 1.5,
      trebleDb: -1.0,
      stereoWidth: 0.95,
    ),
  ),
];

AudioEffectPreset? findBuiltInAudioEffectPreset(String id) {
  for (final preset in kBuiltInAudioEffectPresets) {
    if (preset.id == id) return preset;
  }
  return null;
}
