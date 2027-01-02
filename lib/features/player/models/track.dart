import 'package:flutter/foundation.dart';

/// 音源标识（值对象）。内置三源是常量，插件源按字符串 id 动态创建，相等性只按 id。
@immutable
class MusicSource {
  const MusicSource(this.id, [String? label]) : label = label ?? id;

  final String id;
  final String label;

  static const MusicSource kugou = MusicSource('kugou', '酷狗');
  static const MusicSource qq = MusicSource('qq', 'QQ 音乐');
  static const MusicSource kuwo = MusicSource('kuwo', '酷我');
  static const MusicSource netease = MusicSource('netease', '网易云音乐');

  /// 本机音频文件（非插件源、不走在线取流/补源/缓存）。
  static const MusicSource local = MusicSource('local', '本地音乐');

  /// 仅兼容旧代码；新代码不要依赖它，显示名称与颜色一律查 SourceRegistry。
  static const List<MusicSource> values = <MusicSource>[
    kugou,
    qq,
    kuwo,
    netease,
  ];

  /// 未知 id 不再回退酷狗：返回以该 id 为名的对象，由 UI 显示「来源未启用」。
  static MusicSource fromId(String? id) {
    final value = id?.trim() ?? '';
    if (value == local.id) return local;
    for (final source in values) {
      if (source.id == value) return source;
    }
    return MusicSource(value.isEmpty ? 'unknown' : value);
  }

  @override
  bool operator ==(Object other) => other is MusicSource && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'MusicSource($id)';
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
  Track({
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
    Map<String, dynamic> data = const <String, dynamic>{},
    int? cloudAudioId,
    String? cloudFileid,
    KugouAuthTicket? kugouAuthTicket,
    String? kugouHqHash,
    String? kugouSqHash,
    int? addedAt,
    this.alts = const <Track>[],
  }) : data = _buildData(
         data,
         cloudAudioId: cloudAudioId,
         cloudFileid: cloudFileid,
         kugouAuthTicket: kugouAuthTicket,
         kugouHqHash: kugouHqHash,
         kugouSqHash: kugouSqHash,
         addedAt: addedAt,
       );

  /// 迁移期仍在旧扁平 JSON 里出现的 6 个酷狗字段。
  static const List<String> legacyDataKeys = <String>[
    'cloudAudioId',
    'cloudFileid',
    'kugouAuthTicket',
    'kugouHqHash',
    'kugouSqHash',
    'addedAt',
  ];

  static Map<String, dynamic> _buildData(
    Map<String, dynamic> base, {
    int? cloudAudioId,
    String? cloudFileid,
    KugouAuthTicket? kugouAuthTicket,
    String? kugouHqHash,
    String? kugouSqHash,
    int? addedAt,
  }) {
    if (base.isEmpty &&
        cloudAudioId == null &&
        cloudFileid == null &&
        kugouAuthTicket == null &&
        kugouHqHash == null &&
        kugouSqHash == null &&
        addedAt == null) {
      return const <String, dynamic>{};
    }
    final map = <String, dynamic>{...base};
    map['cloudAudioId'] ??= cloudAudioId;
    map['cloudFileid'] ??= cloudFileid;
    map['kugouAuthTicket'] ??= kugouAuthTicket?.toJson();
    map['kugouHqHash'] ??= kugouHqHash;
    map['kugouSqHash'] ??= kugouSqHash;
    map['addedAt'] ??= addedAt;
    map.removeWhere((_, value) => value == null);
    return Map<String, dynamic>.unmodifiable(map);
  }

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

  /// 音源私有附加字段；宿主与 UI 不解释其含义。
  final Map<String, dynamic> data;

  /// 酷狗 album_audio_id，取流时带上。（兼容访问器，读写 [data]）
  int? get cloudAudioId {
    final value = data['cloudAudioId'];
    return value is num ? value.toInt() : null;
  }

  /// 酷狗云歌单里的 fileid，从歌单移除时使用。（兼容访问器）
  String? get cloudFileid {
    final value = data['cloudFileid'];
    return value is String ? value : null;
  }

  /// 酷狗 FM/推荐接口下发的单曲播放票据（普通搜索结果为空）。（兼容访问器）
  KugouAuthTicket? get kugouAuthTicket {
    final value = data['kugouAuthTicket'];
    if (value is KugouAuthTicket) return value;
    return KugouAuthTicket.fromJson(value);
  }

  /// 酷狗高品（320k）与无损（flac）各自对应的文件哈希。（兼容访问器）
  String? get kugouHqHash {
    final value = data['kugouHqHash'];
    return value is String ? value : null;
  }

  String? get kugouSqHash {
    final value = data['kugouSqHash'];
    return value is String ? value : null;
  }

  /// 酷狗云歌单/我喜欢的收藏时间（Unix 秒）。（兼容访问器）
  int? get addedAt {
    final value = data['addedAt'];
    return value is num ? value.toInt() : null;
  }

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
    Map<String, dynamic>? data,
    int? cloudAudioId,
    String? cloudFileid,
    KugouAuthTicket? kugouAuthTicket,
    String? kugouHqHash,
    String? kugouSqHash,
    int? addedAt,
    List<Track>? alts,
  }) {
    final baseData = data ?? this.data;
    final nextData = <String, dynamic>{...baseData};
    if (cloudAudioId != null) nextData['cloudAudioId'] = cloudAudioId;
    if (cloudFileid != null) nextData['cloudFileid'] = cloudFileid;
    if (kugouAuthTicket != null) {
      nextData['kugouAuthTicket'] = kugouAuthTicket.toJson();
    }
    if (kugouHqHash != null) nextData['kugouHqHash'] = kugouHqHash;
    if (kugouSqHash != null) nextData['kugouSqHash'] = kugouSqHash;
    if (addedAt != null) nextData['addedAt'] = addedAt;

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
      data: nextData,
      alts: alts ?? this.alts,
    );
  }

  Map<String, dynamic> toJson() {
    final out = <String, dynamic>{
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
    };
    if (data.isNotEmpty) out['data'] = data;
    if (source.id == MusicSource.kugou.id) {
      // 迁移期双写旧扁平字段，保证降级安装旧版本仍可读。
      out['cloudAudioId'] = cloudAudioId;
      if (cloudFileid != null) out['cloudFileid'] = cloudFileid;
      if (kugouAuthTicket != null) {
        out['kugouAuthTicket'] = kugouAuthTicket!.toJson();
      }
      if (kugouHqHash != null) out['kugouHqHash'] = kugouHqHash;
      if (kugouSqHash != null) out['kugouSqHash'] = kugouSqHash;
      if (addedAt != null) out['addedAt'] = addedAt;
    }
    if (alts.isNotEmpty) {
      out['alts'] = alts.take(3).map((item) => item.toJson()).toList();
    }
    return out;
  }

  static Track? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final ref = raw['ref'];
    final title = raw['title'];
    if (id is! String || ref is! String || title is! String) return null;
    final durationRaw = raw['duration'];
    final data = <String, dynamic>{};
    final dataRaw = raw['data'];
    if (dataRaw is Map) {
      for (final entry in dataRaw.entries) {
        final key = entry.key;
        if (key is String) data[key] = entry.value;
      }
    }
    // 旧数据：6 个酷狗字段在顶层，读的时候搬进 data。
    for (final key in legacyDataKeys) {
      if (!data.containsKey(key) && raw[key] != null) {
        data[key] = raw[key];
      }
    }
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
      data: data,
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
    this.backupUrls = const <String>[],
    this.lineSource,
    this.lineLabel,
  });

  final String url;

  /// 同一解析结果里的备用音频直链（如酷狗接口返回的 backupUrl）。
  final List<String> backupUrls;
  final String format;
  final int? bitrate;
  final Map<String, String> headers;

  /// 会员曲/版权限制下，接口只给了十几秒试听片段（按大小÷时长反推码率 < 40kbps）。
  final bool partial;

  /// 插件/LX 自报的实际线路平台（如插件自搜返回 `viaSource: kugou`）。
  final MusicSource? lineSource;

  /// 插件/LX 自报的线路展示文案（可选）。
  final String? lineLabel;
}
