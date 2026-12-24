import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'kesong_log.dart';

/// 路由观察者写日志时使用的可读页面名，不记录路由参数，避免带出隐私信息。
String kesongRouteLabel(Route<dynamic>? route) {
  if (route == null) return 'root';
  final name = route.settings.name;
  if (name != null && name.isNotEmpty) return name;
  if (route is PopupRoute) return 'popup';
  return route.runtimeType.toString();
}

final List<Route<dynamic>> _kesongRouteStack = <Route<dynamic>>[];
bool _kesongPlayerOpening = false;

/// 当前根导航栈最上层是否是播放页。
bool get isKesongPlayerOnTop =>
    _kesongRouteStack.isNotEmpty &&
    _kesongRouteStack.last.settings.name == 'player';

/// 清空导航栈测试状态（仅测试使用）。
void resetKesongNavigationStateForTesting() {
  _kesongRouteStack.clear();
  _kesongPlayerOpening = false;
}

/// 记录根导航栈的推入、返回、替换与移除，用来排查播放页重复打开或动画重放。
class KesongNavigationLogObserver extends NavigatorObserver {
  KesongNavigationLogObserver();

  void _write(
    String event,
    String message, {
    required Map<String, Object?> fields,
  }) {
    KesongLog.instance.info('nav', event, message: message, fields: fields);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute == null) {
      // 新的根导航器首次入栈（例如测试重新挂载应用）时重建栈，避免沿用旧状态。
      _kesongRouteStack
        ..clear()
        ..add(route);
      _kesongPlayerOpening = false;
    } else {
      _kesongRouteStack.add(route);
    }
    final from = kesongRouteLabel(previousRoute);
    final to = kesongRouteLabel(route);
    _write(
      'nav.route.push',
      '进入页面 $to',
      fields: <String, Object?>{'route': to, 'from': from},
    );
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _kesongRouteStack.remove(route);
    final from = kesongRouteLabel(route);
    final to = kesongRouteLabel(previousRoute);
    _write(
      'nav.route.pop',
      '退出页面 $from',
      fields: <String, Object?>{'route': from, 'to': to},
    );
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    if (newRoute != null) {
      final index = oldRoute == null ? -1 : _kesongRouteStack.indexOf(oldRoute);
      if (index >= 0) {
        _kesongRouteStack[index] = newRoute;
      } else {
        _kesongRouteStack.add(newRoute);
      }
    }
    final from = kesongRouteLabel(oldRoute);
    final to = kesongRouteLabel(newRoute);
    _write(
      'nav.route.replace',
      '替换页面 $from → $to',
      fields: <String, Object?>{'route': to, 'from': from},
    );
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _kesongRouteStack.remove(route);
    final removed = kesongRouteLabel(route);
    _write(
      'nav.route.remove',
      '移除页面 $removed',
      fields: <String, Object?>{
        'route': removed,
        'from': kesongRouteLabel(previousRoute),
      },
    );
  }
}

/// 在调用方记录是谁发起了打开播放页，配合路由观察者定位重复 push。
void logKesongPlayerOpenRequested(String trigger, {String? detail}) {
  KesongLog.instance.info(
    'nav',
    'nav.open_player',
    message: '请求打开播放页（$trigger）',
    fields: <String, Object?>{
      'trigger': trigger,
      if (detail != null && detail.isNotEmpty) 'detail': detail,
    },
  );
}

/// GoRouter 的 `/player` pageBuilder 真正构建页面时记录一次。
void logKesongPlayerRouteBuild({required String name, required String path}) {
  KesongLog.instance.info(
    'nav',
    'nav.player_route_build',
    message: '构建播放页路由 $path',
    fields: <String, Object?>{'name': name, 'path': path},
  );
}

/// 播放页 State 创建与销毁；同一时间出现多个实例或短时间连续创建即说明页面被重复打开。
void logKesongPlayerPageOpened({required int instance}) {
  KesongLog.instance.info(
    'nav',
    'player.page.open',
    message: '播放页已创建',
    fields: <String, Object?>{'instance': instance},
  );
}

void logKesongPlayerPageDisposed({required int instance}) {
  KesongLog.instance.info(
    'nav',
    'player.page.dispose',
    message: '播放页已销毁',
    fields: <String, Object?>{'instance': instance},
  );
}

/// 统一打开播放页：如果最上层已经是播放页就跳过，避免后台页面延迟触发重复 push。
Future<T?> openKesongPlayer<T extends Object?>(
  BuildContext context,
  String trigger,
) {
  logKesongPlayerOpenRequested(trigger);
  if (isKesongPlayerOnTop || _kesongPlayerOpening) {
    KesongLog.instance.info(
      'nav',
      'nav.open_player.skipped',
      message: '播放页已在最上层，忽略重复打开（$trigger）',
      fields: <String, Object?>{'trigger': trigger},
    );
    return Future<T?>.value(null);
  }
  _kesongPlayerOpening = true;
  try {
    return context.push<T>('/player').whenComplete(() {
      _kesongPlayerOpening = false;
    });
  } catch (_) {
    _kesongPlayerOpening = false;
    rethrow;
  }
}
