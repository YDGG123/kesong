import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../player/models/song_comment.dart';
import '../../player/models/track.dart';
import '../manager/plugin_manager.dart';
import '../models/plugin_error.dart';
import '../runtime/plugin_runtime.dart';
import 'plugin_source_adapter.dart';

/// 评论排序方式。
enum CommentSort {
  hot('hot', '最热'),
  latest('latest', '最新');

  const CommentSort(this.value, this.label);

  final String value;
  final String label;
}

/// 宿主对 `comments@1` 的冻结契约：单页最多 50 条，由各来源插件按实际能力实现方法。
class PluginCommentsGateway {
  PluginCommentsGateway(this._manager);

  final PluginManagerNotifier _manager;

  static const Duration commentsTimeout = Duration(seconds: 20);
  static const Duration repliesTimeout = Duration(seconds: 15);
  static const Duration writeTimeout = Duration(seconds: 20);
  static const Duration deleteTimeout = Duration(seconds: 15);
  static const Duration likeTimeout = Duration(seconds: 15);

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

  RegisteredCapability? capabilityFor(String sourceId) {
    final pluginId = _runningPluginId(sourceId);
    if (pluginId == null) return null;
    return _manager.sourceCapability(pluginId, sourceId, 'comments@1');
  }

  /// 入口显隐只看运行中插件是否声明了 `comments@1` 且实现了 `getComments`。
  bool supports(String sourceId) {
    final cap = capabilityFor(sourceId);
    return cap != null && cap.hasMethod('getComments');
  }

  /// 插件是否实现了楼中楼列表读取（决定「N 条回复」展开入口是否显示）。
  bool supportsViewingReplies(String sourceId) {
    final cap = capabilityFor(sourceId);
    return cap != null &&
        cap.hasMethod('getComments') &&
        cap.hasMethod('getReplies');
  }

  /// 插件是否实现了发表主楼评论（评论区输入栏据此显隐）。
  bool supportsPosting(String sourceId) {
    final cap = capabilityFor(sourceId);
    return cap != null &&
        cap.hasMethod('getComments') &&
        cap.hasMethod('postComment');
  }

  bool supportsReplying(String sourceId) {
    final cap = capabilityFor(sourceId);
    return cap != null &&
        cap.hasMethod('getComments') &&
        cap.hasMethod('postReply');
  }

  bool supportsDeleting(String sourceId) {
    final cap = capabilityFor(sourceId);
    return cap != null &&
        cap.hasMethod('getComments') &&
        cap.hasMethod('deleteComment');
  }

  bool supportsLiking(String sourceId) {
    final cap = capabilityFor(sourceId);
    return cap != null &&
        cap.hasMethod('getComments') &&
        cap.hasMethod('likeComment');
  }

  Future<Object?> _invoke(
    Track track,
    String method,
    List<Object?> rest,
    Duration timeout, {
    bool writing = false,
    String action = '评论操作',
  }) async {
    final sourceId = track.source.id;
    final pluginId = _runningPluginId(sourceId);
    if (pluginId == null) {
      throw const CommentFailure('unsupported', '当前歌曲来源没有可用的评论插件');
    }
    final cap = _manager.sourceCapability(pluginId, sourceId, 'comments@1');
    if (cap == null || !cap.hasMethod(method)) {
      throw CommentFailure(
        'unsupported',
        writing ? '当前版本插件暂不支持$action' : '当前版本插件暂不支持查看评论',
      );
    }
    try {
      return await _manager.invokeSourceCapability(
        pluginId: pluginId,
        sourceId: sourceId,
        capability: 'comments@1',
        method: method,
        args: <Object?>[songDtoFromTrack(track, includeSource: true), ...rest],
        timeout: timeout,
      );
    } on PluginException catch (error) {
      throw _mapPluginError(
        error,
        writing: writing,
        action: action,
        shortSource: _shortSourceName(track.source),
      );
    } on CommentFailure {
      rethrow;
    } catch (_) {
      throw CommentFailure(
        'plugin-error',
        writing ? '$action失败，请稍后重试' : '评论加载失败，请稍后重试',
      );
    }
  }

  Future<SongCommentPage> getComments(
    Track track,
    CommentSort sort, {
    String cursor = '',
    int limit = 20,
  }) async {
    final pageSize = limit.clamp(1, 50);
    final raw = await _invoke(track, 'getComments', <Object?>[
      sort.value,
      cursor,
      pageSize,
    ], commentsTimeout);
    return parseCommentPage(raw);
  }

  Future<SongCommentPage> getReplies(
    Track track,
    String commentId, {
    String cursor = '',
    int limit = 10,
  }) async {
    final pageSize = limit.clamp(1, 50);
    final raw = await _invoke(track, 'getReplies', <Object?>[
      commentId,
      cursor,
      pageSize,
    ], repliesTimeout);
    return parseCommentPage(raw);
  }

  /// 发表主楼评论；插件返回的 `comment` 缺失时仍视为成功但返回 `null`，
  Future<SongComment?> postComment(Track track, String content) async {
    final raw = await _invoke(
      track,
      'postComment',
      <Object?>[content],
      writeTimeout,
      writing: true,
      action: '评论发布',
    );
    return _parseWriteComment(raw);
  }

  Future<SongComment?> postReply(
    Track track,
    String commentId,
    String content,
  ) async {
    final raw = await _invoke(
      track,
      'postReply',
      <Object?>[commentId, content],
      writeTimeout,
      writing: true,
      action: '回复发布',
    );
    return _parseWriteComment(raw);
  }

  Future<void> deleteComment(Track track, String commentId) async {
    final raw = await _invoke(
      track,
      'deleteComment',
      <Object?>[commentId],
      deleteTimeout,
      writing: true,
      action: '删除评论',
    );
    if (raw is! Map || raw['deleted'] != true) {
      throw const CommentFailure('bad-data', '删除结果异常，请刷新评论后再试');
    }
  }

  /// 点赞 / 取消点赞评论或楼中楼回复；插件缺字段时按请求态回填。
  Future<CommentLikeResult> likeComment(
    Track track,
    String commentId,
    bool liked,
  ) async {
    final raw = await _invoke(
      track,
      'likeComment',
      <Object?>[commentId, liked],
      likeTimeout,
      writing: true,
      action: '点赞评论',
    );
    if (raw is! Map) {
      throw const CommentFailure('bad-data', '点赞结果异常，请稍后重试');
    }
    final rawLiked = raw['liked'];
    final countRaw = raw['likedCount'];
    int? likedCount;
    if (countRaw is num && countRaw.isFinite && countRaw >= 0) {
      likedCount = countRaw.round();
    }
    return CommentLikeResult(
      liked: rawLiked is bool ? rawLiked : liked,
      likedCount: likedCount,
    );
  }
}

SongComment? _parseWriteComment(Object? raw) {
  if (raw is! Map) return null;
  return parseSongCommentDto(raw['comment']);
}

String _shortSourceName(MusicSource source) {
  return source.id == 'netease' ? '网易云' : source.label;
}

CommentFailure _mapPluginError(
  PluginException error, {
  bool writing = false,
  String action = '评论操作',
  String shortSource = '音乐平台',
}) {
  final message = error.message.trim();
  switch (error.code) {
    case PluginErrorCodes.network:
    case PluginErrorCodes.timeout:
      return CommentFailure(
        'network',
        writing && message.isNotEmpty
            ? message
            : (writing ? '$action失败，请检查网络后重试' : '评论加载失败，请检查网络后重试'),
      );
    case PluginErrorCodes.rateLimited:
      return CommentFailure(
        'rate-limited',
        message.isNotEmpty
            ? message
            : (writing ? '$action太频繁，请稍后再试' : '评论加载太频繁，请稍后再试'),
      );
    case PluginErrorCodes.authRequired:
      final String fallback;
      if (!writing) {
        fallback = '查看评论需要先在$shortSource登录';
      } else if (action == '点赞评论') {
        fallback = '点赞评论需要先在$shortSource登录';
      } else {
        fallback = '$action需要先登录$shortSource';
      }
      return CommentFailure(
        'auth-required',
        writing && message.isNotEmpty ? message : fallback,
      );
    case PluginErrorCodes.unsupported:
      return CommentFailure(
        'unsupported',
        writing ? '当前版本插件暂不支持$action' : '当前版本插件暂不支持查看评论',
      );
    case PluginErrorCodes.invalidArgument:
      return CommentFailure(
        'invalid-argument',
        message.isNotEmpty ? message : '评论内容不符合要求',
      );
    default:
      if (writing && message.isNotEmpty) {
        return CommentFailure('plugin-error', message);
      }
      return const CommentFailure('plugin-error', '评论加载失败，请稍后重试');
  }
}

/// 解析插件返回的 `CommentPage` DTO；任何越界字段都按上限截断或丢弃。
SongCommentPage parseCommentPage(Object? raw) {
  if (raw is! Map) {
    throw const CommentFailure('bad-data', '评论数据异常，请稍后重试');
  }
  final rawItems = raw['items'];
  if (rawItems is! List) {
    throw const CommentFailure('bad-data', '评论数据异常，请稍后重试');
  }
  final items = <SongComment>[];
  for (final item in rawItems) {
    final parsed = parseSongCommentDto(item);
    if (parsed != null) items.add(parsed);
  }
  final nextCursor = _string(raw['nextCursor'], max: 256);
  final hasMore = raw['hasMore'] == true && nextCursor.isNotEmpty;
  final totalRaw = raw['total'];
  final total = totalRaw is num && totalRaw >= 0 && totalRaw.isFinite
      ? totalRaw.round()
      : null;
  return SongCommentPage(
    items: List<SongComment>.unmodifiable(items),
    nextCursor: nextCursor,
    hasMore: hasMore,
    total: total,
  );
}

/// 解析单条评论 DTO；缺少 `id` 或 `content` 的空条目丢弃。
SongComment? parseSongCommentDto(Object? raw) {
  if (raw is! Map) return null;
  final id = _idString(raw['id'], max: 160);
  final content = _string(raw['content'], max: 2000);
  if (id.isEmpty || content.isEmpty) return null;
  final userRaw = raw['user'];
  final user = userRaw is Map ? userRaw : const <Object?, Object?>{};
  var nickname = _string(user['nickname'], max: 80);
  if (nickname.isEmpty) nickname = '音乐用户';
  final userId = _idString(user['id']);
  final avatarUrl = _safeImageUrl(user['avatarUrl']);
  final createdAtRaw = raw['createdAtMs'];
  final createdAtMs = createdAtRaw is num && createdAtRaw.isFinite
      ? (createdAtRaw < 0 ? 0 : createdAtRaw.round())
      : 0;
  final likedCount = _nonNegativeInt(raw['likedCount']);
  final likedRaw = raw['liked'];
  final liked = likedRaw is bool ? likedRaw : null;
  final replyCount = _nonNegativeInt(raw['replyCount']);
  final replyToRaw = raw['replyTo'];
  SongCommentReplyTo? replyTo;
  if (replyToRaw is Map) {
    final ref = SongCommentReplyTo(
      commentId: _idString(replyToRaw['commentId'], max: 160),
      nickname: _string(replyToRaw['nickname'], max: 80),
      content: _string(replyToRaw['content'], max: 500),
    );
    if (!ref.isEmpty) replyTo = ref;
  }
  return SongComment(
    id: id,
    content: content,
    nickname: nickname,
    userId: userId,
    avatarUrl: avatarUrl,
    createdAtMs: createdAtMs,
    likedCount: likedCount,
    liked: liked,
    replyCount: replyCount,
    replyTo: replyTo,
    canDelete: raw['canDelete'] == true,
  );
}

String _idString(Object? raw, {int max = 64}) {
  if (raw is num && raw.isFinite) return raw.round().toString();
  return _string(raw, max: max);
}

String _string(Object? raw, {required int max}) {
  if (raw == null) return '';
  var text = raw is String ? raw.trim() : '';
  if (text.length > max) {
    final runes = text.runes.toList();
    if (runes.length > max) text = String.fromCharCodes(runes.take(max));
  }
  return text;
}

int? _nonNegativeInt(Object? raw) {
  if (raw is! num || !raw.isFinite || raw < 0) return null;
  return raw.round();
}

String _safeImageUrl(Object? raw) {
  if (raw is! String) return '';
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return '';
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return '';
  if (uri.scheme == 'https') return trimmed;
  if (uri.scheme == 'http') return uri.replace(scheme: 'https').toString();
  return '';
}

/// 评论网关：随插件管理器状态变化重新求值，供播放页入口与评论弹层共用。
final pluginCommentsGatewayProvider = Provider<PluginCommentsGateway>((ref) {
  ref.watch(pluginManagerProvider);
  return PluginCommentsGateway(ref.read(pluginManagerProvider.notifier));
});
