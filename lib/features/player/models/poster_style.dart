import 'lyric.dart';

/// 歌词海报的三种风格与纯函数工具。
enum PosterStyle {
  cream(label: '奶油手账', description: '暖奶油底 · 拍立得手账'),
  midnight(label: '夜色黑胶', description: '午夜青提 · 琉璃黑胶'),
  coverTint(label: '封面氛围', description: '跟随封面主色渐变');

  const PosterStyle({required this.label, required this.description});

  final String label;
  final String description;

  String get semanticLabel => '海报风格：$label';
}

/// 没有歌词时海报的兜底句，不让海报留一块空白。
const String kPosterFallbackLyric = '把喜欢的歌，留在这一刻';

/// 海报主歌词字号（按 360 逻辑宽度设计稿计算，渲染时再乘缩放比例）。
double posterLyricFontSize(String text) {
  final length = text.trim().runes.length;
  if (length <= 12) return 29;
  if (length <= 20) return 25;
  if (length <= 32) return 21;
  if (length <= 48) return 18;
  return 15.5;
}

/// 海报歌词的视觉断行：按行数尽量等分，避免长句最后一行只剩一两个字。
String posterBalancedLyric(String text) {
  final trimmed = text.trim();
  final runes = trimmed.runes.toList();
  if (runes.isEmpty) return trimmed;
  final cjk = runes.where((r) => r >= 0x4E00 && r <= 0x9FFF).length;
  if (cjk * 2 < runes.length) return trimmed;
  final perLine = (300 / posterLyricFontSize(trimmed)).floor();
  if (runes.length <= perLine) return trimmed;

  final words = trimmed
      .split(RegExp(r'\s+'))
      .where((word) => word.isNotEmpty)
      .toList(growable: false);
  final chunks = <_PosterChunk>[];
  for (var w = 0; w < words.length; w++) {
    final wordRunes = words[w].runes.toList();
    final length = wordRunes.length;
    if (length <= perLine) {
      chunks.add(_PosterChunk(wordRunes, w));
      continue;
    }
    final parts = (length / perLine).ceil();
    final base = length ~/ parts;
    final extra = length % parts;
    var cursor = 0;
    for (var part = 0; part < parts; part++) {
      final take = base + (part < extra ? 1 : 0);
      chunks.add(_PosterChunk(wordRunes.sublist(cursor, cursor + take), w));
      cursor += take;
    }
  }
  final count = chunks.length;
  if (count <= 1) return trimmed;

  // dp[lines][end]：用 lines 行放下前 end 个词块的最小平方和代价（行越均匀越小）。
  const infeasible = 1 << 40;
  final dp = List<List<int>>.generate(
    count + 1,
    (_) => List<int>.filled(count + 1, infeasible),
  );
  final split = List<List<int>>.generate(
    count + 1,
    (_) => List<int>.filled(count + 1, -1),
  );
  dp[0][0] = 0;
  for (var lines = 1; lines <= count; lines++) {
    for (var end = 1; end <= count; end++) {
      var lineLength = 0;
      for (var start = end - 1; start >= 0; start--) {
        lineLength += chunks[start].runes.length;
        if (start < end - 1 && chunks[start].word != chunks[start + 1].word) {
          lineLength += 1;
        }
        if (lineLength > perLine) break;
        final previous = dp[lines - 1][start];
        if (previous >= infeasible) continue;
        final cost = previous + lineLength * lineLength;
        if (cost < dp[lines][end]) {
          dp[lines][end] = cost;
          split[lines][end] = start;
        }
      }
    }
  }
  var lineCount = 1;
  while (lineCount <= count && dp[lineCount][count] >= infeasible) {
    lineCount++;
  }
  if (lineCount > count) return trimmed;
  final lines = <String>[];
  var end = count;
  for (var left = lineCount; left > 0; left--) {
    final start = split[left][end];
    if (start < 0) return trimmed;
    final buffer = StringBuffer();
    for (var i = start; i < end; i++) {
      if (i > start && chunks[i].word != chunks[i - 1].word) buffer.write(' ');
      buffer.write(String.fromCharCodes(chunks[i].runes));
    }
    lines.add(buffer.toString());
    end = start;
  }
  return lines.reversed.join('\n');
}

class _PosterChunk {
  const _PosterChunk(this.runes, this.word);

  final List<int> runes;
  final int word;
}

/// 把选句下标收进合法范围；没有歌词时返回 0。
int posterLyricIndex(int requested, int count) {
  if (count <= 0) return 0;
  if (requested < 0) return 0;
  if (requested >= count) return count - 1;
  return requested;
}

/// 生成相册/分享用的文件名：去掉系统非法字符并限制长度。
String posterFileName(String title, {DateTime? now}) {
  final time = now ?? DateTime.now();
  String two(int value) => value.toString().padLeft(2, '0');
  final stamp =
      '${time.year}${two(time.month)}${two(time.day)}_'
      '${two(time.hour)}${two(time.minute)}${two(time.second)}';
  var safe = title
      .replaceAll(RegExp(r'[\\/:*?"<>|？／＼：＊＂＜＞｜\x00-\x1F]'), '')
      .replaceAll(RegExp(r'\s+'), '_')
      .replaceAll(RegExp(r'^[._]+|[._]+$'), '');
  final runes = safe.runes.toList();
  if (runes.length > 24) {
    safe = String.fromCharCodes(runes.take(24));
  }
  if (safe.isEmpty) safe = '歌词海报';
  return '可颂音乐_${safe}_$stamp.png';
}

final RegExp _kCreditPrefix = RegExp(
  r'^\s*(作词|填词|词|作曲|曲|编曲|编曲人|制作人|制作|监制|混音|母带|后期|录音|和声|吉他|贝斯|贝司|鼓|键盘|弦乐|出品|发行|演唱|原唱|策划|统筹|企划|推广|OP|SP|Lyricist|Composer|Arranger|Producer|Mixed|Mastered|Written by)\s*[:：]',
  caseSensitive: false,
);

/// 判断一行是不是歌曲标题/词曲编曲等制作信息，海报选句时默认跳过。
bool isPosterCreditLine(String text, {String? title, String? artist}) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return true;
  if (_kCreditPrefix.hasMatch(trimmed)) return true;
  final t = title?.trim() ?? '';
  final a = artist?.trim() ?? '';
  if (t.isNotEmpty &&
      a.isNotEmpty &&
      trimmed.contains(t) &&
      trimmed.contains(a) &&
      trimmed.runes.length <= 48 &&
      (trimmed.contains(' - ') ||
          trimmed.contains('–') ||
          trimmed.contains('—'))) {
    return true;
  }
  return false;
}

/// 过滤掉标题与制作名单行，只留真正可做海报的歌词句；过滤为空时回退原歌词。
List<LyricLine> posterLyricLines(
  LyricDocument lyric, {
  String? title,
  String? artist,
}) {
  final kept = lyric.lines
      .where(
        (line) => !isPosterCreditLine(line.text, title: title, artist: artist),
      )
      .toList(growable: false);
  return kept.isEmpty ? lyric.lines : kept;
}

/// 把原歌词里的当前句下标映射到过滤后的选句下标：跳过制作信息，顺延到下一句真歌词。
int posterMappedInitialIndex(
  List<LyricLine> all,
  List<LyricLine> filtered,
  int requested,
) {
  if (all.isEmpty || filtered.isEmpty) return 0;
  final safe = requested < 0
      ? 0
      : (requested >= all.length ? all.length - 1 : requested);
  final targetTime = all[safe].time;
  for (var i = 0; i < filtered.length; i++) {
    if (filtered[i].time >= targetTime - 0.001) return i;
  }
  return filtered.length - 1;
}
