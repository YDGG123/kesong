import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/comments_controller.dart';
import 'package:kesong/features/player/models/song_comment.dart';
import 'package:kesong/features/plugins/capabilities/plugin_comments_adapter.dart';

import 'support/comments_fakes.dart';

CommentsController _controller({
  required Future<SongCommentPage> Function(
    CommentSort, {
    String cursor,
    int limit,
  })
  fetch,
  Future<SongCommentPage> Function(String, {String cursor, int limit})? replies,
  Future<SongComment?> Function(String)? post,
  Future<SongComment?> Function(String, String)? reply,
  Future<void> Function(String)? delete,
}) {
  return CommentsController(
    fetchComments: (sort, {String cursor = '', int limit = 20}) =>
        fetch(sort, cursor: cursor, limit: limit),
    fetchReplies: (commentId, {String cursor = '', int limit = 10}) =>
        replies == null
        ? Future<SongCommentPage>.value(const SongCommentPage.empty())
        : replies(commentId, cursor: cursor, limit: limit),
    postComment: post,
    postReply: reply,
    deleteComment: delete,
  );
}

SongCommentPage _page(
  List<SongComment> items, {
  int? total,
  bool hasMore = false,
}) {
  return SongCommentPage(
    items: items,
    nextCursor: hasMore ? 'o:1' : '',
    hasMore: hasMore,
    total: total ?? items.length,
  );
}

void main() {
  group('评论输入校验', () {
    test('归一换行与首尾空白，按 Unicode 字符计数', () {
      expect(normalizeCommentInput('  a\r\nb\rc  '), 'a\nb\nc');
      expect(validateCommentInput('   \n\t '), '评论内容不能为空');
      expect(validateCommentInput('字' * 140), isNull);
      expect(validateCommentInput('字' * 141), '评论内容最多 140 个字');
      expect(validateCommentInput('😀' * 140), isNull);
      expect(validateCommentInput('😀' * 141), '评论内容最多 140 个字');
    });
  });

  group('发表主楼评论', () {
    test('最新排序下成功：新评论置顶、总数 +1、不重复请求，输入错误不发请求', () async {
      final fetched = <CommentSort>[];
      final posted = <String>[];
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async {
          fetched.add(sort);
          return _page(<SongComment>[sampleComment('old')], total: 1);
        },
        post: (text) async {
          posted.add(text);
          return sampleComment('new', content: text, canDelete: true);
        },
      );
      await c.start();
      expect(c.sort, CommentSort.hot);
      await c.selectSort(CommentSort.latest);
      fetched.clear();

      expect(await c.submitPost('   '), '评论内容不能为空');
      expect(c.postError, '评论内容不能为空');
      expect(posted, isEmpty);

      expect(await c.submitPost('  新评论\r\n第二行  '), isNull);
      expect(posted, <String>['新评论\n第二行']);
      expect(c.postError, isNull);
      expect(c.items.map((e) => e.id), <String>['new', 'old']);
      expect(c.total, 2);
      expect(fetched, isEmpty, reason: '已有返回 DTO 时直接插入，不拉列表');
    });

    test('最热排序下发评论自动切到最新并静默刷新，刷新失败仍保留新评论', () async {
      var latestFetchCount = 0;
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async {
          if (sort == CommentSort.latest) {
            latestFetchCount++;
            if (latestFetchCount == 1) {
              throw const CommentFailure('network', 'offline');
            }
            return _page(<SongComment>[
              sampleComment('a'),
              sampleComment('old'),
            ], total: 2);
          }
          return _page(<SongComment>[sampleComment('old')], total: 1);
        },
        post: (text) async => sampleComment('new', content: text),
      );
      await c.start();
      final result = await c.submitPost('发一条');
      expect(result, isNull);
      expect(c.sort, CommentSort.latest);
      expect(c.items.single.id, 'new');
      expect(latestFetchCount, 1);

      final second = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async {
          if (sort == CommentSort.latest) {
            return _page(<SongComment>[
              sampleComment('a'),
              sampleComment('old'),
            ], total: 2);
          }
          return _page(<SongComment>[sampleComment('old')], total: 1);
        },
        post: (text) async => sampleComment('new', content: text),
      );
      await second.start();
      await second.submitPost('发一条');
      expect(second.sort, CommentSort.latest);
      expect(second.items.map((e) => e.id), <String>['new', 'a', 'old']);
      expect(second.total, 2);
    });

    test('失败保留输入与错误提示；并发提交被拦截；无回调提示不支持', () async {
      final gate = <Completer<SongComment?>>[];
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            _page(<SongComment>[sampleComment('old')], total: 1),
        post: (text) {
          final completer = Completer<SongComment?>();
          gate.add(completer);
          return completer.future;
        },
      );
      await c.start();
      final pending = c.submitPost('第一次');
      expect(c.submitting, isTrue);
      expect(await c.submitPost('第二次'), '评论正在发送，请稍候');
      gate.single.completeError(const CommentFailure('rate-limited', '太频繁了'));
      expect(await pending, '太频繁了');
      expect(c.submitting, isFalse);
      expect(c.postError, '太频繁了');
      expect(c.items.single.id, 'old');

      final noPost = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            const SongCommentPage.empty(),
      );
      expect(noPost.canPost, isFalse);
      expect(await noPost.submitPost('内容'), '当前版本插件暂不支持发表评论');
    });

    test('插件发布成功但未返回 comment 时刷新最新列表', () async {
      final fetched = <CommentSort>[];
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async {
          fetched.add(sort);
          if (sort == CommentSort.latest) {
            return _page(<SongComment>[sampleComment('new')], total: 1);
          }
          return _page(<SongComment>[sampleComment('old')], total: 1);
        },
        post: (text) async => null,
      );
      await c.start();
      expect(await c.submitPost('刷新看看'), isNull);
      expect(c.sort, CommentSort.latest);
      expect(fetched, <CommentSort>[CommentSort.hot, CommentSort.latest]);
      expect(c.items.single.id, 'new');
    });
  });

  group('回复楼中楼', () {
    test('回复成功追加到展开的回复块并更新回复数，成功后退出回复态', () async {
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async => _page(
          <SongComment>[sampleComment('main', replyCount: 1)],
          total: 1,
        ),
        replies: (commentId, {String cursor = '', int limit = 10}) async =>
            _page(<SongComment>[sampleComment('r1', nickname: '甲')], total: 1),
        reply: (parentId, text) async {
          expect(parentId, 'main');
          return sampleComment('r2', content: text, nickname: '我');
        },
      );
      await c.start();
      await c.toggleReplies('main');
      c.beginReply(c.items.single);
      expect(c.replyTarget?.id, 'main');
      expect(await c.submitReply('main', '  新的回复  '), isNull);
      expect(c.replyTarget, isNull);
      final block = c.repliesOf('main')!;
      expect(block.items.map((e) => e.id), <String>['r1', 'r2']);
      expect(block.total, 2);
      expect(c.items.single.replyCount, 2);
    });

    test('回复失败保留回复目标与错误；取消清空目标；未实现时不能进入回复态', () async {
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            _page(<SongComment>[sampleComment('main', replyCount: 0)]),
        reply: (parentId, text) async =>
            throw const CommentFailure('auth-required', '发布评论需要先在网易云登录'),
      );
      await c.start();
      c.beginReply(c.items.single);
      expect(await c.submitReply('main', '测试'), '发布评论需要先在网易云登录');
      expect(c.replyTarget?.id, 'main');
      expect(c.postError, '发布评论需要先在网易云登录');
      c.cancelReply();
      expect(c.replyTarget, isNull);
      expect(c.postError, isNull);

      final readOnly = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            const SongCommentPage.empty(),
      );
      readOnly.beginReply(sampleComment('main'));
      expect(readOnly.replyTarget, isNull);
    });

    test('回复成功但未返回 comment 时刷新该楼中楼并递增回复数', () async {
      var replyLoads = 0;
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            _page(<SongComment>[sampleComment('main', replyCount: 1)]),
        replies: (commentId, {String cursor = '', int limit = 10}) async {
          replyLoads++;
          return _page(<SongComment>[
            sampleComment('r1'),
            if (replyLoads > 1) sampleComment('r2'),
          ], total: replyLoads > 1 ? 2 : 1);
        },
        reply: (parentId, text) async => null,
      );
      await c.start();
      await c.toggleReplies('main');
      c.beginReply(c.items.single);
      expect(await c.submitReply('main', '新增'), isNull);
      expect(replyLoads, 2);
      expect(c.repliesOf('main')!.items.map((e) => e.id), <String>['r1', 'r2']);
      expect(c.items.single.replyCount, 2);
      expect(c.replyTarget, isNull);
    });
  });

  group('删除评论', () {
    test('删除主楼评论移除条目并递减总数；失败保留条目并返回错误', () async {
      var fail = false;
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            _page(<SongComment>[
              sampleComment('a', canDelete: true),
              sampleComment('b'),
            ], total: 2),
        delete: (id) async {
          if (fail) throw const CommentFailure('plugin-error', '删除失败');
        },
      );
      await c.start();
      fail = true;
      expect(await c.removeComment('a'), '删除失败');
      expect(c.items.map((e) => e.id), <String>['a', 'b']);
      expect(c.total, 2);
      expect(c.deletingId, isNull);

      fail = false;
      expect(await c.removeComment('a'), isNull);
      expect(c.items.map((e) => e.id), <String>['b']);
      expect(c.total, 1);
    });

    test('删除楼中楼回复同步移除并递减回复数；删除中拦截并发操作', () async {
      final gates = <Completer<void>>[];
      final c = _controller(
        fetch: (sort, {String cursor = '', int limit = 20}) async =>
            _page(<SongComment>[sampleComment('main', replyCount: 2)]),
        replies: (commentId, {String cursor = '', int limit = 10}) async =>
            _page(<SongComment>[
              sampleComment('r1', canDelete: true),
              sampleComment('r2'),
            ], total: 2),
        delete: (id) {
          final completer = Completer<void>();
          gates.add(completer);
          return completer.future;
        },
      );
      await c.start();
      await c.toggleReplies('main');
      final pending = c.removeComment('r1', parentId: 'main');
      expect(c.deletingId, 'r1');
      expect(await c.removeComment('r2', parentId: 'main'), '正在删除评论，请稍候');
      gates.single.complete();
      expect(await pending, isNull);
      expect(c.repliesOf('main')!.items.map((e) => e.id), <String>['r2']);
      expect(c.repliesOf('main')!.total, 1);
      expect(c.items.single.replyCount, 1);
      expect(c.deletingId, isNull);
    });
  });
}
