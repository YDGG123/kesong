import 'dart:math' as math;

import '../player/models/track.dart';

/// 本机音频文件解析后的曲目信息。
class LocalMusicTrack {
  const LocalMusicTrack({
    required this.id,
    required this.path,
    required this.fileName,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.sizeBytes,
    required this.modifiedAtMs,
    required this.extension,
    this.mimeType = '',
    this.coverPath = '',
  });

  final String id;
  final String path;
  final String fileName;
  final String title;
  final String artist;
  final String album;
  final int durationMs;
  final int sizeBytes;
  final int modifiedAtMs;

  /// 小写扩展名，不含点，如 `mp3`、`flac`。
  final String extension;
  final String mimeType;

  /// 内嵌封面抽出来落盘的本地图片路径；为空表示没有封面。
  final String coverPath;

  /// iOS 系统音乐资料库曲目：path 为 ipod-library:// URL，只能播放不能改文件。
  bool get isSystemLibrary => path.startsWith('ipod-library://');

  /// 只替换封面路径的副本（用于同专辑缺封面曲目复用封面）。
  LocalMusicTrack withCoverPath(String value) => LocalMusicTrack(
    id: id,
    path: path,
    fileName: fileName,
    title: title,
    artist: artist,
    album: album,
    durationMs: durationMs,
    sizeBytes: sizeBytes,
    modifiedAtMs: modifiedAtMs,
    extension: extension,
    mimeType: mimeType,
    coverPath: value,
  );

  String get displayArtist => artist.trim().isEmpty ? '未知歌手' : artist.trim();

  /// 列表展示与排序用标题：标签为空时退回文件名（去掉扩展名）。
  String get displayTitle {
    final trimmed = title.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final name = fileName.trim();
    if (name.isEmpty) return '';
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  String get formatLabel {
    final ext = extension.trim().toUpperCase();
    return ext.isEmpty ? '音频' : ext;
  }

  String get durationLabel => formatLocalDuration(durationMs);

  /// 转为播放器队列里的 Track；本地播放只认 [Track.data] 里的 `localPath`。
  Track toTrack() {
    final trimmedTitle = title.trim();
    return Track(
      id: 'local:$id',
      source: MusicSource.local,
      title: trimmedTitle.isEmpty ? fileName : trimmedTitle,
      artist: displayArtist,
      ref: path,
      album: album.trim().isEmpty ? null : album.trim(),
      duration: durationMs > 0 ? durationMs / 1000.0 : null,
      data: <String, dynamic>{
        'localId': id,
        'localPath': path,
        'localFileName': fileName,
        'localExt': extension,
        if (mimeType.isNotEmpty) 'localMime': mimeType,
        if (coverPath.isNotEmpty) 'localCoverPath': coverPath,
      },
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'path': path,
    'fileName': fileName,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
    'size': sizeBytes,
    'modifiedAt': modifiedAtMs,
    'ext': extension,
    if (mimeType.isNotEmpty) 'mime': mimeType,
    if (coverPath.isNotEmpty) 'coverPath': coverPath,
  };

  static LocalMusicTrack? fromJson(Object? raw) {
    if (raw is! Map) return null;
    String readString(String key) => '${raw[key] ?? ''}'.trim();
    int readInt(String key) {
      final value = raw[key];
      if (value is num && value.isFinite) return value.toInt();
      return int.tryParse('${value ?? ''}') ?? 0;
    }

    final id = readString('id');
    final path = readString('path');
    if (id.isEmpty || path.isEmpty) return null;
    final fileName = readString('fileName');
    final title = readString('title');
    return LocalMusicTrack(
      id: id,
      path: path,
      fileName: fileName.isEmpty ? _fileNameOf(path) : fileName,
      title: title,
      artist: readString('artist'),
      album: readString('album'),
      durationMs: math.max(0, readInt('durationMs')),
      sizeBytes: math.max(0, readInt('size')),
      modifiedAtMs: math.max(0, readInt('modifiedAt')),
      extension: readString('ext').toLowerCase(),
      mimeType: readString('mime'),
      coverPath: readString('coverPath'),
    );
  }
}

String _fileNameOf(String path) {
  final normalized = path.replaceAll('\\', '/');
  final slash = normalized.lastIndexOf('/');
  return slash >= 0 ? normalized.substring(slash + 1) : normalized;
}

/// 把毫秒时长格式化为 `mm:ss` / `h:mm:ss`；未知时长显示 `--:--`。
String formatLocalDuration(int milliseconds) {
  if (milliseconds <= 0) return '--:--';
  final totalSeconds = (milliseconds / 1000).round();
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '${two(minutes)}:${two(seconds)}';
}

String normalizeLocalSearchText(String value) {
  return value.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
}

int _fieldScore(String field, String token, int base) {
  if (field.isEmpty) return -1;
  if (field == token) return base;
  if (field.startsWith(token)) return base + 1;
  if (field.contains(token)) return base + 2;
  return -1;
}

int? _matchScore(LocalMusicTrack track, List<String> tokens) {
  final title = normalizeLocalSearchText(track.title);
  final artist = normalizeLocalSearchText(track.artist);
  final album = normalizeLocalSearchText(track.album);
  final fileName = normalizeLocalSearchText(track.fileName);
  final stem = fileName.contains('.')
      ? fileName.substring(0, fileName.lastIndexOf('.'))
      : fileName;
  final haystack = '$title $artist $album $fileName';
  var total = 0;
  for (final token in tokens) {
    if (!haystack.contains(token)) return null;
    var best = 100;
    final candidates = <int>[
      _fieldScore(title, token, 0),
      _fieldScore(stem, token, 6),
      _fieldScore(artist, token, 10),
      _fieldScore(album, token, 20),
      _fieldScore(fileName, token, 30),
    ];
    for (final score in candidates) {
      if (score >= 0 && score < best) best = score;
    }
    total += best;
  }
  return total;
}

/// 本地音乐搜索：空格分词后每个词都要命中歌名/歌手/专辑/文件名，按匹配位置排序。
List<LocalMusicTrack> filterLocalTracks(
  List<LocalMusicTrack> tracks,
  String query,
) {
  final normalized = normalizeLocalSearchText(query);
  if (normalized.isEmpty) return tracks;
  final tokens = normalized
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toList(growable: false);
  if (tokens.isEmpty) return tracks;
  final ranked = <({LocalMusicTrack track, int score, int index})>[];
  for (var i = 0; i < tracks.length; i++) {
    final track = tracks[i];
    final score = _matchScore(track, tokens);
    if (score != null) ranked.add((track: track, score: score, index: i));
  }
  ranked.sort((a, b) {
    final byScore = a.score.compareTo(b.score);
    if (byScore != 0) return byScore;
    final byTitle = normalizeLocalSearchText(a.track.title)
        .compareTo(normalizeLocalSearchText(b.track.title));
    if (byTitle != 0) return byTitle;
    return a.index.compareTo(b.index);
  });
  return <LocalMusicTrack>[for (final item in ranked) item.track];
}

/// 同专辑封面复用：专辑名非空且某首已有封面时，给同专辑缺封面的曲目补上同一张封面。
List<LocalMusicTrack> fillLocalAlbumCovers(List<LocalMusicTrack> tracks) {
  String albumKey(LocalMusicTrack t) =>
      t.album.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final coversByAlbum = <String, String>{};
  for (final t in tracks) {
    if (t.coverPath.isEmpty) continue;
    final key = albumKey(t);
    if (key.isNotEmpty) coversByAlbum.putIfAbsent(key, () => t.coverPath);
  }
  if (coversByAlbum.isEmpty) return tracks;
  return <LocalMusicTrack>[
    for (final t in tracks)
      if (t.coverPath.isEmpty && coversByAlbum[albumKey(t)] != null)
        t.withCoverPath(coversByAlbum[albumKey(t)]!)
      else
        t,
  ];
}
