import 'package:kesong/features/player/models/song_comment.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/plugins/capabilities/plugin_comments_adapter.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

typedef FakeCommentsCall = Future<SongCommentPage> Function(
  CommentSort sort,
  String cursor,
  int limit,
);

typedef FakeRepliesCall = Future<SongCommentPage> Function(
  String commentId,
  String cursor,
  int limit,
);

typedef FakePostCall = Future<SongComment?> Function(String content);

typedef FakeReplyPostCall = Future<SongComment?> Function(
  String parentId,
  String content,
);

typedef FakeDeleteCall = Future<void> Function(String commentId);

typedef FakeLikeCall = Future<CommentLikeResult> Function(
  String commentId,
  bool liked,
);

class CommentGatewayCall {
  const CommentGatewayCall({
    required this.method,
    this.sort,
    this.commentId = '',
    this.cursor = '',
    this.limit = 0,
  });

  final String method;
  final CommentSort? sort;
  final String commentId;
  final String cursor;
  final int limit;
}

/// 可编程评论网关替身：用于弹层、控制器与播放页入口测试。
class FakeCommentsGateway implements PluginCommentsGateway {
  FakeCommentsGateway({
    this.supportedSources = const <String>{'netease'},
    this.postingSources,
    this.viewingRepliesSources,
    this.replyingSources,
    this.deletingSources,
    this.likingSources,
    this.onGetComments,
    this.onGetReplies,
    this.onPostComment,
    this.onPostReply,
    this.onDeleteComment,
    this.onLikeComment,
  });

  final Set<String> supportedSources;
  final Set<String>? postingSources;
  final Set<String>? viewingRepliesSources;
  final Set<String>? replyingSources;
  final Set<String>? deletingSources;
  final Set<String>? likingSources;
  FakeCommentsCall? onGetComments;
  FakeRepliesCall? onGetReplies;
  FakePostCall? onPostComment;
  FakeReplyPostCall? onPostReply;
  FakeDeleteCall? onDeleteComment;
  FakeLikeCall? onLikeComment;
  final List<CommentGatewayCall> calls = <CommentGatewayCall>[];
  final List<Track> commentTracks = <Track>[];
  final List<String> replyIds = <String>[];
  final List<String> postTracks = <String>[];
  final List<String> replyPostContents = <String>[];
  final List<String> deletedIds = <String>[];
  final List<String> likedIds = <String>[];
  final List<bool> likedValues = <bool>[];

  @override
  bool supports(String sourceId) => supportedSources.contains(sourceId);

  @override
  bool supportsPosting(String sourceId) =>
      (postingSources ?? supportedSources).contains(sourceId);

  @override
  bool supportsViewingReplies(String sourceId) =>
      (viewingRepliesSources ?? supportedSources).contains(sourceId);

  @override
  bool supportsReplying(String sourceId) =>
      (replyingSources ?? supportedSources).contains(sourceId);

  @override
  bool supportsDeleting(String sourceId) =>
      (deletingSources ?? supportedSources).contains(sourceId);

  @override
  bool supportsLiking(String sourceId) =>
      (likingSources ?? supportedSources).contains(sourceId);

  @override
  RegisteredCapability? capabilityFor(String sourceId) => null;

  @override
  Future<SongCommentPage> getComments(
    Track track,
    CommentSort sort, {
    String cursor = '',
    int limit = 20,
  }) {
    calls.add(
      CommentGatewayCall(
        method: 'getComments',
        sort: sort,
        cursor: cursor,
        limit: limit,
      ),
    );
    commentTracks.add(track);
    final handler = onGetComments;
    if (handler == null) {
      return Future<SongCommentPage>.value(const SongCommentPage.empty());
    }
    return handler(sort, cursor, limit);
  }

  @override
  Future<SongCommentPage> getReplies(
    Track track,
    String commentId, {
    String cursor = '',
    int limit = 10,
  }) {
    calls.add(
      CommentGatewayCall(
        method: 'getReplies',
        commentId: commentId,
        cursor: cursor,
        limit: limit,
      ),
    );
    replyIds.add(commentId);
    final handler = onGetReplies;
    if (handler == null) {
      return Future<SongCommentPage>.value(const SongCommentPage.empty());
    }
    return handler(commentId, cursor, limit);
  }

  @override
  Future<SongComment?> postComment(Track track, String content) {
    calls.add(const CommentGatewayCall(method: 'postComment'));
    postTracks.add('${track.source.id}:${track.id}:$content');
    final handler = onPostComment;
    if (handler == null) return Future<SongComment?>.value(null);
    return handler(content);
  }

  @override
  Future<SongComment?> postReply(
    Track track,
    String commentId,
    String content,
  ) {
    calls.add(CommentGatewayCall(method: 'postReply', commentId: commentId));
    replyPostContents.add('$commentId:$content');
    final handler = onPostReply;
    if (handler == null) return Future<SongComment?>.value(null);
    return handler(commentId, content);
  }

  @override
  Future<void> deleteComment(Track track, String commentId) {
    calls.add(
      CommentGatewayCall(method: 'deleteComment', commentId: commentId),
    );
    deletedIds.add(commentId);
    final handler = onDeleteComment;
    if (handler == null) return Future<void>.value();
    return handler(commentId);
  }

  @override
  Future<CommentLikeResult> likeComment(
    Track track,
    String commentId,
    bool liked,
  ) {
    calls.add(CommentGatewayCall(method: 'likeComment', commentId: commentId));
    likedIds.add(commentId);
    likedValues.add(liked);
    final handler = onLikeComment;
    if (handler == null) {
      return Future<CommentLikeResult>.value(CommentLikeResult(liked: liked));
    }
    return handler(commentId, liked);
  }
}

SongComment sampleComment(
  String id, {
  String? content,
  String nickname = '晚风与河',
  String? avatarUrl,
  int likedCount = 12,
  bool? liked,
  int? replyCount,
  int? createdAtMs,
  SongCommentReplyTo? replyTo,
  bool canDelete = false,
}) {
  return SongComment(
    id: id,
    content: content ?? '评论 $id',
    nickname: nickname,
    avatarUrl: avatarUrl ?? '',
    likedCount: likedCount,
    liked: liked,
    replyCount: replyCount,
    createdAtMs: createdAtMs ?? 0,
    replyTo: replyTo,
    canDelete: canDelete,
  );
}
