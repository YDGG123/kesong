import 'package:flutter/foundation.dart';

/// 一个逐字词块。KRC 的时间精确到毫秒，这里统一用秒。
@immutable
class LyricWord {
  const LyricWord({required this.time, required this.end, required this.text});

  final double time;
  final double end;
  final String text;

  @override
  String toString() => 'LyricWord($time-$end "$text")';
}

/// 一行歌词。KRC 行带 [words]；LRC 行只有整行时间。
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

  /// 是否有词级时间轴（KRC）。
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
  static double wordProgress(LyricWord word, double cursor) {
    final span = word.end - word.time;
    if (span <= 0) return cursor >= word.time ? 1 : 0;
    return ((cursor - word.time) / span).clamp(0, 1).toDouble();
  }
}

final RegExp _krcLine = RegExp(r'^\[(\d+),(\d+)\](.*)$');
final RegExp _krcMark = RegExp(r'<(\d+),(\d+),\d+>');
final RegExp _lrcTag = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
final RegExp _krcHint = RegExp(r'(?:^|\n)\[\d+,\d+\]<');

bool isKrc(String raw) =>
    raw.isNotEmpty && _krcHint.hasMatch(raw.replaceFirst('\uFEFF', ''));

/// 解析歌词原文：自动识别 KRC（逐字）与 LRC（逐行）。
LyricDocument parseLyric(String raw) {
  if (raw.trim().isEmpty) return const LyricDocument.empty();
  final normalized = raw.replaceFirst('\uFEFF', '');
  return isKrc(normalized) ? parseKrc(normalized) : parseLrc(normalized);
}

/// 解析解密后的 KRC 文本。
LyricDocument parseKrc(String raw) {
  final out = <LyricLine>[];
  for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
    final line = rawLine.replaceFirst('\uFEFF', '').trim();
    final matched = _krcLine.firstMatch(line);
    if (matched == null) continue;
    final startMs = int.parse(matched.group(1)!);
    final durMs = int.parse(matched.group(2)!);
    final body = matched.group(3)!;
    if (!body.contains('<')) continue;

    final marks = <_KrcMark>[];
    for (final mark in _krcMark.allMatches(body)) {
      marks.add(
        _KrcMark(
          at: mark.start,
          from: mark.end,
          offsetMs: int.parse(mark.group(1)!),
          durationMs: int.parse(mark.group(2)!),
        ),
      );
    }
    if (marks.isEmpty) continue;

    final words = <LyricWord>[];
    for (var i = 0; i < marks.length; i++) {
      final cur = marks[i];
      final next = i + 1 < marks.length ? marks[i + 1] : null;
      final text = body.substring(cur.from, next?.at ?? body.length);
      var endMs = cur.offsetMs + cur.durationMs;
      // 空格/标点有时时长为 0：拿下一个字起点或行时长兜底。
      if (cur.durationMs <= 0) {
        endMs = (next != null && next.offsetMs > cur.offsetMs)
            ? next.offsetMs
            : (cur.offsetMs > durMs ? cur.offsetMs : durMs);
      }
      words.add(
        LyricWord(
          time: (startMs + cur.offsetMs) / 1000,
          end: (startMs + endMs) / 1000,
          text: text,
        ),
      );
    }

    final text = words.map((word) => word.text).join().trim();
    if (text.isEmpty) continue;
    final lastEnd = words.last.end;
    final lineEndMs = startMs + durMs;
    out.add(
      LyricLine(
        time: startMs / 1000,
        end: (lineEndMs / 1000) > lastEnd ? lineEndMs / 1000 : lastEnd,
        text: text,
        words: words,
      ),
    );
  }
  out.sort((a, b) => a.time.compareTo(b.time));
  return LyricDocument(lines: out, wordLevel: out.isNotEmpty);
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

class _KrcMark {
  const _KrcMark({
    required this.at,
    required this.from,
    required this.offsetMs,
    required this.durationMs,
  });

  final int at;
  final int from;
  final int offsetMs;
  final int durationMs;
}
