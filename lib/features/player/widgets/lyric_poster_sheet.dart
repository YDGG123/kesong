import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/state/app_settings.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../../../core/widgets/kesong_icon_button.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../data/poster_share.dart';
import '../models/lyric.dart';
import '../models/poster_style.dart';
import '../models/track.dart';
import 'cover_palette.dart';
import 'lyric_poster.dart';
import 'player_sheets.dart';

/// 打开歌词海报面板：预览三种风格、切换歌词句、保存到相册或系统分享。
Future<void> showLyricPosterSheet(
  BuildContext context, {
  required Track track,
  required LyricDocument lyric,
  required int initialIndex,
  CoverPalette? palette,
  String? localCoverPath,
}) {
  final lines = posterLyricLines(
    lyric,
    title: track.title,
    artist: track.artist,
  );
  final safeIndex = posterMappedInitialIndex(lyric.lines, lines, initialIndex);
  return showKesongSheet<void>(
    context: context,
    landscapeRightDrawer: false,
    builder: (sheetContext) => _LyricPosterSheet(
      track: track,
      lines: lines,
      initialIndex: safeIndex,
      palette: palette,
      localCoverPath: localCoverPath,
    ),
  );
}

class _LyricPosterSheet extends ConsumerStatefulWidget {
  const _LyricPosterSheet({
    required this.track,
    required this.lines,
    required this.initialIndex,
    required this.palette,
    required this.localCoverPath,
  });

  final Track track;
  final List<LyricLine> lines;
  final int initialIndex;
  final CoverPalette? palette;
  final String? localCoverPath;

  @override
  ConsumerState<_LyricPosterSheet> createState() => _LyricPosterSheetState();
}

class _LyricPosterSheetState extends ConsumerState<_LyricPosterSheet> {
  final GlobalKey _boundaryKey = GlobalKey();
  late final String _fileName = posterFileName(widget.track.title);
  PosterStyle _style = PosterStyle.cream;
  late int _lineIndex;
  bool _saving = false;
  bool _sharing = false;
  String? _notice;
  bool _noticeIsError = false;

  List<LyricLine> get _lines => widget.lines;

  bool get _busy => _saving || _sharing;

  @override
  void initState() {
    super.initState();
    _lineIndex = posterLyricIndex(widget.initialIndex, _lines.length);
  }

  String get _lyricText {
    if (_lines.isEmpty) return kPosterFallbackLyric;
    final index = posterLyricIndex(_lineIndex, _lines.length);
    return _lines[index].text;
  }

  /// 手机横屏海报弹层：左侧海报按高度自适应，右侧风格与换行控件可滚动，
  /// 底部保留保存/分享按钮；避免竖屏长列在矮高度下溢出。
  Widget _buildLandscapeLayout(
    ThemeData theme,
    KesongColors colors,
    bool canStep,
  ) {
    final lineCount = _lines.length;
    return FractionallySizedBox(
      key: const Key('lyric-poster-sheet-landscape'),
      heightFactor: 1.0,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          KesongSpace.lg,
          KesongSpace.xs,
          KesongSpace.lg,
          KesongSpace.sm,
        ),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '歌词海报 · 选一句歌词，做成此刻的纪念',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (_notice != null)
                  Flexible(
                    child: Text(
                      _notice!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: _noticeIsError
                            ? colors.danger
                            : colors.accentInk,
                      ),
                    ),
                  ),
                KesongIconButton(
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  size: 36,
                  onTap: _busy ? null : () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Expanded(
              child: Row(
                children: <Widget>[
                  Expanded(
                    flex: 5,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final byHeight = constraints.maxHeight * 3 / 4;
                        final previewWidth = math
                            .min(constraints.maxWidth - 16, byHeight)
                            .clamp(24.0, 286.0)
                            .toDouble();
                        return Center(
                          child: Container(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              boxShadow: <BoxShadow>[
                                BoxShadow(
                                  color: colors.shadowCard,
                                  blurRadius: 24,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Semantics(
                              container: true,
                              image: true,
                              label: '歌词海报预览：${_style.label}',
                              excludeSemantics: true,
                              child: RepaintBoundary(
                                key: _boundaryKey,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: SizedBox(
                                    width: previewWidth,
                                    child: LyricPoster(
                                      style: _style,
                                      track: widget.track,
                                      lyric: _lyricText,
                                      palette: widget.palette,
                                      localCoverPath: widget.localCoverPath,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: KesongSpace.md),
                  Expanded(
                    flex: 5,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            '海报风格',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.inkSoft,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: KesongSpace.xs,
                            runSpacing: KesongSpace.xs,
                            children: <Widget>[
                              for (final style in PosterStyle.values)
                                SizedBox(
                                  width: 108,
                                  child: _StyleCard(
                                    style: style,
                                    palette: widget.palette,
                                    selected: _style == style,
                                    onTap: () => _selectStyle(style),
                                  ),
                                ),
                            ],
                          ),
                          if (canStep) ...<Widget>[
                            const SizedBox(height: 8),
                            _LinePicker(
                              index: posterLyricIndex(_lineIndex, lineCount),
                              count: lineCount,
                              line: _lyricText,
                              onPrevious: _lineIndex > 0
                                  ? () => _stepLine(-1)
                                  : null,
                              onNext: _lineIndex < lineCount - 1
                                  ? () => _stepLine(1)
                                  : null,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: KesongSpace.xs),
            Row(
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: KesongPrimaryButton(
                    label: _saving ? '保存中…' : '保存到相册',
                    icon: _saving
                        ? Icons.hourglass_top_rounded
                        : Icons.download_rounded,
                    onTap: _busy ? null : () => _run(share: false),
                  ),
                ),
                const SizedBox(width: KesongSpace.xs),
                Expanded(
                  flex: 2,
                  child: KesongGhostButton(
                    label: _sharing ? '准备中…' : '分享',
                    icon: Icons.ios_share_rounded,
                    expand: true,
                    onTap: _busy ? null : () => _run(share: true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _selectStyle(PosterStyle style) {
    if (_style == style) return;
    setState(() {
      _style = style;
      _notice = null;
    });
  }

  void _stepLine(int delta) {
    if (_lines.isEmpty) return;
    final next = posterLyricIndex(_lineIndex + delta, _lines.length);
    if (next == _lineIndex) return;
    setState(() {
      _lineIndex = next;
      _notice = null;
    });
  }

  Future<void> _run({required bool share}) async {
    if (_busy) return;
    setState(() {
      _notice = null;
      if (share) {
        _sharing = true;
      } else {
        _saving = true;
      }
    });
    try {
      final bytes = await ref.read(posterExporterProvider)(_boundaryKey);
      if (!mounted) return;
      final service = ref.read(posterShareServiceProvider);
      if (share) {
        await service.shareImage(bytes, name: _fileName);
      } else {
        await service.saveImage(bytes, name: _fileName);
        if (ref.read(appSettingsProvider).hapticsEnabled) {
          KesongHaptics.success();
        }
      }
      if (!mounted) return;
      setState(() {
        _notice = share ? '已打开分享面板' : '海报已保存到相册';
        _noticeIsError = false;
      });
    } on PosterExportException catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = error.message;
        _noticeIsError = true;
      });
    } on PosterShareException catch (error) {
      if (!mounted) return;
      setState(() {
        _notice = share ? '分享失败：${error.message}' : '保存失败：${error.message}';
        _noticeIsError = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _notice = share ? '分享失败，请稍后再试' : '保存失败，请稍后再试';
        _noticeIsError = true;
      });
    } finally {
      if (mounted) {
        setState(() {
          _saving = false;
          _sharing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final lineCount = _lines.length;
    final canStep = lineCount > 1;

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscapeLayout(theme, colors, canStep);
    }
    return FractionallySizedBox(
      heightFactor: 0.9,
      child: Padding(
        key: const Key('lyric-poster-sheet'),
        padding: const EdgeInsets.only(bottom: KesongSpace.xs),
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongSpace.xl,
                KesongSpace.sm,
                KesongSpace.md,
                KesongSpace.xs,
              ),
              child: Column(
                children: <Widget>[
                  Container(
                    width: 38,
                    height: 4.5,
                    decoration: BoxDecoration(
                      color: colors.line,
                      borderRadius: BorderRadius.circular(KesongRadius.pill),
                    ),
                  ),
                  const SizedBox(height: KesongSpace.sm),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text('歌词海报', style: theme.textTheme.titleLarge),
                            const SizedBox(height: 2),
                            Text(
                              '选一句歌词，做成此刻的纪念',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      KesongIconButton(
                        icon: Icons.close_rounded,
                        tooltip: '关闭',
                        onTap: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  2,
                  KesongGutter.page,
                  8,
                ),
                child: Column(
                  children: <Widget>[
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final byHeight = constraints.maxHeight * 3 / 4;
                          final previewWidth = math
                              .min(
                                math.min(constraints.maxWidth - 20, 286.0),
                                byHeight,
                              )
                              .clamp(120.0, 286.0)
                              .toDouble();
                          return Center(
                            child: Container(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(26),
                                boxShadow: <BoxShadow>[
                                  BoxShadow(
                                    color: colors.shadowCard,
                                    blurRadius: 30,
                                    offset: const Offset(0, 16),
                                  ),
                                ],
                              ),
                              child: Semantics(
                                container: true,
                                image: true,
                                label: '歌词海报预览：${_style.label}',
                                excludeSemantics: true,
                                child: RepaintBoundary(
                                  key: _boundaryKey,
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(24),
                                    child: SizedBox(
                                      width: previewWidth,
                                      child: LyricPoster(
                                        style: _style,
                                        track: widget.track,
                                        lyric: _lyricText,
                                        palette: widget.palette,
                                        localCoverPath: widget.localCoverPath,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '海报风格',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.inkSoft,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: <Widget>[
                        for (var i = 0; i < PosterStyle.values.length; i++) ...[
                          if (i > 0) const SizedBox(width: KesongSpace.xs),
                          Expanded(
                            child: _StyleCard(
                              style: PosterStyle.values[i],
                              palette: widget.palette,
                              selected: _style == PosterStyle.values[i],
                              onTap: () => _selectStyle(PosterStyle.values[i]),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (canStep) ...<Widget>[
                      const SizedBox(height: 8),
                      _LinePicker(
                        index: posterLyricIndex(_lineIndex, lineCount),
                        count: lineCount,
                        line: _lyricText,
                        onPrevious: _lineIndex > 0 ? () => _stepLine(-1) : null,
                        onNext: _lineIndex < lineCount - 1
                            ? () => _stepLine(1)
                            : null,
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongGutter.page,
                2,
                KesongGutter.page,
                2,
              ),
              child: Column(
                children: <Widget>[
                  SizedBox(
                    height: 20,
                    child: Center(
                      child: AnimatedSwitcher(
                        duration: KesongMotion.fast,
                        child: _notice == null
                            ? Row(
                                key: const ValueKey<String>('poster-hint'),
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    Icons.image_rounded,
                                    size: 13,
                                    color: colors.muted,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '导出高清 PNG · 1080 × 1440',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.muted,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              )
                            : Row(
                                key: ValueKey<String>(
                                  'poster-notice-$_noticeIsError-$_notice',
                                ),
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(
                                    _noticeIsError
                                        ? Icons.error_outline_rounded
                                        : Icons.check_circle_rounded,
                                    size: 14,
                                    color: _noticeIsError
                                        ? colors.danger
                                        : colors.accentInk,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      _notice!,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: _noticeIsError
                                                ? colors.danger
                                                : colors.accentInk,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                                ],
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: <Widget>[
                      Expanded(
                        flex: 3,
                        child: KesongPrimaryButton(
                          label: _saving ? '保存中…' : '保存到相册',
                          icon: _saving
                              ? Icons.hourglass_top_rounded
                              : Icons.download_rounded,
                          onTap: _busy ? null : () => _run(share: false),
                        ),
                      ),
                      const SizedBox(width: KesongSpace.xs),
                      Expanded(
                        flex: 2,
                        child: KesongGhostButton(
                          label: _sharing ? '准备中…' : '分享',
                          icon: Icons.ios_share_rounded,
                          expand: true,
                          onTap: _busy ? null : () => _run(share: true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({
    required this.style,
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final PosterStyle style;
  final CoverPalette? palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final swatch = posterSwatchFor(style, palette);
    final shortDesc = style.description.split(' · ').first;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: selected ? '${style.semanticLabel}，已选中' : style.semanticLabel,
      excludeSemantics: true,
      child: KesongPressable(
        onTap: onTap,
        scale: 0.95,
        child: AnimatedContainer(
          duration: KesongMotion.normal,
          curve: KesongMotion.emphasized,
          height: 66,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[swatch.start, swatch.end],
            ),
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(
              color: selected ? colors.accentInk : colors.line,
              width: selected ? 2 : 1,
            ),
            boxShadow: selected
                ? <BoxShadow>[
                    BoxShadow(
                      color: colors.accent.withValues(alpha: 0.24),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ]
                : null,
          ),
          child: Stack(
            children: <Widget>[
              Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Text(
                      style.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: swatch.ink,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      shortDesc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: swatch.ink.withValues(alpha: 0.68),
                        fontSize: 9.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (selected)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    width: 17,
                    height: 17,
                    decoration: BoxDecoration(
                      color: colors.accentInk,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: swatch.start.withValues(alpha: 0.9),
                        width: 1.2,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.check_rounded,
                      size: 11,
                      color: colors.onAccent,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LinePicker extends StatelessWidget {
  const _LinePicker({
    required this.index,
    required this.count,
    required this.line,
    required this.onPrevious,
    required this.onNext,
  });

  final int index;
  final int count;
  final String line;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      decoration: BoxDecoration(
        color: colors.surfaceSoft,
        borderRadius: BorderRadius.circular(KesongRadius.lg),
        border: Border.all(color: colors.lineSoft),
      ),
      child: Row(
        children: <Widget>[
          _StepButton(
            icon: Icons.chevron_left_rounded,
            semanticLabel: '上一句歌词',
            onTap: onPrevious,
          ),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '第 ${index + 1} / $count 句',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                    fontSize: 10,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  line,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.ink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          _StepButton(
            icon: Icons.chevron_right_rounded,
            semanticLabel: '下一句歌词',
            onTap: onNext,
          ),
        ],
      ),
    );
  }
}

class _StepButton extends StatelessWidget {
  const _StepButton({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final enabled = onTap != null;
    return KesongPressable(
      onTap: onTap,
      scale: 0.9,
      semanticLabel: semanticLabel,
      child: SizedBox(
        width: KesongTouch.minTarget,
        height: KesongTouch.minTarget,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: enabled ? colors.surface : colors.surfaceAt(0.42),
            shape: BoxShape.circle,
            border: Border.all(color: colors.lineSoft),
          ),
          child: Icon(
            icon,
            size: 23,
            color: enabled
                ? colors.inkSoft
                : colors.muted.withValues(alpha: 0.36),
          ),
        ),
      ),
    );
  }
}
