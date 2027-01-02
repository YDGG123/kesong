import 'package:flutter/services.dart';

class LocalMusicNativeException implements Exception {
  const LocalMusicNativeException(this.message, {this.code});

  final String message;
  final String? code;

  bool get isPermissionDenied => code == 'PERMISSION_DENIED';
  bool get isUnsupported => code == 'UNSUPPORTED';

  @override
  String toString() => message;
}

/// 本地音乐原生通道：`com.yd.kesong.music/local_music`。
class LocalMusicNative {
  LocalMusicNative({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('com.yd.kesong.music/local_music');

  final MethodChannel _channel;

  Future<bool> requestPermission() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestPermission');
      return granted == true;
    } on MissingPluginException {
      throw const LocalMusicNativeException(
        '当前平台暂不支持本地音乐',
        code: 'UNSUPPORTED',
      );
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? '无法申请本地音乐权限',
        code: error.code,
      );
    }
  }

  Future<List<Map<String, dynamic>>> scan() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('scan');
      final out = <Map<String, dynamic>>[];
      if (raw == null) return out;
      for (final item in raw) {
        if (item is Map) {
          out.add(item.map((key, value) => MapEntry('$key', value)));
        }
      }
      return out;
    } on MissingPluginException {
      throw const LocalMusicNativeException(
        '当前平台暂不支持本地音乐',
        code: 'UNSUPPORTED',
      );
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? '扫描本地音乐失败',
        code: error.code,
      );
    }
  }

  Future<int> importFiles() async {
    try {
      final count = await _channel.invokeMethod<int>('importFiles');
      return count ?? 0;
    } on MissingPluginException {
      throw const LocalMusicNativeException(
        '当前平台暂不支持导入音频',
        code: 'UNSUPPORTED',
      );
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? '导入音频失败',
        code: error.code,
      );
    }
  }

  Future<void> openSettings() async {
    try {
      await _channel.invokeMethod<void>('openSettings');
    } on MissingPluginException {
      throw const LocalMusicNativeException(
        '当前平台暂不支持打开设置',
        code: 'UNSUPPORTED',
      );
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? '无法打开系统设置',
        code: error.code,
      );
    }
  }

  /// 本地封面缓存目录（原生给应用私有目录；拿不到时由 Dart 回退临时目录）。
  Future<String?> coverCacheDir() async {
    try {
      return await _channel.invokeMethod<String>('coverCacheDir');
    } catch (_) {
      return null;
    }
  }

  /// 重命名本地音频文件，返回新的 `path` / `fileName` / `size` / `modifiedAt` / `id`。
  Future<Map<String, dynamic>> renameFile({
    required String id,
    required String path,
    required String newFileName,
  }) async {
    final raw = await _invoke('renameFile', <String, Object?>{
      'id': id,
      'path': path,
      'newFileName': newFileName,
    }, fallbackError: '重命名失败');
    if (raw is Map) {
      return raw.map((key, value) => MapEntry('$key', value));
    }
    return <String, dynamic>{'path': path, 'fileName': newFileName};
  }

  /// 删除本地音频文件；用户取消系统删除确认时返回 false。
  Future<bool> deleteFile({required String id, required String path}) async {
    final raw = await _invoke('deleteFile', <String, Object?>{
      'id': id,
      'path': path,
    }, fallbackError: '删除文件失败');
    return raw != false;
  }

  /// 请求写入指定音频文件的权限（Android 10+ 的 MediaStore createWriteRequest）。
  Future<bool> requestWritePermission(List<Map<String, String>> items) async {
    try {
      final raw = await _channel.invokeMethod<bool>(
        'requestWritePermission',
        <String, Object?>{'items': items},
      );
      return raw != false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// 读取 iOS 系统音乐资料库；返回 `{granted, items}`，非 iOS 或旧原生实现返回空结果。
  Future<({bool granted, List<Map<String, dynamic>> items})>
  scanSystemLibrary() async {
    try {
      final raw = await _channel.invokeMethod<Object?>('scanLibrary');
      if (raw is Map) {
        final items = <Map<String, dynamic>>[];
        final list = raw['items'];
        if (list is List) {
          for (final item in list) {
            if (item is Map) {
              items.add(item.map((key, value) => MapEntry('$key', value)));
            }
          }
        }
        return (granted: raw['granted'] == true, items: items);
      }
      return (granted: false, items: const <Map<String, dynamic>>[]);
    } on MissingPluginException {
      return (granted: false, items: const <Map<String, dynamic>>[]);
    } on PlatformException {
      return (granted: false, items: const <Map<String, dynamic>>[]);
    }
  }

  /// iOS 系统音乐资料库授权状态（不触发授权弹窗）。
  Future<String?> libraryAuthorizationStatus() async {
    try {
      return await _channel.invokeMethod<String>('libraryAuthorizationStatus');
    } catch (_) {
      return null;
    }
  }

  /// 显式请求 iOS 系统音乐资料库授权，返回最新状态字符串；不支持时返回 null。
  Future<String?> requestLibraryAuthorization() async {
    try {
      return await _channel.invokeMethod<String>('requestLibraryAuthorization');
    } catch (_) {
      return null;
    }
  }

  /// 读取 iOS 系统音乐资料库曲目的内嵌歌词；仅本地同步过歌词的条目有值。
  Future<String?> libraryLyric(String persistentId) async {
    if (persistentId.isEmpty) return null;
    try {
      final raw = await _channel.invokeMethod<String>('libraryLyric', {
        'persistentId': persistentId,
      });
      final text = raw?.trim();
      return text == null || text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  /// iOS 沙盒 Documents 根目录；Android 与旧原生实现返回 null。
  Future<String?> documentsDir() async {
    try {
      return await _channel.invokeMethod<String>('documentsDir');
    } catch (_) {
      return null;
    }
  }

  /// 准备编辑标签：Android 11+ 非本应用拥有的媒体文件无法按原路径写入，
  Future<({String mode, String workPath})> prepareTagEdit({
    required String id,
    required String path,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Object?>('prepareTagEdit', {
        'id': id,
        'path': path,
      });
      if (raw is Map) {
        final mode = '${raw['mode'] ?? 'direct'}';
        final workPath = '${raw['workPath'] ?? ''}';
        return (
          mode: mode.isEmpty ? 'direct' : mode,
          workPath: workPath.isEmpty ? path : workPath,
        );
      }
      return (mode: 'direct', workPath: path);
    } on MissingPluginException {
      return (mode: 'direct', workPath: path);
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? '无法准备编辑标签',
        code: error.code,
      );
    }
  }

  /// 提交标签修改：复制模式会把缓存副本写回原媒体文件并返回新的 `{path, size, modifiedAt}`。
  Future<({String path, int size, int modifiedAt})> commitTagEdit({
    required String id,
    required String path,
    required String workPath,
  }) async {
    try {
      final raw = await _channel.invokeMethod<Object?>('commitTagEdit', {
        'id': id,
        'path': path,
        'workPath': workPath,
      });
      if (raw is Map) {
        int readInt(Object? value) {
          if (value is num && value.isFinite) return value.toInt();
          return int.tryParse('${value ?? ''}') ?? 0;
        }

        final nextPath = '${raw['path'] ?? ''}';
        return (
          path: nextPath.isEmpty ? path : nextPath,
          size: readInt(raw['size']),
          modifiedAt: readInt(raw['modifiedAt']),
        );
      }
      return (path: path, size: 0, modifiedAt: 0);
    } on MissingPluginException {
      return (path: path, size: 0, modifiedAt: 0);
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? '保存标签失败',
        code: error.code,
      );
    }
  }

  /// 放弃本次标签编辑，清掉临时副本。
  Future<void> cancelTagEdit({required String workPath}) async {
    try {
      await _channel.invokeMethod<void>('cancelTagEdit', {
        'workPath': workPath,
      });
    } catch (_) {
      // 清理失败不影响主流程。
    }
  }

  Future<Object?> _invoke(
    String method,
    Map<String, Object?> args, {
    required String fallbackError,
  }) async {
    try {
      return await _channel.invokeMethod<Object?>(method, args);
    } on MissingPluginException {
      throw const LocalMusicNativeException(
        '当前平台不支持该文件操作',
        code: 'UNSUPPORTED',
      );
    } on PlatformException catch (error) {
      throw LocalMusicNativeException(
        error.message ?? fallbackError,
        code: error.code,
      );
    }
  }
}

/// 从 `ipod-library://item/item.m4a?id=123` 这类系统资料库 URL 里取 persistentId。
String? libraryPersistentIdFromPath(String path) {
  if (!path.startsWith('ipod-library://')) return null;
  final uri = Uri.tryParse(path);
  final fromQuery = uri?.queryParameters['id']?.trim();
  if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
  final match = RegExp(r'[?&]id=([^&#]+)').firstMatch(path);
  final fallback = match?.group(1)?.trim();
  return (fallback == null || fallback.isEmpty) ? null : fallback;
}
