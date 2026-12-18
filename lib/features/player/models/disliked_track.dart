import 'package:flutter/foundation.dart';

import 'song_match.dart';
import 'track.dart';

/// 一首被标为「不喜欢」的歌。
@immutable
class DislikedTrack {
  const DislikedTrack({
    required this.ref,
    required this.title,
    required this.artist,
    required this.at,
    this.mixsongid = '',
    this.synced = false,
  });

  /// 酷狗 FileHash（小写）；没匹配到酷狗条目时为空串。
  final String ref;
  final String title;
  final String artist;

  /// 毫秒时间戳。
  final int at;
  final String mixsongid;

  /// 是否已写入酷狗账号黑名单（官方条目或刚同步成功）。
  final bool synced;

  String get displayName => artist.isEmpty ? title : '$title - $artist';

  /// 官方黑名单条目里的名称格式是「歌手 - 歌名」。
  String get officialName => artist.isEmpty ? title : '$artist - $title';

  bool matches(Track track) {
    if (track.source == MusicSource.kugou && ref.isNotEmpty) {
      return track.ref.toLowerCase() == ref;
    }
    return sameSongFields(title, artist, track.title, track.artist);
  }

  bool sameEntry(DislikedTrack other) {
    if (ref.isNotEmpty && other.ref.isNotEmpty) return ref == other.ref;
    return sameSongFields(title, artist, other.title, other.artist);
  }

  DislikedTrack copyWith({
    String? ref,
    String? title,
    String? artist,
    int? at,
    String? mixsongid,
    bool? synced,
  }) {
    return DislikedTrack(
      ref: ref ?? this.ref,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      at: at ?? this.at,
      mixsongid: mixsongid ?? this.mixsongid,
      synced: synced ?? this.synced,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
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
    return DislikedTrack(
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
      ref: hash,
      title: title,
      artist: artist,
      at: seconds > 0 ? seconds * 1000 : 0,
      mixsongid: mixsongid.trim(),
      synced: true,
    );
  }
}
