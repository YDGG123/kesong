import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/plugin_error.dart';

/// `host.ui.openWebSession(opts)` 的宿主侧选项（均已校验）。
class PluginWebSessionOptions {
  const PluginWebSessionOptions({
    required this.url,
    required this.title,
    this.userAgent,
    this.finishCookie,
    this.finishUrlPrefix,
    this.finishButton,
    this.captchaMode = false,
    this.timeoutMs = defaultTimeoutMs,
  });

  static const int defaultTimeoutMs = 600000;
  static const int maxTimeoutMs = 900000;

  final String url;
  final String title;
  final String? userAgent;
  final String? finishCookie;
  final String? finishUrlPrefix;
  final String? finishButton;

  /// 人机验证模式：原生用紧凑弹窗展示，隐藏手动「已完成」按钮，
  /// 通过只读检测验证页跳转/成功文案后自动关闭。
  final bool captchaMode;
  final int timeoutMs;

  Map<String, Object?> toNativeMap() => <String, Object?>{
    'url': url,
    'title': title,
    'mode': captchaMode ? 'captcha' : 'login',
    'userAgent': ?userAgent,
    'finish': <String, Object?>{
      'cookie': ?finishCookie,
      'urlPrefix': ?finishUrlPrefix,
      'button': ?finishButton,
    },
    'timeoutMs': timeoutMs,
  };
}

class PluginWebSessionResult {
  const PluginWebSessionResult({required this.url, required this.cookies});

  final String url;
  final Map<String, String> cookies;
}

/// 原生隔离网页登录弹层（iOS `WKWebsiteDataStore.nonPersistent()` / Android 独立 WebView）。
abstract interface class PluginWebSessionOpener {
  Future<PluginWebSessionResult> open(PluginWebSessionOptions options);
}

class NativePluginWebSessionOpener implements PluginWebSessionOpener {
  NativePluginWebSessionOpener({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.yd.kesong.music/web_session');

  final MethodChannel _channel;

  @override
  Future<PluginWebSessionResult> open(PluginWebSessionOptions options) async {
    try {
      final raw = await _channel.invokeMethod<dynamic>(
        'open',
        options.toNativeMap(),
      );
      if (raw is! Map) {
        throw const PluginException(PluginErrorCodes.unavailable, '网页登录没有返回结果');
      }
      final url = raw['url'] is String ? raw['url'] as String : options.url;
      final cookies = <String, String>{};
      final rawCookies = raw['cookies'];
      if (rawCookies is Map) {
        rawCookies.forEach((key, value) {
          if (key is String && value is String) cookies[key] = value;
        });
      }
      return PluginWebSessionResult(url: url, cookies: cookies);
    } on MissingPluginException {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持网页登录');
    } on PlatformException catch (error) {
      final message = error.message?.trim();
      switch (error.code) {
        case 'cancelled':
          throw PluginException(
            PluginErrorCodes.cancelled,
            message?.isNotEmpty == true ? message! : '已取消网页登录',
          );
        case 'timeout':
          throw PluginException(
            PluginErrorCodes.timeout,
            message?.isNotEmpty == true ? message! : '网页登录超时',
          );
        case 'invalid-argument':
          throw PluginException(
            PluginErrorCodes.invalidArgument,
            message?.isNotEmpty == true ? message! : '网页登录参数不合法',
          );
        default:
          throw PluginException(
            PluginErrorCodes.unavailable,
            message?.isNotEmpty == true ? message! : '无法打开登录网页',
          );
      }
    }
  }
}

final pluginWebSessionProvider = Provider<PluginWebSessionOpener>((ref) {
  return NativePluginWebSessionOpener();
});
