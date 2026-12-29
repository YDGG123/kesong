import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../models/quality_preference.dart';
import '../models/track.dart';
import 'player_sheets.dart';

/// 把解析器名称压成顶部副标题可用的短名：
/// - 去掉 `·` 后的平台后缀（如 `拾光音源·QQ音乐解析` → `拾光音源`）
/// - 去掉结尾多余的“解析”
String compactResolverName(String? name) {
  var text = (name ?? '').trim();
  if (text.isEmpty || text == '离线缓存') return '';
  final splitAt = text.indexOf('·');
  if (splitAt > 0) text = text.substring(0, splitAt).trim();
  text = text.replaceFirst(RegExp(r'(音乐)?解析$'), '').trim();
  return text;
}

/// 把取流过程整理成用户好读的形式：每个解析器/线路只保留一行摘要，
/// 丢掉脚本（如拾光音源）自带的「音质 × 后端」逐条失败明细，
/// 并折叠「酷狗官方：酷狗官方：」这类重复前缀。完整原文仍留在诊断日志里。
String formatResolveTraceForDisplay(String? raw) {
  final text = (raw ?? '').replaceAll('\r\n', '\n').trim();
  if (text.isEmpty) return '';

  final candidates = text
      .split(RegExp(r' · |\r?\n'))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !_isTraceDetailLine(line))
      .toList(growable: false);

  final lines = <String>[];
  for (final candidate in candidates) {
    final line = _cleanTraceSummaryLine(candidate);
    if (line.isEmpty || lines.contains(line)) continue;
    lines.add(line);
  }
  return lines.join('\n');
}

final RegExp _traceQualityDetail = RegExp(
  r'^(flac|ape|wav|mp3|ogg|opus|m4a|aac|alac|standard|high|lossless|\d{2,3}\s*k(?:bps)?)[\s:：·-]',
  caseSensitive: false,
);

bool _isTraceDetailLine(String line) => _traceQualityDetail.hasMatch(line);

final RegExp _repeatedColonPrefix = RegExp(r'^([^：:]{1,16})[：:]\1[：:]');

final RegExp _repeatedResolverPrefix = RegExp(r'^([^：:]{1,12})解析[：:]\1');

String _cleanTraceSummaryLine(String line) {
  var text = line.trim();
  for (var i = 0; i < 3; i++) {
    final next = text.replaceFirstMapped(
      _repeatedColonPrefix,
      (match) => '${match.group(1)}：',
    );
    if (next == text) break;
    text = next;
  }
  // 「vkeys解析： ：HTTP 500」这类连续冒号只保留一个，冒号后的多余空白一并收掉。
  text = text.replaceAll(RegExp(r'[：:][\s　]*[：:]+[\s　]*'), '：');
  final resolverMatch = _repeatedResolverPrefix.firstMatch(text);
  if (resolverMatch != null) {
    text = text.replaceRange(
      0,
      resolverMatch.end,
      '${resolverMatch.group(1)}解析：',
    );
  }
  // 脚本多后端汇总失败时，只保留结论，不展示耗时与已尝试音质列表。
  if (text.contains('所有后端均失败')) {
    final index = text.indexOf('所有后端均失败');
    final prefix = text.substring(0, index);
    final rest = text.substring(index + '所有后端均失败'.length);
    if (rest.startsWith('（') || rest.startsWith('(')) {
      text = '$prefix所有后端均失败';
    }
  }
  return _compactTraceQualityDetails(text);
}

final RegExp _traceSummaryPrefix = RegExp(r'^([^：:]{1,48})[：:]\s*(.+)$');
final RegExp _traceQualitySegment = RegExp(
  r'^音质\s*([^\s：:]+)\s*(?:[：:]\s*)?(.+)$',
);

/// 宿主把洛雪脚本各音质档失败汇总成「音质 320k …；音质 flac …；音质 128k …」，
/// 展示层按失败原因归类压成一行摘要（如「音质 320k/flac/128k 不可播（HTTP 404）」），
/// 完整明细仍保留在诊断日志里。
String _compactTraceQualityDetails(String line) {
  final prefixMatch = _traceSummaryPrefix.firstMatch(line);
  if (prefixMatch == null) return line;
  final prefix = prefixMatch.group(1)!;
  final body = prefixMatch.group(2)!.trim();
  if (!body.startsWith('音质')) return line;
  final rawParts = body
      .split(RegExp(r'[；;]'))
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty)
      .toList(growable: false);
  if (rawParts.length < 2) return line;
  final grouped = <String, List<String>>{};
  for (final part in rawParts) {
    final match = _traceQualitySegment.firstMatch(part);
    if (match == null) return line;
    final quality = match.group(1)!;
    var reason = match.group(2)!.trim();
    if (reason.startsWith('链接探测')) {
      reason = reason.substring('链接探测'.length).trim();
    }
    final qualities = grouped.putIfAbsent(reason, () => <String>[]);
    if (!qualities.contains(quality)) qualities.add(quality);
  }
  if (grouped.isEmpty) return line;
  final summary = grouped.entries
      .map((entry) => '${entry.value.join('/')} ${entry.key}')
      .join('；');
  return grouped.length == 1 ? '$prefix：音质 $summary' : '$prefix：音质 $summary';
}

/// 点击播放页顶部音源信息后展示的完整取流详情。
Future<void> showPlayerSourceSheet(
  BuildContext context, {
  required Track track,
  required MusicSource actualSource,
  required String? resolverName,
  required String qualityLabel,
  required int? bitrate,
  required AudioQualityPreference? preference,
  required bool loading,
  required bool buffering,
  String? resolveNote,
}) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) {
      final colors = KesongColors.of(sheetContext);
      final theme = Theme.of(sheetContext);
      final quality = qualityLabel.isEmpty ? '未知' : qualityLabel;
      final bitrateText = bitrate != null && bitrate > 0
          ? '${(bitrate / 1000).round()} kbps'
          : '未知';
      final resolverText = resolverName == null || resolverName.isEmpty
          ? '官方直连'
          : resolverName;
      final degrade = preference?.degradeHint(bitrate);
      final displayNote = formatResolveTraceForDisplay(resolveNote);
      final rows = <(String, String)>[
        ('原曲平台', track.source.label),
        ('实际线路', actualSource.label),
        ('解析器', resolverText),
        ('音质偏好', preference?.label ?? '未设置'),
        ('实际音质', quality),
        ('码率', bitrateText),
        if (loading)
          ('状态', '正在取流')
        else if (buffering)
          ('状态', '缓冲中')
        else if (degrade != null && preference != null)
          ('音质说明', '偏好${preference.label}，实际$quality（$degrade），已自动降级'),
        if (displayNote.isNotEmpty) ('取流过程', displayNote),
      ];
      return Padding(
        padding: EdgeInsets.fromLTRB(
          KesongSpace.xl,
          KesongSpace.sm,
          KesongSpace.xl,
          KesongSpace.xl + MediaQuery.paddingOf(sheetContext).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Center(
              child: Container(
                width: 38,
                height: 4.5,
                decoration: BoxDecoration(
                  color: colors.line,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
              ),
            ),
            const SizedBox(height: KesongSpace.md),
            Text(
              '播放音源',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: KesongSpace.xs),
            for (final (label, value) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    SizedBox(
                      width: 76,
                      child: Text(
                        label,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ),
                    Expanded(
                      child: Text(
                        value,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}
