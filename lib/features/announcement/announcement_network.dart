import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 公告模块异常（网络或 HTTP 状态不对时使用，文案面向用户）。
class AnnouncementException implements Exception {
  const AnnouncementException(this.message);

  final String message;

  @override
  String toString() => 'AnnouncementException: $message';
}

abstract class AnnouncementNetwork {
  Future<String> fetchText(Uri uri);
}

/// 基于 dart:io HttpClient 的轻量公告拉取实现，不带任何设备标识。
class HttpAnnouncementNetwork implements AnnouncementNetwork {
  HttpAnnouncementNetwork({HttpClient? client})
    : _client = client ?? _defaultClient();

  final HttpClient _client;

  static HttpClient _defaultClient() {
    return HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 20)
      ..autoUncompress = true;
  }

  static const String _userAgent =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) '
      'AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148';

  @override
  Future<String> fetchText(Uri uri) async {
    try {
      final request = await _client
          .getUrl(uri)
          .timeout(const Duration(seconds: 12));
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      request.headers.set(HttpHeaders.acceptHeader, 'application/json, */*');
      final response = await request.close().timeout(
        const Duration(seconds: 12),
      );
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 12));
      if (response.statusCode != 200) {
        throw AnnouncementException('公告加载失败（HTTP ${response.statusCode}）');
      }
      return text;
    } on AnnouncementException {
      rethrow;
    } on TimeoutException {
      throw const AnnouncementException('加载公告超时，请稍后再试');
    } on HandshakeException {
      throw const AnnouncementException('安全连接失败，请稍后再试');
    } on SocketException {
      throw const AnnouncementException('网络连接失败，请检查网络后重试');
    } on HttpException catch (error) {
      throw AnnouncementException('公告加载失败：${error.message}');
    } catch (_) {
      throw const AnnouncementException('公告加载失败，请稍后再试');
    }
  }
}

/// 本地已读/忽略状态。键：`kesong.announcements.state.v1`。
const String kAnnouncementStateKey = 'kesong.announcements.state.v1';

/// 本地公告清单缓存。键：`kesong.announcements.cache.v1`。
const String kAnnouncementCacheKey = 'kesong.announcements.cache.v1';

/// 已读/忽略集合上限：超过后按时间淘汰最旧记录。
const int kAnnouncementIdHistoryLimit = 200;

@immutable
class AnnouncementMeta {
  const AnnouncementMeta({
    this.read = const <String, int>{},
    this.dismissed = const <String, int>{},
    this.lastCheckedAt,
  });

  /// 公告 id → 标记时间（毫秒时间戳）。
  final Map<String, int> read;
  final Map<String, int> dismissed;

  /// 上次尝试拉取的时间（无论成功失败），用于自动检查节流。
  final DateTime? lastCheckedAt;

  /// 宽松解析：存储损坏时回退为空，不影响公告展示。
  factory AnnouncementMeta.decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const AnnouncementMeta();
    final Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      return const AnnouncementMeta();
    }
    if (decoded is! Map) return const AnnouncementMeta();
    Map<String, int> readMap(Object? value) {
      if (value is! Map) return const <String, int>{};
      final result = <String, int>{};
      value.forEach((key, entry) {
        if (key is! String || key.trim().isEmpty) return;
        if (entry is num) {
          result[key] = entry.toInt();
        } else if (entry is String) {
          final ms = int.tryParse(entry);
          if (ms != null) result[key] = ms;
        }
      });
      return result;
    }

    DateTime? checkedAt;
    final rawChecked = decoded['lastCheckedAtMs'];
    if (rawChecked is num && rawChecked.toInt() > 0) {
      checkedAt = DateTime.fromMillisecondsSinceEpoch(rawChecked.toInt());
    }
    return AnnouncementMeta(
      read: readMap(decoded['read']),
      dismissed: readMap(decoded['dismissed']),
      lastCheckedAt: checkedAt,
    );
  }

  String encode() {
    return jsonEncode(<String, Object?>{
      'read': read,
      'dismissed': dismissed,
      'lastCheckedAtMs': lastCheckedAt?.millisecondsSinceEpoch,
    });
  }

  AnnouncementMeta copyWith({
    Map<String, int>? read,
    Map<String, int>? dismissed,
    Object? lastCheckedAt = _unset,
  }) {
    return AnnouncementMeta(
      read: read ?? this.read,
      dismissed: dismissed ?? this.dismissed,
      lastCheckedAt: identical(lastCheckedAt, _unset)
          ? this.lastCheckedAt
          : lastCheckedAt as DateTime?,
    );
  }

  /// 把集合裁剪到上限：只保留时间最新的 [limit] 条。
  static Map<String, int> pruneMap(Map<String, int> source, {int? limit}) {
    final max = limit ?? kAnnouncementIdHistoryLimit;
    if (source.length <= max) return Map<String, int>.unmodifiable(source);
    final entries = source.entries.toList(growable: false)
      ..sort((a, b) => b.value.compareTo(a.value));
    final kept = entries.take(max);
    return Map<String, int>.unmodifiable(<String, int>{
      for (final entry in kept) entry.key: entry.value,
    });
  }
}

/// 上次成功拉取的清单缓存：原始 JSON 文本 + 拉取时间，供离线查看。
@immutable
class AnnouncementCache {
  const AnnouncementCache({required this.raw, required this.fetchedAt});

  final String raw;
  final DateTime fetchedAt;

  factory AnnouncementCache.decode(String? text) {
    if (text == null || text.trim().isEmpty) {
      throw const FormatException('公告缓存为空');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const FormatException('公告缓存不是合法的 JSON');
    }
    if (decoded is! Map) throw const FormatException('公告缓存根节点不是对象');
    final raw = decoded['raw'];
    final ms = decoded['fetchedAtMs'];
    if (raw is! String || raw.trim().isEmpty || ms is! num) {
      throw const FormatException('公告缓存字段缺失');
    }
    return AnnouncementCache(
      raw: raw,
      fetchedAt: DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
    );
  }

  String encode() {
    return jsonEncode(<String, Object?>{
      'raw': raw,
      'fetchedAtMs': fetchedAt.millisecondsSinceEpoch,
    });
  }
}

const Object _unset = Object();
