import 'dart:math' as math;

import 'local_music_models.dart';

/// 本地歌曲列表排序维度。
enum LocalTrackSortField {
  title,
  artist,
  album,
  duration,
  recentlyAdded,
  format;

  String get label => switch (this) {
    title => '歌名',
    artist => '歌手',
    album => '专辑',
    duration => '时长',
    recentlyAdded => '最近添加',
    format => '格式',
  };

  static LocalTrackSortField? fromName(String? value) {
    for (final field in values) {
      if (field.name == value) return field;
    }
    return null;
  }
}

/// 本地歌曲排序设置：只影响本地列表展示，不修改文件标签。
class LocalTrackSort {
  const LocalTrackSort({
    this.field = LocalTrackSortField.title,
    this.descending = false,
  });

  static const LocalTrackSort defaults = LocalTrackSort();

  final LocalTrackSortField field;
  final bool descending;

  LocalTrackSort copyWith({LocalTrackSortField? field, bool? descending}) =>
      LocalTrackSort(
        field: field ?? this.field,
        descending: descending ?? this.descending,
      );

  String get directionLabel => descending ? '倒序' : '正序';

  String get summaryLabel => '按${field.label}$directionLabel';

  Map<String, Object?> toJson() => <String, Object?>{
    'field': field.name,
    'desc': descending,
  };

  static LocalTrackSort fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final field = LocalTrackSortField.fromName('${raw['field'] ?? ''}');
    if (field == null) return defaults;
    final desc = raw['desc'];
    return LocalTrackSort(field: field, descending: desc == true);
  }

  @override
  bool operator ==(Object other) =>
      other is LocalTrackSort &&
      other.field == field &&
      other.descending == descending;

  @override
  int get hashCode => Object.hash(field, descending);
}

String _normalizeSortText(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();

bool isUnknownLocalAlbum(String album) {
  final normalized = _normalizeSortText(album);
  return normalized.isEmpty ||
      normalized == '未知专辑' ||
      normalized == 'unknown album' ||
      normalized == 'unknown';
}

bool isUnknownLocalArtist(String artist) => _normalizeSortText(artist).isEmpty;

/// 按用户选择排序本地歌曲；缺失值（空歌手/空专辑/未知时长）始终排在最后。
List<LocalMusicTrack> sortLocalTracks(
  List<LocalMusicTrack> tracks,
  LocalTrackSort sort,
) {
  final indexed = <({LocalMusicTrack track, int index})>[];
  for (var i = 0; i < tracks.length; i++) {
    indexed.add((track: tracks[i], index: i));
  }
  int compareNullable(
    String? a,
    String? b,
    int Function(String, String) compare,
  ) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    final result = compare(a, b);
    return sort.descending ? -result : result;
  }

  int compareIntNullable(int? a, int? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    final result = a.compareTo(b);
    return sort.descending ? -result : result;
  }

  indexed.sort((a, b) {
    final ta = a.track;
    final tb = b.track;
    int result;
    switch (sort.field) {
      case LocalTrackSortField.title:
        result = compareNullable(
          _normalizeSortText(ta.displayTitle),
          _normalizeSortText(tb.displayTitle),
          (x, y) => x.compareTo(y),
        );
      case LocalTrackSortField.artist:
        result = compareNullable(
          isUnknownLocalArtist(ta.artist)
              ? null
              : _normalizeSortText(ta.displayArtist),
          isUnknownLocalArtist(tb.artist)
              ? null
              : _normalizeSortText(tb.displayArtist),
          (x, y) => x.compareTo(y),
        );
      case LocalTrackSortField.album:
        result = compareNullable(
          isUnknownLocalAlbum(ta.album) ? null : _normalizeSortText(ta.album),
          isUnknownLocalAlbum(tb.album) ? null : _normalizeSortText(tb.album),
          (x, y) => x.compareTo(y),
        );
      case LocalTrackSortField.duration:
        result = compareIntNullable(
          ta.durationMs > 0 ? ta.durationMs : null,
          tb.durationMs > 0 ? tb.durationMs : null,
        );
      case LocalTrackSortField.recentlyAdded:
        result = compareIntNullable(
          ta.modifiedAtMs > 0 ? ta.modifiedAtMs : null,
          tb.modifiedAtMs > 0 ? tb.modifiedAtMs : null,
        );
      case LocalTrackSortField.format:
        result = compareNullable(
          ta.extension.trim().isEmpty ? null : _normalizeSortText(ta.extension),
          tb.extension.trim().isEmpty ? null : _normalizeSortText(tb.extension),
          (x, y) => x.compareTo(y),
        );
    }
    if (result != 0) return result;
    return a.index.compareTo(b.index);
  });
  return <LocalMusicTrack>[for (final item in indexed) item.track];
}

/// 专辑聚合结果。
class LocalAlbumGroup {
  const LocalAlbumGroup({
    required this.key,
    required this.name,
    required this.tracks,
    required this.coverPath,
    required this.unknown,
    required this.artistLabel,
  });

  final String key;
  final String name;
  final List<LocalMusicTrack> tracks;
  final String coverPath;
  final bool unknown;
  final String artistLabel;

  int get count => tracks.length;

  String get displayTitle => unknown ? '未命名专辑（$count 首）' : name;
}

String localAlbumKey(LocalMusicTrack track) {
  if (isUnknownLocalAlbum(track.album)) return '__unknown_album__';
  return _normalizeSortText(track.album);
}

/// 按专辑名聚合；空专辑 / 未知专辑归到「未命名专辑」，封面优先取已有封面。
List<LocalAlbumGroup> groupLocalAlbums(List<LocalMusicTrack> tracks) {
  final buckets = <String, List<LocalMusicTrack>>{};
  final order = <String>[];
  for (final track in tracks) {
    final key = localAlbumKey(track);
    final list = buckets[key];
    if (list == null) {
      buckets[key] = <LocalMusicTrack>[track];
      order.add(key);
    } else {
      list.add(track);
    }
  }
  final groups = <LocalAlbumGroup>[];
  for (final key in order) {
    final items = buckets[key]!;
    final unknown = key == '__unknown_album__';
    String cover = '';
    for (final item in items) {
      if (item.coverPath.isNotEmpty) {
        cover = item.coverPath;
        break;
      }
    }
    final artists = <String>[];
    for (final item in items) {
      final name = item.displayArtist;
      if (!artists.contains(name)) artists.add(name);
    }
    final artistLabel = artists.length <= 2
        ? artists.join(' / ')
        : '${artists.first} 等 ${artists.length} 位歌手';
    groups.add(
      LocalAlbumGroup(
        key: key,
        name: unknown ? '未命名专辑' : items.first.album.trim(),
        tracks: List<LocalMusicTrack>.unmodifiable(items),
        coverPath: cover,
        unknown: unknown,
        artistLabel: artistLabel,
      ),
    );
  }
  return groups;
}

List<LocalAlbumGroup> sortLocalAlbums(
  List<LocalAlbumGroup> albums, {
  bool descending = false,
}) {
  final indexed = <({LocalAlbumGroup album, int index})>[];
  for (var i = 0; i < albums.length; i++) {
    indexed.add((album: albums[i], index: i));
  }
  indexed.sort((a, b) {
    final aName = _normalizeSortText(a.album.name);
    final bName = _normalizeSortText(b.album.name);
    var result = aName.compareTo(bName);
    if (descending) result = -result;
    if (result != 0) return result;
    return a.index.compareTo(b.index);
  });
  return <LocalAlbumGroup>[for (final item in indexed) item.album];
}

List<LocalAlbumGroup> filterLocalAlbums(
  List<LocalAlbumGroup> albums,
  String query,
) {
  final tokens = _normalizeSortText(query)
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return albums;
  return <LocalAlbumGroup>[
    for (final album in albums)
      if (_matchesAll(
        <String>[
          album.name,
          if (album.unknown) '未命名专辑 未知专辑',
          album.artistLabel,
          for (final track in album.tracks)
            '${track.displayTitle} ${track.displayArtist} ${track.album}',
        ].join(' '),
        tokens,
      ))
        album,
  ];
}

/// 歌手聚合结果。
class LocalArtistGroup {
  const LocalArtistGroup({
    required this.key,
    required this.name,
    required this.tracks,
    required this.coverPath,
    required this.unknown,
    required this.albumCount,
  });

  final String key;
  final String name;
  final List<LocalMusicTrack> tracks;
  final String coverPath;
  final bool unknown;
  final int albumCount;

  int get count => tracks.length;
}

String localArtistKey(LocalMusicTrack track) {
  final artist = track.artist.trim();
  if (artist.isEmpty) return '__unknown_artist__';
  return _normalizeSortText(artist);
}

/// 按歌手字段聚合；空歌手归到未知歌手，多歌手字段不强行拆分；未知歌手排最后。
List<LocalArtistGroup> groupLocalArtists(List<LocalMusicTrack> tracks) {
  final buckets = <String, List<LocalMusicTrack>>{};
  final order = <String>[];
  for (final track in tracks) {
    final key = localArtistKey(track);
    final list = buckets[key];
    if (list == null) {
      buckets[key] = <LocalMusicTrack>[track];
      order.add(key);
    } else {
      list.add(track);
    }
  }
  final groups = <LocalArtistGroup>[];
  for (final key in order) {
    final items = buckets[key]!;
    final unknown = key == '__unknown_artist__';
    String cover = '';
    for (final item in items) {
      if (item.coverPath.isNotEmpty) {
        cover = item.coverPath;
        break;
      }
    }
    final albums = <String>{
      for (final item in items)
        if (!isUnknownLocalAlbum(item.album)) _normalizeSortText(item.album),
    };
    groups.add(
      LocalArtistGroup(
        key: key,
        name: unknown ? '未知歌手' : items.first.artist.trim(),
        tracks: List<LocalMusicTrack>.unmodifiable(items),
        coverPath: cover,
        unknown: unknown,
        albumCount: albums.length,
      ),
    );
  }
  return sortLocalArtists(groups);
}

List<LocalArtistGroup> sortLocalArtists(
  List<LocalArtistGroup> artists, {
  bool descending = false,
}) {
  final indexed = <({LocalArtistGroup artist, int index})>[];
  for (var i = 0; i < artists.length; i++) {
    indexed.add((artist: artists[i], index: i));
  }
  indexed.sort((a, b) {
    if (a.artist.unknown != b.artist.unknown) {
      return a.artist.unknown ? 1 : -1;
    }
    var result = _normalizeSortText(a.artist.name)
        .compareTo(_normalizeSortText(b.artist.name));
    if (descending) result = -result;
    if (result != 0) return result;
    return a.index.compareTo(b.index);
  });
  return <LocalArtistGroup>[for (final item in indexed) item.artist];
}

List<LocalArtistGroup> filterLocalArtists(
  List<LocalArtistGroup> artists,
  String query,
) {
  final tokens = _normalizeSortText(query)
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return artists;
  return <LocalArtistGroup>[
    for (final artist in artists)
      if (_matchesAll(
        <String>[
          artist.name,
          if (artist.unknown) '未知歌手',
          for (final track in artist.tracks)
            '${track.displayArtist} ${track.album} ${track.displayTitle}',
        ].join(' '),
        tokens,
      ))
        artist,
  ];
}

/// 文件夹聚合结果。
class LocalFolderGroup {
  const LocalFolderGroup({
    required this.key,
    required this.name,
    required this.relativePath,
    required this.tracks,
    required this.root,
    required this.readonly,
  });

  final String key;
  final String name;
  final String relativePath;
  final List<LocalMusicTrack> tracks;
  final bool root;
  final bool readonly;

  int get count => tracks.length;

  String get subtitle {
    final base = '$relativePath · $count 首';
    return readonly ? '$base · 只读' : base;
  }
}

const String _kSystemLibraryFolderKey = 'system:apple-music';
const String _kLocalMusicRootKey = 'localmusic:root';
const String _kOtherRootKey = 'other:root';

/// 文件夹归属：优先按 LocalMusic 下的相对目录；Android 等外部路径按所在目录名归属。
List<LocalFolderGroup> groupLocalFolders(List<LocalMusicTrack> tracks) {
  final buckets = <String, List<LocalMusicTrack>>{};
  final meta =
      <
        String,
        ({String name, String relativePath, bool root, bool readonly})
      >{};
  final order = <String>[];
  void addTrack(
    String key,
    LocalMusicTrack track, {
    required String name,
    required String relativePath,
    required bool root,
    required bool readonly,
  }) {
    final list = buckets[key];
    if (list == null) {
      buckets[key] = <LocalMusicTrack>[track];
      meta[key] = (
        name: name,
        relativePath: relativePath,
        root: root,
        readonly: readonly,
      );
      order.add(key);
    } else {
      list.add(track);
    }
  }

  for (final track in tracks) {
    if (track.isSystemLibrary) {
      addTrack(
        _kSystemLibraryFolderKey,
        track,
        name: 'Apple Music 资料库',
        relativePath: '系统资料库曲目',
        root: false,
        readonly: true,
      );
      continue;
    }
    final normalized = track.path.replaceAll('\\', '/');
    final match = RegExp(r'(^|/)LocalMusic/(.*)$').firstMatch(normalized);
    if (match != null) {
      final tail = match.group(2) ?? '';
      final slash = tail.lastIndexOf('/');
      if (slash < 0) {
        addTrack(
          _kLocalMusicRootKey,
          track,
          name: 'LocalMusic（根目录）',
          relativePath: 'LocalMusic',
          root: true,
          readonly: false,
        );
      } else {
        final dir = tail.substring(0, slash);
        final leaf = dir.split('/').last;
        addTrack(
          'localmusic:$dir',
          track,
          name: leaf.isEmpty ? 'LocalMusic（根目录）' : leaf,
          relativePath: 'LocalMusic/$dir',
          root: false,
          readonly: false,
        );
      }
      continue;
    }
    final slash = normalized.lastIndexOf('/');
    if (slash <= 0) {
      addTrack(
        _kOtherRootKey,
        track,
        name: '其他位置',
        relativePath: '其他位置',
        root: true,
        readonly: false,
      );
      continue;
    }
    final parent = normalized.substring(0, slash);
    final leaf = parent.split('/').last;
    addTrack(
      'dir:$parent',
      track,
      name: leaf.isEmpty ? '其他位置' : leaf,
      relativePath: leaf.isEmpty ? '其他位置' : leaf,
      root: false,
      readonly: false,
    );
  }
  final groups = <LocalFolderGroup>[
    for (final key in order)
      LocalFolderGroup(
        key: key,
        name: meta[key]!.name,
        relativePath: meta[key]!.relativePath,
        tracks: List<LocalMusicTrack>.unmodifiable(buckets[key]!),
        root: meta[key]!.root,
        readonly: meta[key]!.readonly,
      ),
  ];
  return sortLocalFolders(groups);
}

/// 文件夹排序：普通目录按名称，根目录靠后，系统资料库固定最后。
List<LocalFolderGroup> sortLocalFolders(
  List<LocalFolderGroup> folders, {
  bool descending = false,
}) {
  int rank(LocalFolderGroup group) {
    if (group.readonly) return 2;
    if (group.root) return 1;
    return 0;
  }

  final indexed = <({LocalFolderGroup folder, int index})>[];
  for (var i = 0; i < folders.length; i++) {
    indexed.add((folder: folders[i], index: i));
  }
  indexed.sort((a, b) {
    final rankDiff = rank(a.folder).compareTo(rank(b.folder));
    if (rankDiff != 0) return rankDiff;
    var result = _normalizeSortText(a.folder.name)
        .compareTo(_normalizeSortText(b.folder.name));
    if (descending) result = -result;
    if (result != 0) return result;
    return a.index.compareTo(b.index);
  });
  return <LocalFolderGroup>[for (final item in indexed) item.folder];
}

List<LocalFolderGroup> filterLocalFolders(
  List<LocalFolderGroup> folders,
  String query,
) {
  final tokens = _normalizeSortText(query)
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return folders;
  return <LocalFolderGroup>[
    for (final folder in folders)
      if (_matchesAll('${folder.name} ${folder.relativePath}', tokens)) folder,
  ];
}

bool _matchesAll(String haystack, List<String> tokens) {
  final normalized = _normalizeSortText(haystack);
  for (final token in tokens) {
    if (!normalized.contains(token)) return false;
  }
  return true;
}

/// 本地合集类型：专辑 / 歌手 / 文件夹共用同一个详情页骨架。
enum LocalCollectionType {
  album,
  artist,
  folder;

  String get label => switch (this) {
    album => '专辑',
    artist => '歌手',
    folder => '文件夹',
  };

  static LocalCollectionType? fromName(String? value) {
    for (final type in values) {
      if (type.name == value) return type;
    }
    return null;
  }
}

String localCollectionLocation(LocalCollectionType type, String key) {
  return Uri(
    path: '/local-music/collection',
    queryParameters: <String, String>{'type': type.name, 'key': key},
  ).toString();
}

int localCoverSeed(String value) {
  var hash = 0;
  for (final code in value.codeUnits) {
    hash = (hash * 31 + code) & 0x7fffffff;
  }
  return math.max(0, hash);
}
