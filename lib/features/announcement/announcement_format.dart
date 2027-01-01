/// 公告时间文案：顶部条用「12 月 31 日 10:24」，列表用相对日期（今天/昨天/M 月 D 日）。
String _twoDigits(int value) => value.toString().padLeft(2, '0');

String _hourMinute(DateTime local) =>
    '${_twoDigits(local.hour)}:${_twoDigits(local.minute)}';

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

DateTime _dayStart(DateTime value) =>
    DateTime(value.year, value.month, value.day);

/// 顶部重要公告条：`12 月 31 日 10:24 · 来自可颂音乐`（跨年补年份）。
String formatAnnouncementBannerTime(DateTime time, {DateTime? now}) {
  final local = time.toLocal();
  final reference = (now ?? DateTime.now()).toLocal();
  final yearPrefix = local.year == reference.year ? '' : '${local.year} 年 ';
  return '$yearPrefix${local.month} 月 ${local.day} 日 ${_hourMinute(local)}';
}

/// 公告列表卡片时间：今天 10:24 / 昨天 18:00 / 12 月 28 日 / 2025 年 12 月 28 日。
String formatAnnouncementListTime(DateTime time, {DateTime? now}) {
  final local = time.toLocal();
  final reference = (now ?? DateTime.now()).toLocal();
  final today = _dayStart(reference);
  final day = _dayStart(local);
  if (_sameDay(day, today)) return '今天 ${_hourMinute(local)}';
  if (_sameDay(day, today.subtract(const Duration(days: 1)))) {
    return '昨天 ${_hourMinute(local)}';
  }
  if (local.year == reference.year) {
    return '${local.month} 月 ${local.day} 日';
  }
  return '${local.year} 年 ${local.month} 月 ${local.day} 日';
}

/// 离线缓存日期：`12 月 30 日`（跨年补年份）。
String formatAnnouncementCacheDate(DateTime time, {DateTime? now}) {
  final local = time.toLocal();
  final reference = (now ?? DateTime.now()).toLocal();
  final yearPrefix = local.year == reference.year ? '' : '${local.year} 年 ';
  return '$yearPrefix${local.month} 月 ${local.day} 日';
}
