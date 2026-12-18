/// 实际播放音质换算：用真实码率说话，不照抄搜索页标称的「无损/HQ」。
String qualityLabelForBitrate(int? bitrate) {
  final kbps = (bitrate ?? 0) ~/ 1000;
  if (kbps >= 700) return '无损';
  if (kbps >= 192) return '高品';
  if (kbps > 0) return '标准';
  return '';
}

/// 0 = 未知，1 = 标准，2 = 高品，3 = 无损。
int qualityRankForBitrate(int? bitrate) {
  final kbps = (bitrate ?? 0) ~/ 1000;
  if (kbps >= 700) return 3;
  if (kbps >= 192) return 2;
  if (kbps > 0) return 1;
  return 0;
}

/// 用户对音质的偏好：取流时按档位优先请求，降级了要在播放页如实说明。
enum AudioQualityPreference {
  lossless('无损优先', '优先无损，没有就依次降 320k、128k', expectedRank: 3),
  high('高品优先', '优先 320k，没有就用较低码率', expectedRank: 2),
  standard('标准省流', '选较低码率，省流量', expectedRank: 1);

  const AudioQualityPreference(
    this.label,
    this.description, {
    required this.expectedRank,
  });

  final String label;
  final String description;

  /// 达到该档位才算没降级。
  final int expectedRank;

  static AudioQualityPreference fromName(Object? name) {
    for (final value in AudioQualityPreference.values) {
      if (value.name == name) return value;
    }
    return AudioQualityPreference.lossless;
  }

  /// 实际音质低于偏好时给一句简短提示；达标或码率未知时返回 null。
  String? degradeHint(int? bitrate) {
    final rank = qualityRankForBitrate(bitrate);
    if (rank == 0 || rank >= expectedRank) return null;
    return switch (this) {
      AudioQualityPreference.lossless => '无损不可用',
      AudioQualityPreference.high => '高品不可用',
      AudioQualityPreference.standard => null,
    };
  }
}
