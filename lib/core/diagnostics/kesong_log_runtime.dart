import 'package:flutter/foundation.dart';

import 'kesong_log.dart';

/// 取堆栈前几帧，足够定位又不至于把日志撑得太大。
String kesongLogTopStack(StackTrace? stack, {int lines = 6}) {
  if (stack == null) return '';
  final all = stack.toString().trim().split('\n');
  return all.take(lines).join('\n');
}

bool _handlersInstalled = false;

/// 捕获 Flutter 框架异常与未处理的异步异常，写入全局诊断日志。
void installKesongLogErrorHandlers() {
  if (_handlersInstalled) return;
  _handlersInstalled = true;
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    try {
      KesongLog.instance.error(
        'crash',
        'flutter.error',
        message: details.exceptionAsString(),
        fields: <String, Object?>{
          'library': details.library,
          'context': details.context?.toDescription(),
          'stack': kesongLogTopStack(details.stack),
        },
      );
    } catch (_) {
      // 日志自身出错时继续交给原处理器。
    }
    previous?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    try {
      KesongLog.instance.error(
        'crash',
        'async.error',
        message: error.toString(),
        fields: <String, Object?>{'stack': kesongLogTopStack(stack)},
      );
    } catch (_) {
      // 忽略：不能再抛异常。
    }
    return false;
  };
}
