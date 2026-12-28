import 'package:flutter/foundation.dart';

/// 一个逐字词块。KRC / YRC / QRC 的时间精确到毫秒，这里统一用秒。
@immutable
class LyricWord {
  const LyricWord({required this.time, required this.end, required this.text});

  final double time;
  final double end;
  final String text;

  @override
  String toString() => 'LyricWord($time-$end "$text")';
}

/// 一行歌词。逐字行带 [words]；LRC 行只有整行时间。
@immutable
class LyricLine {
  const LyricLine({
    required this.time,
    required this.end,
    required this.text,
    this.words,
  });

  final double time;
  final double end;
  final String text;
  final List<LyricWord>? words;

  bool get hasWords => words != null && words!.isNotEmpty;
}

/// 一首歌的歌词文档。
@immutable
class LyricDocument {
  const LyricDocument({required this.lines, required this.wordLevel});

  const LyricDocument.empty() : lines = const <LyricLine>[], wordLevel = false;

  final List<LyricLine> lines;

  /// 是否有词级时间轴（KRC / YRC / QRC）。
  final bool wordLevel;

  bool get isEmpty => lines.isEmpty;

  /// 二分查找当前行：`position + offset` 时刻正在唱的那一行，没有则返回 -1。
  int activeIndexAt(double positionSeconds, {double offset = 0}) {
    if (lines.isEmpty) return -1;
    final cursor = (positionSeconds.isFinite ? positionSeconds : 0) + offset;
    if (cursor < lines.first.time) return -1;
    var lo = 0;
    var hi = lines.length - 1;
    while (lo < hi) {
      final mid = (lo + hi + 1) >> 1;
      if (lines[mid].time <= cursor) {
        lo = mid;
      } else {
        hi = mid - 1;
      }
    }
    return lo;
  }

  /// 当前行里每个字的演唱进度（0~1）。没有词级时间轴返回 null。
  ///
  /// 纯函数，方便自绘歌词和单测共用，避免 UI 与解析各算一份。
  static double wordProgress(LyricWord word, double cursor) {
    final span = word.end - word.time;
    if (span <= 0) return cursor >= word.time ? 1 : 0;
    return ((cursor - word.time) / span).clamp(0, 1).toDouble();
  }
}

final RegExp _wordLine = RegExp(r'^\[(\d+),(\d+)\](.*)$');
final RegExp _krcMark = RegExp(r'<(\d+),(\d+),\d+>');
final RegExp _yrcMark = RegExp(r'\((\d+),(\d+),\d+\)');
final RegExp _qrcMark = RegExp(r'\((\d+),(\d+)\)');
final RegExp _lrcTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _krcHint = RegExp(r'(?:^|\n)\[\d+,\d+\]<');
final RegExp _yrcHint = RegExp(r'(?:^|\n)\[\d+,\d+\]\(');
final RegExp _qrcHint = RegExp(r'(?:^|\n)\[\d+,\d+\][^\n]*\(\d+,\d+\)');

String _normalizeLyric(String raw) => raw.replaceFirst('\uFEFF', '');

bool isKrc(String raw) =>
    raw.isNotEmpty && _krcHint.hasMatch(_normalizeLyric(raw));

bool isYrc(String raw) =>
    raw.isNotEmpty && _yrcHint.hasMatch(_normalizeLyric(raw));

bool isQrc(String raw) =>
    raw.isNotEmpty && _qrcHint.hasMatch(_normalizeLyric(raw));

/// 歌词格式归一化：只认 `lrc` / `krc` / `yrc` / `qrc`，未知返回 null。
String? normalizeLyricFormat(String? format) {
  final value = format?.trim().toLowerCase();
  return switch (value) {
    'lrc' || 'krc' || 'yrc' || 'qrc' => value,
    _ => null,
  };
}

/// 解析歌词原文：按格式或自动识别 KRC / YRC / QRC（逐字）与 LRC（逐行）。
LyricDocument parseLyric(String raw, {String? format}) {
  if (raw.trim().isEmpty) return const LyricDocument.empty();
  final normalized = _normalizeLyric(raw);
  switch (normalizeLyricFormat(format)) {
    case 'krc':
      return parseKrc(normalized);
    case 'yrc':
      return parseYrc(normalized);
    case 'qrc':
      return parseQrc(normalized);
    case 'lrc':
      return parseLrc(normalized);
  }
  if (isKrc(normalized)) return parseKrc(normalized);
  if (isYrc(normalized)) return parseYrc(normalized);
  if (isQrc(normalized)) return parseQrc(normalized);
  return parseLrc(normalized);
}

/// 按声明格式解析；若声明格式与内容不符导致解析为空，再按内容自动识别兜底，
/// 避免插件格式字段异常时整首歌词直接消失。严格校验仍用 [parseLyric]。
LyricDocument parseLyricResilient(String raw, {String? format}) {
  final parsed = parseLyric(raw, format: format);
  if (!parsed.isEmpty) return parsed;
  if (normalizeLyricFormat(format) == null) return parsed;
  return parseLyric(raw);
}

/// 解析解密后的 KRC 文本。
///
/// 行头 `[行起点ms,行时长ms]`，正文每个字前 `偏移ms,字时长ms,0>`（偏移相对行首）。
/// 没带时间标记的行（翻译/音译等附加信息）跳过，避免混进主歌词。
LyricDocument parseKrc(String raw) {
  final out = <LyricLine>[];
  for (final rawLine in _normalizeLyric(raw).split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    final matched = _wordLine.firstMatch(line);
    if (matched == null) continue;
    final startMs = int.parse(matched.group(1)!);
    final durMs = int.parse(matched.group(2)!);
    final body = matched.group(3)!;
    if (!body.contains('<')) continue;

    final marks = _krcMark.allMatches(body).toList();
    if (marks.isEmpty) continue;
    final timed = <_TimedWord>[];
    for (var i = 0; i < marks.length; i++) {
      final cur = marks[i];
      final next = i + 1 < marks.length ? marks[i + 1] : null;
      timed.add(
        _TimedWord(
          startMs: startMs + int.parse(cur.group(1)!),
          durationMs: int.parse(cur.group(2)!),
          text: body.substring(cur.end, next?.start ?? body.length),
        ),
      );
    }
    final parsed = _buildWordLine(startMs, durMs, timed);
    if (parsed != null) out.add(parsed);
  }
  return _finishWordLyric(out);
}

/// 解析网易云 YRC 文本。
///
/// 行头 `[行起点ms,行时长ms]`，正文每个字前 `(字起点ms,字时长ms,0)`，时间戳为绝对值。
LyricDocument parseYrc(String raw) {
  final out = <LyricLine>[];
  for (final rawLine in _normalizeLyric(raw).split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    final matched = _wordLine.firstMatch(line);
    if (matched == null) continue;
    final startMs = int.parse(matched.group(1)!);
    final durMs = int.parse(matched.group(2)!);
    final body = matched.group(3)!;

    final marks = _yrcMark.allMatches(body).toList();
    if (marks.isEmpty) continue;
    final timed = <_TimedWord>[];
    for (var i = 0; i < marks.length; i++) {
      final cur = marks[i];
      final next = i + 1 < marks.length ? marks[i + 1] : null;
      timed.add(
        _TimedWord(
          startMs: int.parse(cur.group(1)!),
          durationMs: int.parse(cur.group(2)!),
          text: body.substring(cur.end, next?.start ?? body.length),
        ),
      );
    }
    final parsed = _buildWordLine(startMs, durMs, timed);
    if (parsed != null) out.add(parsed);
  }
  return _finishWordLyric(out);
}

/// 解析 QQ 音乐 QRC 文本。
///
/// 行头 `[行起点ms,行时长ms]`，正文每个词后 `(字起点ms,字时长ms)`，时间戳为绝对值。
LyricDocument parseQrc(String raw) {
  final out = <LyricLine>[];
  for (final rawLine in _normalizeLyric(raw).split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    final matched = _wordLine.firstMatch(line);
    if (matched == null) continue;
    final startMs = int.parse(matched.group(1)!);
    final durMs = int.parse(matched.group(2)!);
    final body = matched.group(3)!;

    final marks = _qrcMark.allMatches(body).toList();
    if (marks.isEmpty) continue;
    final timed = <_TimedWord>[];
    var cursor = 0;
    for (final mark in marks) {
      final text = body.substring(cursor, mark.start);
      cursor = mark.end;
      timed.add(
        _TimedWord(
          startMs: int.parse(mark.group(1)!),
          durationMs: int.parse(mark.group(2)!),
          text: text,
        ),
      );
    }
    final parsed = _buildWordLine(startMs, durMs, timed);
    if (parsed != null) out.add(parsed);
  }
  return _finishWordLyric(out);
}

LyricDocument _finishWordLyric(List<LyricLine> out) {
  out.sort((a, b) => a.time.compareTo(b.time));
  return LyricDocument(lines: out, wordLevel: out.isNotEmpty);
}

LyricLine? _buildWordLine(int startMs, int durMs, List<_TimedWord> timed) {
  if (timed.isEmpty) return null;
  final words = <LyricWord>[];
  for (var i = 0; i < timed.length; i++) {
    final cur = timed[i];
    final next = i + 1 < timed.length ? timed[i + 1] : null;
    var endMs = cur.startMs + cur.durationMs;
    // 空格/标点有时时长为 0：拿下一个字起点或行时长兜底。
    if (cur.durationMs <= 0) {
      endMs = (next != null && next.startMs > cur.startMs)
          ? next.startMs
          : (cur.startMs > startMs + durMs ? cur.startMs : startMs + durMs);
    }
    if (endMs < cur.startMs) endMs = cur.startMs;
    words.add(
      LyricWord(time: cur.startMs / 1000, end: endMs / 1000, text: cur.text),
    );
  }
  final text = words.map((word) => word.text).join().trim();
  if (text.isEmpty) return null;
  final lineEndMs = startMs + durMs;
  final lastEnd = words.last.end;
  return LyricLine(
    time: startMs / 1000,
    end: (lineEndMs / 1000) > lastEnd ? lineEndMs / 1000 : lastEnd,
    text: text,
    words: words,
  );
}

/// 解析 LRC。支持一行多个时间标签（`[00:12.00][01:20.50]歌词`）与毫秒补零。
LyricDocument parseLrc(String raw) {
  final out = <LyricLine>[];
  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    final line = rawLine.replaceFirst('\uFEFF', '').trim();
    if (line.isEmpty) continue;

    final matches = _lrcTag.allMatches(line).toList();
    if (matches.isEmpty) continue;
    // 时间标签必须都在行首连续出现，正文从最后一个标签之后开始。
    var cursor = 0;
    final times = <double>[];
    for (final match in matches) {
      if (match.start != cursor) break;
      cursor = match.end;
      final min = int.parse(match.group(1)!);
      final sec = int.parse(match.group(2)!);
      final frac = match.group(3);
      final fracSeconds = frac == null
          ? 0.0
          : int.parse(frac.padRight(3, '0').substring(0, 3)) / 1000;
      times.add(min * 60 + sec + fracSeconds);
    }
    if (times.isEmpty) continue;
    final content = line.substring(cursor).trim();
    if (content.isEmpty) continue;
    for (final time in times) {
      out.add(LyricLine(time: time, end: 0, text: content));
    }
  }
  out.sort((a, b) => a.time.compareTo(b.time));
  // 行级歌词没有行时长：用下一行起点收尾，最后一行留 4 秒。
  for (var i = 0; i < out.length; i++) {
    final next = i + 1 < out.length ? out[i + 1].time : out[i].time + 4;
    final line = out[i];
    out[i] = LyricLine(
      time: line.time,
      end: next > line.time ? next : line.time,
      text: line.text,
    );
  }
  return LyricDocument(lines: out, wordLevel: false);
}

class _TimedWord {
  const _TimedWord({
    required this.startMs,
    required this.durationMs,
    required this.text,
  });

  final int startMs;
  final int durationMs;
  final String text;
}
