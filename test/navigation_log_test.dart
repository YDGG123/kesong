import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/diagnostics/kesong_log.dart';
import 'package:kesong/core/diagnostics/kesong_navigation_log.dart';

void main() {
  final log = KesongLog.instance;

  setUp(() {
    log.resetForTesting();
    resetKesongNavigationStateForTesting();
  });
  tearDown(() {
    log.resetForTesting();
    resetKesongNavigationStateForTesting();
  });

  test('路由观察者记录推入、返回、替换与移除，不带出路由参数', () {
    final observer = KesongNavigationLogObserver();
    final search = MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'search'),
      builder: (_) => const SizedBox.shrink(),
    );
    final player = MaterialPageRoute<void>(
      settings: const RouteSettings(
        name: 'player',
        arguments: <String, String>{'secret': 'should-not-log'},
      ),
      builder: (_) => const SizedBox.shrink(),
    );
    observer.didPush(search, null);
    observer.didPush(player, search);
    observer.didPop(player, search);
    observer.didReplace(newRoute: player, oldRoute: search);
    observer.didRemove(player, search);

    final navEntries = log.entries
        .where((entry) => entry.category == 'nav')
        .toList();
    expect(navEntries.map((entry) => entry.event).toList(), <String>[
      'nav.route.push',
      'nav.route.push',
      'nav.route.pop',
      'nav.route.replace',
      'nav.route.remove',
    ]);
    expect(navEntries[1].fields['route'], 'player');
    expect(navEntries[1].fields['from'], 'search');
    expect(navEntries[2].fields['route'], 'player');
    expect(navEntries[2].fields['to'], 'search');
    expect(navEntries[3].fields['route'], 'player');
    expect(navEntries[3].fields['from'], 'search');
    expect(navEntries[4].fields['route'], 'player');
    expect(navEntries[4].fields['from'], 'search');
    expect(
      formatKesongLogEntry(navEntries[1]),
      isNot(contains('should-not-log')),
    );
  });

  test('打开播放页请求、路由构建和页面生命周期都带可定位字段', () {
    logKesongPlayerOpenRequested('search_results', detail: 'index=2');
    logKesongPlayerRouteBuild(name: 'player', path: '/player');
    logKesongPlayerPageOpened(instance: 42);
    logKesongPlayerPageDisposed(instance: 42);

    final entries = log.entries
        .where((entry) => entry.category == 'nav')
        .toList();
    expect(entries.map((entry) => entry.event).toList(), <String>[
      'nav.open_player',
      'nav.player_route_build',
      'player.page.open',
      'player.page.dispose',
    ]);
    expect(entries[0].fields['trigger'], 'search_results');
    expect(entries[0].fields['detail'], 'index=2');
    expect(entries[1].fields['name'], 'player');
    expect(entries[1].fields['path'], '/player');
    expect(entries[2].fields['instance'], 42);
    expect(entries[3].fields['instance'], 42);
  });

  test('无名字的弹层路由与普通路由都能稳定得到可读标签', () {
    final popup = _TestPopupRoute();
    final plain = _TestPlainRoute();
    expect(kesongRouteLabel(null), 'root');
    expect(kesongRouteLabel(popup), 'popup');
    expect(kesongRouteLabel(plain), '_TestPlainRoute');
    expect(
      kesongRouteLabel(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: 'daily'),
          builder: (_) => const SizedBox.shrink(),
        ),
      ),
      'daily',
    );
  });

  testWidgets('播放页已在最上层时重复打开会被跳过，只保留一个播放页', (tester) async {
    final router = GoRouter(
      initialLocation: '/daily',
      observers: <NavigatorObserver>[KesongNavigationLogObserver()],
      routes: <RouteBase>[
        GoRoute(
          path: '/daily',
          name: 'daily',
          builder: (context, state) => Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  openKesongPlayer<void>(context, 'daily_page');
                  openKesongPlayer<void>(context, 'mini_player');
                },
                child: const Text('open-player'),
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/player',
          name: 'player',
          builder: (context, state) =>
              const Scaffold(body: Text('player-page')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.tap(find.text('open-player'));
    await tester.pumpAndSettle();

    expect(find.text('player-page'), findsOneWidget);
    expect(
      log.entries.where(
        (entry) =>
            entry.event == 'nav.route.push' &&
            entry.fields['route'] == 'player',
      ),
      hasLength(1),
    );
    final skipped = log.entries
        .where((entry) => entry.event == 'nav.open_player.skipped')
        .toList();
    expect(skipped, hasLength(1));
    expect(skipped.single.fields['trigger'], 'mini_player');
  });
}

class _TestPopupRoute extends PopupRoute<void> {
  @override
  Color? get barrierColor => null;
  @override
  bool get barrierDismissible => true;
  @override
  String? get barrierLabel => null;
  @override
  Duration get transitionDuration => Duration.zero;
  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => const SizedBox.shrink();
}

class _TestPlainRoute extends Route<void> {}
