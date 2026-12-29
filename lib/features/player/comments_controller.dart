import 'package:flutter/foundation.dart';

import '../plugins/capabilities/plugin_comments_adapter.dart';
import 'models/song_comment.dart';

typedef CommentsFetch = Future<SongCommentPage> Function(
  CommentSort sort, {
  String cursor,
  int limit,
});

typedef CommentRepliesFetch = Future<SongCommentPage> Function(
  String commentId, {
  String cursor,
  int limit,
});

typedef CommentPost = Future<SongComment?> Function(String content);

typedef CommentReplyPost = Future<SongComment?> Function(
  String parentId,
  String content,
);

typedef CommentDelete = Future<void> Function(String commentId);

typedef CommentLikeToggle = Future<CommentLikeResult> Function(
  String commentId,
  bool liked,
);

/// 网易云评论字数上限（与插件侧 `COMMENT_MAX_LENGTH` 保持一致）。
const int kCommentMaxLength = 140;

/// 统一评论输入：CRLF/CR 归一到 LF 并去掉首尾空白；昵称等正文里的换行保留。
String normalizeCommentInput(String raw) {
  return raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
}

/// 回发表单前校验：空内容与超长返回可直接展示的中文错误，合法返回 null。
String? validateCommentInput(String raw) {
  final text = normalizeCommentInput(raw);
  if (text.isEmpty) return '评论内容不能为空';
  if (text.runes.length > kCommentMaxLength) {
    return '评论内容最多 $kCommentMaxLength 个字';
  }
  return null;
}

/// 单个评论下的楼中楼状态（懒加载，展开时才拉第一页）。
class CommentReplyBlock {
  List<SongComment> items = const <SongComment>[];
  String nextCursor = '';
  bool hasMore = false;
  bool expanded = false;
  bool loading = false;
  bool loadingMore = false;
  String? error;
  String? moreError;
  int? total;
  int generation = 0;

  bool get isEmpty => items.isEmpty;
}

/// 歌曲评论弹层状态机：首屏加载、最热/最新切换、翻页去重、楼中楼展开/收起，
class CommentsController extends ChangeNotifier {
  CommentsController({
    required this.fetchComments,
    required this.fetchReplies,
    this.postComment,
    this.postReply,
    this.deleteComment,
    this.likeComment,
    this.pageSize = 20,
    this.replyPageSize = 10,
  });

  final CommentsFetch fetchComments;
  final CommentRepliesFetch fetchReplies;
  final CommentPost? postComment;
  final CommentReplyPost? postReply;
  final CommentDelete? deleteComment;
  final CommentLikeToggle? likeComment;
  final int pageSize;
  final int replyPageSize;

  CommentSort _sort = CommentSort.hot;
  List<SongComment> _items = const <SongComment>[];
  String _nextCursor = '';
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;
  String? _errorCode;
  String? _loadMoreError;
  int? _total;
  final Map<String, CommentReplyBlock> _replies = <String, CommentReplyBlock>{};

  bool _submitting = false;
  String? _postError;
  String? _deletingId;
  final Set<String> _likingIds = <String>{};
  SongComment? _replyTarget;

  int _generation = 0;
  bool _disposed = false;
  bool _started = false;
  bool _hasLoadedOnce = false;

  CommentSort get sort => _sort;
  List<SongComment> get items => _items;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _hasMore;
  String? get error => _error;
  String? get errorCode => _errorCode;
  String? get loadMoreError => _loadMoreError;
  int? get total => _total;
  bool get hasLoadedOnce => _hasLoadedOnce;

  /// 是否支持发表主楼评论（由宿主网关能力决定）。
  bool get canPost => postComment != null;

  /// 是否支持回复楼中楼。
  bool get canReply => postReply != null;

  /// 是否支持删除自己的评论。
  bool get canDelete => deleteComment != null;

  /// 是否支持评论点赞 / 取消点赞。
  bool get canLike => likeComment != null;

  bool get submitting => _submitting;
  String? get postError => _postError;
  String? get deletingId => _deletingId;
  bool isLiking(String commentId) => _likingIds.contains(commentId);
  SongComment? get replyTarget => _replyTarget;

  CommentReplyBlock? repliesOf(String commentId) => _replies[commentId];

  /// 首次进入弹层时调用一次；切换排序后会自动重新加载。
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await _loadFirst(clearItems: true);
  }

  Future<void> retry() async {
    if (_loading) return;
    if (_items.isEmpty) {
      await _loadFirst(clearItems: true);
    } else {
      await loadMore();
    }
  }

  Future<void> selectSort(CommentSort sort) async {
    if (sort == _sort) return;
    _sort = sort;
    await _loadFirst(clearItems: true);
  }

  Future<void> _loadFirst({required bool clearItems}) async {
    final generation = ++_generation;
    if (clearItems) {
      _items = const <SongComment>[];
      _nextCursor = '';
      _hasMore = false;
      _total = null;
      for (final block in _replies.values) {
        block.generation++;
      }
      _replies.clear();
    }
    _loading = true;
    _loadingMore = false;
    _error = null;
    _errorCode = null;
    _loadMoreError = null;
    _notify();
    try {
      final page = await fetchComments(_sort, cursor: '', limit: pageSize);
      if (_disposed || generation != _generation) return;
      _items = _dedupe(const <SongComment>[], page.items);
      _nextCursor = page.nextCursor;
      _hasMore = page.hasMore && page.nextCursor.isNotEmpty;
      _total = page.total;
    } on CommentFailure catch (failure) {
      if (_disposed || generation != _generation) return;
      _error = failure.message;
      _errorCode = failure.code;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _error = '评论加载失败，请稍后重试';
      _errorCode = 'plugin-error';
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        _hasLoadedOnce = true;
        _notify();
      }
    }
  }

  Future<void> loadMore() async {
    if (_loading || _loadingMore || !_hasMore || _nextCursor.isEmpty) return;
    final generation = _generation;
    final cursor = _nextCursor;
    _loadingMore = true;
    _loadMoreError = null;
    _notify();
    try {
      final page = await fetchComments(_sort, cursor: cursor, limit: pageSize);
      if (_disposed || generation != _generation) return;
      _items = _dedupe(_items, page.items);
      final next = page.nextCursor;
      _nextCursor = next;
      _hasMore = page.hasMore && next.isNotEmpty && next != cursor;
      if (page.total != null) _total = page.total;
    } on CommentFailure catch (failure) {
      if (_disposed || generation != _generation) return;
      _loadMoreError = failure.message;
    } catch (_) {
      if (_disposed || generation != _generation) return;
      _loadMoreError = '加载更多评论失败，请稍后重试';
    } finally {
      if (!_disposed && generation == _generation) {
        _loadingMore = false;
        _notify();
      }
    }
  }

  /// 展开/收起某条评论的楼中楼；首次展开才发起请求。
  Future<void> toggleReplies(String commentId) async {
    if (commentId.isEmpty) return;
    final block = _replies.putIfAbsent(commentId, CommentReplyBlock.new);
    if (block.expanded) {
      block.expanded = false;
      _notify();
      return;
    }
    block.expanded = true;
    if (block.items.isEmpty && !block.loading) {
      await _loadRepliesFirst(commentId, block);
    } else {
      _notify();
    }
  }

  Future<void> retryReplies(String commentId) async {
    final block = _replies[commentId];
    if (block == null || block.loading) return;
    if (block.items.isEmpty) {
      await _loadRepliesFirst(commentId, block);
    } else {
      await loadMoreReplies(commentId);
    }
  }

  Future<void> _loadRepliesFirst(
    String commentId,
    CommentReplyBlock block,
  ) async {
    final generation = ++block.generation;
    block.loading = true;
    block.error = null;
    block.moreError = null;
    _notify();
    try {
      final page = await fetchReplies(
        commentId,
        cursor: '',
        limit: replyPageSize,
      );
      if (_disposed || !_isCurrentBlock(commentId, block, generation)) return;
      block.items = _dedupe(const <SongComment>[], page.items);
      block.nextCursor = page.nextCursor;
      block.hasMore = page.hasMore && page.nextCursor.isNotEmpty;
      block.total = page.total;
    } on CommentFailure catch (failure) {
      if (_disposed || !_isCurrentBlock(commentId, block, generation)) return;
      block.error = failure.message;
    } catch (_) {
      if (_disposed || !_isCurrentBlock(commentId, block, generation)) return;
      block.error = '回复加载失败，请稍后重试';
    } finally {
      if (!_disposed && _isCurrentBlock(commentId, block, generation)) {
        block.loading = false;
        _notify();
      }
    }
  }

  Future<void> loadMoreReplies(String commentId) async {
    final block = _replies[commentId];
    if (block == null ||
        !block.expanded ||
        block.loading ||
        block.loadingMore ||
        !block.hasMore ||
        block.nextCursor.isEmpty) {
      return;
    }
    final generation = block.generation;
    final cursor = block.nextCursor;
    block.loadingMore = true;
    block.moreError = null;
    _notify();
    try {
      final page = await fetchReplies(
        commentId,
        cursor: cursor,
        limit: replyPageSize,
      );
      if (_disposed || !_isCurrentBlock(commentId, block, generation)) return;
      block.items = _dedupe(block.items, page.items);
      final next = page.nextCursor;
      block.nextCursor = next;
      block.hasMore = page.hasMore && next.isNotEmpty && next != cursor;
      if (page.total != null) block.total = page.total;
    } on CommentFailure catch (failure) {
      if (_disposed || !_isCurrentBlock(commentId, block, generation)) return;
      block.moreError = failure.message;
    } catch (_) {
      if (_disposed || !_isCurrentBlock(commentId, block, generation)) return;
      block.moreError = '加载更多回复失败，请稍后重试';
    } finally {
      if (!_disposed && _isCurrentBlock(commentId, block, generation)) {
        block.loadingMore = false;
        _notify();
      }
    }
  }

  /// 进入楼中楼回复态：输入栏展示「回复 @昵称」chip，可取消。
  void beginReply(SongComment target) {
    if (!canReply || target.id.isEmpty) return;
    _replyTarget = target;
    _postError = null;
    _notify();
  }

  void cancelReply() {
    if (_replyTarget == null && _postError == null) return;
    _replyTarget = null;
    _postError = null;
    _notify();
  }

  void clearPostError() {
    if (_postError == null) return;
    _postError = null;
    _notify();
  }

  /// 发表主楼评论；成功返回 null（输入框可清空），失败返回错误文案并保留输入。
  Future<String?> submitPost(String rawText) async {
    if (_submitting) return '评论正在发送，请稍候';
    final error = validateCommentInput(rawText);
    if (error != null) {
      _postError = error;
      _notify();
      return error;
    }
    final sender = postComment;
    if (sender == null) {
      const message = '当前版本插件暂不支持发表评论';
      _postError = message;
      _notify();
      return message;
    }
    final text = normalizeCommentInput(rawText);
    _submitting = true;
    _postError = null;
    _notify();
    try {
      final created = await sender(text);
      if (_disposed) return null;
      _submitting = false;
      if (created != null) {
        await _applyCreatedPost(created);
      } else {
        await _refreshLatestAfterUnreturnedPost();
      }
      return null;
    } on CommentFailure catch (failure) {
      if (_disposed) return failure.message;
      _submitting = false;
      _postError = failure.message;
      _notify();
      return failure.message;
    } catch (_) {
      if (_disposed) return '评论发布失败，请稍后重试';
      _submitting = false;
      _postError = '评论发布失败，请稍后重试';
      _notify();
      return _postError;
    }
  }

  /// 回复楼中楼（回复对象始终是当前展开的主评论）；成功返回 null，失败保留输入。
  Future<String?> submitReply(String parentId, String rawText) async {
    if (_submitting) return '评论正在发送，请稍候';
    if (parentId.isEmpty) return '回复对象不存在，请重新展开回复';
    final error = validateCommentInput(rawText);
    if (error != null) {
      _postError = error;
      _notify();
      return error;
    }
    final sender = postReply;
    if (sender == null) {
      const message = '当前版本插件暂不支持回复评论';
      _postError = message;
      _notify();
      return message;
    }
    final text = normalizeCommentInput(rawText);
    _submitting = true;
    _postError = null;
    _notify();
    try {
      final created = await sender(parentId, text);
      if (_disposed) return null;
      _submitting = false;
      if (created != null) {
        _appendCreatedReply(parentId, created);
      } else {
        _bumpReplyCount(parentId);
        final block = _replies[parentId];
        if (block != null && block.expanded) {
          await _loadRepliesFirst(parentId, block);
        }
      }
      _replyTarget = null;
      _notify();
      return null;
    } on CommentFailure catch (failure) {
      if (_disposed) return failure.message;
      _submitting = false;
      _postError = failure.message;
      _notify();
      return failure.message;
    } catch (_) {
      if (_disposed) return '回复发布失败，请稍后重试';
      _submitting = false;
      _postError = '回复发布失败，请稍后重试';
      _notify();
      return _postError;
    }
  }

  /// 删除自己的评论或楼中楼回复；成功返回 null 并同步本地计数，失败返回错误文案。
  Future<String?> removeComment(String commentId, {String? parentId}) async {
    if (commentId.isEmpty) return '评论不存在';
    if (_deletingId != null) return '正在删除评论，请稍候';
    final remover = deleteComment;
    if (remover == null) return '当前版本插件暂不支持删除评论';
    _deletingId = commentId;
    _notify();
    try {
      await remover(commentId);
      if (_disposed) return null;
      if (parentId != null && parentId.isNotEmpty) {
        final block = _replies[parentId];
        if (block != null) {
          final before = block.items.length;
          block.items = List<SongComment>.unmodifiable(
            block.items.where((item) => item.id != commentId),
          );
          if (block.items.length < before && block.total != null) {
            block.total = (block.total! - 1).clamp(0, 1 << 31);
          }
        }
        _bumpReplyCount(parentId, delta: -1);
      } else {
        final before = _items.length;
        _items = List<SongComment>.unmodifiable(
          _items.where((item) => item.id != commentId),
        );
        if (_items.length < before && _total != null) {
          _total = (_total! - 1).clamp(0, 1 << 31);
        }
        _replies.remove(commentId);
      }
      _deletingId = null;
      _notify();
      return null;
    } on CommentFailure catch (failure) {
      if (_disposed) return failure.message;
      _deletingId = null;
      _notify();
      return failure.message;
    } catch (_) {
      if (_disposed) return '删除评论失败，请稍后重试';
      _deletingId = null;
      _notify();
      return '删除评论失败，请稍后重试';
    }
  }

  /// 点赞 / 取消点赞评论或楼中楼回复。
  Future<CommentFailure?> toggleLike(
    String commentId, {
    String? parentId,
  }) async {
    if (commentId.isEmpty) {
      return const CommentFailure('invalid-argument', '评论不存在');
    }
    final liker = likeComment;
    if (liker == null) {
      return const CommentFailure('unsupported', '当前版本插件暂不支持评论点赞');
    }
    if (_likingIds.contains(commentId)) return null;
    final before = _findComment(commentId, parentId: parentId);
    if (before == null) {
      return const CommentFailure('invalid-argument', '评论不存在');
    }
    final wantLiked = before.liked != true;
    final baseCount = before.likedCount ?? 0;
    final optimisticCount = (wantLiked ? baseCount + 1 : baseCount - 1).clamp(
      0,
      1 << 31,
    );
    _replaceComment(
      commentId,
      parentId: parentId,
      next: before.copyWith(liked: wantLiked, likedCount: optimisticCount),
    );
    _likingIds.add(commentId);
    _notify();
    try {
      final result = await liker(commentId, wantLiked);
      if (_disposed) return null;
      final current =
          _findComment(commentId, parentId: parentId) ??
          before.copyWith(liked: wantLiked, likedCount: optimisticCount);
      _replaceComment(
        commentId,
        parentId: parentId,
        next: current.copyWith(
          liked: result.liked,
          likedCount: result.likedCount ?? current.likedCount,
        ),
      );
      _likingIds.remove(commentId);
      _notify();
      return null;
    } on CommentFailure catch (failure) {
      if (_disposed) return failure;
      _replaceComment(commentId, parentId: parentId, next: before);
      _likingIds.remove(commentId);
      _notify();
      return failure;
    } catch (_) {
      if (_disposed) return const CommentFailure('plugin-error', '点赞失败，请稍后重试');
      _replaceComment(commentId, parentId: parentId, next: before);
      _likingIds.remove(commentId);
      _notify();
      return const CommentFailure('plugin-error', '点赞失败，请稍后重试');
    }
  }

  SongComment? _findComment(String commentId, {String? parentId}) {
    if (parentId != null && parentId.isNotEmpty) {
      final block = _replies[parentId];
      if (block == null) return null;
      for (final item in block.items) {
        if (item.id == commentId) return item;
      }
      return null;
    }
    for (final item in _items) {
      if (item.id == commentId) return item;
    }
    return null;
  }

  void _replaceComment(
    String commentId, {
    String? parentId,
    required SongComment next,
  }) {
    if (parentId != null && parentId.isNotEmpty) {
      final block = _replies[parentId];
      if (block == null) return;
      final index = block.items.indexWhere((item) => item.id == commentId);
      if (index < 0) return;
      final copy = List<SongComment>.of(block.items);
      copy[index] = next;
      block.items = List<SongComment>.unmodifiable(copy);
      return;
    }
    final index = _items.indexWhere((item) => item.id == commentId);
    if (index < 0) return;
    final copy = List<SongComment>.of(_items);
    copy[index] = next;
    _items = List<SongComment>.unmodifiable(copy);
  }

  Future<void> _applyCreatedPost(SongComment created) async {
    if (_sort == CommentSort.hot) {
      // 从最热发评论后自动切到最新，先把新评论置顶，再静默刷新最新列表。
      _sort = CommentSort.latest;
      _items = List<SongComment>.unmodifiable(<SongComment>[created]);
      _nextCursor = '';
      _hasMore = false;
      _total = (_total ?? 0) + 1;
      _error = null;
      _errorCode = null;
      _loadMoreError = null;
      _notify();
      final generation = ++_generation;
      try {
        final page = await fetchComments(
          CommentSort.latest,
          cursor: '',
          limit: pageSize,
        );
        if (_disposed || generation != _generation) return;
        _items = _dedupe(<SongComment>[created], page.items);
        _nextCursor = page.nextCursor;
        _hasMore = page.hasMore && page.nextCursor.isNotEmpty;
        if (page.total != null) _total = page.total;
        _notify();
      } catch (_) {
        // 静默刷新失败不打断已发布成功的评论展示。
      }
    } else {
      final existed = _items.any((item) => item.id == created.id);
      _items = _dedupe(<SongComment>[created], _items);
      if (!existed) _total = (_total ?? 0) + 1;
      _notify();
    }
  }

  Future<void> _refreshLatestAfterUnreturnedPost() async {
    _sort = CommentSort.latest;
    await _loadFirst(clearItems: true);
  }

  void _appendCreatedReply(String parentId, SongComment created) {
    final block = _replies[parentId];
    if (block != null) {
      final existed = block.items.any((item) => item.id == created.id);
      block.items = _dedupe(block.items, <SongComment>[created]);
      if (!existed) block.total = (block.total ?? block.items.length - 1) + 1;
    }
    _bumpReplyCount(parentId);
  }

  void _bumpReplyCount(String parentId, {int delta = 1}) {
    final index = _items.indexWhere((item) => item.id == parentId);
    if (index < 0) return;
    final current = _items[index];
    final next = ((current.replyCount ?? 0) + delta).clamp(0, 1 << 31);
    final updated = current.copyWith(replyCount: next);
    final copy = List<SongComment>.of(_items);
    copy[index] = updated;
    _items = List<SongComment>.unmodifiable(copy);
  }

  bool _isCurrentBlock(
    String commentId,
    CommentReplyBlock block,
    int generation,
  ) {
    return identical(_replies[commentId], block) &&
        block.generation == generation;
  }

  List<SongComment> _dedupe(
    List<SongComment> existing,
    List<SongComment> incoming,
  ) {
    final seen = <String>{for (final item in existing) item.id};
    final out = List<SongComment>.of(existing);
    for (final item in incoming) {
      if (seen.add(item.id)) out.add(item);
    }
    return List<SongComment>.unmodifiable(out);
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    for (final block in _replies.values) {
      block.generation++;
    }
    super.dispose();
  }
}
