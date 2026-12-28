import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// 全局诊断日志级别。
enum KesongLogLevel {
  debug(0, 'DEBUG', '调试'),
  info(1, 'INFO', '信息'),
  warn(2, 'WARN', '警告'),
  error(3, 'ERROR', '错误');

  const KesongLogLevel(this.severity, this.code, this.label);

  final int severity;
  final String code;
  final String label;

  static KesongLogLevel fromName(Object? name) {
    for (final value in values) {
      if (value.name == name) return value;
    }
    return KesongLogLevel.info;
  }
}

/// 日志里已知分类的展示名；未知分类原样显示。
const Map<String, String> kKesongLogCategoryLabels = <String, String>{
  'app': '系统',
  'playback': '播放',
  'resolve': '取流',
  'plugin': '插件',
  'update': '更新',
  'crash': '异常',
};

String kesongLogCategoryLabel(String category) =>
    kKesongLogCategoryLabels[category] ?? category;

/// 一条全局诊断日志。
@immutable
class KesongLogEntry {
  const KesongLogEntry({
    required this.at,
    required this.level,
    required this.category,
    required this.event,
    required this.message,
    this.attemptId,
    this.fields = const <String, Object?>{},
    this.seq = 0,
  });

  final DateTime at;
  final KesongLogLevel level;
  final String category;
  final String event;
  final String message;
  final String? attemptId;
  final Map<String, Object?> fields;

  /// 仅进程内用于稳定排序，不落盘。
  final int seq;

  Map<String, Object?> toJson() {
    return <String, Object?>{
      't': at.millisecondsSinceEpoch,
      'l': level.name,
      'c': category,
      'e': event,
      if (message.isNotEmpty) 'm': message,
      if (attemptId != null && attemptId!.isNotEmpty) 'a': attemptId,
      if (fields.isNotEmpty) 'f': fields,
    };
  }

  static KesongLogEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final t = raw['t'];
    if (t is! num) return null;
    final fieldsRaw = raw['f'];
    final fields = <String, Object?>{};
    if (fieldsRaw is Map) {
      fieldsRaw.forEach((key, value) {
        fields[key.toString()] = value;
      });
    }
    final category = raw['c'] is String && (raw['c'] as String).isNotEmpty
        ? raw['c'] as String
        : 'app';
    final event = raw['e'] is String && (raw['e'] as String).isNotEmpty
        ? raw['e'] as String
        : 'log';
    return KesongLogEntry(
      at: DateTime.fromMillisecondsSinceEpoch(t.toInt()),
      level: KesongLogLevel.fromName(raw['l']),
      category: category,
      event: event,
      message: raw['m'] is String ? raw['m'] as String : '',
      attemptId: raw['a'] is String && (raw['a'] as String).isNotEmpty
          ? raw['a'] as String
          : null,
      fields: Map<String, Object?>.unmodifiable(fields),
    );
  }
}

/// 导出文件头部用到的运行环境，不含任何账号身份信息。
@immutable
class KesongLogEnvironment {
  const KesongLogEnvironment({
    required this.version,
    required this.channel,
    required this.platform,
  });

  final String version;
  final String channel;
  final String platform;
}

const Set<String> _sensitiveExactKeys = <String>{
  'key',
  'sign',
  'sig',
  'auth',
  'token',
  'cookie',
  'set-cookie',
  'authorization',
  'secret',
  'password',
  'passwd',
  'pwd',
  'ekey',
  'phone',
  'mobile',
  'email',
};

const List<String> _sensitiveKeyFragments = <String>[
  'authorization',
  'cookie',
  'token',
  'secret',
  'password',
  'passwd',
  'credential',
  'phone',
  'mobile',
  'email',
  'ekey',
  'signature',
  'apikey',
  'api_key',
  'api-key',
];

bool isSensitiveKesongLogKey(String key) {
  final normalized = key.trim().toLowerCase();
  if (_sensitiveExactKeys.contains(normalized)) return true;
  return _sensitiveKeyFragments.any(normalized.contains);
}

final RegExp _urlPattern = RegExp(
  r'''https?://[^\s<>"'）)\]，。；]+''',
  caseSensitive: false,
);
final RegExp _cookieHeaderPattern = RegExp(
  r'''(?<![a-z0-9_-])(cookie|set-cookie)\s*[:=]\s*[^\r\n]+''',
  caseSensitive: false,
);
final RegExp _bearerPattern = RegExp(
  r'''\bBearer\s+[A-Za-z0-9._~+/=-]+''',
  caseSensitive: false,
);
final RegExp _keyValueSecretPattern = RegExp(
  r'''(?<![a-z0-9_-])(authorization|access_token|refresh_token|id_token|token|password|passwd|pwd|secret|api[_-]?key|ekey|signature|sign|phone|mobile|email)\s*([:=])\s*([^\s,;&"'}\]]+)''',
  caseSensitive: false,
);
final RegExp _emailPattern = RegExp(
  r'''[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}''',
);
final RegExp _phonePattern = RegExp(r'''\b(1[3-9]\d)\d{4}(\d{4})\b''');

/// 脱敏任意日志文本：URL 去掉签名参数与用户信息，凭证/手机号/邮箱打码。
String sanitizeKesongLogText(String raw, {int maxLength = 2048}) {
  var text = raw;
  text = text.replaceAllMapped(_cookieHeaderPattern, (match) {
    final name = match.group(1) ?? 'cookie';
    return '$name: ***';
  });
  text = text.replaceAllMapped(_urlPattern, (match) {
    final rawUrl = match.group(0) ?? '';
    var trailing = '';
    var candidate = rawUrl;
    while (candidate.isNotEmpty &&
        '.,;:!?'.contains(candidate[candidate.length - 1])) {
      trailing = candidate[candidate.length - 1] + trailing;
      candidate = candidate.substring(0, candidate.length - 1);
    }
    final uri = Uri.tryParse(candidate);
    if (uri == null || uri.host.isEmpty) return '[链接已隐藏]$trailing';
    final port = uri.hasPort ? ':${uri.port}' : '';
    final path = uri.path.isEmpty ? '' : uri.path;
    return '${uri.scheme}://${uri.host}$port$path$trailing';
  });
  text = text.replaceAllMapped(_bearerPattern, (_) => 'Bearer ***');
  text = text.replaceAllMapped(_keyValueSecretPattern, (match) {
    final name = match.group(1) ?? '';
    final separator = match.group(2) ?? '=';
    return '$name$separator***';
  });
  text = text.replaceAll(_emailPattern, '***@***');
  text = text.replaceAllMapped(_phonePattern, (match) {
    return '${match.group(1)}****${match.group(2)}';
  });
  if (text.length > maxLength) {
    text = '${text.substring(0, maxLength)}…';
  }
  return text;
}

Object? _sanitizeLogValue(Object? value, {required int depth}) {
  if (value == null || value is num || value is bool) return value;
  if (value is String) return sanitizeKesongLogText(value, maxLength: 1024);
  if (depth >= 3) return '…';
  if (value is Map) {
    final out = <String, Object?>{};
    var count = 0;
    for (final entry in value.entries) {
      if (count >= 20) {
        out['…'] = '字段过多已省略';
        break;
      }
      final key = entry.key.toString();
      out[key] = isSensitiveKesongLogKey(key)
          ? '***'
          : _sanitizeLogValue(entry.value, depth: depth + 1);
      count += 1;
    }
    return out;
  }
  if (value is Iterable) {
    final list = value.take(20).toList(growable: false);
    final out = <Object?>[
      for (final item in list) _sanitizeLogValue(item, depth: depth + 1),
    ];
    if (list.length < value.length) out.add('…');
    return out;
  }
  return sanitizeKesongLogText(value.toString(), maxLength: 1024);
}

/// 脱敏字段 Map：敏感键整项替换为 `***`，其它值递归清洗字符串。
Map<String, Object?> sanitizeKesongLogFields(
  Map<String, Object?> fields, {
  int maxKeys = 32,
}) {
  final out = <String, Object?>{};
  var count = 0;
  for (final entry in fields.entries) {
    if (count >= maxKeys) {
      out['…'] = '字段过多已省略';
      break;
    }
    final key = entry.key;
    out[key] = isSensitiveKesongLogKey(key)
        ? '***'
        : _sanitizeLogValue(entry.value, depth: 0);
    count += 1;
  }
  return Map<String, Object?>.unmodifiable(out);
}

String _two(int value) => value.toString().padLeft(2, '0');
String _three(int value) => value.toString().padLeft(3, '0');

/// 本地时间 `yyyy-MM-dd HH:mm:ss`。
String formatKesongLogDateTime(DateTime time) {
  final local = time.toLocal();
  return '${local.year}-${_two(local.month)}-${_two(local.day)} '
      '${_two(local.hour)}:${_two(local.minute)}:${_two(local.second)}';
}

/// 本地时间 `yyyy-MM-dd HH:mm:ss.SSS`。
String formatKesongLogTimestamp(DateTime time) {
  final local = time.toLocal();
  return '${formatKesongLogDateTime(local)}.${_three(local.millisecond)}';
}

String _jsonCompact(Object? value) {
  try {
    return jsonEncode(value);
  } catch (_) {
    return value.toString();
  }
}

/// 把单条日志格式化成一行可读文本（用于界面复制与导出）。
String formatKesongLogEntry(KesongLogEntry entry) {
  final buffer = StringBuffer()
    ..write('[${formatKesongLogTimestamp(entry.at)}] ')
    ..write(entry.level.code.padRight(5))
    ..write(' ${entry.category.padRight(8)}')
    ..write(' ${entry.event}');
  if (entry.attemptId != null && entry.attemptId!.isNotEmpty) {
    buffer.write(' · ${entry.attemptId}');
  }
  if (entry.message.isNotEmpty) {
    final message = entry.message.replaceAll('\r', '').replaceAll('\n', ' ⏎ ');
    buffer.write(' | $message');
  }
  if (entry.fields.isNotEmpty) {
    buffer.write(' | ');
    var first = true;
    entry.fields.forEach((key, value) {
      if (!first) buffer.write(' ');
      first = false;
      buffer.write('$key=${_jsonCompact(value)}');
    });
  }
  return buffer.toString();
}

/// 面向用户的导出头：不含账号、设备标识与安装包签名链接。
String buildKesongLogExport({
  required List<KesongLogEntry> entries,
  required KesongLogEnvironment environment,
  required DateTime exportedAt,
  DateTime? from,
  DateTime? to,
}) {
  final range = from == null && to == null
      ? '全部记录'
      : '${from == null ? '最早' : formatKesongLogDateTime(from)} ~ '
            '${to == null ? '最新' : formatKesongLogDateTime(to)}';
  final buffer = StringBuffer()
    ..writeln('可颂音乐诊断日志')
    ..writeln('导出时间：${formatKesongLogDateTime(exportedAt)}')
    ..writeln('时间范围：$range')
    ..writeln('应用版本：${environment.version} · ${environment.channel}')
    ..writeln('运行环境：${environment.platform}')
    ..writeln('日志条数：${entries.length}')
    ..writeln('隐私说明：URL 已去掉查询参数与签名，Cookie、令牌、账号与手机号等敏感信息已脱敏。')
    ..writeln('----');
  for (final entry in entries) {
    buffer.writeln(formatKesongLogEntry(entry));
  }
  return buffer.toString();
}

/// 按时间段、分类、级别与关键字过滤日志（按时间正序）。
List<KesongLogEntry> filterKesongLogs(
  Iterable<KesongLogEntry> entries, {
  DateTime? from,
  DateTime? to,
  Set<String>? categories,
  Set<KesongLogLevel>? levels,
  String? query,
}) {
  final needle = query?.trim().toLowerCase() ?? '';
  final matched = <KesongLogEntry>[];
  for (final entry in entries) {
    if (from != null && entry.at.isBefore(from)) continue;
    if (to != null && entry.at.isAfter(to)) continue;
    if (categories != null &&
        categories.isNotEmpty &&
        !categories.contains(entry.category)) {
      continue;
    }
    if (levels != null && levels.isNotEmpty && !levels.contains(entry.level)) {
      continue;
    }
    if (needle.isNotEmpty) {
      final haystack = StringBuffer()
        ..write(entry.message)
        ..write(' ')
        ..write(entry.event)
        ..write(' ')
        ..write(entry.category)
        ..write(' ')
        ..write(entry.attemptId ?? '')
        ..write(' ')
        ..write(formatKesongLogEntry(entry));
      if (!haystack.toString().toLowerCase().contains(needle)) continue;
    }
    matched.add(entry);
  }
  matched.sort((a, b) {
    final byTime = a.at.compareTo(b.at);
    return byTime != 0 ? byTime : a.seq.compareTo(b.seq);
  });
  return matched;
}

int _attemptCounter = 0;

/// 生成本次取流/播放链路的关联 id，日志里用同一个 id 串起整条时间线。
String newKesongAttemptId([String prefix = 'p']) {
  _attemptCounter += 1;
  final time = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  return '$prefix-${time.substring(time.length - 5)}-${_attemptCounter.toRadixString(36)}';
}

/// 全局诊断日志：内存环形缓冲 + 本地滚动文件 + 脱敏 + 按时间段导出。
///
/// 所有业务通过 [KesongLog.instance] 写入；未配置目录时（单元测试/首次启动）
/// 仅保存在内存里，配置后自动落盘到 `kesong-logs/kesong.log`（按大小轮转）。
class KesongLog extends ChangeNotifier {
  KesongLog._();

  static final KesongLog instance = KesongLog._();

  static const String activeFileName = 'kesong.log';
  static const String _prefix = 'kesong';

  final List<KesongLogEntry> _entries = <KesongLogEntry>[];
  final List<KesongLogEntry> _pendingWrite = <KesongLogEntry>[];
  Directory? _directory;
  int _memoryCapacity = 1200;
  int _maxFileBytes = 512 * 1024;
  int _maxBackups = 4;
  int _maxEntryChars = 2048;
  int _seq = 0;
  Timer? _flushTimer;
  bool _configured = false;
  bool _flushing = false;
  bool _disposed = false;
  Future<void>? _flushFuture;
  Future<void>? _configureFuture;

  bool get isPersistent => _directory != null;

  Directory? get directory => _directory;

  int get memoryCount => _entries.length;

  int get memoryLimit => _memoryCapacity;

  int get maxFileBytes => _maxFileBytes;

  int get maxBackups => _maxBackups;

  int get maxEntryChars => _maxEntryChars;

  /// 滚动文件总容量上限（当前文件 + 备份）。
  int get maxTotalBytes => _maxFileBytes * (_maxBackups + 1);

  List<KesongLogEntry> get entries =>
      List<KesongLogEntry>.unmodifiable(_entries);

  /// 配置本地滚动日志目录并载入历史日志；重复调用会复用同一个 Future。
  Future<void> configure({
    required Directory directory,
    int memoryCapacity = 1200,
    int maxFileBytes = 512 * 1024,
    int maxBackups = 4,
    int maxEntryChars = 2048,
  }) {
    final existing = _configureFuture;
    if (existing != null) return existing;
    final future = _configure(
      directory: directory,
      memoryCapacity: memoryCapacity,
      maxFileBytes: maxFileBytes,
      maxBackups: maxBackups,
      maxEntryChars: maxEntryChars,
    );
    _configureFuture = future;
    return future;
  }

  Future<void> _configure({
    required Directory directory,
    required int memoryCapacity,
    required int maxFileBytes,
    required int maxBackups,
    required int maxEntryChars,
  }) async {
    _memoryCapacity = memoryCapacity < 50 ? 50 : memoryCapacity;
    _maxFileBytes = maxFileBytes < 4096 ? 4096 : maxFileBytes;
    _maxBackups = maxBackups < 1 ? 1 : maxBackups;
    _maxEntryChars = maxEntryChars < 256 ? 256 : maxEntryChars;
    try {
      await directory.create(recursive: true);
      final history = await _readFiles(directory, maxBackups);
      final early = List<KesongLogEntry>.of(_entries);
      final combined = <KesongLogEntry>[...history, ...early];
      _entries.clear();
      _seq = 0;
      for (final entry in combined) {
        _entries.add(_entryWithSeq(entry, ++_seq));
      }
      _trimMemory();
      _directory = directory;
      _configured = true;
      _notifySafe();
      if (_pendingWrite.isNotEmpty) {
        _scheduleFlush(immediateLevel: true);
      }
    } catch (_) {
      // 目录不可用或文件损坏时保持内存日志，不阻断 App。
      _directory = null;
      _configured = false;
    }
  }

  List<String> _orderedFileNames(int maxBackups) {
    final names = <String>[];
    for (var index = maxBackups; index >= 1; index--) {
      names.add('$_prefix.$index.log');
    }
    names.add(activeFileName);
    return names;
  }

  Future<List<KesongLogEntry>> _readFiles(
    Directory directory,
    int maxBackups,
  ) async {
    final out = <KesongLogEntry>[];
    for (final name in _orderedFileNames(maxBackups)) {
      final file = File('${directory.path}/$name');
      if (!await file.exists()) continue;
      String content;
      try {
        content = await file.readAsString();
      } catch (_) {
        continue;
      }
      for (final line in const LineSplitter().convert(content)) {
        if (line.trim().isEmpty) continue;
        try {
          final entry = KesongLogEntry.fromJson(jsonDecode(line));
          if (entry != null) out.add(entry);
        } catch (_) {
          // 半行/损坏行直接跳过。
        }
      }
    }
    return out;
  }

  void _notifySafe() {
    if (_disposed) return;
    try {
      notifyListeners();
    } catch (_) {
      // 页面销毁阶段监听器异常不影响写日志。
    }
  }

  void _trimMemory() {
    final overflow = _entries.length - _memoryCapacity;
    if (overflow > 0) _entries.removeRange(0, overflow);
  }

  /// 写一条调试日志。
  void debug(
    String category,
    String event, {
    String message = '',
    Map<String, Object?>? fields,
    String? attemptId,
  }) {
    _record(
      KesongLogLevel.debug,
      category,
      event,
      message: message,
      fields: fields,
      attemptId: attemptId,
    );
  }

  /// 写一条普通信息日志。
  void info(
    String category,
    String event, {
    String message = '',
    Map<String, Object?>? fields,
    String? attemptId,
  }) {
    _record(
      KesongLogLevel.info,
      category,
      event,
      message: message,
      fields: fields,
      attemptId: attemptId,
    );
  }

  /// 写一条警告日志。
  void warn(
    String category,
    String event, {
    String message = '',
    Map<String, Object?>? fields,
    String? attemptId,
  }) {
    _record(
      KesongLogLevel.warn,
      category,
      event,
      message: message,
      fields: fields,
      attemptId: attemptId,
    );
  }

  /// 写一条错误日志（立即排队落盘）。
  void error(
    String category,
    String event, {
    String message = '',
    Map<String, Object?>? fields,
    String? attemptId,
  }) {
    _record(
      KesongLogLevel.error,
      category,
      event,
      message: message,
      fields: fields,
      attemptId: attemptId,
    );
  }

  /// 直接写指定级别的日志。
  void log(
    KesongLogLevel level,
    String category,
    String event, {
    String message = '',
    Map<String, Object?>? fields,
    String? attemptId,
  }) {
    _record(
      level,
      category,
      event,
      message: message,
      fields: fields,
      attemptId: attemptId,
    );
  }

  void _record(
    KesongLogLevel level,
    String category,
    String event, {
    String message = '',
    Map<String, Object?>? fields,
    String? attemptId,
  }) {
    final cleanCategory = category.trim().isEmpty ? 'app' : category.trim();
    final cleanEvent = event.trim().isEmpty ? 'log' : event.trim();
    final safeAttempt = attemptId == null || attemptId.isEmpty
        ? null
        : attemptId;
    final entry = KesongLogEntry(
      at: DateTime.now(),
      level: level,
      category: cleanCategory,
      event: cleanEvent,
      message: sanitizeKesongLogText(message, maxLength: _maxEntryChars),
      attemptId: safeAttempt,
      fields: sanitizeKesongLogFields(fields ?? const <String, Object?>{}),
      seq: ++_seq,
    );
    _entries.add(entry);
    _trimMemory();
    _pendingWrite.add(entry);
    if (_pendingWrite.length > 2000) {
      _pendingWrite.removeRange(0, _pendingWrite.length - 2000);
    }
    if (_configured) {
      _scheduleFlush(immediateLevel: level == KesongLogLevel.error);
    }
    _notifySafe();
  }

  void _scheduleFlush({bool immediateLevel = false}) {
    if (!_configured || _flushing) {
      if (_flushing && _pendingWrite.isNotEmpty) {
        _flushTimer ??= Timer(
          const Duration(milliseconds: 200),
          () => unawaited(flush()),
        );
      }
      return;
    }
    if (immediateLevel) {
      _flushTimer?.cancel();
      _flushTimer = null;
      unawaited(flush());
      return;
    }
    _flushTimer ??= Timer(const Duration(milliseconds: 260), () {
      _flushTimer = null;
      unawaited(flush());
    });
  }

  /// 立即把尚未落盘的日志写入文件（必要时轮转）。
  Future<void> flush() {
    final running = _flushFuture;
    if (running != null) return running;
    final future = _flushLoop();
    _flushFuture = future;
    return future.whenComplete(() {
      if (identical(_flushFuture, future)) _flushFuture = null;
    });
  }

  Future<void> _flushLoop() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    final directory = _directory;
    if (!_configured || directory == null) return;
    if (_flushing) return;
    _flushing = true;
    try {
      while (_pendingWrite.isNotEmpty) {
        final batch = List<KesongLogEntry>.of(_pendingWrite);
        _pendingWrite.clear();
        final text = batch
            .map((entry) => jsonEncode(entry.toJson()))
            .join('\n');
        try {
          final active = File('${directory.path}/$activeFileName');
          await active.writeAsString(
            '$text\n',
            mode: FileMode.append,
            flush: true,
          );
          await _rotateIfNeeded(directory);
        } catch (_) {
          // 写文件失败（空间不足/权限）只保留内存日志，不影响主流程。
        }
      }
    } finally {
      _flushing = false;
      if (_pendingWrite.isNotEmpty && _configured) _scheduleFlush();
    }
  }

  Future<void> _rotateIfNeeded(Directory directory) async {
    final active = File('${directory.path}/$activeFileName');
    if (!await active.exists()) return;
    final length = await active.length();
    if (length < _maxFileBytes) return;
    // 删除最旧一份，再把其余备份依次后移，最后把当前活动文件挪到 .1。
    final oldest = File('${directory.path}/$_prefix.$_maxBackups.log');
    if (await oldest.exists()) await oldest.delete();
    for (var index = _maxBackups - 1; index >= 1; index--) {
      final from = File('${directory.path}/$_prefix.$index.log');
      if (await from.exists()) {
        await from.rename('${directory.path}/$_prefix.${index + 1}.log');
      }
    }
    await active.rename('${directory.path}/$_prefix.1.log');
  }

  KesongLogEntry _entryWithSeq(KesongLogEntry entry, int seq) {
    return KesongLogEntry(
      at: entry.at,
      level: entry.level,
      category: entry.category,
      event: entry.event,
      message: entry.message,
      attemptId: entry.attemptId,
      fields: entry.fields,
      seq: seq,
    );
  }

  /// 读取落盘日志（先冲刷待写队列）；目录不可用时退回内存日志。
  Future<List<KesongLogEntry>> readEntries({
    DateTime? from,
    DateTime? to,
  }) async {
    await flush();
    final directory = _directory;
    List<KesongLogEntry> all;
    if (_configured && directory != null) {
      all = await _readFiles(directory, _maxBackups);
      if (all.isEmpty && _entries.isNotEmpty) {
        all = List<KesongLogEntry>.of(_entries);
      }
    } else {
      all = List<KesongLogEntry>.of(_entries);
    }
    var seq = 0;
    all = <KesongLogEntry>[
      for (final entry in all) _entryWithSeq(entry, ++seq),
    ];
    return filterKesongLogs(all, from: from, to: to);
  }

  /// 按条件查询日志（默认时间正序）。
  Future<List<KesongLogEntry>> query({
    DateTime? from,
    DateTime? to,
    Set<String>? categories,
    Set<KesongLogLevel>? levels,
    String? text,
  }) async {
    final all = await readEntries(from: from, to: to);
    return filterKesongLogs(
      all,
      categories: categories,
      levels: levels,
      query: text,
    );
  }

  /// 清空内存与本地日志文件。
  Future<void> clear() async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _pendingWrite.clear();
    _entries.clear();
    final directory = _directory;
    final pendingFlush = _flushFuture;
    if (pendingFlush != null) {
      try {
        await pendingFlush;
      } catch (_) {}
    }
    if (directory != null) {
      for (final name in _orderedFileNames(_maxBackups)) {
        final file = File('${directory.path}/$name');
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
    }
    _notifySafe();
  }

  /// 单元测试用：直接放入带指定时间的日志，不写队列。
  @visibleForTesting
  void seedForTesting(Iterable<KesongLogEntry> entries) {
    for (final entry in entries) {
      _entries.add(_entryWithSeq(entry, ++_seq));
    }
    _trimMemory();
    _notifySafe();
  }

  /// 清空后重新载入（测试用：模拟重启恢复）。
  Future<void> reloadForTesting() async {
    final directory = _directory;
    if (!_configured || directory == null) return;
    _entries.clear();
    _pendingWrite.clear();
    final history = await _readFiles(directory, _maxBackups);
    _seq = 0;
    for (final entry in history) {
      _entries.add(_entryWithSeq(entry, ++_seq));
    }
    _trimMemory();
    _notifySafe();
  }

  /// 单元测试用：回到未配置、内存为空的干净状态。
  void resetForTesting() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _entries.clear();
    _pendingWrite.clear();
    _directory = null;
    _configured = false;
    _flushing = false;
    _flushFuture = null;
    _configureFuture = null;
    _seq = 0;
    _memoryCapacity = 1200;
    _maxFileBytes = 512 * 1024;
    _maxBackups = 4;
    _maxEntryChars = 2048;
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    super.dispose();
  }
}
