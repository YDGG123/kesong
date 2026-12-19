import 'package:flutter/services.dart';

import '../../core/app_info.dart';
import 'update_manifest.dart';

/// 原生能力：读取包版本、iOS 分享安装包、Android 调起系统安装器。
abstract class UpdateBridge {
  Future<AppVersion> currentVersion();

  /// 当前已安装包实际运行的 ABI（Android 如 `arm64-v8a` / `armeabi-v7a`）。
  Future<String?> currentAbi();

  Future<void> shareFile(String path, {String? name});

  Future<void> installApk(String path);

  Future<void> openInstallPermissionSettings();
}

class MethodChannelUpdateBridge implements UpdateBridge {
  MethodChannelUpdateBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('com.yd.kesong.music/share');

  final MethodChannel _channel;

  @override
  Future<AppVersion> currentVersion() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('getAppVersion');
      if (raw is Map) {
        final version = (raw['version'] as Object?)?.toString().trim() ?? '';
        final rawBuild = raw['build'];
        final build = rawBuild is num
            ? rawBuild.toInt()
            : int.tryParse('${rawBuild ?? ''}') ?? kAppBuild;
        if (version.isNotEmpty) {
          return AppVersion(version: version, build: build);
        }
      }
    } catch (_) {
      // 原生通道异常时退回内置版本常量，避免设置页崩溃。
    }
    return const AppVersion(version: kAppVersion, build: kAppBuild);
  }

  @override
  Future<String?> currentAbi() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('getAbi');
      final abi = raw?.toString().trim() ?? '';
      return abi.isEmpty ? null : abi;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> shareFile(String path, {String? name}) async {
    try {
      await _channel.invokeMethod<Object?>('shareFile', <String, Object?>{
        'path': path,
        if (name != null && name.isNotEmpty) 'name': name,
      });
    } on PlatformException catch (error) {
      throw UpdateException(error.message ?? '打开系统分享失败，请重试');
    } on MissingPluginException {
      throw const UpdateException('当前设备暂不支持系统分享');
    }
  }

  @override
  Future<void> installApk(String path) async {
    try {
      await _channel.invokeMethod<Object?>('installApk', <String, Object?>{
        'path': path,
      });
    } on PlatformException catch (error) {
      if (error.code == 'NEED_INSTALL_PERMISSION') {
        throw UpdatePermissionException(error.message ?? '请先允许「可颂音乐」安装应用');
      }
      throw UpdateException(error.message ?? '打开系统安装器失败，请重试');
    } on MissingPluginException {
      throw const UpdateException('当前设备暂不支持应用内安装');
    }
  }

  @override
  Future<void> openInstallPermissionSettings() async {
    try {
      await _channel.invokeMethod<Object?>('openInstallPermissionSettings');
    } on PlatformException catch (error) {
      throw UpdateException(error.message ?? '打不开系统设置，请手动开启安装权限');
    } on MissingPluginException {
      throw const UpdateException('当前设备暂不支持打开安装权限设置');
    }
  }
}
