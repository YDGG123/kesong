import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/models/account_models.dart';
import '../../player/models/search_playlist.dart';
import '../../player/models/track.dart';
import '../../player/models/disliked_track.dart';
import '../manager/plugin_manager.dart';
import '../models/plugin_error.dart';
import '../runtime/plugin_runtime.dart';
import 'plugin_source_adapter.dart';

/// 插件云端能力（`library@1` / `recommendations@1` / `mutations@1`）调用失败。
class PluginCloudException implements Exception {
  const PluginCloudException(this.message, {this.code = 'plugin-error'});

  final String message;
  final String code;

  @override
  String toString() => message;
}

/// 一页云端歌曲（`getPlaylistTracks` / `getLikedSongs` / `getFmTracks`）。
class PluginSongPage {
  const PluginSongPage({
    required this.tracks,
    required this.total,
    this.hasMore,
  });

  final List<Track> tracks;
  final int total;
  final bool? hasMore;
}

/// 一次写入操作的结果：插件可返回 `{added/changed: bool, song?: Song}`，也可以返回 void。
class PluginMutationResult {
  const PluginMutationResult({this.changed, this.track});

  final bool? changed;
  final Track? track;
}

/// 一个 FM 频道。
class PluginFmChannel {
  const PluginFmChannel({
    required this.id,
    required this.name,
    this.hint = '',
    this.personal = false,
  });

  final String id;
  final String name;
  final String hint;

  /// 是否需要持续反馈续批的个人电台频道。
  final bool personal;
}

/// 发现页的一张动态推荐入口卡片（例如 QQ 音乐的「猜你喜欢」）。
class PluginRecommendationEntry {
  const PluginRecommendationEntry({
    required this.id,
    required this.name,
    this.hint = '',
    this.personal = false,
    this.icon = '',
  });

  final String id;
  final String name;
  final String hint;
  final bool personal;

  /// 插件给出的语义图标键：`heart` / `radio` / `radar` 等。
  final String icon;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'name': name,
    'hint': hint,
    'personal': personal,
    'icon': icon,
  };

  /// 解析本地缓存里的入口项；字段不完整时返回 null，避免坏缓存影响发现页。
  static PluginRecommendationEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'] is String ? (raw['id'] as String).trim() : '';
    final name = raw['name'] is String ? (raw['name'] as String).trim() : '';
    if (id.isEmpty || name.isEmpty) return null;
    return PluginRecommendationEntry(
      id: id,
      name: name,
      hint: raw['hint'] is String ? (raw['hint'] as String).trim() : '',
      personal: raw['personal'] == true,
      icon: raw['icon'] is String ? (raw['icon'] as String).trim() : '',
    );
  }
}

/// FM 频道里的一个可选项（例如 QQ 音乐的「探索模式」「动感DJ」）。
class PluginFmOption {
  const PluginFmOption({
    required this.id,
    required this.name,
    this.hint = '',
    this.iconUrl = '',
  });

  final String id;
  final String name;
  final String hint;
  final String iconUrl;
}

/// FM 频道的一组可选项（例如「听歌模式」「音乐风格与场景」）。
class PluginFmOptionGroup {
  const PluginFmOptionGroup({
    required this.id,
    required this.title,
    required this.layout,
    required this.options,
  });

  final String id;
  final String title;

  /// `chips` 或 `grid`。
  final String layout;
  final List<PluginFmOption> options;
}

/// FM 频道的可选项目录；插件未提供或返回为空时表示该频道没有额外选项。
class PluginFmOptionCatalog {
  const PluginFmOptionCatalog({
    required this.groups,
    this.selectedId = '',
    this.subtitle = '',
  });

  const PluginFmOptionCatalog.empty()
    : groups = const <PluginFmOptionGroup>[],
      selectedId = '',
      subtitle = '';

  final List<PluginFmOptionGroup> groups;
  final String selectedId;
  final String subtitle;

  bool get isEmpty => groups.isEmpty;

  PluginFmOption? optionById(String? id) {
    final target = id?.trim() ?? '';
    if (target.isEmpty) return null;
    for (final group in groups) {
      for (final option in group.options) {
        if (option.id == target) return option;
      }
    }
    return null;
  }

  String get firstOptionId {
    for (final group in groups) {
      if (group.options.isNotEmpty) return group.options.first.id;
    }
    return '';
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'groups': <Map<String, Object?>>[
      for (final group in groups)
        <String, Object?>{
          'id': group.id,
          'title': group.title,
          'layout': group.layout,
          'options': <Map<String, Object?>>[
            for (final option in group.options)
              <String, Object?>{
                'id': option.id,
                'name': option.name,
                'hint': option.hint,
                'iconUrl': option.iconUrl,
              },
          ],
        },
    ],
    'selectedId': selectedId,
    'subtitle': subtitle,
  };

  /// 解析插件返回或本地缓存的目录 Map；非 Map 或缺少 groups 列表时返回 null。
  static PluginFmOptionCatalog? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final rawGroups = raw['groups'];
    if (rawGroups is! List) return null;
    final groups = <PluginFmOptionGroup>[];
    final seenOptionIds = <String>{};
    for (final rawGroup in rawGroups.take(6)) {
      if (rawGroup is! Map) continue;
      final groupId = '${rawGroup['id'] ?? ''}'.trim();
      final title = '${rawGroup['title'] ?? ''}'.trim();
      if (groupId.isEmpty || title.isEmpty) continue;
      final layoutRaw = '${rawGroup['layout'] ?? ''}'.trim();
      final layout = layoutRaw == 'grid' ? 'grid' : 'chips';
      final rawOptions = rawGroup['options'];
      if (rawOptions is! List) continue;
      final options = <PluginFmOption>[];
      for (final rawOption in rawOptions.take(60)) {
        if (rawOption is! Map) continue;
        final id = '${rawOption['id'] ?? ''}'.trim();
        final name = '${rawOption['name'] ?? ''}'.trim();
        if (id.isEmpty || name.isEmpty || id.length > 32) continue;
        if (!seenOptionIds.add(id)) continue;
        final hintRaw = '${rawOption['hint'] ?? ''}'.trim();
        final iconRaw = '${rawOption['iconUrl'] ?? ''}'.trim();
        final iconUrl =
            (iconRaw.startsWith('https://') || iconRaw.startsWith('http://'))
            ? iconRaw.replaceFirst('http://', 'https://')
            : '';
        options.add(
          PluginFmOption(
            id: id,
            name: name.length > 16 ? name.substring(0, 16) : name,
            hint: hintRaw.length > 30 ? hintRaw.substring(0, 30) : hintRaw,
            iconUrl: iconUrl.length > 600 ? '' : iconUrl,
          ),
        );
      }
      if (options.isEmpty) continue;
      groups.add(
        PluginFmOptionGroup(
          id: groupId,
          title: title.length > 20 ? title.substring(0, 20) : title,
          layout: layout,
          options: options,
        ),
      );
    }
    final selectedRaw = '${raw['selectedId'] ?? ''}'.trim();
    var selectedId = '';
    for (final group in groups) {
      for (final option in group.options) {
        if (option.id == selectedRaw) selectedId = selectedRaw;
      }
    }
    final subtitleRaw = '${raw['subtitle'] ?? ''}'.trim();
    return PluginFmOptionCatalog(
      groups: groups,
      selectedId: selectedId,
      subtitle: subtitleRaw.length > 80
          ? subtitleRaw.substring(0, 80)
          : subtitleRaw,
    );
  }
}

/// 一次 FM 上报（播放或「不喜欢」）。
class PluginFmFeedback {
  const PluginFmFeedback({
    required this.action,
    required this.playtime,
    required this.overplay,
    required this.remain,
    this.mode = '',
    this.optionId = '',
    this.garbage = false,
  });

  final String action;
  final int playtime;
  final bool overplay;
  final int remain;
  final String mode;

  /// 当前选中的 FM 可选项 id（例如 QQ 音乐听歌模式/风格的 poolId）。
  final String optionId;
  final bool garbage;

  Map<String, Object?> toJson() => <String, Object?>{
    'action': action,
    'playtime': playtime,
    'overplay': overplay,
    'remain': remain,
    'mode': mode,
    'optionId': optionId,
  };
}

/// 宿主侧对 M-C 能力的统一调用入口。冻结契约见 `docs/plugin-system-plan.md` §6.6。
class PluginCloudGateway {
  PluginCloudGateway(this._manager);

  final PluginManagerNotifier _manager;

  String? _runningPluginId(String sourceId) {
    for (final entry in _manager.entries) {
      if (entry.status != PluginStatus.running) continue;
      final manifest = entry.manifest;
      if (manifest == null) continue;
      if (manifest.sources.any((source) => source.id == sourceId)) {
        return entry.id;
      }
    }
    return null;
  }

  /// 曲目来源的展示名优先取插件清单声明的来源名（如 `netease` → 网易云音乐），
  MusicSource _musicSourceFor(String sourceId) {
    for (final entry in _manager.entries) {
      if (entry.status != PluginStatus.running) continue;
      final manifest = entry.manifest;
      if (manifest == null) continue;
      for (final source in manifest.sources) {
        if (source.id != sourceId) continue;
        final name = source.name.trim();
        if (name.isNotEmpty) return MusicSource(sourceId, name);
      }
    }
    return MusicSource.fromId(sourceId);
  }

  RegisteredCapability? capabilityFor(String sourceId, String capability) {
    final pluginId = _runningPluginId(sourceId);
    if (pluginId == null) return null;
    return _manager.sourceCapability(pluginId, sourceId, capability);
  }

  bool supports(String sourceId, String capability, [String? method]) {
    final cap = capabilityFor(sourceId, capability);
    if (cap == null) return false;
    if (method == null) return cap.methods.isNotEmpty;
    return cap.hasMethod(method);
  }

  Future<Object?> _invoke(
    String sourceId,
    String capability,
    String method,
    List<Object?> args, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final pluginId = _runningPluginId(sourceId);
    if (pluginId == null) {
      throw PluginCloudException('来源「$sourceId」没有运行中的插件');
    }
    final prefix = switch (capability) {
      'library@1' => '云端资料库',
      'recommendations@1' => '推荐',
      'mutations@1' => '云端写入',
      _ => '插件',
    };
    try {
      return await _manager.invokeSourceCapability(
        pluginId: pluginId,
        sourceId: sourceId,
        capability: capability,
        method: method,
        args: args,
        timeout: timeout,
      );
    } on PluginException catch (error) {
      throw PluginCloudException(error.message, code: error.code);
    } catch (error) {
      throw PluginCloudException('$prefix请求失败：$error');
    }
  }

  // ---------- library@1 ----------

  Future<List<CloudPlaylist>> getPlaylists(String sourceId) async {
    final raw = await _invoke(
      sourceId,
      'library@1',
      'getUserPlaylists',
      const <Object?>[],
    );
    if (raw is! List) {
      throw const PluginCloudException('getUserPlaylists 返回格式不对');
    }
    final out = <CloudPlaylist>[];
    for (final item in raw) {
      final playlist = parseCloudPlaylistDto(item);
      if (playlist != null) out.add(playlist);
    }
    return out;
  }

  Future<PluginSongPage> getPlaylistTracks(
    String sourceId,
    String playlistId, {
    int page = 1,
    int pageSize = 300,
  }) {
    return _songPage(sourceId, 'library@1', 'getPlaylistTracks', <Object?>[
      playlistId,
      page,
      pageSize,
    ]);
  }

  Future<PluginSongPage> getLikedSongs(
    String sourceId, {
    int page = 1,
    int pageSize = 300,
  }) {
    return _songPage(sourceId, 'library@1', 'getLikedSongs', <Object?>[
      page,
      pageSize,
    ]);
  }

  // ---------- recommendations@1 ----------

  Future<List<Track>> getDailySongs(String sourceId) async {
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'getDailySongs',
      const <Object?>[],
    );
    if (raw is! List) {
      throw const PluginCloudException('getDailySongs 返回格式不对');
    }
    final out = <Track>[];
    for (final item in raw) {
      final track = parseSongDto(
        item,
        sourceId: sourceId,
        source: _musicSourceFor(sourceId),
      );
      if (track != null) out.add(track);
    }
    return out;
  }

  Future<List<PluginFmChannel>> getFmChannels(String sourceId) async {
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'getFmChannels',
      const <Object?>[],
    );
    if (raw is! List) {
      throw const PluginCloudException('getFmChannels 返回格式不对');
    }
    final out = <PluginFmChannel>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = '${item['id'] ?? ''}'.trim();
      final name = '${item['name'] ?? ''}'.trim();
      if (id.isEmpty || name.isEmpty) continue;
      final hintRaw = item['hint'];
      final hint = hintRaw is String ? hintRaw.trim() : '';
      out.add(
        PluginFmChannel(
          id: id,
          name: name,
          hint: hint.length > 60 ? hint.substring(0, 60) : hint,
          personal: item['personal'] == true,
        ),
      );
    }
    return out;
  }

  /// 支持 `recommendations@1.getRecommendationEntries` 的来源，返回发现页
  Future<List<PluginRecommendationEntry>> getRecommendationEntries(
    String sourceId,
  ) async {
    if (!supports(sourceId, 'recommendations@1', 'getRecommendationEntries')) {
      return const <PluginRecommendationEntry>[];
    }
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'getRecommendationEntries',
      const <Object?>[],
      timeout: const Duration(seconds: 15),
    );
    if (raw is! List) {
      throw const PluginCloudException('getRecommendationEntries 返回格式不对');
    }
    final out = <PluginRecommendationEntry>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final id = '${item['id'] ?? ''}'.trim();
      final name = '${item['name'] ?? ''}'.trim();
      if (id.isEmpty || name.isEmpty || id.length > 64) continue;
      final hintRaw = item['hint'];
      final hint = hintRaw is String ? hintRaw.trim() : '';
      final iconRaw = item['icon'];
      final icon = iconRaw is String ? iconRaw.trim() : '';
      out.add(
        PluginRecommendationEntry(
          id: id,
          name: name.length > 20 ? name.substring(0, 20) : name,
          hint: hint.length > 60 ? hint.substring(0, 60) : hint,
          personal: item['personal'] == true,
          icon: icon.length > 24 ? icon.substring(0, 24) : icon,
        ),
      );
    }
    return out;
  }

  /// 支持 `recommendations@1.getRecommendedPlaylists` 的来源返回当前账号的
  Future<List<SearchPlaylist>> getRecommendedPlaylists(String sourceId) async {
    if (!supports(sourceId, 'recommendations@1', 'getRecommendedPlaylists')) {
      return const <SearchPlaylist>[];
    }
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'getRecommendedPlaylists',
      const <Object?>[],
      timeout: const Duration(seconds: 20),
    );
    if (raw is! List) {
      throw const PluginCloudException('getRecommendedPlaylists 返回格式不对');
    }
    final source = _musicSourceFor(sourceId);
    final out = <SearchPlaylist>[];
    for (final item in raw) {
      final playlist = parsePlaylistDto(
        item,
        sourceId: sourceId,
        source: source,
      );
      if (playlist != null) out.add(playlist);
    }
    return out;
  }

  /// 支持 `recommendations@1.getFmOptions` 的频道返回可选项目录（例如 QQ 音乐
  Future<PluginFmOptionCatalog> getFmOptions(
    String sourceId,
    String channelId,
  ) async {
    if (!supports(sourceId, 'recommendations@1', 'getFmOptions')) {
      return const PluginFmOptionCatalog.empty();
    }
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'getFmOptions',
      <Object?>[channelId],
      timeout: const Duration(seconds: 20),
    );
    final parsed = PluginFmOptionCatalog.fromJson(raw);
    if (parsed == null) {
      throw const PluginCloudException('getFmOptions 返回格式不对');
    }
    return parsed;
  }

  Future<PluginSongPage> getFmTracks(
    String sourceId,
    String channelId, {
    String optionId = '',
  }) {
    final args = <Object?>[channelId];
    final option = optionId.trim();
    if (option.isNotEmpty) args.add(option);
    return _songPage(sourceId, 'recommendations@1', 'getFmTracks', args);
  }

  /// 个人 FM 的播放反馈；插件实现后返回下一批歌曲（没有则空列表）。
  Future<List<Track>> reportFmFeedback(
    String sourceId,
    Track track,
    PluginFmFeedback feedback,
  ) async {
    if (!supports(sourceId, 'recommendations@1', 'reportFmFeedback')) {
      return const <Track>[];
    }
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'reportFmFeedback',
      <Object?>[
        songDtoFromTrack(track, includeSource: false),
        feedback.toJson(),
      ],
    );
    return _tracksFromList(raw, sourceId);
  }

  /// 每日推荐「不感兴趣」的场景反馈（可选能力）；插件实现后返回替换的新歌
  Future<List<Track>> reportDailyFeedback(String sourceId, Track track) async {
    if (!supports(sourceId, 'recommendations@1', 'reportDailyFeedback')) {
      return const <Track>[];
    }
    final raw = await _invoke(
      sourceId,
      'recommendations@1',
      'reportDailyFeedback',
      <Object?>[songDtoFromTrack(track, includeSource: false)],
      timeout: const Duration(seconds: 12),
    );
    if (raw == null) return const <Track>[];
    return _tracksFromList(raw, sourceId);
  }

  // ---------- mutations@1 ----------

  Future<PluginMutationResult> likeSong(
    String sourceId,
    Track track,
    bool liked,
  ) async {
    final raw = await _invoke(sourceId, 'mutations@1', 'likeSong', <Object?>[
      songDtoFromTrack(track, includeSource: true),
      liked,
    ]);
    return _mutationResult(raw, sourceId);
  }

  Future<PluginMutationResult> addSongToPlaylist(
    String sourceId,
    String playlistId,
    Track track,
  ) async {
    final raw = await _invoke(
      sourceId,
      'mutations@1',
      'addSongToPlaylist',
      <Object?>[playlistId, songDtoFromTrack(track, includeSource: true)],
    );
    return _mutationResult(raw, sourceId);
  }

  Future<void> removeSongFromPlaylist(
    String sourceId,
    String playlistId,
    Track track,
  ) async {
    await _invoke(sourceId, 'mutations@1', 'removeSongFromPlaylist', <Object?>[
      playlistId,
      songDtoFromTrack(track, includeSource: true),
    ]);
  }

  Future<CloudPlaylist> createPlaylist(String sourceId, String name) async {
    final raw = await _invoke(
      sourceId,
      'mutations@1',
      'createPlaylist',
      <Object?>[name],
    );
    final playlist = parseCloudPlaylistDto(raw);
    if (playlist == null) {
      throw const PluginCloudException('createPlaylist 没有返回有效歌单');
    }
    return playlist;
  }

  Future<void> deletePlaylist(String sourceId, String playlistId) async {
    await _invoke(sourceId, 'mutations@1', 'deletePlaylist', <Object?>[
      playlistId,
    ]);
  }

  Future<void> editDislikes(
    String sourceId, {
    required bool add,
    required List<({String hash, String name, String mixsongid})> items,
  }) async {
    await _invoke(sourceId, 'mutations@1', 'editDislikes', <Object?>[
      add,
      <Map<String, Object?>>[
        for (final item in items)
          <String, Object?>{
            'hash': item.hash,
            'name': item.name,
            'mixsongid': item.mixsongid,
          },
      ],
    ]);
  }

  Future<List<DislikedTrack>> getDislikes(String sourceId) async {
    final raw = await _invoke(
      sourceId,
      'mutations@1',
      'getDislikes',
      const <Object?>[],
    );
    if (raw is! List) throw const PluginCloudException('getDislikes 返回格式不正确');
    final out = <DislikedTrack>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final entry = DislikedTrack.fromJson(item);
      if (entry != null) out.add(entry);
    }
    return out;
  }

  // ---------- 内部映射 ----------

  Future<PluginSongPage> _songPage(
    String sourceId,
    String capability,
    String method,
    List<Object?> args,
  ) async {
    final raw = await _invoke(sourceId, capability, method, args);
    if (raw is! Map || raw['items'] is! List) {
      throw PluginCloudException('$method 返回格式不对');
    }
    final tracks = <Track>[];
    for (final item in raw['items'] as List) {
      final track = parseSongDto(
        item,
        sourceId: sourceId,
        source: _musicSourceFor(sourceId),
      );
      if (track != null) tracks.add(track);
    }
    final totalRaw = raw['total'];
    final moreRaw = raw['hasMore'];
    return PluginSongPage(
      tracks: tracks,
      total: totalRaw is num ? totalRaw.toInt() : tracks.length,
      hasMore: moreRaw is bool ? moreRaw : null,
    );
  }

  List<Track> _tracksFromList(Object? raw, String sourceId) {
    final list = raw is Map ? raw['items'] : raw;
    if (list is! List) return const <Track>[];
    final out = <Track>[];
    for (final item in list) {
      final track = parseSongDto(
        item,
        sourceId: sourceId,
        source: _musicSourceFor(sourceId),
      );
      if (track != null) out.add(track);
    }
    return out;
  }

  PluginMutationResult _mutationResult(Object? raw, String sourceId) {
    if (raw is! Map) return const PluginMutationResult();
    final song = raw['song'] ?? raw['track'];
    final track = song == null
        ? null
        : parseSongDto(
            song,
            sourceId: sourceId,
            source: _musicSourceFor(sourceId),
          );
    final changedRaw = raw['added'] ?? raw['changed'];
    return PluginMutationResult(
      changed: changedRaw is bool ? changedRaw : null,
      track: track,
    );
  }
}

/// `library@1` 的 Playlist DTO → 宿主 [CloudPlaylist]。
CloudPlaylist? parseCloudPlaylistDto(Object? raw) {
  if (raw is! Map) return null;
  final id = '${raw['id'] ?? ''}'.trim();
  final name = '${raw['name'] ?? ''}'.trim();
  if (id.isEmpty || name.isEmpty) return null;
  final coverRaw = raw['coverUrl'];
  final cover = coverRaw is String && coverRaw.trim().isNotEmpty
      ? coverRaw.trim()
      : null;
  final countRaw = raw['trackCount'];
  final data = raw['data'] is Map
      ? raw['data'] as Map
      : const <Object?, Object?>{};
  final gidRaw = data['gid'];
  return CloudPlaylist(
    listid: id,
    gid: gidRaw is String && gidRaw.isNotEmpty ? gidRaw : id,
    name: name,
    count: countRaw is num ? countRaw.toInt() : 0,
    cover: cover,
    isOwn: raw['isOwn'] != false,
    isLike: raw['isLiked'] == true,
  );
}

final pluginCloudGatewayProvider = Provider<PluginCloudGateway>((ref) {
  ref.watch(pluginManagerProvider);
  return PluginCloudGateway(ref.read(pluginManagerProvider.notifier));
});
