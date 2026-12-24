import 'dart:async';

import 'package:flutter/services.dart';

class CacheNativeException implements Exception {
  const CacheNativeException(this.message);
  final String message;
  @override
  String toString() => message;
}

class CacheAudioResult {
  const CacheAudioResult({
    required this.path,
    required this.size,
    this.skipped = false,
  });

  final String path;
  final int size;
  final bool skipped;
}

class CacheFileInfo {
  const CacheFileInfo({
    required this.name,
    required this.path,
    required this.size,
    required this.mtime,
  });

  final String name;
  final String path;
  final int size;
  final int mtime;
}

class CacheStatInfo {
  const CacheStatInfo({
    required this.bytes,
    required this.count,
    required this.dir,
    required this.coverDir,
  });

  final int bytes;
  final int count;
  final String dir;
  final String coverDir;
}

/// 原生离线缓存能力的抽象：iOS 用 MethodChannel，测试里用内存假实现。
abstract interface class CacheNative {
  Future<CacheStatInfo> stat();
  Future<List<CacheFileInfo>> list();
  Future<CacheAudioResult> cacheAudio({
    required String url,
    required String key,
    String? ext,
    Map<String, String> headers = const <String, String>{},
  });
  Future<String> promote({required String from, required String to});
  Future<void> deleteKey(String key);

  /// 清空缓存；[keepKeys] 里的条目（已下载保留）与它们的封面不删。
  Future<void> clear({List<String> keepKeys = const <String>[]});
  Future<String> cacheCover({required String url, required String key});
  Stream<Map<String, dynamic>> get events;
}

class KesongCacheNative implements CacheNative {
  KesongCacheNative({MethodChannel? methodChannel, EventChannel? eventChannel})
    : _method =
          methodChannel ?? const MethodChannel('com.yd.kesong.music/cache'),
      _eventChannel =
          eventChannel ??
          const EventChannel('com.yd.kesong.music/cache_events');

  final MethodChannel _method;
  final EventChannel _eventChannel;
  Stream<Map<String, dynamic>>? _events;
  StreamSubscription<dynamic>? _subscription;

  @override
  Stream<Map<String, dynamic>> get events {
    return _events ??= _eventChannel
        .receiveBroadcastStream()
        .map((raw) {
          if (raw is Map) {
            return raw.map(
              (key, value) => MapEntry<String, dynamic>('$key', value),
            );
          }
          return <String, dynamic>{};
        })
        .handleError((Object error) {
          // 原生事件通道未接入时静默，不影响播放与缓存主流程。
        });
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _method.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const CacheNativeException('当前系统暂未接入离线缓存内核');
    } on PlatformException catch (error) {
      throw CacheNativeException(error.message ?? '缓存操作失败');
    }
  }

  Map<String, dynamic> _asMap(Object? raw) {
    if (raw is Map) {
      return raw.map((key, value) => MapEntry<String, dynamic>('$key', value));
    }
    return <String, dynamic>{};
  }

  @override
  Future<CacheStatInfo> stat() async {
    final map = _asMap(await _invoke<dynamic>('cacheStat'));
    return CacheStatInfo(
      bytes: (map['bytes'] as num?)?.toInt() ?? 0,
      count: (map['count'] as num?)?.toInt() ?? 0,
      dir: map['dir'] as String? ?? '',
      coverDir: map['coverDir'] as String? ?? '',
    );
  }

  @override
  Future<List<CacheFileInfo>> list() async {
    final map = _asMap(await _invoke<dynamic>('cacheList'));
    final raw = map['files'];
    if (raw is! List) return const <CacheFileInfo>[];
    final files = <CacheFileInfo>[];
    for (final item in raw) {
      if (item is! Map) continue;
      files.add(
        CacheFileInfo(
          name: '${item['name'] ?? ''}',
          path: '${item['path'] ?? ''}',
          size: (item['size'] as num?)?.toInt() ?? 0,
          mtime: (item['mtime'] as num?)?.toInt() ?? 0,
        ),
      );
    }
    return files;
  }

  @override
  Future<CacheAudioResult> cacheAudio({
    required String url,
    required String key,
    String? ext,
    Map<String, String> headers = const <String, String>{},
  }) async {
    final map = _asMap(
      await _invoke<dynamic>('cacheAudio', <String, Object?>{
        'url': url,
        'key': key,
        if (ext != null && ext.isNotEmpty) 'ext': ext,
        if (headers.isNotEmpty) 'headers': headers,
      }),
    );
    final path = map['path'] as String? ?? '';
    if (path.isEmpty) throw const CacheNativeException('缓存没有返回文件路径');
    return CacheAudioResult(
      path: path,
      size: (map['size'] as num?)?.toInt() ?? 0,
      skipped: map['skipped'] == true,
    );
  }

  @override
  Future<String> promote({required String from, required String to}) async {
    final map = _asMap(
      await _invoke<dynamic>('cachePromote', <String, Object?>{
        'from': from,
        'to': to,
      }),
    );
    return map['path'] as String? ?? '';
  }

  @override
  Future<void> deleteKey(String key) async {
    await _invoke<dynamic>('cacheDelete', <String, Object?>{'key': key});
  }

  @override
  Future<void> clear({List<String> keepKeys = const <String>[]}) async {
    await _invoke<dynamic>(
      'cacheClear',
      keepKeys.isEmpty ? null : <String, Object?>{'keep': keepKeys},
    );
  }

  @override
  Future<String> cacheCover({required String url, required String key}) async {
    final map = _asMap(
      await _invoke<dynamic>('cacheCover', <String, Object?>{
        'url': url,
        'key': key,
      }),
    );
    return map['path'] as String? ?? '';
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
