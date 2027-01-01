import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/app_info.dart';

/// 公告级别：important 会在「我的」页顶部占一条可关闭轻提醒；info 只在公告中心展示。
enum AnnouncementLevel { important, info }

/// 公告动作类型白名单：只允许内置页面跳转，或打开 https 官方域名。
enum AnnouncementActionType { update, plugins, url }

@immutable
class AnnouncementAction {
  const AnnouncementAction({required this.label, required this.type, this.url});

  final String label;
  final AnnouncementActionType type;
  final Uri? url;
}

@immutable
class Announcement {
  const Announcement({
    required this.id,
    required this.level,
    required this.title,
    required this.body,
    required this.publishedAt,
    this.expireAt,
    this.minVersion,
    this.maxVersion,
    this.action,
  });

  final String id;
  final AnnouncementLevel level;
  final String title;
  final String body;
  final DateTime publishedAt;
  final DateTime? expireAt;
  final String? minVersion;
  final String? maxVersion;
  final AnnouncementAction? action;

  bool get isImportant => level == AnnouncementLevel.important;

  /// 公告是否在 [now] 对 [current] 版本生效：已发布、未过期、在版本区间内。
  bool isActiveAt(DateTime now, AppVersion current) {
    if (publishedAt.isAfter(now)) return false;
    final expire = expireAt;
    if (expire != null && !now.isBefore(expire)) return false;
    if (minVersion != null &&
        compareVersionNames(current.version, minVersion!) < 0) {
      return false;
    }
    if (maxVersion != null &&
        compareVersionNames(current.version, maxVersion!) > 0) {
      return false;
    }
    return true;
  }
}

class AnnouncementParseException implements Exception {
  const AnnouncementParseException(this.message);

  final String message;

  @override
  String toString() => 'AnnouncementParseException: $message';
}

/// 公告清单（announcements.json）。
@immutable
class AnnouncementFeed {
  const AnnouncementFeed({this.version = 1, required this.announcements});

  final int version;
  final List<Announcement> announcements;
}

const Set<String> _urlWhitelistHosts = <String>{'ydgg123.cv', 'www.ydgg123.cv'};

const Set<String> _urlWhitelistRepoHosts = <String>{'gitee.com', 'github.com'};

/// 官方域名与官方仓库地址白名单校验。
Uri? parseOfficialActionUrl(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  if (_urlWhitelistHosts.contains(uri.host.toLowerCase())) return uri;
  final host = uri.host.toLowerCase();
  if (_urlWhitelistRepoHosts.contains(host)) {
    final path = uri.path.toLowerCase();
    const prefixes = <String>['/dsggyida/kesong', '/ydgg123/kesong'];
    if (prefixes.any(
      (prefix) => path == prefix || path.startsWith('$prefix/'),
    )) {
      return uri;
    }
  }
  return null;
}

String? _readText(Object? value, {int? maxLength}) {
  if (value is! String) return null;
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (maxLength != null && trimmed.length > maxLength) {
    return trimmed.substring(0, maxLength);
  }
  return trimmed;
}

DateTime? _readDate(Object? value) {
  final text = _readText(value);
  if (text == null) return null;
  return DateTime.tryParse(text);
}

final RegExp _versionPattern = RegExp(r'^[vV]?\d+(\.\d+)*$');

String? _readVersion(Object? value) {
  final text = _readText(value);
  if (text == null) return null;
  if (!_versionPattern.hasMatch(text)) return null;
  return text;
}

AnnouncementAction? _parseAction(Object? raw) {
  if (raw is! Map) return null;
  final label = _readText(raw['label'], maxLength: 16);
  final typeText = _readText(raw['type']);
  if (label == null || typeText == null) return null;
  switch (typeText) {
    case 'update':
      return AnnouncementAction(
        label: label,
        type: AnnouncementActionType.update,
      );
    case 'plugins':
      return AnnouncementAction(
        label: label,
        type: AnnouncementActionType.plugins,
      );
    case 'url':
      final url = parseOfficialActionUrl(_readText(raw['url']));
      if (url == null) return null;
      return AnnouncementAction(
        label: label,
        type: AnnouncementActionType.url,
        url: url,
      );
    default:
      return null;
  }
}

Announcement? _parseAnnouncement(Object? raw) {
  if (raw is! Map) return null;
  final id = _readText(raw['id'], maxLength: 64);
  final title = _readText(raw['title'], maxLength: 80);
  final body = _readText(raw['body'], maxLength: 4000);
  final publishedAt = _readDate(raw['publishedAt']);
  if (id == null || title == null || body == null || publishedAt == null) {
    return null;
  }
  final levelText = _readText(raw['level']) ?? 'info';
  final level = levelText == 'important'
      ? AnnouncementLevel.important
      : AnnouncementLevel.info;
  return Announcement(
    id: id,
    level: level,
    title: title,
    body: body,
    publishedAt: publishedAt,
    expireAt: _readDate(raw['expireAt']),
    minVersion: _readVersion(raw['minVersion']),
    maxVersion: _readVersion(raw['maxVersion']),
    action: _parseAction(raw['action']),
  );
}

/// 解析公告清单。根结构不合法时抛 [AnnouncementParseException]，
AnnouncementFeed parseAnnouncementFeed(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    throw const AnnouncementParseException('公告清单不是合法的 JSON');
  }
  if (decoded is! Map) {
    throw const AnnouncementParseException('公告清单根节点不是对象');
  }
  final version = decoded['version'];
  if (version != 1) {
    throw const AnnouncementParseException('公告清单版本不受支持');
  }
  final rawList = decoded['announcements'];
  if (rawList is! List) {
    throw const AnnouncementParseException('公告清单缺少 announcements 数组');
  }
  final result = <Announcement>[];
  final seen = <String>{};
  for (final item in rawList) {
    final parsed = _parseAnnouncement(item);
    if (parsed == null) continue;
    if (!seen.add(parsed.id)) continue;
    result.add(parsed);
  }
  return AnnouncementFeed(
    version: 1,
    announcements: List<Announcement>.unmodifiable(result),
  );
}

/// 过滤出当前时间与当前版本可见的公告，按发布时间倒序。
List<Announcement> activeAnnouncements(
  AnnouncementFeed feed, {
  required DateTime now,
  required AppVersion current,
}) {
  final list =
      feed.announcements
          .where((item) => item.isActiveAt(now, current))
          .toList(growable: false)
        ..sort((a, b) => b.publishedAt.compareTo(a.publishedAt));
  return List<Announcement>.unmodifiable(list);
}
