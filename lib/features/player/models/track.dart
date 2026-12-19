import 'package:flutter/foundation.dart';

/// 音源标识。M1 先接酷狗，M2 扩到 QQ / 酷我。
enum MusicSource {
  kugou('kugou', '酷狗'),
  qq('qq', 'QQ 音乐'),
  kuwo('kuwo', '酷我');

  const MusicSource(this.id, this.label);

  final String id;
  final String label;

  static MusicSource fromId(String? id) {
    return MusicSource.values.firstWhere(
      (source) => source.id == id,
      orElse: () => MusicSource.kugou,
    );
  }
}

/// 酷狗私人 FM 等场景下发的播放票据，取流时原样交给 `/tracker/v5/url`。
@immutable
class KugouAuthTicket {
  const KugouAuthTicket({
    required this.auth,
    required this.openTime,
    required this.moduleId,
  });

  final String auth;
  final int openTime;
  final int moduleId;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'auth': auth,
    'openTime': openTime,
    'moduleId': moduleId,
  };

  static KugouAuthTicket? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final auth = '${raw['auth'] ?? ''}';
    final openTime = raw['openTime'] is num
        ? (raw['openTime'] as num).toInt()
        : int.tryParse('${raw['openTime'] ?? ''}') ?? 0;
    final moduleId = raw['moduleId'] is num
        ? (raw['moduleId'] as num).toInt()
        : int.tryParse('${raw['moduleId'] ?? ''}') ?? 0;
    if (auth.isEmpty || openTime <= 0) return null;
    return KugouAuthTicket(
      auth: auth,
      openTime: openTime,
      moduleId: moduleId > 0 ? moduleId : 51,
    );
  }
}

/// 一首歌的元数据。纯数据、可序列化，便于队列持久化与测试。
@immutable
class Track {
  const Track({
    required this.id,
    required this.source,
    required this.title,
    required this.artist,
    required this.ref,
    this.album,
    this.cover,
    this.duration,
    this.quality,
    this.vip = false,
    this.cloudAudioId,
    this.cloudFileid,
    this.kugouAuthTicket,
    this.kugouHqHash,
    this.kugouSqHash,
    this.addedAt,
    this.alts = const <Track>[],
  });

  /// 全局唯一：`source:ref`
  final String id;
  final MusicSource source;
  final String title;
  final String artist;
  final String? album;
  final String? cover;

  /// 秒；0 表示未知。
  final double? duration;
  final String? quality;
  final bool vip;

  /// 音源内部标识（酷狗为 FileHash）。
  final String ref;

  /// 酷狗 album_audio_id，取流时带上。
  final int? cloudAudioId;

  /// 酷狗云歌单里的 fileid，从歌单移除时使用。
  final String? cloudFileid;

  /// 酷狗 FM/推荐接口下发的单曲播放票据（普通搜索结果为空）。
  final KugouAuthTicket? kugouAuthTicket;

  /// 酷狗高品（320k）与无损（flac）各自对应的文件哈希。
  final String? kugouHqHash;
  final String? kugouSqHash;

  /// 酷狗云歌单/我喜欢的收藏时间（Unix 秒），用于按收藏顺序排序。
  final int? addedAt;

  /// 同曲的其他音源镜像（合并搜索结果时生成，最多保留 3 个）。
  final List<Track> alts;

  String get sourceLabel => source.label;

  Duration get durationOrZero =>
      Duration(milliseconds: ((duration ?? 0) * 1000).round());

  Track copyWith({
    String? title,
    String? artist,
    String? album,
    String? cover,
    double? duration,
    String? quality,
    bool? vip,
    int? cloudAudioId,
    String? cloudFileid,
    KugouAuthTicket? kugouAuthTicket,
    String? kugouHqHash,
    String? kugouSqHash,
    int? addedAt,
    List<Track>? alts,
  }) {
    return Track(
      id: id,
      source: source,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      ref: ref,
      album: album ?? this.album,
      cover: cover ?? this.cover,
      duration: duration ?? this.duration,
      quality: quality ?? this.quality,
      vip: vip ?? this.vip,
      cloudAudioId: cloudAudioId ?? this.cloudAudioId,
      cloudFileid: cloudFileid ?? this.cloudFileid,
      kugouAuthTicket: kugouAuthTicket ?? this.kugouAuthTicket,
      kugouHqHash: kugouHqHash ?? this.kugouHqHash,
      kugouSqHash: kugouSqHash ?? this.kugouSqHash,
      addedAt: addedAt ?? this.addedAt,
      alts: alts ?? this.alts,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'source': source.id,
    'title': title,
    'artist': artist,
    'album': album,
    'cover': cover,
    'duration': duration,
    'quality': quality,
    'vip': vip,
    'ref': ref,
    'cloudAudioId': cloudAudioId,
    if (cloudFileid != null) 'cloudFileid': cloudFileid,
    if (kugouAuthTicket != null) 'kugouAuthTicket': kugouAuthTicket!.toJson(),
    if (kugouHqHash != null) 'kugouHqHash': kugouHqHash,
    if (kugouSqHash != null) 'kugouSqHash': kugouSqHash,
    if (addedAt != null) 'addedAt': addedAt,
    if (alts.isNotEmpty)
      'alts': alts.take(3).map((item) => item.toJson()).toList(),
  };

  static Track? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final ref = raw['ref'];
    final title = raw['title'];
    if (id is! String || ref is! String || title is! String) return null;
    final durationRaw = raw['duration'];
    return Track(
      id: id,
      source: MusicSource.fromId(raw['source'] as String?),
      title: title,
      artist: raw['artist'] as String? ?? '未知歌手',
      ref: ref,
      album: raw['album'] as String?,
      cover: raw['cover'] as String?,
      duration: durationRaw is num ? durationRaw.toDouble() : null,
      quality: raw['quality'] as String?,
      vip: raw['vip'] == true,
      cloudAudioId: raw['cloudAudioId'] is num
          ? (raw['cloudAudioId'] as num).toInt()
          : null,
      cloudFileid: raw['cloudFileid'] as String?,
      kugouAuthTicket: KugouAuthTicket.fromJson(raw['kugouAuthTicket']),
      kugouHqHash: raw['kugouHqHash'] as String?,
      kugouSqHash: raw['kugouSqHash'] as String?,
      addedAt: raw['addedAt'] is num ? (raw['addedAt'] as num).toInt() : null,
      alts: _parseAlts(raw['alts']),
    );
  }

  static List<Track> _parseAlts(Object? raw) {
    if (raw is! List) return const <Track>[];
    final result = <Track>[];
    for (final item in raw.take(3)) {
      final parsed = Track.fromJson(item);
      if (parsed != null) {
        result.add(parsed.copyWith(alts: const <Track>[]));
      }
    }
    return List<Track>.unmodifiable(result);
  }

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'Track($id, $title - $artist)';
}

/// 解析后的播放地址。
@immutable
class PlayUrl {
  const PlayUrl({
    required this.url,
    this.format = 'mp3',
    this.bitrate,
    this.headers = const <String, String>{},
    this.partial = false,
  });

  final String url;
  final String format;
  final int? bitrate;
  final Map<String, String> headers;

  /// 会员曲/版权限制下，接口只给了十几秒试听片段（按大小÷时长反推码率 < 40kbps）。
  final bool partial;
}
