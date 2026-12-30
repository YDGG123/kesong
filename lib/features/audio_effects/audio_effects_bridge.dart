import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'audio_effect_models.dart';

/// 原生音效通道返回结果。
class AudioEffectsNativeResult {
  const AudioEffectsNativeResult({
    required this.applied,
    required this.attached,
    this.revision,
  });

  final bool applied;
  final bool attached;
  final int? revision;

  static const AudioEffectsNativeResult unavailable = AudioEffectsNativeResult(
    applied: false,
    attached: false,
  );
}

/// Dart ↔ 原生音效配置桥接；测试用 Fake 替换。
abstract class AudioEffectsBridge {
  Future<AudioEffectsNativeResult> setConfig(AudioEffectConfig config);

  Future<AudioEffectsNativeResult> getState();
}

class MethodChannelAudioEffectsBridge implements AudioEffectsBridge {
  MethodChannelAudioEffectsBridge({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.yd.kesong.music/audio_effects');

  final MethodChannel _channel;

  @override
  Future<AudioEffectsNativeResult> setConfig(AudioEffectConfig config) async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'setConfig',
        config.toNativeMap(),
      );
      return _parseResult(result);
    } on MissingPluginException {
      return AudioEffectsNativeResult.unavailable;
    } on PlatformException {
      return AudioEffectsNativeResult.unavailable;
    }
  }

  @override
  Future<AudioEffectsNativeResult> getState() async {
    try {
      final result = await _channel.invokeMapMethod<String, Object?>(
        'getState',
      );
      return _parseResult(result);
    } on MissingPluginException {
      return AudioEffectsNativeResult.unavailable;
    } on PlatformException {
      return AudioEffectsNativeResult.unavailable;
    }
  }

  AudioEffectsNativeResult _parseResult(Map<String, Object?>? raw) {
    if (raw == null) return AudioEffectsNativeResult.unavailable;
    final rev = raw['revision'];
    return AudioEffectsNativeResult(
      applied: raw['applied'] == true || raw['attached'] == true,
      attached: raw['attached'] == true,
      revision: rev is int ? rev : null,
    );
  }
}

final audioEffectsBridgeProvider = Provider<AudioEffectsBridge>(
  (ref) => MethodChannelAudioEffectsBridge(),
);
