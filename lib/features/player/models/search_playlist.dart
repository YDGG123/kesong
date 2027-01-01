import 'package:flutter/foundation.dart';

import 'track.dart';

/// 搜索结果里的一张公开歌单（跨平台通用 DTO，平台差异封装在插件的 `data` 里）。
@immutable
class SearchPlaylist {
  const SearchPlaylist({
    required this.source,
    required this.id,
    required this.name,
    this.cover,
    this.creator = '',
    this.trackCount = 0,
    this.playCount = 0,
    this.description = '',
    this.data = const <String, dynamic>{},
  });

  /// 所属平台（用于显式指定读取/播放所用的插件账号）。
  final MusicSource source;

  /// 平台内歌单 id。
  final String id;
  final String name;
  final String? cover;
  final String creator;
  final int trackCount;
  final int playCount;
  final String description;

  /// 插件私有附加字段，宿主不解释，只在打开公开歌单时原样回传。
  final Map<String, dynamic> data;

  String get key => '${source.id}:$id';

  /// 回传给插件 `search@1.getPlaylistTracks` 的公开歌单 DTO。
  Map<String, Object?> toPluginDto() => <String, Object?>{
    'id': id,
    'name': name,
    'coverUrl': cover ?? '',
    'creator': creator,
    'trackCount': trackCount,
    'playCount': playCount,
    'description': description,
    if (data.isNotEmpty) 'data': data,
  };

  /// 本机缓存用序列化（不含封面文件，只存 DTO 字段与 `data` 透传）。
  Map<String, Object?> toJson() => <String, Object?>{
    'source': source.id,
    'id': id,
    'name': name,
    if (cover != null && cover!.trim().isNotEmpty) 'cover': cover,
    'creator': creator,
    'trackCount': trackCount,
    'playCount': playCount,
    'description': description,
    if (data.isNotEmpty) 'data': data,
  };

  /// 解析本机缓存的歌单 DTO；字段不全或 `data` 不是对象时返回 null。
  static SearchPlaylist? fromJson(Object? raw, {MusicSource? source}) {
    if (raw is! Map) return null;
    final rawId = raw['id'];
    final id = rawId is String
        ? rawId.trim()
        : (rawId is num && rawId.isFinite ? rawId.toInt().toString() : '');
    if (id.isEmpty) return null;
    final nameRaw = raw['name'];
    final name = nameRaw is String ? nameRaw.trim() : '';
    if (name.isEmpty) return null;
    final sourceRaw = raw['source'];
    final resolvedSource =
        source ??
        MusicSource.fromId(sourceRaw is String ? sourceRaw.trim() : '');
    int readInt(Object? value) {
      if (value is num && value.isFinite) return value.toInt();
      if (value is String) return int.tryParse(value.trim()) ?? 0;
      return 0;
    }

    final coverRaw = raw['cover'];
    final cover = coverRaw is String && coverRaw.trim().isNotEmpty
        ? coverRaw.trim()
        : null;
    final creatorRaw = raw['creator'];
    final descriptionRaw = raw['description'];
    final data = <String, dynamic>{};
    final rawData = raw['data'];
    if (rawData is Map) {
      rawData.forEach((key, value) => data[key.toString()] = value);
    }
    return SearchPlaylist(
      source: resolvedSource,
      id: id,
      name: name,
      cover: cover,
      creator: creatorRaw is String ? creatorRaw.trim() : '',
      trackCount: readInt(raw['trackCount']),
      playCount: readInt(raw['playCount']),
      description: descriptionRaw is String ? descriptionRaw.trim() : '',
      data: data,
    );
  }
}
