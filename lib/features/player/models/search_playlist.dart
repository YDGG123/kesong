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
}
