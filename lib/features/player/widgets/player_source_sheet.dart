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
      final trimmedNote = resolveNote?.trim();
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
        if (trimmedNote != null && trimmedNote.isNotEmpty)
          ('取流过程', trimmedNote),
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
