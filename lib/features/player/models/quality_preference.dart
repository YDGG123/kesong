/// 是否为 FLAC 无损容器标识。
bool isFlacFormat(String? format) =>
    format != null && format.trim().toLowerCase().startsWith('flac');

/// 实际播放音质换算：用真实码率说话，不照抄搜索页标称的「无损/HQ」。
String qualityLabelForBitrate(int? bitrate, {String? format}) {
  final rank = qualityRankForBitrate(bitrate, format: format);
  return switch (rank) {
    3 => '无损',
    2 => '高品',
    1 => '标准',
    _ => '',
  };
}

/// 0 = 未知，1 = 标准，2 = 高品，3 = 无损。
int bitrateForQualityRank(int? rank) {
  return switch (rank) {
    3 => 700000,
    2 => 320000,
    1 => 128000,
    _ => 0,
  };
}

int qualityRankForBitrate(int? bitrate, {String? format}) {
  if (isFlacFormat(format)) return 3;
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

  /// 界面短标签：搜索音质胶囊、单曲指定和下载提示统一使用。
  String get shortLabel => switch (this) {
    AudioQualityPreference.lossless => '无损',
    AudioQualityPreference.high => '高品',
    AudioQualityPreference.standard => '标准',
  };

  static AudioQualityPreference? tryFromName(Object? name) {
    for (final value in AudioQualityPreference.values) {
      if (value.name == name) return value;
    }
    return null;
  }

  static AudioQualityPreference fromName(Object? name) {
    return tryFromName(name) ?? AudioQualityPreference.high;
  }

  /// 实际音质低于偏好时给一句简短提示；达标或码率未知时返回 null。
  String? degradeHint(int? bitrate, {String? format}) {
    final rank = qualityRankForBitrate(bitrate, format: format);
    if (rank == 0 || rank >= expectedRank) return null;
    return switch (this) {
      AudioQualityPreference.lossless => '无损不可用',
      AudioQualityPreference.high => '高品不可用',
      AudioQualityPreference.standard => null,
    };
  }
}

/// 本次播放实际采用音质档位的来源：普通全局设置、搜索页覆盖或单曲指定。
enum PlaybackQualityOrigin { global, searchAudition, pinned }
