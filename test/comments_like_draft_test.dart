import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/player/comment_count_cache.dart';
import 'package:kesong/features/player/comment_draft_store.dart';
import 'package:kesong/features/player/comments_controller.dart';
import 'package:kesong/features/player/models/song_comment.dart';
import 'package:kesong/features/player/widgets/comments_sheet.dart';

import 'support/comments_fakes.dart';

CommentsController _likeController({
  required List<SongComment> comments,
  List<SongComment>? replies,
  Future<CommentLikeResult> Function(String commentId, bool liked)? like,
}) {
  return CommentsController(
    fetchComments: (sort, {String cursor = '', int limit = 20}) async =>
        SongCommentPage(items: comments, total: comments.length),
    fetchReplies: (commentId, {String cursor = '', int limit = 10}) async =>
        SongCommentPage(items: replies ?? const <SongComment>[]),
    likeComment: like,
  );
}

void main() {
  group('评论点赞状态机', () {
    test('乐观点赞：立即 +1 并锁定重复点击，完成后校正为服务端计数', () async {
      final gate = Completer<CommentLikeResult>();
      final calls = <String>[];
      final c = _likeController(
        comments: <SongComment>[
          sampleComment('main', liked: false, likedCount: 12),
        ],
        like: (id, liked) {
          calls.add('$id:$liked');
          return gate.future;
        },
      );
      await c.start();
      expect(c.canLike, isTrue);

      final pending = c.toggleLike('main');
      expect(c.items.single.liked, isTrue);
      expect(c.items.single.likedCount, 13);
      expect(c.isLiking('main'), isTrue);
      expect(await c.toggleLike('main'), isNull, reason: '请求在途忽略重复点击');
      expect(calls, <String>['main:true']);

      gate.complete(const CommentLikeResult(liked: true, likedCount: 25));
      expect(await pending, isNull);
      expect(c.items.single.likedCount, 25);
      expect(c.isLiking('main'), isFalse);

      // 再点一次取消点赞，服务端未返回计数时保留乐观值。
      expect(await c.toggleLike('main'), isNull);
      expect(calls, <String>['main:true', 'main:false']);
    });

    test('点赞失败回滚原状态并返回错误；不支持点赞时直接拒绝', () async {
      final c = _likeController(
        comments: <SongComment>[
          sampleComment('main', liked: false, likedCount: 0),
        ],
        like: (id, liked) async =>
            throw const CommentFailure('rate-limited', '评论点赞太频繁，请稍后再试'),
      );
      await c.start();
      final failure = await c.toggleLike('main');
      expect(failure?.code, 'rate-limited');
      expect(failure?.message, '评论点赞太频繁，请稍后再试');
      expect(c.items.single.liked, isFalse);
      expect(c.items.single.likedCount, 0);
      expect(c.isLiking('main'), isFalse);

      final noLike = _likeController(
        comments: <SongComment>[sampleComment('main')],
      );
      await noLike.start();
      expect(noLike.canLike, isFalse);
      final unsupported = await noLike.toggleLike('main');
      expect(unsupported?.code, 'unsupported');
    });

    test('楼中楼回复点赞：只更新对应回复，不影响主楼；取消点赞下限为 0', () async {
      final c = _likeController(
        comments: <SongComment>[
          sampleComment('main', liked: false, likedCount: 7, replyCount: 1),
        ],
        replies: <SongComment>[sampleComment('r1', liked: true, likedCount: 0)],
        like: (id, liked) async => CommentLikeResult(liked: liked),
      );
      await c.start();
      await c.toggleReplies('main');
      expect(await c.toggleLike('r1', parentId: 'main'), isNull);
      expect(c.repliesOf('main')!.items.single.liked, isFalse);
      expect(c.repliesOf('main')!.items.single.likedCount, 0);
      expect(c.items.single.liked, isFalse);
      expect(c.items.single.likedCount, 7);
    });

    test('评论不存在返回错误，不发请求', () async {
      var called = false;
      final c = _likeController(
        comments: <SongComment>[sampleComment('main')],
        like: (id, liked) async {
          called = true;
          return CommentLikeResult(liked: liked);
        },
      );
      await c.start();
      final failure = await c.toggleLike('missing');
      expect(failure?.message, '评论不存在');
      expect(called, isFalse);
    });
  });

  group('主楼草稿存储', () {
    test('按来源 + 歌曲 id 隔离保存、读取与清除；空白内容视作清除', () async {
      final kv = MemoryKeyValueStore();
      final store = CommentDraftStore(kv);

      await store.save('netease', '347230', '上次没发完的话');
      expect(await store.load('netease', '347230'), '上次没发完的话');
      expect(await store.load('netease', '999'), isNull);
      expect(await store.load('qq', '347230'), isNull);

      await store.save('netease', '347230', '   ');
      expect(await store.load('netease', '347230'), isNull);

      await store.save('netease', 'a/b:c', '特殊 id');
      expect(await store.load('netease', 'a/b:c'), '特殊 id');
      expect(await store.load('netease', 'a/b'), isNull);

      await store.clear('netease', 'a/b:c');
      expect(await store.load('netease', 'a/b:c'), isNull);
      expect(
        kv.values.keys.where((k) => k.contains('comment_draft')),
        isEmpty,
        reason: '清除后不保留空键',
      );
    });
  });

  group('评论数缓存与角标格式', () {
    test('缓存写入、同值去重、过期失效与通知次数', () {
      final cache = CommentCountCache(ttl: const Duration(minutes: 5));
      var notified = 0;
      cache.addListener(() => notified++);
      final t0 = DateTime(2026, 12, 29, 12);
      expect(cache.read('netease', '1', now: t0), isNull);

      cache.write('netease', '1', 70750, now: t0);
      expect(cache.read('netease', '1', now: t0), 70750);
      expect(notified, 1);

      cache.write(
        'netease',
        '1',
        70750,
        now: t0.add(const Duration(minutes: 1)),
      );
      expect(notified, 1, reason: 'TTL 内同值不重复通知');

      cache.write('netease', '1', 0, now: t0.add(const Duration(minutes: 2)));
      expect(
        cache.read('netease', '1', now: t0.add(const Duration(minutes: 2))),
        0,
      );
      expect(notified, 2);

      expect(
        cache.read('netease', '1', now: t0.add(const Duration(minutes: 8))),
        isNull,
        reason: '超过 TTL 视为未缓存',
      );
      expect(cache.read('qq', '1', now: t0), isNull);
    });

    test('角标格式：0/null 隐藏，9999 以下原数字，1 万以上用万/亿', () {
      expect(formatCommentCountBadge(null), isNull);
      expect(formatCommentCountBadge(0), isNull);
      expect(formatCommentCountBadge(-1), isNull);
      expect(formatCommentCountBadge(1), '1');
      expect(formatCommentCountBadge(9999), '9999');
      expect(formatCommentCountBadge(10000), '1万');
      expect(formatCommentCountBadge(70750), '7.1万');
      expect(formatCommentCountBadge(1230000), '123万');
      expect(formatCommentCountBadge(100000000), '1亿');
      expect(formatCommentCountBadge(123000000), '1.2亿');
    });
  });
}
