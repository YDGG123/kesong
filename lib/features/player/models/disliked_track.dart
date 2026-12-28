import 'package:flutter/foundation.dart';

import 'song_match.dart';
import 'track.dart';

/// 旧版本地条目的默认归属来源（旧版只有酷狗账号支持官方「不喜欢」同步）。
const String kLegacyDislikeSourceId = 'kugou';

/// 取一首歌在当前来源官方「不喜欢」接口里的条目标识（保留原始大小写，
/// 写官方接口时原样传递；入库和比较时再统一转小写）。
///
/// 约定：插件在歌曲 DTO 的 `data.dislikeRef` 里给出官方条目 id（例如 QQ 音乐的
/// 数字歌曲 id）时优先使用；QQ 音乐旧数据回退 `data.qqSongId`；其余来源回退
/// `track.ref`（酷狗 FileHash 等）。没有可用标识时返回空串。
String trackOfficialDislikeRef(Track track) {
  final explicit = track.data['dislikeRef'];
  if (explicit != null) {
    final value = '$explicit'.trim();
    if (value.isNotEmpty) return value;
  }
  if (track.source.id == 'qq') {
    final songId = track.data['qqSongId'];
    if (songId != null) {
      final value = '$songId'.trim();
      if (value.isNotEmpty && value != '0') return value;
    }
  }
  return track.ref.trim();
}

/// 一首被标为「不喜欢」的歌。
///
/// 列表按账号来源隔离：`sourceId` 记录这条属于哪个平台账号（`kugou` / `qq` / …），
/// 只会同步到该平台自己的官方账号黑名单。`ref` 是官方接口里的条目标识
/// （酷狗 FileHash、QQ 音乐数字歌曲 id 等，小写），跨源没匹配到时为空，只在本机生效。
@immutable
class DislikedTrack {
  const DislikedTrack({
    this.sourceId = kLegacyDislikeSourceId,
    required this.ref,
    required this.title,
    required this.artist,
    required this.at,
    this.mixsongid = '',
    this.synced = false,
  });

  /// 所属账号来源（平台）。
  final String sourceId;

  /// 官方条目标识（酷狗 FileHash / QQ 音乐数字歌曲 id 等，小写）；没匹配到时为空串。
  final String ref;
  final String title;
  final String artist;

  /// 毫秒时间戳。
  final int at;
  final String mixsongid;

  /// 是否已写入该来源账号的黑名单（官方条目或刚同步成功）。
  final bool synced;

  String get displayName => artist.isEmpty ? title : '$title - $artist';

  /// 官方黑名单条目里的名称格式是「歌手 - 歌名」。
  String get officialName => artist.isEmpty ? title : '$artist - $title';

  bool matches(Track track) {
    if (ref.isNotEmpty && track.source.id == sourceId) {
      final trackRef = trackOfficialDislikeRef(track).toLowerCase();
      if (trackRef.isNotEmpty && trackRef == ref) return true;
    }
    return sameSongFields(title, artist, track.title, track.artist);
  }

  bool sameEntry(DislikedTrack other) {
    if (ref.isNotEmpty && other.ref.isNotEmpty) return ref == other.ref;
    return sameSongFields(title, artist, other.title, other.artist);
  }

  DislikedTrack copyWith({
    String? sourceId,
    String? ref,
    String? title,
    String? artist,
    int? at,
    String? mixsongid,
    bool? synced,
  }) {
    return DislikedTrack(
      sourceId: sourceId ?? this.sourceId,
      ref: ref ?? this.ref,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      at: at ?? this.at,
      mixsongid: mixsongid ?? this.mixsongid,
      synced: synced ?? this.synced,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'src': sourceId,
    'ref': ref,
    'title': title,
    'artist': artist,
    'at': at,
    'm': mixsongid,
    'synced': synced,
  };

  static DislikedTrack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final ref = '${raw['ref'] ?? ''}'.trim().toLowerCase();
    final title = '${raw['title'] ?? ''}'.trim();
    final artist = '${raw['artist'] ?? ''}'.trim();
    if (title.isEmpty && artist.isEmpty && ref.isEmpty) return null;
    final atRaw = raw['at'];
    // 旧数据没有 src：留空，由控制器按当前账号来源认领迁移。
    final sourceId = '${raw['src'] ?? ''}'.trim();
    return DislikedTrack(
      sourceId: sourceId,
      ref: ref,
      title: title,
      artist: artist,
      at: atRaw is num ? atRaw.toInt() : 0,
      mixsongid: '${raw['m'] ?? ''}'.trim(),
      synced: raw['synced'] == true,
    );
  }

  /// 把官方黑名单的条目转成模型：名称按「歌手 - 歌名」拆分。
  factory DislikedTrack.fromOfficial({
    String sourceId = kLegacyDislikeSourceId,
    required String ref,
    required String name,
    String mixsongid = '',
    String atSeconds = '',
  }) {
    final hash = ref.trim().toLowerCase();
    final text = name.trim();
    var artist = '';
    var title = text;
    final sep = text.indexOf(' - ');
    if (sep > 0) {
      artist = text.substring(0, sep).trim();
      title = text.substring(sep + 3).trim();
    }
    final seconds = int.tryParse(atSeconds.trim()) ?? 0;
    return DislikedTrack(
      sourceId: sourceId,
      ref: hash,
      title: title,
      artist: artist,
      at: seconds > 0 ? seconds * 1000 : 0,
      mixsongid: mixsongid.trim(),
      synced: true,
    );
  }
}
