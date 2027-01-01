import 'dart:convert';

import '../../player/data/audio_format_guard.dart';
import '../../player/data/community_resolvers.dart';
import '../../player/data/kesong_http.dart';
import '../../player/data/platform_adapters.dart';
import '../../player/data/play_probe.dart';
import '../../player/data/source_models.dart';
import '../../player/models/quality_preference.dart';
import '../../player/models/search_playlist.dart';
import '../../player/models/track.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import '../runtime/plugin_runtime.dart';
import 'plugin_upstream_throttle.dart';

/// Song DTO 的 `data` 上限（UTF-8 字节）。
const int kMaxSongDataBytes = 16 * 1024;

/// 插件返回的歌曲 DTO 不合规时的原因记录器。
typedef SongRejectLogger = void Function(String reason);

/// 歌单 DTO 的 `data` 上限（UTF-8 字节）。
const int kMaxPlaylistDataBytes = 16 * 1024;

/// 插件 → 宿主的公开歌单 DTO 转成 [SearchPlaylist]；不合规返回 null。
SearchPlaylist? parsePlaylistDto(
  Object? raw, {
  required String sourceId,
  required MusicSource source,
  SongRejectLogger? onReject,
}) {
  void reject(String reason) => onReject?.call(reason);
  if (raw is! Map) {
    reject('歌单不是对象');
    return null;
  }
  final rawId = raw['id'];
  final id = rawId is String
      ? rawId.trim()
      : (rawId is num && rawId.isFinite ? rawId.toInt().toString() : '');
  if (id.isEmpty) {
    reject('歌单缺少 id');
    return null;
  }
  final nameRaw = raw['name'];
  final name = nameRaw is String ? nameRaw.trim() : '';
  if (name.isEmpty) {
    reject('歌单「$id」缺少名称');
    return null;
  }
  int readInt(Object? value) {
    if (value is num && value.isFinite) return value.toInt();
    if (value is String) return int.tryParse(value.trim()) ?? 0;
    return 0;
  }

  final coverRaw = raw['coverUrl'] ?? raw['cover'];
  final cover = coverRaw is String && coverRaw.trim().isNotEmpty
      ? coverRaw.trim()
      : null;
  final creatorRaw = raw['creator'];
  final creator = creatorRaw is String ? creatorRaw.trim() : '';
  final descriptionRaw = raw['description'];
  final description = descriptionRaw is String ? descriptionRaw.trim() : '';
  final data = <String, dynamic>{};
  final dataRaw = raw['data'];
  if (dataRaw is Map) {
    try {
      final encoded = jsonEncode(dataRaw);
      if (utf8.encode(encoded).length > kMaxPlaylistDataBytes) {
        reject('歌单「$id」的 data 超过 16 KB，已丢弃');
        return null;
      }
      final decoded = jsonDecode(encoded);
      if (decoded is Map) {
        decoded.forEach((key, value) => data[key.toString()] = value);
      }
    } on JsonUnsupportedObjectError {
      reject('歌单「$id」的 data 不能序列化，已丢弃');
      return null;
    }
  }
  return SearchPlaylist(
    source: source,
    id: id,
    name: name,
    cover: cover,
    creator: creator,
    trackCount: readInt(raw['trackCount']),
    playCount: readInt(raw['playCount']),
    description: description,
    data: data,
  );
}

/// 插件 → 宿主的 Song DTO 转成 [Track]；不合规返回 null 并通过 [onReject] 说明原因。
Track? parseSongDto(
  Object? raw, {
  required String sourceId,
  required MusicSource source,
  SongRejectLogger? onReject,
}) {
  void reject(String reason) => onReject?.call(reason);
  if (raw is! Map) {
    reject('歌曲不是对象');
    return null;
  }
  final id = raw['id'];
  if (id is! String || id.trim().isEmpty) {
    reject('歌曲缺少 id');
    return null;
  }
  final title = raw['title'];
  if (title is! String || title.trim().isEmpty) {
    reject('歌曲「${id.trim()}」缺少标题');
    return null;
  }
  final ref = id.trim();
  final artistsRaw = raw['artists'];
  final artistNames = <String>[];
  if (artistsRaw is List) {
    for (final item in artistsRaw) {
      if (item is String && item.trim().isNotEmpty) {
        artistNames.add(item.trim());
      } else if (item is Map) {
        final name = item['name'];
        if (name is String && name.trim().isNotEmpty) {
          artistNames.add(name.trim());
        }
      }
    }
  } else if (raw['artist'] is String &&
      (raw['artist'] as String).trim().isNotEmpty) {
    artistNames.add((raw['artist'] as String).trim());
  }
  final artist = artistNames.isEmpty ? '未知歌手' : artistNames.join('、');

  String? album;
  final albumRaw = raw['album'];
  if (albumRaw is Map) {
    final name = albumRaw['name'];
    if (name is String && name.trim().isNotEmpty) album = name.trim();
  } else if (albumRaw is String && albumRaw.trim().isNotEmpty) {
    album = albumRaw.trim();
  }

  double? duration;
  final durationMs = raw['durationMs'];
  if (durationMs is num && durationMs.isFinite && durationMs > 0) {
    duration = durationMs / 1000.0;
  }

  final coverRaw = raw['coverUrl'];
  final cover = coverRaw is String && coverRaw.trim().isNotEmpty
      ? coverRaw.trim()
      : null;

  final qualityRaw = raw['quality'];
  final quality = qualityRaw is String && qualityRaw.trim().isNotEmpty
      ? qualityRaw.trim()
      : null;

  final data = <String, dynamic>{};
  final dataRaw = raw['data'];
  if (dataRaw is Map) {
    try {
      final encoded = jsonEncode(dataRaw);
      if (utf8.encode(encoded).length > kMaxSongDataBytes) {
        reject('歌曲「$ref」的 data 超过 16 KB，已丢弃');
        return null;
      }
      final decoded = jsonDecode(encoded);
      if (decoded is Map) {
        decoded.forEach((key, value) => data[key.toString()] = value);
      }
    } on JsonUnsupportedObjectError {
      reject('歌曲「$ref」的 data 不能序列化，已丢弃');
      return null;
    }
  }

  return Track(
    id: '$sourceId:$ref',
    source: source,
    title: title.trim(),
    artist: artist,
    ref: ref,
    album: album,
    cover: cover,
    duration: duration,
    quality: quality,
    vip: raw['vip'] == true,
    data: data,
  );
}

/// 宿主 → 插件的 Song DTO。[includeSource] 仅用于纯音源解析器的外来歌曲。
Map<String, Object?> songDtoFromTrack(
  Track track, {
  required bool includeSource,
}) {
  final out = <String, Object?>{
    'id': track.ref,
    'title': track.title,
    'artists': <Map<String, Object?>>[
      <String, Object?>{'name': track.artist},
    ],
    if (track.album != null && track.album!.isNotEmpty)
      'album': <String, Object?>{'name': track.album},
    if (track.duration != null) 'durationMs': (track.duration! * 1000).round(),
    if (track.cover != null && track.cover!.isNotEmpty) 'coverUrl': track.cover,
    'vip': track.vip,
    if (track.quality != null && track.quality!.isNotEmpty)
      'quality': track.quality,
    if (track.data.isNotEmpty) 'data': track.data,
    if (includeSource) 'source': track.source.id,
  };
  return out;
}

/// 共用：把插件返回的 `AudioSourceDto` 变成 [PlayUrl]（带探测与模板回调）。
typedef ProbeFn = Future<PlayUrl> Function(
  String url, {
  required double seconds,
  required String format,
  required Map<String, String> headers,
});

/// 低于该码率（bps）的音频基本是语音播报、版权提示或损坏片段，不能当歌曲播放。
const int kMinPlayableAudioBitrate = 16000;

/// 解析插件返回的流信息；[probe] 为 true 且曲目有时长时用宿主探测反推实际码率/试听片段。
Future<PlayUrl> playUrlFromAudioSourceDto(
  Object? raw, {
  required Track track,
  ProbeFn? probe,
  void Function(String message)? onTrace,
}) async {
  if (raw is! Map) {
    throw const SourceException('插件返回的播放信息格式不对');
  }
  final urlRaw = raw['url'];
  if (urlRaw is! String || urlRaw.trim().isEmpty) {
    throw const SourceException('插件没有返回播放地址');
  }
  final url = urlRaw.trim();
  final uri = Uri.tryParse(url);
  if (uri == null ||
      !uri.hasScheme ||
      (uri.scheme != 'http' && uri.scheme != 'https')) {
    throw const SourceException('插件返回了无效的播放地址');
  }
  final formatRaw = raw['format'];
  var format = formatRaw is String && formatRaw.trim().isNotEmpty
      ? formatRaw.trim().toLowerCase()
      : 'mp3';
  final encrypted = encryptedAudioFormat(url: url, format: format);
  if (encrypted.isNotEmpty) {
    throw SourceException('音源返回了加密音频格式（$encrypted），无法直接播放');
  }
  final headers = <String, String>{};
  final headersRaw = raw['headers'];
  if (headersRaw is Map) {
    headersRaw.forEach((key, value) {
      if (value != null) headers[key.toString()] = value.toString();
    });
  }
  final bitrateRaw = raw['bitrate'];
  int? bitrate = bitrateRaw is num && bitrateRaw > 0
      ? bitrateRaw.round()
      : null;
  final qualityRaw = raw['quality'];
  final quality = qualityRaw is String && qualityRaw.trim().isNotEmpty
      ? qualityRaw.trim()
      : null;
  var partial = raw['partial'] == true;
  // 模式 B：插件自搜跨平台时可返回 viaSource/viaLabel 标明实际线路；
  // 旧插件不返回这些字段，此时保持为空、按解析命中的 Track 来源记录。
  final viaSourceRaw = raw['viaSource'] ?? raw['lineSource'];
  final lineSource = viaSourceRaw is String
      ? platformAdapters.resolveSource(viaSourceRaw)
      : null;
  final viaLabelRaw = raw['viaLabel'] ?? raw['lineLabel'];
  final lineLabel = viaLabelRaw is String && viaLabelRaw.trim().isNotEmpty
      ? viaLabelRaw.trim()
      : null;

  final backups = <String>[];
  final backupsRaw = raw['backupUrls'];
  if (backupsRaw is List) {
    for (final item in backupsRaw) {
      if (item is! String) continue;
      final candidate = item.trim();
      if (candidate.isEmpty ||
          candidate == url ||
          backups.contains(candidate)) {
        continue;
      }
      final parsed = Uri.tryParse(candidate);
      if (parsed == null ||
          !parsed.hasScheme ||
          (parsed.scheme != 'http' && parsed.scheme != 'https') ||
          encryptedAudioFormat(url: candidate).isNotEmpty) {
        continue;
      }
      backups.add(candidate);
      if (backups.length >= 8) break;
    }
  }

  final seconds = track.duration ?? 0;
  var chosenUrl = url;
  var chosenBackups = backups;
  // shim 已对返回的 URL 实测过码率时不再重复探测，避免起播多发一倍 Range 请求。
  final verifiedByPlugin = raw['bitrateVerified'] == true;
  if (!verifiedByPlugin && probe != null && seconds > 0) {
    Future<PlayUrl?> tryProbe(String target) async {
      try {
        return await probe(
          target,
          seconds: seconds,
          format: format,
          headers: headers,
        );
      } catch (_) {
        return null;
      }
    }

    PlayUrl? probed = await tryProbe(url);
    if (probed == null && backups.isNotEmpty) {
      // 主地址探测失败（超时、HTTP 错误、Content-Type 异常等）时，服务端给了
      // 备用 CDN 就先试备用地址；最多试 2 个，避免坏链把起播拖太久。
      for (final backup in backups.take(2)) {
        final candidate = await tryProbe(backup);
        if (candidate != null) {
          chosenUrl = backup;
          chosenBackups = backups
              .where((item) => item != backup)
              .toList(growable: false);
          probed = candidate;
          onTrace?.call(
            '主地址探测失败，改用备用地址（${Uri.tryParse(backup)?.host ?? '备用'}）',
          );
          break;
        }
      }
    }
    if (probed != null) {
      // 实测码率优先于插件自报的名义码率（避免官方/脚本硬编码码率与实际文件不符）。
      if (probed.bitrate != null && probed.bitrate! > 0) {
        bitrate = probed.bitrate;
      }
      partial = partial || probed.partial;
      if (probed.format.isNotEmpty) format = probed.format;
    }
    // 探测全部失败（超时、HTTP 错误、Content-Type 异常等）不误杀链接：
    // 保留主地址和备用地址，交给后续起播看门狗重试。
  }
  if (bitrate != null && bitrate > 0 && bitrate < kMinPlayableAudioBitrate) {
    throw SourceException(
      '返回的是语音播报或异常低码率片段（${(bitrate / 1000).toStringAsFixed(0)}kbps），已丢弃',
    );
  }
  if (quality != null) onTrace?.call('实际音质：$quality');
  return PlayUrl(
    url: chosenUrl,
    format: format,
    bitrate: bitrate,
    headers: headers,
    partial: partial,
    backupUrls: List<String>.unmodifiable(chosenBackups),
    lineSource: lineSource,
    lineLabel: lineLabel,
  );
}

Future<PlayUrl> defaultProbe(
  String url, {
  required double seconds,
  required String format,
  required Map<String, String> headers,
}) {
  return probePlayUrl(
    KesongHttpClient(),
    url,
    seconds: seconds,
    format: format,
    headers: headers,
  );
}

/// 把一个已注册的插件来源包装成宿主客户端（平台源）。
class PluginSourceClient
    implements
        MusicSourceClient,
        QualityAwareSourceClient,
        PlaylistSourceClient {
  PluginSourceClient({
    required this.pluginId,
    required this.pluginName,
    required this.manifest,
    required this.declaration,
    required this.registration,
    required this.runtime,
    required this.onReject,
    this.onWarn,
    this.probe,
  }) : source = MusicSource(declaration.id, declaration.name);

  final String pluginId;
  final String pluginName;
  final PluginManifest manifest;
  final PluginSourceDecl declaration;
  final RegisteredSource registration;
  final PluginRuntime runtime;
  final void Function(String reason) onReject;

  /// 能力调用失败时写入插件日志（不打断搜索/播放主流程）。
  final void Function(String message)? onWarn;
  final ProbeFn? probe;

  @override
  final MusicSource source;

  final List<String> _trace = <String>[];

  @override
  List<String> get resolveTrace => List<String>.unmodifiable(_trace);

  RegisteredCapability? get _playback =>
      registration.capability('playback.audio@1');
  RegisteredCapability? get _search => registration.capability('search@1');
  RegisteredCapability? get _lyrics => registration.capability('lyrics@1');
  RegisteredCapability? get _songs => registration.capability('songs@1');

  String get displayName => declaration.name;

  /// `playback.audio@1` 的期限：默认 30s，可按 timeoutMs 调低，上限 60s。
  Duration get playbackTimeout => Duration(
    milliseconds:
        _playback?.positiveIntConstant('timeoutMs', max: 60000) ?? 30000,
  );

  Future<Object?> _call(
    String capability,
    String method,
    List<Object?> args, {
    required Duration timeout,
    required String errorPrefix,
  }) async {
    try {
      return await runtime.invoke(
        sourceId: declaration.id,
        capability: capability,
        method: method,
        args: args,
        timeout: timeout,
      );
    } on PluginException catch (error) {
      final message = '$errorPrefix：${error.message}';
      _trace.add(message);
      try {
        onWarn?.call(message);
      } catch (_) {}
      throw SourceException(error.message, code: error.code);
    }
  }

  @override
  Future<SearchResult> search(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final cap = _search;
    if (cap == null || !cap.hasMethod('searchSongs')) {
      throw SourceException('$displayName 暂不支持搜索');
    }
    _trace.clear();
    final raw = await _call(
      'search@1',
      'searchSongs',
      <Object?>[keyword, page, pageSize],
      timeout: const Duration(seconds: 20),
      errorPrefix: '$displayName 搜索失败',
    );
    if (raw is! Map || raw['items'] is! List) {
      _trace.add('$displayName 返回的搜索结果格式不对');
      throw SourceException('$displayName 返回的搜索结果格式不对');
    }
    final tracks = <Track>[];
    for (final item in raw['items'] as List) {
      final track = parseSongDto(
        item,
        sourceId: declaration.id,
        source: source,
        onReject: onReject,
      );
      if (track != null) tracks.add(track);
    }
    final totalRaw = raw['total'];
    final hasMoreRaw = raw['hasMore'];
    return SearchResult(
      tracks: tracks,
      total: totalRaw is num ? totalRaw.toInt() : tracks.length,
      hasMore: hasMoreRaw is bool ? hasMoreRaw : null,
    );
  }

  @override
  Future<PlaylistSearchResult> searchPlaylists(
    String keyword, {
    int page = 1,
    int pageSize = 20,
  }) async {
    final cap = _search;
    if (cap == null || !cap.hasMethod('searchPlaylists')) {
      throw SourceException(
        '$displayName 暂不支持搜索歌单',
        code: kSourceErrorUnsupported,
      );
    }
    _trace.clear();
    final raw = await _call(
      'search@1',
      'searchPlaylists',
      <Object?>[keyword, page, pageSize],
      timeout: const Duration(seconds: 20),
      errorPrefix: '$displayName 歌单搜索失败',
    );
    if (raw is! Map || raw['items'] is! List) {
      _trace.add('$displayName 返回的歌单搜索结果格式不对');
      throw SourceException('$displayName 返回的歌单搜索结果格式不对');
    }
    final playlists = <SearchPlaylist>[];
    for (final item in raw['items'] as List) {
      final playlist = parsePlaylistDto(
        item,
        sourceId: declaration.id,
        source: source,
        onReject: onReject,
      );
      if (playlist != null) playlists.add(playlist);
    }
    final totalRaw = raw['total'];
    final hasMoreRaw = raw['hasMore'];
    return PlaylistSearchResult(
      playlists: playlists,
      total: totalRaw is num ? totalRaw.toInt() : playlists.length,
      hasMore: hasMoreRaw is bool ? hasMoreRaw : null,
    );
  }

  @override
  Future<SearchResult> getPublicPlaylistTracks(
    SearchPlaylist playlist, {
    int page = 1,
    int pageSize = 200,
  }) async {
    final cap = _search;
    if (cap == null || !cap.hasMethod('getPlaylistTracks')) {
      throw SourceException(
        '$displayName 暂不支持打开公开歌单',
        code: kSourceErrorUnsupported,
      );
    }
    if (playlist.source != source) {
      throw SourceException('$displayName 只能打开自己的歌单');
    }
    _trace.clear();
    final raw = await _call(
      'search@1',
      'getPlaylistTracks',
      <Object?>[playlist.toPluginDto(), page, pageSize],
      timeout: const Duration(seconds: 25),
      errorPrefix: '$displayName 歌单读取失败',
    );
    if (raw is! Map || raw['items'] is! List) {
      _trace.add('$displayName 返回的歌单曲目格式不对');
      throw SourceException('$displayName 返回的歌单曲目格式不对');
    }
    final tracks = <Track>[];
    for (final item in raw['items'] as List) {
      final track = parseSongDto(
        item,
        sourceId: declaration.id,
        source: source,
        onReject: onReject,
      );
      if (track != null) tracks.add(track);
    }
    final totalRaw = raw['total'];
    final hasMoreRaw = raw['hasMore'];
    return SearchResult(
      tracks: tracks,
      total: totalRaw is num ? totalRaw.toInt() : tracks.length,
      hasMore: hasMoreRaw is bool ? hasMoreRaw : null,
    );
  }

  @override
  Future<PlayUrl> resolve(Track track) =>
      resolveWithQuality(track, AudioQualityPreference.lossless);

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    final cap = _playback;
    if (cap == null || !cap.hasMethod('getAudioSource')) {
      throw SourceException('$displayName 暂不支持播放');
    }
    if (track.source != source) {
      throw SourceException('$displayName 只能播放自己的歌曲');
    }
    _trace.clear();
    final raw = await _call(
      'playback.audio@1',
      'getAudioSource',
      <Object?>[songDtoFromTrack(track, includeSource: false), preference.name],
      timeout: playbackTimeout,
      errorPrefix: '$displayName 取流失败',
    );
    try {
      return await playUrlFromAudioSourceDto(
        raw,
        track: track,
        probe: probe ?? defaultProbe,
        onTrace: _trace.add,
      );
    } on SourceException catch (error) {
      _trace.add('$displayName 取流失败：${error.message}');
      rethrow;
    }
  }

  @override
  Future<LyricFetch?> lyric(Track track) async {
    final cap = _lyrics;
    if (cap == null || !cap.hasMethod('getLyrics')) return null;
    final raw = await _call(
      'lyrics@1',
      'getLyrics',
      <Object?>[songDtoFromTrack(track, includeSource: false)],
      timeout: const Duration(seconds: 20),
      errorPrefix: '$displayName 取歌词失败',
    );
    if (raw == null) return null;
    if (raw is String) {
      return LyricFetch(raw: raw, format: 'lrc');
    }
    if (raw is! Map) {
      throw SourceException('$displayName 返回的歌词格式不对');
    }
    final text = raw['raw'] ?? raw['lyric'] ?? raw['lrc'];
    if (text is! String || text.trim().isEmpty) return null;
    final formatRaw = raw['format'];
    final format = formatRaw is String && formatRaw.trim().isNotEmpty
        ? formatRaw.trim().toLowerCase()
        : (raw['isKrc'] == true ? 'krc' : 'lrc');
    return LyricFetch(raw: text, isKrc: format == 'krc', format: format);
  }

  /// `songs@1`：按 id 批量取歌曲（M-C 接入宿主入口，这里先暴露给测试与后续使用）。
  Future<List<Track>> getSongs(List<String> refs) async {
    final cap = _songs;
    if (cap == null || !cap.hasMethod('getSongs')) return const <Track>[];
    final batch = refs.take(20).toList(growable: false);
    if (batch.isEmpty) return const <Track>[];
    final raw = await _call(
      'songs@1',
      'getSongs',
      <Object?>[batch],
      timeout: const Duration(seconds: 20),
      errorPrefix: '$displayName 取歌曲失败',
    );
    if (raw is! List) return const <Track>[];
    final out = <Track>[];
    for (final item in raw) {
      final track = parseSongDto(
        item,
        sourceId: declaration.id,
        source: source,
        onReject: onReject,
      );
      if (track != null) out.add(track);
    }
    return out;
  }
}

/// 把一个「纯音源」插件（`foreignSongs: true`）包装成社区解析器。
class PluginCommunityResolver
    implements
        CommunityResolver,
        OpenCommunityResolver,
        QualityAwareResolver,
        QualityCappedResolver,
        PrioritizedResolver,
        CancellableResolver,
        DynamicQualityResolver,
        UpstreamCooldownAwareResolver,
        CrossPlatformLineResolver,
        CrossPlatformSelfResolver {
  PluginCommunityResolver({
    required this.pluginId,
    required this.pluginName,
    required this.manifest,
    required this.declaration,
    required this.registration,
    required this.runtime,
    this.probe,
    this.priority = 0,
    this.upstreamThrottle,
    this.upstreamCooldownProbe,
  }) : source = MusicSource(declaration.id, declaration.name);

  final String pluginId;
  final String pluginName;
  final PluginManifest manifest;
  final PluginSourceDecl declaration;
  final RegisteredSource registration;
  final PluginRuntime runtime;
  final ProbeFn? probe;

  /// 上游限流器（默认用全局共享单例，与洛雪脚本通道共用冷却状态）。
  final PluginUpstreamThrottle? upstreamThrottle;

  /// 测试注入的上游冷却探针。
  final bool Function()? upstreamCooldownProbe;

  @override
  bool get isUpstreamCoolingDown {
    final probe = upstreamCooldownProbe;
    if (probe != null) return probe();
    // 内置 QQ 补源有两个上游：只有两个都在冷却时才整路跳过，单边冷却时仍交给插件走另一边。
    // 多后端的洛雪脚本不能只因为含 vkeys 线路就整体跳过。
    if (pluginId != 'kesong-qqbackup') return false;
    final throttle = upstreamThrottle ?? PluginUpstreamThrottle.shared;
    return throttle.cooldownRemaining(Uri.parse('https://cyapi.top')) != null &&
        throttle.cooldownRemaining(Uri.parse('https://api.xunhuisi.store')) !=
            null;
  }

  /// 1 优先 / 0 普通 / -1 后置，由用户在该脚本详情页设置。
  @override
  int priority;

  final MusicSource source;

  RegisteredCapability? get _playback =>
      registration.capability('playback.audio@1');

  @override
  String get id => 'plugin:$pluginId:${declaration.id}';

  @override
  String get name => declaration.name;

  @override
  Set<MusicSource> get supports {
    final declared = _playback?.stringListConstant('foreignSources');
    if (declared == null) return const <MusicSource>{};
    return declared.map(MusicSource.fromId).toSet();
  }

  @override
  bool accepts(MusicSource source) {
    // 决策 6：省略 foreignSources = 总是尝试；声明了只接受列表内的 source。
    final declared = _playback?.stringListConstant('foreignSources');
    if (declared == null) return true;
    return declared.contains(source.id);
  }

  @override
  bool get qualityIsDynamic =>
      _playback?.boolConstant('dynamicQuality') == true;

  /// 模式 B：插件在 playback.audio@1 常量里声明 `selfCrossSearch: true`，
  @override
  bool get supportsSelfCrossSearch =>
      _playback?.boolConstant('selfCrossSearch') == true ||
      _playback?.boolConstant('crossPlatformSelfSearch') == true;

  @override
  void cancelPending() {
    final rt = runtime;
    if (rt is CancellablePluginRuntime) {
      (rt as CancellablePluginRuntime).cancelInvocation(
        sourceId: declaration.id,
        capability: 'playback.audio@1',
        method: 'getAudioSource',
      );
    }
  }

  @override
  int? get maxQualityRank {
    final declared = _playback?.stringListConstant('qualities');
    if (declared == null) return null;
    var best = 0;
    for (final value in declared) {
      final rank = switch (value.trim().toLowerCase()) {
        'lossless' => 3,
        'high' => 2,
        'standard' => 1,
        _ => 0,
      };
      if (rank > best) best = rank;
    }
    return best == 0 ? null : best;
  }

  Duration get _timeout => Duration(
    milliseconds:
        _playback?.positiveIntConstant('timeoutMs', max: 60000) ?? 30000,
  );

  @override
  Future<PlayUrl> resolve(Track track) =>
      resolveWithQuality(track, AudioQualityPreference.lossless);

  @override
  Future<PlayUrl> resolveWithQuality(
    Track track,
    AudioQualityPreference preference,
  ) async {
    final cap = _playback;
    if (cap == null || !cap.hasMethod('getAudioSource')) {
      throw SourceException('$name 暂不支持换源播放');
    }
    final Object? raw;
    try {
      raw = await runtime.invoke(
        sourceId: declaration.id,
        capability: 'playback.audio@1',
        method: 'getAudioSource',
        args: <Object?>[foreignSongDtoFromTrack(track), preference.name],
        timeout: _timeout,
      );
    } on PluginException catch (error) {
      throw SourceException(error.message);
    }
    return playUrlFromAudioSourceDto(
      raw,
      track: track,
      probe: probe ?? defaultProbe,
    );
  }

  @override
  Future<PlayUrl> resolveWithCrossCandidates(
    Track origin,
    List<Track> publicCandidates,
  ) async {
    final cap = _playback;
    if (cap == null || !cap.hasMethod('getAudioSource')) {
      throw SourceException('$name 暂不支持换源播放');
    }
    // 原曲 DTO 不带私有 data；模式 B 始终附带 candidates（可为空，最多 3 条公开候选），
    // 插件据此识别自搜调用，旧插件会忽略这个字段，不受影响。
    final dto = foreignSongDtoFromTrack(origin);
    dto['candidates'] = <Map<String, Object?>>[
      for (final candidate in publicCandidates.take(3))
        foreignSongDtoFromTrack(candidate),
    ];
    final Object? raw;
    try {
      raw = await runtime.invoke(
        sourceId: declaration.id,
        capability: 'playback.audio@1',
        method: 'getAudioSource',
        args: <Object?>[dto, AudioQualityPreference.lossless.name],
        timeout: _timeout,
      );
    } on PluginException catch (error) {
      throw SourceException(error.message);
    }
    return playUrlFromAudioSourceDto(
      raw,
      track: origin,
      probe: probe ?? defaultProbe,
    );
  }
}

/// 纯音源解析器的外来歌曲 DTO：带 `source`，**不带 `data`**（跨插件不传私有数据）。
Map<String, Object?> foreignSongDtoFromTrack(Track track) {
  final dto = songDtoFromTrack(track, includeSource: true);
  dto.remove('data');
  return dto;
}
