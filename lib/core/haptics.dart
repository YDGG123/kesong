import 'package:flutter/services.dart';

/// 触觉反馈统一入口，所有调用都尊重「触感反馈」开关。
abstract final class KesongHaptics {
  static Future<void> selection() => HapticFeedback.selectionClick();
  static Future<void> tap() => HapticFeedback.lightImpact();
  static Future<void> medium() => HapticFeedback.mediumImpact();
  static Future<void> success() => HapticFeedback.mediumImpact();
  static Future<void> warning() => HapticFeedback.heavyImpact();
}
