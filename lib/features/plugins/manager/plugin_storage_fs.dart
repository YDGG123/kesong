import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

/// 原生插件宿主通道（`com.yd.kesong.music/plugin_host`）：
/// - `getPluginDirs` → `{plugins: <Application Support>/kesong-plugins, data: <Application Support>/kesong-plugin-data}`
/// - `pickPluginFile` → `{path, name, size}` 或 null（用户取消）
/// - `takePendingPluginImports` → 系统分享/「用可颂打开」交给应用的插件包列表
/// - 原生事件 `pluginImportPending` → 通知 Dart 有新文件待取
class KesongPluginHost {
  KesongPluginHost({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.yd.kesong.music/plugin_host') {
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  final MethodChannel _channel;
  final StreamController<void> _importNotifications =
      StreamController<void>.broadcast();

  /// 原生收到新的分享/打开文件时的通知（Dart 收到后调用 [takePendingImports] 取走）。
  Stream<void> get importNotifications => _importNotifications.stream;

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'pluginImportPending') {
      if (!_importNotifications.isClosed) _importNotifications.add(null);
    }
    return null;
  }

  /// 取走原生暂存的分享/「用可颂打开」插件包（冷启动场景也能拿到）。
  Future<List<PickedPluginFile>> takePendingImports() async {
    try {
      final raw = await _channel.invokeListMethod<dynamic>(
        'takePendingPluginImports',
      );
      if (raw == null) return const <PickedPluginFile>[];
      final items = <PickedPluginFile>[];
      for (final item in raw) {
        if (item is! Map) continue;
        final path = item['path'];
        if (path is! String || path.isEmpty) continue;
        final name = item['name'];
        items.add(
          PickedPluginFile(
            path: path,
            name: name is String && name.isNotEmpty
                ? name
                : path.split('/').last,
            size: item['size'] is num ? (item['size'] as num).toInt() : 0,
          ),
        );
      }
      return items;
    } on MissingPluginException {
      return const <PickedPluginFile>[];
    } on PlatformException {
      return const <PickedPluginFile>[];
    }
  }

  Future<PluginHostDirs?> getDirs() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'getPluginDirs',
      );
      if (raw == null) return null;
      final plugins = raw['plugins'];
      final data = raw['data'];
      if (plugins is! String || data is! String) return null;
      if (plugins.isEmpty || data.isEmpty) return null;
      return PluginHostDirs(pluginsDir: plugins, dataDir: data);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// 用系统浏览器打开外部链接（仅 https）；成功返回 true。
  Future<bool> openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openUrl', <String, Object?>{
        'url': uri.toString(),
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  PickedPluginFile? _parsePickedFile(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final path = raw['path'];
    final name = raw['name'];
    if (path is! String || path.isEmpty) return null;
    return PickedPluginFile(
      path: path,
      name: name is String && name.isNotEmpty ? name : path.split('/').last,
      size: raw['size'] is num ? (raw['size'] as num).toInt() : 0,
    );
  }

  /// 选择洛雪兼容音源脚本（.js / 文本文件）。
  ///
  /// 旧版原生还没有独立的 `pickLxScriptFile` 时，回退到通用的
  /// `pickPluginFile`（iOS 的 UTType.data 与 Android 的任意文件类型都能选中
  /// `.js`），避免直接报「设备不支持」。
  Future<PickedPluginFile?> pickLxScriptFile() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickLxScriptFile',
      );
      return _parsePickedFile(raw);
    } on MissingPluginException {
      try {
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'pickPluginFile',
        );
        return _parsePickedFile(raw);
      } on MissingPluginException {
        throw const PluginHostUnavailable('当前设备不支持选择洛雪脚本文件');
      } on PlatformException catch (error) {
        throw PluginHostUnavailable('选择文件失败：${error.message ?? error.code}');
      }
    } on PlatformException catch (error) {
      throw PluginHostUnavailable('选择文件失败：${error.message ?? error.code}');
    }
  }

  Future<PickedPluginFile?> pickPluginFile() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'pickPluginFile',
      );
      return _parsePickedFile(raw);
    } on MissingPluginException {
      throw const PluginHostUnavailable('当前设备不支持选择插件文件');
    } on PlatformException catch (error) {
      throw PluginHostUnavailable('选择文件失败：${error.message ?? error.code}');
    }
  }
}

class PluginHostDirs {
  const PluginHostDirs({required this.pluginsDir, required this.dataDir});

  final String pluginsDir;
  final String dataDir;
}

class PickedPluginFile {
  const PickedPluginFile({
    required this.path,
    required this.name,
    required this.size,
  });

  final String path;
  final String name;
  final int size;
}

class PluginHostUnavailable implements Exception {
  const PluginHostUnavailable(this.message);

  final String message;

  @override
  String toString() => message;
}

/// 插件文件读写的抽象：真实实现走 dart:io（路径来自原生通道），测试用内存实现。
abstract interface class PluginStorageFs {
  /// 确保根目录存在并返回路径。
  Future<String> ensureDirs();

  Future<String> pluginsRoot();
  Future<String> dataRoot();

  Future<bool> exists(String path);
  Future<void> writeBytes(String path, List<int> bytes);
  Future<Uint8List?> readBytes(String path);
  Future<List<String>> listDir(String path);
  Future<void> deleteRecursive(String path);
  Future<void> rename(String from, String to);
}

/// dart:io 实现：根目录通过 [KesongPluginHost] 通道拿到。
class IoPluginStorageFs implements PluginStorageFs {
  IoPluginStorageFs({KesongPluginHost? host})
    : _host = host ?? KesongPluginHost();

  final KesongPluginHost _host;
  PluginHostDirs? _dirs;

  Future<PluginHostDirs> _ensureHostDirs() async {
    final cached = _dirs;
    if (cached != null) return cached;
    final dirs = await _host.getDirs();
    if (dirs == null) {
      throw const PluginHostUnavailable('当前设备暂不支持插件目录');
    }
    _dirs = dirs;
    return dirs;
  }

  @override
  Future<String> ensureDirs() async {
    final dirs = await _ensureHostDirs();
    await Directory(dirs.pluginsDir).create(recursive: true);
    await Directory(dirs.dataDir).create(recursive: true);
    return dirs.pluginsDir;
  }

  @override
  Future<String> pluginsRoot() async => (await _ensureHostDirs()).pluginsDir;

  @override
  Future<String> dataRoot() async => (await _ensureHostDirs()).dataDir;

  @override
  Future<bool> exists(String path) async =>
      await FileSystemEntity.type(path) != FileSystemEntityType.notFound;

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final file = File(path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
  }

  @override
  Future<Uint8List?> readBytes(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<List<String>> listDir(String path) async {
    final dir = Directory(path);
    if (!await dir.exists()) return const <String>[];
    final names = <String>[];
    await for (final entity in dir.list(followLinks: false)) {
      names.add(entity.path.substring(path.length + 1));
    }
    names.sort();
    return names;
  }

  @override
  Future<void> deleteRecursive(String path) async {
    final type = await FileSystemEntity.type(path);
    if (type == FileSystemEntityType.notFound) return;
    if (type == FileSystemEntityType.directory) {
      await Directory(path).delete(recursive: true);
    } else {
      await File(path).delete();
    }
  }

  @override
  Future<void> rename(String from, String to) async {
    final type = await FileSystemEntity.type(from);
    if (type == FileSystemEntityType.notFound) {
      throw FileSystemException('要移动的文件不存在', from);
    }
    final parent = Directory(to).parent;
    await parent.create(recursive: true);
    if (type == FileSystemEntityType.directory) {
      await Directory(from).rename(to);
    } else {
      await File(from).rename(to);
    }
  }
}
