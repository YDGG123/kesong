import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/plugin_error.dart';

/// 原生腾讯人机验证（复用 `com.yd.kesong.music/account` 通道的 `riskVerify`）。
/// 返回 `{ticket, randstr}`；用户取消时返回 null。
typedef PluginRiskVerifier = Future<Map<String, String>?> Function(
  String txAppId,
);

class NativePluginRiskVerifier {
  NativePluginRiskVerifier({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.yd.kesong.music/account');

  final MethodChannel _channel;

  Future<Map<String, String>?> call(String txAppId) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'riskVerify',
        <String, Object?>{'txAppId': txAppId},
      );
      if (raw == null) return null;
      final ticket = raw['ticket'];
      final randstr = raw['randstr'];
      if (ticket is! String ||
          randstr is! String ||
          ticket.isEmpty ||
          randstr.isEmpty) {
        throw const PluginException(
          PluginErrorCodes.unavailable,
          '人机验证没有返回有效凭证',
        );
      }
      return <String, String>{'ticket': ticket, 'randstr': randstr};
    } on MissingPluginException {
      throw const PluginException(PluginErrorCodes.unavailable, '当前设备暂不支持人机验证');
    } on PlatformException catch (error) {
      final message = error.message?.trim();
      switch (error.code) {
        case 'cancelled':
          return null;
        case 'no_window':
          throw const PluginException(
            PluginErrorCodes.unavailable,
            '当前没有可显示人机验证的窗口',
          );
        default:
          throw PluginException(
            PluginErrorCodes.unavailable,
            message?.isNotEmpty == true ? message! : '人机验证失败',
          );
      }
    }
  }
}

final pluginRiskVerifyProvider = Provider<PluginRiskVerifier>((ref) {
  return NativePluginRiskVerifier().call;
});
