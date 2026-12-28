import '../models/song_match.dart';
import '../models/track.dart';

/// 跨平台线路候选的高置信匹配器。
///
/// 规则：歌名标准化一致 + 歌手匹配 + 双方都有时长且差值不超过容限；
/// 版本噪声（Live / 伴奏 / 翻唱 / Remix 等）双方必须一致，缺时长或版本可疑时宁可不接，
/// 避免把翻唱 / Live / 伴奏播错。
class CrossPlatformMatchMatcher {
  const CrossPlatformMatchMatcher({this.maxDurationDiffSeconds = 8});

  final double maxDurationDiffSeconds;

  static final RegExp _versionToken = RegExp(
    r'(live|现场|演唱会|伴奏|instrumental|karaoke|卡拉ok|ktv|翻唱|cover|remix|混音|dj|加速|减速|降调|升调|片段|试听|demo|acoustic|unplugged|纯音乐|钢琴版|吉他版|女声版|男声版)',
    caseSensitive: false,
  );

  /// 提取歌名里的版本噪声标记（标准化为小写英文/原词）。
  Set<String> versionTokens(String title) {
    final out = <String>{};
    for (final match in _versionToken.allMatches(title)) {
      final raw = match.group(1)!.toLowerCase();
      final normalized = switch (raw) {
        'live' || '现场' || '演唱会' => 'live',
        '伴奏' || 'instrumental' || '卡拉ok' || 'ktv' => 'instrumental',
        '翻唱' || 'cover' => 'cover',
        'remix' || '混音' => 'remix',
        'dj' => 'dj',
        '加速' => 'speedup',
        '减速' => 'slowdown',
        '降调' => 'pitchdown',
        '升调' => 'pitchup',
        '片段' || '试听' => 'clip',
        '纯音乐' || '钢琴版' || '吉他版' => 'instrumental_music',
        _ => raw,
      };
      out.add(normalized);
    }
    return out;
  }

  bool isHighConfidenceMatch(Track origin, Track candidate) {
    final originTitle = _baseTitle(origin.title);
    final candidateTitle = _baseTitle(candidate.title);
    if (originTitle.isEmpty || originTitle != candidateTitle) return false;

    final originArtist = normSongArtist(origin.artist);
    final candidateArtist = normSongArtist(candidate.artist);
    if (originArtist.isEmpty || candidateArtist.isEmpty) return false;
    if (!originArtist.contains(candidateArtist) &&
        !candidateArtist.contains(originArtist)) {
      return false;
    }

    final originDuration = origin.duration;
    final candidateDuration = candidate.duration;
    if (originDuration == null ||
        candidateDuration == null ||
        originDuration <= 0 ||
        candidateDuration <= 0) {
      return false;
    }
    if ((originDuration - candidateDuration).abs() > maxDurationDiffSeconds) {
      return false;
    }

    final originVersions = versionTokens(origin.title);
    final candidateVersions = versionTokens(candidate.title);
    if (originVersions.length != candidateVersions.length) return false;
    if (!originVersions.containsAll(candidateVersions)) return false;

    if (candidate.ref.trim().isEmpty) return false;
    return true;
  }

  /// 歌名主体：去掉版本噪声词与括号备注后再标准化，
  /// 让「晴天 Remix」「晴天 (Live)」这类不同后缀写法能和主体歌名对上，
  /// 版本差异再交给 [versionTokens] 严格校验。
  String _baseTitle(String title) =>
      normSongTitle(title.replaceAll(_versionToken, ''));
}
