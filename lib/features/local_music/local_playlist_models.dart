import 'local_music_models.dart';

/// 纯本地歌单：只存本机文件路径列表，不参与任何云端同步。
class LocalPlaylist {
  const LocalPlaylist({
    required this.id,
    required this.name,
    required this.paths,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  final String id;
  final String name;
  final List<String> paths;
  final int createdAtMs;
  final int updatedAtMs;

  int get count => paths.length;

  LocalPlaylist copyWith({
    String? name,
    List<String>? paths,
    int? updatedAtMs,
  }) {
    return LocalPlaylist(
      id: id,
      name: name ?? this.name,
      paths: List<String>.unmodifiable(paths ?? this.paths),
      createdAtMs: createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'paths': paths,
    'createdAt': createdAtMs,
    'updatedAt': updatedAtMs,
  };

  static LocalPlaylist? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = '${raw['id'] ?? ''}'.trim();
    final name = '${raw['name'] ?? ''}'.trim();
    if (id.isEmpty || name.isEmpty) return null;
    int readInt(String key) {
      final value = raw[key];
      if (value is num && value.isFinite) return value.toInt();
      return int.tryParse('${value ?? ''}') ?? 0;
    }

    final paths = <String>[];
    final seen = <String>{};
    final rawPaths = raw['paths'];
    if (rawPaths is List) {
      for (final item in rawPaths) {
        final path = '${item ?? ''}'.trim();
        if (path.isNotEmpty && seen.add(path)) paths.add(path);
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    return LocalPlaylist(
      id: id,
      name: name,
      paths: List<String>.unmodifiable(paths),
      createdAtMs: readInt('createdAt') > 0 ? readInt('createdAt') : now,
      updatedAtMs: readInt('updatedAt') > 0 ? readInt('updatedAt') : now,
    );
  }
}

/// 按歌单里保存的路径顺序把曲目解析出来；已不存在于曲库的自动跳过。
List<LocalMusicTrack> resolveLocalPlaylistTracks(
  LocalPlaylist playlist,
  List<LocalMusicTrack> all,
) {
  final byPath = <String, LocalMusicTrack>{for (final t in all) t.path: t};
  final out = <LocalMusicTrack>[];
  for (final path in playlist.paths) {
    final track = byPath[path];
    if (track != null) out.add(track);
  }
  return out;
}
