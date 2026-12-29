import 'package:flutter/foundation.dart';

/// 评论里引用的上一条评论（楼中楼回复对象）。
@immutable
class SongCommentReplyTo {
  const SongCommentReplyTo({
    this.commentId = '',
    this.nickname = '',
    this.content = '',
  });

  final String commentId;
  final String nickname;
  final String content;

  bool get isEmpty => commentId.isEmpty && nickname.isEmpty && content.isEmpty;
}

/// 单条歌曲评论（只读）。字段来自插件 `comments@1` 返回的规范化 DTO。
@immutable
class SongComment {
  const SongComment({
    required this.id,
    required this.content,
    required this.nickname,
    this.userId = '',
    this.avatarUrl = '',
    this.createdAtMs = 0,
    this.likedCount,
    this.liked,
    this.replyCount,
    this.replyTo,
    this.canDelete = false,
  });

  final String id;
  final String content;
  final String nickname;
  final String userId;
  final String avatarUrl;
  final int createdAtMs;
  final int? likedCount;

  /// 账号态下的点赞标记；支持点赞的插件会同步最新状态。
  final bool? liked;

  /// 接口未返回时为 null，此时入口显示「回复」而不是「N 条回复」。
  final int? replyCount;
  final SongCommentReplyTo? replyTo;

  /// 当前登录账号是否为这条评论的作者（仅登录态且插件支持时由插件标记）。
  final bool canDelete;

  SongComment copyWith({
    String? id,
    String? content,
    String? nickname,
    String? userId,
    String? avatarUrl,
    int? createdAtMs,
    int? likedCount,
    bool? liked,
    int? replyCount,
    SongCommentReplyTo? replyTo,
    bool? canDelete,
  }) {
    return SongComment(
      id: id ?? this.id,
      content: content ?? this.content,
      nickname: nickname ?? this.nickname,
      userId: userId ?? this.userId,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      likedCount: likedCount ?? this.likedCount,
      liked: liked ?? this.liked,
      replyCount: replyCount ?? this.replyCount,
      replyTo: replyTo ?? this.replyTo,
      canDelete: canDelete ?? this.canDelete,
    );
  }
}

/// 点赞/取消点赞的单次结果（插件返回或宿主乐观结果校正）。
@immutable
class CommentLikeResult {
  const CommentLikeResult({required this.liked, this.likedCount});

  final bool liked;
  final int? likedCount;
}

/// 一页评论或楼中楼回复。
@immutable
class SongCommentPage {
  const SongCommentPage({
    required this.items,
    this.nextCursor = '',
    this.hasMore = false,
    this.total,
  });

  const SongCommentPage.empty()
    : items = const <SongComment>[],
      nextCursor = '',
      hasMore = false,
      total = null;

  final List<SongComment> items;
  final String nextCursor;
  final bool hasMore;
  final int? total;
}

/// 评论请求的语义错误：用于 UI 区分网络 / 限流 / 需登录等提示。
@immutable
class CommentFailure implements Exception {
  const CommentFailure(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => message;
}
