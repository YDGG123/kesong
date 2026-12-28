import 'lyric.dart';

/// 歌词海报的三种风格与纯函数工具。
///
/// 风格只描述气质（颜色由海报组件按风格与封面色板计算），
/// 方便单测覆盖字号、文件名与选句边界。
enum PosterStyle {
  cream(label: '奶油手账', description: '暖奶油底 · 手账拼贴感'),
  midnight(label: '夜色黑胶', description: '暖黑底 · 黑胶唱片'),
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
///
/// 只对以中文为主的歌词做处理，英文/数字句子保留系统自然断词。
String posterBalancedLyric(String text) {
  final trimmed = text.trim();
  final runes = trimmed.runes.toList();
  if (runes.isEmpty) return trimmed;
  final cjk = runes.where((r) => r >= 0x4E00 && r <= 0x9FFF).length;
  if (cjk * 2 < runes.length) return trimmed;
  final perLine = (300 / posterLyricFontSize(trimmed)).floor();
  if (runes.length <= perLine) return trimmed;
  final lineCount = (runes.length / perLine).ceil();
  final base = runes.length ~/ lineCount;
  final extra = runes.length % lineCount;
  final out = StringBuffer();
  var cursor = 0;
  for (var line = 0; line < lineCount; line++) {
    final take = base + (line < extra ? 1 : 0);
    if (line > 0) out.write('\n');
    out.write(String.fromCharCodes(runes.skip(cursor).take(take)));
    cursor += take;
  }
  return out.toString();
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
  return '可颂_${safe}_$stamp.png';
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
