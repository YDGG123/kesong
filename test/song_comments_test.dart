import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/core/widgets/kesong_image_headers.dart';
import 'package:kesong/core/widgets/kesong_network_image.dart';
import 'package:kesong/features/player/comment_draft_store.dart';
import 'package:kesong/features/player/comments_controller.dart';
import 'package:kesong/features/player/models/song_comment.dart';
import 'package:kesong/features/player/models/track.dart';
import 'package:kesong/features/player/widgets/comments_sheet.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/capabilities/plugin_comments_adapter.dart';

import 'support/comments_fakes.dart';
import 'support/plugin_account_fakes.dart' show FakePluginAccountsNotifier;

Track _sheetTrack() => Track(
  id: 'netease:347230',
  source: MusicSource.netease,
  title: '世界之旅',
  artist: '善宇',
  ref: '347230',
);

Future<void> _openSheet(
  WidgetTester tester,
  FakeCommentsGateway gateway, {
  ThemeData? theme,
  Key? hostKey,
  bool loggedIn = false,
  MemoryKeyValueStore? store,
  Track? track,
  String sourceId = 'netease',
}) async {
  await tester.pumpWidget(
    ProviderScope(
      key: hostKey ?? UniqueKey(),
      overrides: [
        keyValueStoreProvider.overrideWithValue(store ?? MemoryKeyValueStore()),
        pluginCommentsGatewayProvider.overrideWithValue(gateway),
        pluginAccountManagerProvider.overrideWith(
          () => FakePluginAccountsNotifier(
            loggedIn: loggedIn,
            sourceId: sourceId,
          ),
        ),
      ],
      child: MaterialApp(
        theme: theme ?? kesongLightTheme,
        home: Scaffold(
          body: Center(
            child: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showCommentsSheet(context, track ?? _sheetTrack()),
                child: const Text('打开评论'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开评论'));
  await tester.pumpAndSettle();
}

void main() {
  group('评论 DTO 解析', () {
    test('解析合法评论并截断超长字段，丢弃缺 id / content 的条目', () {
      final page = parseCommentPage(<String, Object?>{
        'items': <Object?>[
          <String, Object?>{
            'id': '1',
            'content': '长' * 2100,
            'createdAtMs': 1700000000000,
            'likedCount': 12,
            'replyCount': 3,
            'liked': true,
            'user': <String, Object?>{
              'nickname': '名' * 100,
              'id': 123,
              'avatarUrl': 'http://p1.music.126.net/a.jpg',
            },
            'replyTo': <String, Object?>{
              'commentId': '9',
              'nickname': '被回复' * 30,
              'content': '复' * 600,
            },
          },
          <String, Object?>{'id': '', 'content': '没有 id'},
          <String, Object?>{'id': '2', 'content': '   '},
          'not-a-map',
        ],
        'nextCursor': 'o:2',
        'hasMore': true,
        'total': 45,
      });
      expect(page.items, hasLength(1));
      final item = page.items.single;
      expect(item.id, '1');
      expect(item.content.runes.length, 2000);
      expect(item.nickname.runes.length, 80);
      expect(item.userId, '123');
      expect(item.avatarUrl, 'https://p1.music.126.net/a.jpg');
      expect(item.likedCount, 12);
      expect(item.liked, isTrue);
      expect(item.replyCount, 3);
      expect(item.replyTo?.commentId, '9');
      expect(item.replyTo?.nickname.runes.length, 80);
      expect(item.replyTo?.content.runes.length, 500);
      expect(page.nextCursor, 'o:2');
      expect(page.hasMore, isTrue);
      expect(page.total, 45);
    });

    test('QQ 音乐长 CmId 与 replyTo commentId 不被 64 字符截断', () {
      const longId =
          '1!pWdY9ocguBtMb1cIuNWXP7mpEJSR5Sw0X3AmnrXV56wMLtmHJz4js253p5p3420F';
      final page = parseCommentPage(<String, Object?>{
        'items': <Object?>[
          <String, Object?>{
            'id': longId,
            'content': '长评论 id',
            'user': <String, Object?>{'nickname': '听歌的人'},
            'replyTo': <String, Object?>{'commentId': longId},
          },
        ],
        'total': 1,
      });
      expect(page.items.single.id, longId);
      expect(page.items.single.replyTo?.commentId, longId);
    });

    test('hasMore 缺游标视为末页，非法字段被清洗，坏页报错', () {
      final page = parseCommentPage(<String, Object?>{
        'items': <Object?>[
          <String, Object?>{
            'id': '2',
            'content': '正文',
            'createdAtMs': -5,
            'likedCount': -1,
            'replyCount': -2,
            'user': <String, Object?>{'avatarUrl': 'javascript:alert(1)'},
            'replyTo': <String, Object?>{},
          },
        ],
        'hasMore': true,
        'nextCursor': '',
        'total': -3,
      });
      expect(page.hasMore, isFalse);
      expect(page.nextCursor, isEmpty);
      expect(page.total, isNull);
      final item = page.items.single;
      expect(item.nickname, '音乐用户');
      expect(item.avatarUrl, isEmpty);
      expect(item.createdAtMs, 0);
      expect(item.likedCount, isNull);
      expect(item.replyCount, isNull);
      expect(item.replyTo, isNull);

      expect(() => parseCommentPage(null), throwsA(isA<CommentFailure>()));
      expect(
        () => parseCommentPage(<String, Object?>{'items': 'bad'}),
        throwsA(isA<CommentFailure>()),
      );
    });
  });

  group('评论展示格式', () {
    test('相对时间', () {
      final now = DateTime(2026, 12, 29, 12);
      int ms(DateTime t) => t.millisecondsSinceEpoch;
      expect(formatCommentTime(0, now: now), isEmpty);
      expect(
        formatCommentTime(
          ms(now.subtract(const Duration(seconds: 30))),
          now: now,
        ),
        '刚刚',
      );
      expect(
        formatCommentTime(
          ms(now.subtract(const Duration(minutes: 5))),
          now: now,
        ),
        '5 分钟前',
      );
      expect(
        formatCommentTime(ms(now.subtract(const Duration(hours: 3))), now: now),
        '3 小时前',
      );
      expect(
        formatCommentTime(ms(now.subtract(const Duration(days: 2))), now: now),
        '2 天前',
      );
      expect(
        formatCommentTime(ms(now.subtract(const Duration(days: 10))), now: now),
        '1 周前',
      );
      expect(
        formatCommentTime(ms(now.subtract(const Duration(days: 40))), now: now),
        '11-19',
      );
      expect(
        formatCommentTime(ms(DateTime(2025, 12, 1)), now: now),
        '2025-12-01',
      );
      expect(
        formatCommentTime(ms(now.add(const Duration(minutes: 5))), now: now),
        '刚刚',
      );
    });

    test('点赞数与总数', () {
      expect(formatCommentLikeCount(0), '0');
      expect(formatCommentLikeCount(12), '12');
      expect(formatCommentLikeCount(8291), '8,291');
      expect(formatCommentLikeCount(130000), '13.0 万');
      expect(formatCommentLikeCount(228000), '22.8 万');
      expect(formatCommentLikeCount(100000000), '1.0 亿');
      expect(formatCommentTotal(70750), '共 70,750 条');
      expect(formatCommentTotal(999), '共 999 条');
    });
  });

  group('CommentsController', () {
    test('首屏加载、翻页跨页去重、末页停止请求', () async {
      final cursors = <String>[];
      final controller = CommentsController(
        fetchComments: (sort, {String cursor = '', int limit = 20}) async {
          cursors.add('${sort.value}:$cursor:$limit');
          if (cursor.isEmpty) {
            return SongCommentPage(
              items: <SongComment>[sampleComment('1'), sampleComment('2')],
              nextCursor: 'o:2',
              hasMore: true,
              total: 3,
            );
          }
          return SongCommentPage(
            items: <SongComment>[
              sampleComment('2', content: '重复条目'),
              sampleComment('3'),
            ],
            hasMore: false,
            total: 3,
          );
        },
        fetchReplies: (id, {String cursor = '', int limit = 10}) async =>
            const SongCommentPage.empty(),
      );
      addTearDown(controller.dispose);

      await controller.start();
      expect(controller.hasLoadedOnce, isTrue);
      expect(controller.loading, isFalse);
      expect(controller.items.map((e) => e.id), <String>['1', '2']);
      expect(controller.total, 3);
      expect(controller.hasMore, isTrue);
      expect(controller.error, isNull);

      await controller.loadMore();
      expect(cursors, <String>['hot::20', 'hot:o:2:20']);
      expect(controller.items.map((e) => e.id), <String>['1', '2', '3']);
      expect(controller.items[1].content, '评论 2', reason: '重复 id 保留旧条目');
      expect(controller.hasMore, isFalse);

      await controller.loadMore();
      expect(cursors, hasLength(2), reason: '末页后不再发请求');
    });

    test('翻页失败保留已加载内容，重试继续追加', () async {
      var failNext = true;
      final controller = CommentsController(
        fetchComments: (sort, {String cursor = '', int limit = 20}) async {
          if (cursor.isEmpty) {
            return SongCommentPage(
              items: <SongComment>[sampleComment('1')],
              nextCursor: 'o:1',
              hasMore: true,
              total: 2,
            );
          }
          if (failNext) {
            failNext = false;
            throw const CommentFailure('network', '评论加载失败，请检查网络后重试');
          }
          return SongCommentPage(
            items: <SongComment>[sampleComment('2')],
            hasMore: false,
            total: 2,
          );
        },
        fetchReplies: (id, {String cursor = '', int limit = 10}) async =>
            const SongCommentPage.empty(),
      );
      addTearDown(controller.dispose);

      await controller.start();
      await controller.loadMore();
      expect(controller.items.map((e) => e.id), <String>['1']);
      expect(controller.loadingMore, isFalse);
      expect(controller.loadMoreError, '评论加载失败，请检查网络后重试');

      await controller.retry();
      expect(controller.items.map((e) => e.id), <String>['1', '2']);
      expect(controller.loadMoreError, isNull);
      expect(controller.hasMore, isFalse);
    });

    test('切换排序重置列表并丢弃旧请求结果', () async {
      final hot = Completer<SongCommentPage>();
      final latest = Completer<SongCommentPage>();
      final controller = CommentsController(
        fetchComments: (sort, {String cursor = '', int limit = 20}) =>
            sort == CommentSort.hot ? hot.future : latest.future,
        fetchReplies: (id, {String cursor = '', int limit = 10}) async =>
            const SongCommentPage.empty(),
      );
      addTearDown(controller.dispose);

      final startFuture = controller.start();
      expect(controller.loading, isTrue);
      final switchFuture = controller.selectSort(CommentSort.latest);
      expect(controller.sort, CommentSort.latest);

      latest.complete(
        SongCommentPage(items: <SongComment>[sampleComment('new')], total: 1),
      );
      await switchFuture;
      expect(controller.items.map((e) => e.id), <String>['new']);
      expect(controller.loading, isFalse);

      hot.complete(
        SongCommentPage(items: <SongComment>[sampleComment('old')], total: 1),
      );
      await startFuture;
      expect(controller.items.map((e) => e.id), <String>['new']);
      expect(controller.loading, isFalse);
    });

    test('首屏需登录错误保留错误码，重试成功后恢复', () async {
      var fail = true;
      final controller = CommentsController(
        fetchComments: (sort, {String cursor = '', int limit = 20}) async {
          if (fail) {
            fail = false;
            throw const CommentFailure('auth-required', '查看评论需要先在网易云登录');
          }
          return SongCommentPage(
            items: <SongComment>[sampleComment('ok')],
            total: 1,
          );
        },
        fetchReplies: (id, {String cursor = '', int limit = 10}) async =>
            const SongCommentPage.empty(),
      );
      addTearDown(controller.dispose);

      await controller.start();
      expect(controller.hasLoadedOnce, isTrue);
      expect(controller.items, isEmpty);
      expect(controller.errorCode, 'auth-required');
      expect(controller.error, '查看评论需要先在网易云登录');
      expect(controller.loading, isFalse);

      await controller.retry();
      expect(controller.items.map((e) => e.id), <String>['ok']);
      expect(controller.error, isNull);
      expect(controller.errorCode, isNull);
    });

    test('楼中楼懒加载、展开收起复用、加载更多与失败重试', () async {
      final replyCalls = <String>[];
      var failMore = false;
      final controller = CommentsController(
        fetchComments: (sort, {String cursor = '', int limit = 20}) async =>
            SongCommentPage(
              items: <SongComment>[
                sampleComment('c1', content: '主楼', replyCount: null),
              ],
              total: 1,
            ),
        fetchReplies: (id, {String cursor = '', int limit = 10}) async {
          replyCalls.add('$id:$cursor:$limit');
          if (cursor.isEmpty) {
            return SongCommentPage(
              items: <SongComment>[sampleComment('r1'), sampleComment('r2')],
              nextCursor: 'o:2',
              hasMore: true,
              total: 3,
            );
          }
          if (failMore) {
            failMore = false;
            throw const CommentFailure('rate-limited', '网易云评论请求太频繁，请稍后重试');
          }
          return SongCommentPage(
            items: <SongComment>[sampleComment('r3')],
            total: 3,
          );
        },
      );
      addTearDown(controller.dispose);

      await controller.start();
      expect(controller.repliesOf('c1'), isNull);

      await controller.toggleReplies('c1');
      var block = controller.repliesOf('c1')!;
      expect(block.expanded, isTrue);
      expect(block.items.map((e) => e.id), <String>['r1', 'r2']);
      expect(block.hasMore, isTrue);
      expect(block.total, 3);
      expect(replyCalls, <String>['c1::10']);

      failMore = true;
      await controller.loadMoreReplies('c1');
      expect(block.items, hasLength(2));
      expect(block.moreError, '网易云评论请求太频繁，请稍后重试');
      expect(block.loadingMore, isFalse);

      await controller.retryReplies('c1');
      expect(block.items.map((e) => e.id), <String>['r1', 'r2', 'r3']);
      expect(block.hasMore, isFalse);
      expect(block.moreError, isNull);
      expect(replyCalls, <String>['c1::10', 'c1:o:2:10', 'c1:o:2:10']);

      await controller.toggleReplies('c1');
      expect(block.expanded, isFalse);
      await controller.toggleReplies('c1');
      block = controller.repliesOf('c1')!;
      expect(block.expanded, isTrue);
      expect(replyCalls, hasLength(3), reason: '再次展开复用已加载回复');
    });
  });

  group('评论弹层 Widget', () {
    testWidgets('最热首屏：未登录展示列表与登录引导条，不显示输入框和删除入口', (tester) async {
      final now = DateTime.now();
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              'h1',
              content: '有些人死了，他还活着。每次听到这首歌，都会想起那个在雨里奔跑的自己。',
              nickname: '晚风与河',
              likedCount: 228000,
              createdAtMs: now
                  .subtract(const Duration(hours: 1, minutes: 5))
                  .millisecondsSinceEpoch,
            ),
            for (var i = 2; i <= 7; i++)
              sampleComment(
                'h$i',
                content: '热评内容 $i，这是一段用来撑开列表高度方便滚动加载的评论文字。',
                nickname: '用户$i',
                likedCount: 130000,
                replyCount: 3,
                createdAtMs: now
                    .subtract(Duration(days: 2))
                    .millisecondsSinceEpoch,
              ),
          ],
          total: 70750,
        ),
      );
      await _openSheet(tester, gateway);

      expect(find.text('评论'), findsOneWidget);
      expect(find.text('网易云'), findsOneWidget);
      expect(find.text('世界之旅'), findsOneWidget);
      expect(find.text('善宇 · 网易云音乐'), findsOneWidget);
      expect(find.text('最热'), findsOneWidget);
      expect(find.text('最新'), findsOneWidget);
      expect(find.text('共 70,750 条'), findsOneWidget);
      expect(find.text('晚风与河'), findsOneWidget);
      expect(find.textContaining('有些人死了，他还活着'), findsOneWidget);
      expect(find.text('22.8 万'), findsOneWidget);
      expect(find.text('1 小时前'), findsOneWidget);
      expect(find.text('回复'), findsWidgets);
      expect(find.text('3 条回复'), findsWidgets);
      expect(find.text('用户2'), findsOneWidget);

      // 未登录：底部是登录引导条，没有输入框、发送或删除入口。
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('发送'), findsNothing);
      expect(find.text('写评论'), findsNothing);
      expect(find.text('删除'), findsNothing);
      expect(find.byIcon(Icons.send_rounded), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('comment-login-bar')),
        findsOneWidget,
      );
      expect(find.text('登录网易云后发表评论'), findsOneWidget);
      expect(gateway.calls.single.sort, CommentSort.hot);
      expect(gateway.calls.single.cursor, isEmpty);

      // 滚到底部：热评不翻页，显示「没有更多评论了」。
      await tester.fling(
        find.byKey(const ValueKey<String>('comments-list')),
        const Offset(0, -1600),
        1800,
      );
      await tester.pumpAndSettle();
      expect(find.text('没有更多评论了'), findsOneWidget);
      expect(gateway.calls, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('头像走带浏览器 UA 的网络图，正文支持长按选中复制且字号更易读', (tester) async {
      const body = '可以长按选中复制的评论正文';
      const avatar = 'https://p1.music.126.net/avatar.jpg';
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              'copy1',
              content: body,
              nickname: '头像用户',
              avatarUrl: avatar,
            ),
          ],
          total: 1,
        ),
      );
      await _openSheet(tester, gateway);

      final bodyText = tester.widget<Text>(find.text(body));
      expect(bodyText.style?.fontSize, 15.5);
      expect(
        find.byKey(const ValueKey<String>('comment-selectable-copy1')),
        findsOneWidget,
      );

      final images = tester.widgetList<Image>(find.byType(Image));
      final avatarImage = images.firstWhere((img) {
        final provider = img.image;
        return provider is ResizeImage &&
            provider.imageProvider is KesongNetworkImageProvider;
      });
      final provider =
          (avatarImage.image as ResizeImage).imageProvider
              as KesongNetworkImageProvider;
      expect(provider.url, avatar);
      expect(
        provider.headers?['User-Agent'],
        kKesongBrowserImageHeaders['User-Agent'],
      );

      await tester.longPress(find.text(body));
      await tester.pumpAndSettle();
      expect(find.text('Copy'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('切换到最新重置列表，滚动触底加载下一页并去重', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async {
          if (sort == CommentSort.hot) {
            return SongCommentPage(
              items: <SongComment>[sampleComment('hot', content: '热评甲')],
              total: 8,
            );
          }
          if (cursor.isEmpty) {
            return SongCommentPage(
              items: <SongComment>[
                for (var i = 1; i <= 6; i++)
                  sampleComment(
                    'l$i',
                    content: '最新评论 $i，这是一段用来撑开列表高度方便滚动加载的评论文字。',
                    nickname: '最新用户$i',
                    createdAtMs: DateTime.now()
                        .subtract(Duration(minutes: i))
                        .millisecondsSinceEpoch,
                  ),
              ],
              nextCursor: 'o:6',
              hasMore: true,
              total: 8,
            );
          }
          return SongCommentPage(
            items: <SongComment>[
              sampleComment('l6', content: '最新评论 6（重复）'),
              sampleComment('l7', content: '最新评论 7'),
            ],
            hasMore: false,
            total: 8,
          );
        },
      );
      await _openSheet(tester, gateway);
      expect(find.text('热评甲'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('comments-sort-latest')),
      );
      await tester.pumpAndSettle();
      expect(find.text('热评甲'), findsNothing);
      expect(find.textContaining('最新评论 1'), findsOneWidget);
      expect(gateway.calls.map((c) => c.sort), <CommentSort>[
        CommentSort.hot,
        CommentSort.latest,
      ]);

      await tester.fling(
        find.byKey(const ValueKey<String>('comments-list')),
        const Offset(0, -1600),
        1800,
      );
      await tester.pumpAndSettle();
      expect(gateway.calls.any((c) => c.cursor == 'o:6'), isTrue);
      expect(find.textContaining('最新评论 7'), findsOneWidget);
      expect(find.textContaining('最新评论 6（重复）'), findsNothing);
      expect(find.text('没有更多评论了'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('展开楼中楼、回复引用、查看其余回复、收起后复用缓存', (tester) async {
      final now = DateTime.now();
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('c1', content: '主楼评论', replyCount: null),
          ],
          total: 1,
        ),
        onGetReplies: (commentId, cursor, limit) async {
          if (cursor.isEmpty) {
            return SongCommentPage(
              items: <SongComment>[
                sampleComment(
                  'r1',
                  content: '莫名想到鲁迅',
                  nickname: '冰凍七音',
                  createdAtMs: now
                      .subtract(const Duration(hours: 1))
                      .millisecondsSinceEpoch,
                  replyTo: const SongCommentReplyTo(
                    commentId: 'c1',
                    nickname: '晚风与河',
                    content: '主楼评论',
                  ),
                ),
                sampleComment('r2', content: '这句真的太有力量了', nickname: '南岸'),
              ],
              nextCursor: 'o:2',
              hasMore: true,
              total: 3,
            );
          }
          return SongCommentPage(
            items: <SongComment>[
              sampleComment('r3', content: '第三条楼中楼', nickname: '第三人'),
            ],
            total: 3,
          );
        },
      );
      await _openSheet(tester, gateway);

      final entry = find.byKey(const ValueKey<String>('comment-replies-c1'));
      expect(entry, findsOneWidget);
      expect(
        find.descendant(of: entry, matching: find.text('回复')),
        findsOneWidget,
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();

      expect(find.textContaining('莫名想到鲁迅'), findsOneWidget);
      expect(find.textContaining('冰凍七音'), findsOneWidget);
      expect(find.textContaining('回复 晚风与河'), findsOneWidget);
      expect(find.textContaining('这句真的太有力量了'), findsOneWidget);
      expect(find.textContaining('1 小时前'), findsWidgets);
      expect(gateway.calls.where((c) => c.method == 'getReplies').length, 1);

      await tester.tap(
        find.byKey(const ValueKey<String>('comment-replies-more-c1')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('第三条楼中楼'), findsOneWidget);
      final replyCalls = gateway.calls
          .where((c) => c.method == 'getReplies')
          .toList();
      expect(replyCalls.map((c) => c.cursor), <String>['', 'o:2']);
      expect(replyCalls.every((c) => c.commentId == 'c1'), isTrue);

      // 收起后再展开复用缓存，不再发请求。
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.textContaining('莫名想到鲁迅'), findsNothing);
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.textContaining('莫名想到鲁迅'), findsOneWidget);
      expect(gateway.calls.where((c) => c.method == 'getReplies').length, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('首屏网络失败可重试；需登录时显示登录引导；空评论显示空态', (tester) async {
      var fail = true;
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async {
          if (fail) {
            fail = false;
            throw const CommentFailure('network', '评论加载失败，请检查网络后重试');
          }
          return SongCommentPage(
            items: <SongComment>[sampleComment('ok', content: '恢复的评论')],
            total: 1,
          );
        },
      );
      await _openSheet(tester, gateway);
      expect(find.text('评论没加载出来'), findsOneWidget);
      expect(find.text('评论加载失败，请检查网络后重试'), findsOneWidget);
      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(find.text('恢复的评论'), findsOneWidget);

      final authGateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async =>
            throw const CommentFailure('auth-required', '查看评论需要先在网易云登录'),
      );
      await _openSheet(tester, authGateway, hostKey: UniqueKey());
      expect(find.text('查看评论需要先在网易云登录'), findsOneWidget);
      expect(find.text('在插件页登录网易云账号后，再回来看看评论吧。'), findsOneWidget);

      final emptyGateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async =>
            const SongCommentPage.empty(),
      );
      await _openSheet(tester, emptyGateway, hostKey: UniqueKey());
      expect(find.text('还没有评论'), findsOneWidget);
      expect(find.text('这首歌暂时还没有评论，去网易云写第一条吧。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QQ 来源：文案用来源名，未实现楼中楼时隐藏回复展开与回复入口', (tester) async {
      final qqTrack = Track(
        id: 'qq:0039MnYb0qxYhV',
        source: MusicSource.qq,
        title: '晴天',
        artist: '周杰伦',
        ref: '97773',
      );
      final gateway = FakeCommentsGateway(
        supportedSources: const <String>{'qq'},
        postingSources: const <String>{'qq'},
        deletingSources: const <String>{'qq'},
        viewingRepliesSources: const <String>{},
        replyingSources: const <String>{},
        likingSources: const <String>{},
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              '1!TxSkfjKt5l1lSaHqoevu1C-dPEXjaokJwlz98WSpp3k*',
              content: 'QQ 热评',
              nickname: '听歌的人',
              likedCount: 88,
              replyCount: 6,
            ),
          ],
          total: 412170,
        ),
      );
      await _openSheet(
        tester,
        gateway,
        loggedIn: false,
        track: qqTrack,
        sourceId: 'qq',
      );
      expect(find.text('QQ 音乐'), findsOneWidget);
      expect(find.text('周杰伦 · QQ 音乐'), findsOneWidget);
      expect(find.text('共 412,170 条'), findsOneWidget);
      expect(find.text('88'), findsOneWidget, reason: '不支持点赞时仍保留只读点赞数');
      expect(find.text('6 条回复'), findsNothing);
      expect(
        find.text('回复'),
        findsNothing,
        reason: '未实现 getReplies 的插件不应展示楼中楼入口',
      );
      expect(find.text('登录QQ 音乐后发表评论'), findsOneWidget);

      final loginGateway = FakeCommentsGateway(
        supportedSources: const <String>{'qq'},
        onGetComments: (sort, cursor, limit) async =>
            throw const CommentFailure('auth-required', ''),
      );
      await _openSheet(
        tester,
        loginGateway,
        hostKey: UniqueKey(),
        track: qqTrack,
        sourceId: 'qq',
      );
      expect(find.text('查看评论需要先在QQ 音乐登录'), findsOneWidget);
      expect(find.text('在插件页登录QQ 音乐账号后，再回来看看评论吧。'), findsOneWidget);

      final emptyGateway = FakeCommentsGateway(
        supportedSources: const <String>{'qq'},
        onGetComments: (sort, cursor, limit) async =>
            const SongCommentPage.empty(),
      );
      await _openSheet(
        tester,
        emptyGateway,
        hostKey: UniqueKey(),
        track: qqTrack,
        sourceId: 'qq',
      );
      expect(find.text('这首歌暂时还没有评论，去QQ 音乐写第一条吧。'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('QQ 来源实现楼中楼后展示回复数、回复引用与可展开列表', (tester) async {
      final qqTrack = Track(
        id: 'qq:0039MnYb0qxYhV',
        source: MusicSource.qq,
        title: '晴天',
        artist: '周杰伦',
        ref: '97773',
      );
      const rootId = '1!TxSkfjKt5l1lSaHqoevu1C-dPEXjaokJwlz98WSpp3k*';
      final gateway = FakeCommentsGateway(
        supportedSources: const <String>{'qq'},
        postingSources: const <String>{'qq'},
        viewingRepliesSources: const <String>{'qq'},
        replyingSources: const <String>{},
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              rootId,
              content: '虽然叫晴天，但整个故事都在下雨、',
              nickname: 'Cheer',
              likedCount: 270335,
              replyCount: 1750,
            ),
          ],
          total: 412170,
        ),
        onGetReplies: (commentId, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              '1!reply-quoted',
              content: '同感，前奏一响就回到那年夏天',
              nickname: '听歌的人',
              likedCount: 12,
              replyTo: const SongCommentReplyTo(
                commentId: rootId,
                nickname: 'Cheer',
                content: '虽然叫晴天，但整个故事都在下雨、',
              ),
            ),
          ],
          total: 1750,
        ),
      );
      await _openSheet(tester, gateway, track: qqTrack, sourceId: 'qq');
      final entry = find.byKey(
        const ValueKey<String>('comment-replies-$rootId'),
      );
      expect(entry, findsOneWidget);
      expect(
        find.descendant(of: entry, matching: find.text('1750 条回复')),
        findsOneWidget,
      );
      await tester.tap(entry);
      await tester.pumpAndSettle();
      expect(find.textContaining('同感，前奏一响就回到那年夏天'), findsOneWidget);
      expect(find.textContaining('回复 Cheer'), findsOneWidget);
      expect(gateway.replyIds, <String>[rootId]);
      expect(gateway.calls.where((c) => c.method == 'getReplies').length, 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('奶油 / 琉璃四种明暗主题下弹层均正常渲染', (tester) async {
      for (final style in KesongThemeStyle.values) {
        for (final brightness in Brightness.values) {
          final gateway = FakeCommentsGateway(
            onGetComments: (sort, cursor, limit) async => SongCommentPage(
              items: <SongComment>[
                sampleComment('t1', content: '主题适配评论', replyCount: 2),
              ],
              total: 1,
            ),
            onGetReplies: (commentId, cursor, limit) async => SongCommentPage(
              items: <SongComment>[
                sampleComment(
                  'tr1',
                  content: '主题回复',
                  replyTo: const SongCommentReplyTo(nickname: '晚风与河'),
                ),
              ],
              total: 1,
            ),
          );
          await _openSheet(
            tester,
            gateway,
            theme: kesongThemeFor(style, brightness),
            hostKey: UniqueKey(),
          );
          expect(find.text('主题适配评论'), findsOneWidget);
          await tester.tap(
            find.byKey(const ValueKey<String>('comment-replies-t1')),
          );
          await tester.pumpAndSettle();
          expect(find.textContaining('主题回复'), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      }
    });

    testWidgets('手机横屏使用右侧抽屉而非底部弹层', (tester) async {
      tester.view.physicalSize = const Size(844 * 3, 390 * 3);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('l1', content: '横屏抽屉里的评论'),
            sampleComment('l2', content: '第二条评论', replyCount: 2),
          ],
          total: 2,
        ),
      );
      await _openSheet(tester, gateway, loggedIn: true);

      final drawer = find.byKey(const Key('kesong-sheet-landscape-drawer'));
      expect(drawer, findsOneWidget);
      expect(
        find.byKey(const Key('kesong-sheet-portrait-frame')),
        findsNothing,
      );
      final size = tester.getSize(drawer);
      expect(size.width, greaterThan(300));
      expect(size.width, lessThan(430));
      expect(find.text('横屏抽屉里的评论'), findsOneWidget);
      final composerField = find.byKey(
        const ValueKey<String>('comment-composer-field'),
      );
      expect(
        find.descendant(of: drawer, matching: composerField),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: drawer,
          matching: find.byKey(const ValueKey<String>('comment-composer-send')),
        ),
        findsOneWidget,
      );
      // 横屏高度有限，先滚动列表确认第二条评论可见，底部输入栏仍固定在抽屉内。
      await tester.drag(
        find.byKey(const ValueKey<String>('comments-list')),
        const Offset(0, -220),
      );
      await tester.pumpAndSettle();
      expect(find.text('2 条回复'), findsOneWidget);
      expect(
        find.descendant(of: drawer, matching: composerField),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('手机键盘弹出后评论输入栏上移，不被键盘盖住', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[sampleComment('k1', content: '键盘测试')],
          total: 1,
        ),
      );
      addTearDown(tester.view.resetViewInsets);
      await _openSheet(tester, gateway, loggedIn: true);
      final fieldBox = find.byKey(
        const ValueKey<String>('comment-composer-field-box'),
      );
      final beforeBottom = tester.getBottomRight(fieldBox).dy;
      const keyboardLogical = 280.0;
      tester.view.viewInsets = FakeViewPadding(
        bottom: keyboardLogical * tester.view.devicePixelRatio,
      );
      await tester.pumpAndSettle();
      final afterBottom = tester.getBottomRight(fieldBox).dy;
      final screenHeight =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      expect(afterBottom, lessThan(beforeBottom));
      expect(
        afterBottom,
        lessThanOrEqualTo(screenHeight - keyboardLogical + 1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('登录后发主楼评论：计数、最热自动切最新、新评论置顶并清空输入', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('hot1', content: '热评旧条目', replyCount: 1),
            sampleComment('hot2', content: '第二条热评'),
          ],
          total: 2,
        ),
        onPostComment: (content) async => sampleComment(
          'mine-new',
          content: content,
          nickname: '我',
          canDelete: true,
        ),
      );
      await _openSheet(tester, gateway, loggedIn: true);

      final field = find.byKey(
        const ValueKey<String>('comment-composer-field'),
      );
      final send = find.byKey(const ValueKey<String>('comment-composer-send'));
      expect(field, findsOneWidget);
      expect(find.text('0/140'), findsOneWidget);
      expect(find.text('说点什么…'), findsOneWidget);
      // 单行状态下输入框外框与发送按钮保持等高，避免一高一矮。
      expect(
        tester
            .getSize(
              find.byKey(const ValueKey<String>('comment-composer-field-box')),
            )
            .height,
        tester.getSize(send).height,
      );

      // 初始为空不可发送。
      await tester.tap(send);
      await tester.pump();
      expect(gateway.postTracks, isEmpty);

      const text = '第一次听就单曲循环了，副歌太抓耳。';
      await tester.enterText(field, text);
      await tester.pump();
      expect(find.text('${text.runes.length}/140'), findsOneWidget);

      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(gateway.postTracks, <String>['netease:netease:347230:$text']);
      expect(find.text(text), findsOneWidget);
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      expect(find.text('0/140'), findsOneWidget);
      final lastFetch = gateway.calls
          .where((c) => c.method == 'getComments')
          .last;
      expect(lastFetch.sort, CommentSort.latest);
      // 自己刚发的评论有删除入口，别人的热评没有。
      expect(
        find.byKey(const ValueKey<String>('comment-delete-mine-new')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('comment-delete-hot1')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('超过 140 字计数变红并禁止发送', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[sampleComment('c1', content: '主楼')],
          total: 1,
        ),
        onPostComment: (content) async =>
            sampleComment('new', content: content),
      );
      await _openSheet(tester, gateway, loggedIn: true);
      final field = find.byKey(
        const ValueKey<String>('comment-composer-field'),
      );
      final send = find.byKey(const ValueKey<String>('comment-composer-send'));

      await tester.enterText(field, '字' * 141);
      await tester.pump();
      expect(find.text('141/140'), findsOneWidget);
      await tester.tap(send);
      await tester.pump();
      expect(gateway.postTracks, isEmpty);

      await tester.enterText(field, '字' * 140);
      await tester.pump();
      expect(find.text('140/140'), findsOneWidget);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(gateway.postTracks, hasLength(1));
      expect(tester.takeException(), isNull);
    });

    testWidgets('回复楼中楼：取消回复保留正文，发送后追加到回复块并更新回复数', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('c1', content: '主楼评论', replyCount: 1),
          ],
          total: 1,
        ),
        onGetReplies: (commentId, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('r1', content: '已有回复', nickname: '甲'),
          ],
          total: 1,
        ),
        onPostReply: (parentId, content) async => sampleComment(
          'r-new',
          content: content,
          nickname: '我',
          replyTo: const SongCommentReplyTo(
            commentId: 'c1',
            nickname: '晚风与河',
            content: '主楼评论',
          ),
          canDelete: true,
        ),
      );
      await _openSheet(tester, gateway, loggedIn: true);
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-replies-c1')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('已有回复'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('comment-reply-entry-c1')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('comment-reply-chip')),
        findsOneWidget,
      );
      expect(find.text('回复 @晚风与河'), findsWidgets);

      final field = find.byKey(
        const ValueKey<String>('comment-composer-field'),
      );
      const text = '这句回复也很有力量';
      await tester.enterText(field, text);
      await tester.pump();
      expect(tester.widget<TextField>(field).decoration?.hintText, '回复 @晚风与河…');

      // 取消回复态后保留输入正文。
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-reply-chip')),
      );
      await tester.pump();
      expect(
        find.byKey(const ValueKey<String>('comment-reply-chip')),
        findsNothing,
      );
      expect(tester.widget<TextField>(field).controller?.text, text);

      await tester.tap(
        find.byKey(const ValueKey<String>('comment-reply-entry-c1')),
      );
      await tester.pump();
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-composer-send')),
      );
      await tester.pumpAndSettle();
      expect(gateway.replyPostContents, <String>['c1:$text']);
      expect(find.textContaining(text), findsOneWidget);
      expect(find.text('2 条回复'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('comment-reply-chip')),
        findsNothing,
      );
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      expect(tester.takeException(), isNull);
    });

    testWidgets('发布失败保留输入并显示原因，修改后重发成功清空', (tester) async {
      var fail = true;
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[sampleComment('c1', content: '主楼')],
          total: 1,
        ),
        onPostComment: (content) async {
          if (fail) {
            throw const CommentFailure('rate-limited', '评论发布太频繁，请稍后再试');
          }
          return sampleComment('new', content: content);
        },
      );
      await _openSheet(tester, gateway, loggedIn: true);
      final field = find.byKey(
        const ValueKey<String>('comment-composer-field'),
      );
      final send = find.byKey(const ValueKey<String>('comment-composer-send'));
      const text = '先发一次看看';
      await tester.enterText(field, text);
      await tester.pump();
      await tester.tap(send);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey<String>('comment-composer-error')),
        findsOneWidget,
      );
      expect(find.text('评论发布太频繁，请稍后再试'), findsOneWidget);
      expect(tester.widget<TextField>(field).controller?.text, text);
      expect(find.text(text), findsOneWidget);
      expect(find.textContaining('先发一次看看'), findsOneWidget);

      fail = false;
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(gateway.postTracks, hasLength(2));
      expect(
        find.byKey(const ValueKey<String>('comment-composer-error')),
        findsNothing,
      );
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      expect(find.text(text), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('删除自己的主楼评论与楼中楼回复均需二次确认，取消不删除', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              'own',
              content: '我发的主楼',
              canDelete: true,
              replyCount: 1,
            ),
            sampleComment('other', content: '别人发的主楼', replyCount: 1),
          ],
          total: 2,
        ),
        onGetReplies: (commentId, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            if (commentId == 'other')
              sampleComment('r-own', content: '我发的楼中楼', canDelete: true),
          ],
          total: 1,
        ),
        onDeleteComment: (id) async {},
      );
      await _openSheet(tester, gateway, loggedIn: true);

      // 删除主楼：先取消，再确认。
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-delete-own')),
      );
      await tester.pumpAndSettle();
      expect(find.text('删除这条评论？'), findsOneWidget);
      expect(find.text('删除后无法恢复，这条评论下的回复也会一并消失。'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-delete-cancel')),
      );
      await tester.pumpAndSettle();
      expect(gateway.deletedIds, isEmpty);
      expect(find.text('我发的主楼'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey<String>('comment-delete-own')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-delete-confirm')),
      );
      await tester.pumpAndSettle();
      expect(gateway.deletedIds, <String>['own']);
      expect(find.text('我发的主楼'), findsNothing);
      expect(find.textContaining('共 1 条'), findsOneWidget);

      // 展开别人的主楼，删除自己的楼中楼回复。
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-replies-other')),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('我发的楼中楼'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-reply-delete-r-own')),
      );
      await tester.pumpAndSettle();
      expect(find.text('删除后无法恢复。'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-delete-confirm')),
      );
      await tester.pumpAndSettle();
      expect(gateway.deletedIds, <String>['own', 'r-own']);
      expect(find.textContaining('我发的楼中楼'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('未登录点击引导条提示启用插件；不支持写入的来源不显示输入栏', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[sampleComment('c1', content: '主楼')],
          total: 1,
        ),
      );
      await _openSheet(tester, gateway);
      final loginBar = find.byKey(const ValueKey<String>('comment-login-bar'));
      expect(loginBar, findsOneWidget);
      await tester.tap(loginBar);
      await tester.pumpAndSettle();
      expect(find.textContaining('请先到「设置 › 插件」里启用网易云账号插件'), findsOneWidget);

      final readOnly = FakeCommentsGateway(
        postingSources: const <String>{},
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[sampleComment('c1', content: '主楼')],
          total: 1,
        ),
      );
      await _openSheet(tester, readOnly, hostKey: UniqueKey(), loggedIn: true);
      expect(
        find.byKey(const ValueKey<String>('comment-login-bar')),
        findsNothing,
      );
      expect(find.byType(TextField), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('comment-composer-send')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('评论点赞与草稿（v6）', () {
    testWidgets('主楼点赞乐观 +1，请求中拦截重复点击，失败回滚并提示', (tester) async {
      final gate = Completer<CommentLikeResult>();
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('c1', content: '主楼', liked: false, likedCount: 12),
          ],
          total: 1,
        ),
        onLikeComment: (id, liked) => gate.future,
      );
      await _openSheet(tester, gateway, loggedIn: true);
      final like = find.byKey(const ValueKey<String>('comment-like-c1'));
      expect(like, findsOneWidget);
      expect(
        find.descendant(of: like, matching: find.text('12')),
        findsOneWidget,
      );

      await tester.tap(like);
      await tester.pump();
      expect(gateway.likedIds, <String>['c1']);
      expect(gateway.likedValues, <bool>[true]);
      expect(
        find.descendant(of: like, matching: find.text('13')),
        findsOneWidget,
      );

      await tester.tap(like);
      await tester.pump();
      expect(gateway.likedIds, <String>['c1'], reason: '请求在途忽略重复点击');

      gate.completeError(const CommentFailure('rate-limited', '评论点赞太频繁，请稍后再试'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.descendant(of: like, matching: find.text('12')),
        findsOneWidget,
      );
      expect(find.text('评论点赞太频繁，请稍后再试'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('楼中楼回复点赞独立生效并更新数字', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment(
              'main',
              content: '主楼',
              liked: false,
              likedCount: 7,
              replyCount: 1,
            ),
          ],
          total: 1,
        ),
        onGetReplies: (commentId, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('r1', content: '楼中楼', liked: false, likedCount: 3),
          ],
          total: 1,
        ),
        onLikeComment: (id, liked) async =>
            CommentLikeResult(liked: liked, likedCount: 4),
      );
      await _openSheet(tester, gateway, loggedIn: true);
      await tester.tap(
        find.byKey(const ValueKey<String>('comment-replies-main')),
      );
      await tester.pumpAndSettle();
      final replyLike = find.byKey(const ValueKey<String>('comment-like-r1'));
      expect(replyLike, findsOneWidget);
      await tester.tap(replyLike);
      await tester.pump();
      expect(gateway.likedIds, <String>['r1']);
      expect(
        find.descendant(of: replyLike, matching: find.text('4')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('主楼草稿：打开恢复并提示，可清空；输入防抖保存到本机', (tester) async {
      final store = MemoryKeyValueStore();
      final draftStore = CommentDraftStore(store);
      await draftStore.save('netease', '347230', '上次没发完的话');
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[sampleComment('c1', content: '主楼')],
          total: 1,
        ),
      );
      await _openSheet(tester, gateway, loggedIn: true, store: store);
      await tester.pump();
      final field = find.byKey(
        const ValueKey<String>('comment-composer-field'),
      );
      expect(tester.widget<TextField>(field).controller?.text, '上次没发完的话');
      expect(
        find.byKey(const ValueKey<String>('comment-draft-hint')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('comment-draft-clear')),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller?.text, isEmpty);
      expect(
        find.byKey(const ValueKey<String>('comment-draft-hint')),
        findsNothing,
      );
      expect(await draftStore.load('netease', '347230'), isNull);

      await tester.enterText(field, '今晚先写一半');
      await tester.pump(const Duration(milliseconds: 400));
      expect(await draftStore.load('netease', '347230'), '今晚先写一半');
      expect(tester.takeException(), isNull);
    });

    testWidgets('未登录点评论点赞不发起请求，走登录引导', (tester) async {
      final gateway = FakeCommentsGateway(
        onGetComments: (sort, cursor, limit) async => SongCommentPage(
          items: <SongComment>[
            sampleComment('c1', content: '主楼', liked: false, likedCount: 2),
          ],
          total: 1,
        ),
      );
      await _openSheet(tester, gateway);
      await tester.tap(find.byKey(const ValueKey<String>('comment-like-c1')));
      await tester.pumpAndSettle();
      expect(gateway.likedIds, isEmpty);
      expect(tester.takeException(), isNull);
    });
  });
}
