import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../engine/playback_clock.dart';
import '../models/lyric.dart';

/// 自绘逐字歌词舞台（CustomPainter）。
///
/// 设计要点：
/// - 不依赖任何 WebView / 文本渐变裁切，逐字高亮用「底色 + 裁切后的高亮字」两遍绘制，
///   在 iOS 16.4 等老系统上也不会出现当前字不可见。
/// - 帧时钟由播放页统一驱动（[PlaybackClock]），只在播放时按帧重绘，暂停后不空转。
/// - 当前句带轻微放大，自动居中滚动；歌词按整个舞台宽度居中。
/// - 交互：上下拖拽进入预览（不直接跳转），松手后选中行旁出现箭头，点箭头才跳转；
///   没有拖动过时轻点歌词返回封面（[onShowCover]）。
class LyricStage extends StatefulWidget {
  const LyricStage({
    super.key,
    required this.lyric,
    required this.clock,
    required this.offset,
    required this.onSeek,
    required this.onShowCover,
    this.reduceMotion = false,
    this.fontScale = 1.0,
  });

  final LyricDocument lyric;
  final PlaybackClock clock;
  final double offset;
  final ValueChanged<double> onSeek;

  /// 未滑动（非预览态）时轻点歌词：返回封面页。
  final VoidCallback onShowCover;
  final bool reduceMotion;

  /// 用户在设置里选择的歌词字号倍率（叠加系统字体缩放）。
  final double fontScale;

  @override
  State<LyricStage> createState() => _LyricStageState();
}

class _LyricStageState extends State<LyricStage> {
  final Stopwatch _stopwatch = Stopwatch()..start();
  final ValueNotifier<double> _scroll = ValueNotifier<double>(0);
  final ValueNotifier<int> _active = ValueNotifier<int>(-1);

  /// 预览选中行（-1 表示不在预览态）。拖动时跟随手指，松手后保留，直到点箭头跳转或轻点取消。
  final ValueNotifier<int> _previewIndex = ValueNotifier<int>(-1);

  _LyricLayout? _layout;
  Object? _layoutDoc;
  double _layoutWidth = 0;
  double _layoutHeight = 0;
  TextStyle? _layoutStyle;
  bool _layoutWordLevel = false;
  bool _layoutDark = false;
  double _layoutScale = 1;
  double _layoutFontScale = 1;

  bool _dragging = false;
  bool _pendingJump = true;
  int _lastMicros = 0;

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_onClock);
  }

  @override
  void didUpdateWidget(covariant LyricStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clock != widget.clock) {
      oldWidget.clock.removeListener(_onClock);
      widget.clock.addListener(_onClock);
    }
    if (oldWidget.lyric != widget.lyric) {
      _pendingJump = true;
      _previewIndex.value = -1;
      _dragging = false;
    } else if (oldWidget.offset != widget.offset) {
      _lastMicros = _stopwatch.elapsedMicroseconds;
      _onClock();
    }
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onClock);
    _scroll.dispose();
    _active.dispose();
    _previewIndex.dispose();
    super.dispose();
  }

  void _onClock() {
    final layout = _layout;
    if (layout == null || layout.lines.isEmpty) return;
    final active = widget.lyric.activeIndexAt(
      widget.clock.position,
      offset: widget.offset,
    );
    if (active != _active.value) {
      _active.value = active;
    }
    // 拖动或预览态不自动跟随，等用户点箭头跳转或轻点取消。
    if (_dragging || _previewIndex.value >= 0) return;
    final target = layout.targetFor(active);
    final now = _stopwatch.elapsedMicroseconds;
    final dt = ((now - _lastMicros).clamp(0, 120000)) / 1000000.0;
    _lastMicros = now;
    if (widget.reduceMotion || !widget.clock.playing && dt <= 0) {
      _scroll.value = target;
      return;
    }
    final current = _scroll.value;
    final distance = target - current;
    if (distance.abs() < 0.12) {
      if (current != target) _scroll.value = target;
      return;
    }
    // 指数缓动，既不生硬也不拖泥带水；切句时约 250ms 内到位。
    final factor = dt > 0 ? 1 - math.exp(-dt * 10.5) : 0.2;
    final next = current + distance * factor.clamp(0.12, 0.45);
    _scroll.value = (target - next).abs() < 0.12 ? target : next;
  }

  _LyricLayout _ensureLayout(
    BuildContext context, {
    required double width,
    required double height,
  }) {
    final media = MediaQuery.of(context);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final scaler = media.textScaler;
    final fontScale = widget.fontScale.clamp(0.75, 1.5).toDouble();
    final style = theme.textTheme.titleMedium!.copyWith(
      fontSize: 18 * fontScale,
      height: 1.36,
      fontWeight: FontWeight.w600,
      letterSpacing: 0.1,
    );
    final dark = theme.brightness == Brightness.dark;
    final cached = _layout;
    if (cached != null &&
        identical(_layoutDoc, widget.lyric) &&
        (_layoutWidth - width).abs() < 0.5 &&
        (_layoutHeight - height).abs() < 0.5 &&
        _layoutStyle == style &&
        _layoutWordLevel == widget.lyric.wordLevel &&
        _layoutDark == dark &&
        (_layoutFontScale - fontScale).abs() < 0.001 &&
        (_layoutScale - scaler.scale(1)).abs() < 0.01) {
      return cached;
    }
    final layout = _LyricLayout.build(
      lyric: widget.lyric,
      width: width,
      height: height,
      style: style,
      normalColor: colors.muted.withValues(alpha: 0.82),
      accentColor: colors.accentInk,
      textScaler: scaler,
      fontScale: fontScale,
    );
    _layout = layout;
    _layoutDoc = widget.lyric;
    _layoutWidth = width;
    _layoutHeight = height;
    _layoutStyle = style;
    _layoutWordLevel = widget.lyric.wordLevel;
    _layoutDark = dark;
    _layoutScale = scaler.scale(1);
    _layoutFontScale = fontScale;
    return layout;
  }

  int _nearestLine(double contentY) {
    final layout = _layout;
    if (layout == null || layout.lines.isEmpty) return -1;
    var bestIndex = -1;
    var bestDistance = double.infinity;
    for (final line in layout.lines) {
      final center = line.top + line.height / 2;
      final distance = (center - contentY).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        bestIndex = line.index;
      }
    }
    return bestIndex;
  }

  /// 没有滑动时轻点歌词：返回封面；预览态下轻点空白：取消预览回到自动跟随。
  void _handleTap() {
    if (_previewIndex.value >= 0) {
      _exitPreview();
      return;
    }
    widget.onShowCover();
  }

  /// 退出预览态，回到当前句自动居中跟随。
  void _exitPreview() {
    _previewIndex.value = -1;
    _dragging = false;
    _pendingJump = true;
    _lastMicros = _stopwatch.elapsedMicroseconds;
    setState(() {});
  }

  /// 点箭头：跳到预览选中的那一句，并恢复跟随。
  void _handleJump() {
    final layout = _layout;
    final index = _previewIndex.value;
    if (layout == null || index < 0 || index >= layout.lines.length) return;
    final time = layout.lines[index].time;
    _previewIndex.value = -1;
    _dragging = false;
    _pendingJump = true;
    _lastMicros = _stopwatch.elapsedMicroseconds;
    setState(() {});
    widget.onSeek(time);
  }

  void _handleDragStart(DragStartDetails details) {
    final layout = _layout;
    if (layout == null || layout.lines.isEmpty) return;
    setState(() {
      _dragging = true;
    });
    final current = _active.value >= 0
        ? _active.value
        : _nearestLine(_scroll.value + layout.anchorY);
    _previewIndex.value = current < 0 ? 0 : current;
    _lastMicros = _stopwatch.elapsedMicroseconds;
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final layout = _layout;
    if (layout == null || !_dragging) return;
    final nextScroll = (_scroll.value - details.delta.dy).clamp(
      0.0,
      layout.maxScroll,
    );
    _scroll.value = nextScroll.toDouble();
    final contentY = _scroll.value + layout.anchorY;
    final index = _nearestLine(contentY);
    if (index >= 0) _previewIndex.value = index;
  }

  void _handleDragEnd([DragEndDetails? details]) {
    final layout = _layout;
    if (layout == null || !_dragging) return;
    setState(() {
      _dragging = false;
    });
    final index = _previewIndex.value;
    _lastMicros = _stopwatch.elapsedMicroseconds;
    if (index < 0 || index >= layout.lines.length) {
      _previewIndex.value = -1;
      return;
    }
    // 松手不直接跳转：吸附到选中行并保留箭头，等用户点箭头才跳；
    // 没点箭头前不自动跟随。
    _scroll.value = layout.targetFor(index);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) return const SizedBox.shrink();
        final layout = _ensureLayout(context, width: width, height: height);
        if (_pendingJump) {
          _pendingJump = false;
          final active = widget.lyric.activeIndexAt(
            widget.clock.position,
            offset: widget.offset,
          );
          _active.value = active;
          _scroll.value = layout.targetFor(active);
          _lastMicros = _stopwatch.elapsedMicroseconds;
        }
        final painter = _LyricPainter(
          layout: layout,
          clock: widget.clock,
          offset: widget.offset,
          scroll: _scroll,
          active: _active,
          previewIndex: _previewIndex,
          colors: KesongColors.of(context),
          scaleActive: !widget.reduceMotion,
          repaint: Listenable.merge(<Listenable>[
            widget.clock,
            _scroll,
            _active,
            _previewIndex,
          ]),
        );

        final stage = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _handleTap,
          onVerticalDragStart: _handleDragStart,
          onVerticalDragUpdate: _handleDragUpdate,
          onVerticalDragEnd: _handleDragEnd,
          onVerticalDragCancel: _handleDragEnd,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    Color(0x00000000),
                    Color(0xFF000000),
                    Color(0xFF000000),
                    Color(0x00000000),
                  ],
                  stops: <double>[0.0, 0.10, 0.84, 1.0],
                ).createShader(rect),
                child: CustomPaint(painter: painter, size: Size(width, height)),
              ),
              // 预览态：底部浮出「跳到 m:ss →」按钮，只有点它才会跳到对应时间点。
              // 放在舞台底部居中而不是贴着选中行，避免长句换行时挡住歌词文字。
              Positioned(
                left: 0,
                right: 0,
                bottom: 2,
                child: Center(
                  child: ValueListenableBuilder<int>(
                    valueListenable: _previewIndex,
                    builder: (context, index, _) {
                      final visible = index >= 0 && index < layout.lines.length;
                      return AnimatedSwitcher(
                        duration: widget.reduceMotion
                            ? KesongMotion.instant
                            : KesongMotion.normal,
                        switchInCurve: KesongMotion.emphasized,
                        switchOutCurve: KesongMotion.exit,
                        transitionBuilder: (child, animation) => FadeTransition(
                          opacity: animation,
                          child: ScaleTransition(
                            scale: animation,
                            child: child,
                          ),
                        ),
                        child: visible
                            ? _LyricJumpArrow(
                                key: const ValueKey<String>('lyric-jump-arrow'),
                                time: layout.lines[index].time,
                                onTap: _handleJump,
                              )
                            : const SizedBox.shrink(
                                key: ValueKey<String>('lyric-jump-arrow-off'),
                              ),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );

        // 读屏时只播报当前歌词句（liveRegion），避免把整屏歌词逐行念一遍。
        return ValueListenableBuilder<int>(
          valueListenable: _active,
          child: stage,
          builder: (context, active, child) {
            final line = active >= 0 && active < widget.lyric.lines.length
                ? widget.lyric.lines[active].text.trim()
                : '';
            return Semantics(
              container: true,
              liveRegion: true,
              label: line.isEmpty ? '歌词' : '当前歌词：$line',
              hint: '上下拖动预览歌词，点箭头跳转，轻点返回封面，左右滑动切换歌曲',
              child: child,
            );
          },
        );
      },
    );
  }
}

String _formatTime(double seconds) {
  final total = seconds.isFinite && seconds > 0 ? seconds.floor() : 0;
  final min = total ~/ 60;
  final sec = (total % 60).toString().padLeft(2, '0');
  return '$min:$sec';
}

const double _kJumpArrowHeight = KesongTouch.minTarget;

/// 预览态的箭头按钮：点一下才跳到选中句对应的时间点。
class _LyricJumpArrow extends StatefulWidget {
  const _LyricJumpArrow({super.key, required this.time, required this.onTap});

  final double time;
  final VoidCallback onTap;

  @override
  State<_LyricJumpArrow> createState() => _LyricJumpArrowState();
}

class _LyricJumpArrowState extends State<_LyricJumpArrow> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  void _handleTap() {
    KesongHaptics.tap();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final label = '跳到 ${_formatTime(widget.time)}';
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onTap: _handleTap,
        child: AnimatedScale(
          scale: _pressed ? 0.94 : 1.0,
          duration: KesongMotion.fast,
          curve: KesongMotion.emphasized,
          child: Container(
            height: _kJumpArrowHeight,
            constraints: const BoxConstraints(minWidth: KesongTouch.minTarget),
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(
              color: colors.accentInk,
              borderRadius: BorderRadius.circular(KesongRadius.pill),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: colors.shadowCard,
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
                if (colors.isJelly)
                  BoxShadow(
                    color: colors.accent.withValues(alpha: 0.30),
                    blurRadius: 18,
                    offset: const Offset(0, 4),
                  ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onAccent,
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(width: 6),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 18,
                  color: colors.onAccent,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LyricLayout {
  _LyricLayout({
    required this.lines,
    required this.height,
    required this.maxScroll,
    required this.anchorY,
  });

  final List<_LyricLineBox> lines;
  final double height;
  final double maxScroll;
  final double anchorY;

  double targetFor(int activeIndex) {
    if (lines.isEmpty) return 0;
    final index = (activeIndex < 0 || activeIndex >= lines.length)
        ? 0
        : activeIndex;
    final line = lines[index];
    final center = line.top + line.height / 2;
    return (center - anchorY).clamp(0.0, maxScroll).toDouble();
  }

  static _LyricLayout build({
    required LyricDocument lyric,
    required double width,
    required double height,
    required TextStyle style,
    required Color normalColor,
    required Color accentColor,
    required TextScaler textScaler,
    double fontScale = 1.0,
  }) {
    final normalStyle = style.copyWith(
      color: normalColor,
      fontSize: style.fontSize ?? 18,
      fontWeight: FontWeight.w600,
      height: 1.36,
    );
    final accentStyle = normalStyle.copyWith(color: accentColor);
    final contentWidth = math.max(120.0, width - 64);
    final leading = height * 0.32;
    final trailing = height * 0.62;
    // 行高同时跟随字号档位与系统字体缩放，避免放大后行与行挤压重叠。
    final systemScale = textScaler.scale(1).clamp(0.85, 1.6).toDouble();
    final rowHeight = 28.0 * fontScale * math.max(1.0, systemScale);
    final gap = 18.0 * fontScale;

    final lines = <_LyricLineBox>[];
    var cursorY = leading;
    for (var i = 0; i < lyric.lines.length; i++) {
      final line = lyric.lines[i];
      final tokens = _tokenize(line);
      final split = _splitWideTokens(
        tokens,
        contentWidth,
        normalStyle,
        accentStyle,
        textScaler,
      );
      final measured = <_MeasuredToken>[];
      for (final token in split) {
        measured.add(
          _MeasuredToken.measure(token, normalStyle, accentStyle, textScaler),
        );
      }
      final rows = _wrap(measured, contentWidth, width, rowHeight);
      final lineHeight = math.max(1, rows.length) * rowHeight;
      final lineBox = _LyricLineBox(
        index: i,
        time: line.time,
        top: cursorY,
        height: lineHeight,
        rows: rows,
        hasWordTimes: line.words != null && line.words!.isNotEmpty,
      );
      lines.add(lineBox);
      cursorY += lineHeight + gap;
    }
    final contentHeight = lines.isEmpty
        ? leading + trailing + 1
        : lines.last.top + lines.last.height + trailing;
    final maxScroll = math.max(0.0, contentHeight - height);
    return _LyricLayout(
      lines: lines,
      height: height,
      maxScroll: maxScroll,
      anchorY: height * 0.42,
    );
  }

  static List<_TokenSpec> _tokenize(LyricLine line) {
    if (line.words != null && line.words!.isNotEmpty) {
      return line.words!
          .map(
            (word) =>
                _TokenSpec(text: word.text, time: word.time, end: word.end),
          )
          .toList(growable: false);
    }
    final regex = RegExp(r'[A-Za-z0-9]+|[\u4e00-\u9fff]|\s+|[^\s]');
    return regex
        .allMatches(line.text)
        .map((match) => _TokenSpec(text: match.group(0)!))
        .toList(growable: false);
  }

  static List<_TokenSpec> _splitWideTokens(
    List<_TokenSpec> tokens,
    double maxWidth,
    TextStyle normalStyle,
    TextStyle accentStyle,
    TextScaler textScaler,
  ) {
    final out = <_TokenSpec>[];
    for (final token in tokens) {
      if (token.text.characters.length <= 1) {
        out.add(token);
        continue;
      }
      final painter = TextPainter(
        text: TextSpan(text: token.text, style: normalStyle),
        textDirection: TextDirection.ltr,
        textScaler: textScaler,
        maxLines: 1,
      )..layout();
      if (painter.width <= maxWidth) {
        out.add(token);
        continue;
      }
      // 一个超长词（或英文长句）按字符拆开，时间轴按字数均分。
      final chars = token.text.characters.toList(growable: false);
      final total = chars.length;
      final start = token.time;
      final end = token.end;
      for (var i = 0; i < total; i++) {
        double? t;
        double? e;
        if (start != null && end != null) {
          t = start + (end - start) * i / total;
          e = start + (end - start) * (i + 1) / total;
        }
        out.add(_TokenSpec(text: chars[i], time: t, end: e));
      }
    }
    return out;
  }

  static List<_LyricRowBox> _wrap(
    List<_MeasuredToken> tokens,
    double maxWidth,
    double canvasWidth,
    double rowHeight,
  ) {
    final rows = <List<_MeasuredToken>>[];
    var current = <_MeasuredToken>[];
    var currentWidth = 0.0;
    for (final token in tokens) {
      if (token.width <= 0 && current.isEmpty) continue;
      if (current.isNotEmpty && currentWidth + token.width > maxWidth) {
        rows.add(current);
        current = <_MeasuredToken>[];
        currentWidth = 0;
      }
      current.add(token);
      currentWidth += token.width;
    }
    if (current.isNotEmpty) rows.add(current);

    final boxes = <_LyricRowBox>[];
    for (var r = 0; r < rows.length; r++) {
      final rowTokens = rows[r];
      final rowWidth = rowTokens.fold<double>(
        0,
        (sum, token) => sum + token.width,
      );
      // 相对整块舞台宽度居中（之前按内容宽居中再从 x=0 起画，会整体偏左）。
      var x = lyricRowStartX(canvasWidth: canvasWidth, rowWidth: rowWidth);
      final placed = <_PlacedToken>[];
      for (final token in rowTokens) {
        placed.add(_PlacedToken(token: token, x: x));
        x += token.width;
      }
      boxes.add(
        _LyricRowBox(top: r * rowHeight, height: rowHeight, tokens: placed),
      );
    }
    return boxes;
  }
}

/// 一行歌词的横向起点：按整个歌词舞台宽度居中。
double lyricRowStartX({required double canvasWidth, required double rowWidth}) {
  return math.max(0.0, (canvasWidth - rowWidth) / 2);
}

class _TokenSpec {
  const _TokenSpec({required this.text, this.time, this.end});

  final String text;
  final double? time;
  final double? end;
}

class _MeasuredToken {
  _MeasuredToken({
    required this.normal,
    required this.accent,
    required this.width,
    required this.height,
    this.time,
    this.end,
  });

  final TextPainter normal;
  final TextPainter accent;
  final double width;
  final double height;
  final double? time;
  final double? end;

  static _MeasuredToken measure(
    _TokenSpec spec,
    TextStyle normalStyle,
    TextStyle accentStyle,
    TextScaler textScaler,
  ) {
    final normal = TextPainter(
      text: TextSpan(text: spec.text, style: normalStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    final accent = TextPainter(
      text: TextSpan(text: spec.text, style: accentStyle),
      textDirection: TextDirection.ltr,
      textScaler: textScaler,
      maxLines: 1,
    )..layout();
    return _MeasuredToken(
      normal: normal,
      accent: accent,
      width: math.max(normal.width, accent.width),
      height: math.max(normal.height, accent.height),
      time: spec.time,
      end: spec.end,
    );
  }
}

class _PlacedToken {
  const _PlacedToken({required this.token, required this.x});

  final _MeasuredToken token;
  final double x;
}

class _LyricRowBox {
  const _LyricRowBox({
    required this.top,
    required this.height,
    required this.tokens,
  });

  final double top;
  final double height;
  final List<_PlacedToken> tokens;
}

class _LyricLineBox {
  const _LyricLineBox({
    required this.index,
    required this.time,
    required this.top,
    required this.height,
    required this.rows,
    required this.hasWordTimes,
  });

  final int index;
  final double time;
  final double top;
  final double height;
  final List<_LyricRowBox> rows;
  final bool hasWordTimes;

  double get bottom => top + height;
}

class _LyricPainter extends CustomPainter {
  _LyricPainter({
    required this.layout,
    required this.clock,
    required this.offset,
    required this.scroll,
    required this.active,
    required this.previewIndex,
    required this.colors,
    required this.scaleActive,
    required super.repaint,
  });

  final _LyricLayout layout;
  final PlaybackClock clock;
  final double offset;
  final ValueNotifier<double> scroll;
  final ValueNotifier<int> active;
  final ValueNotifier<int> previewIndex;
  final KesongColors colors;
  final bool scaleActive;

  @override
  void paint(Canvas canvas, Size size) {
    final scrollY = scroll.value;
    final preview = previewIndex.value >= 0;
    final activeIndex = preview ? previewIndex.value : active.value;
    final cursor = clock.position + offset;
    final width = size.width;
    final height = size.height;
    canvas.clipRect(Offset.zero & size);

    for (final line in layout.lines) {
      final lineTop = line.top - scrollY;
      if (lineTop > height + 40) break;
      if (lineTop + line.height < -40) continue;
      final isActive = line.index == activeIndex && activeIndex >= 0;

      canvas.save();
      if (isActive && scaleActive && !preview) {
        final cx = width / 2;
        final cy = lineTop + line.height / 2;
        canvas.translate(cx, cy);
        canvas.scale(1.035);
        canvas.translate(-cx, -cy);
      }

      for (final row in line.rows) {
        final rowTop = lineTop + row.top;
        for (final placed in row.tokens) {
          final token = placed.token;
          final y = rowTop + (row.height - token.height) / 2;
          final origin = Offset(placed.x, y);

          if (!isActive) {
            token.normal.paint(canvas, origin);
            continue;
          }
          if (preview || !line.hasWordTimes || token.time == null) {
            token.accent.paint(canvas, origin);
            continue;
          }

          // 逐字高亮：先画未唱底色，再按进度裁切画高亮字。
          // 两遍普通文字绘制，不依赖 background-clip，老 iOS 也稳。
          token.normal.paint(canvas, origin);
          final start = token.time!;
          final end = token.end ?? start;
          final span = end - start;
          final progress = span <= 0
              ? (cursor >= start ? 1.0 : 0.0)
              : ((cursor - start) / span).clamp(0.0, 1.0).toDouble();
          if (progress <= 0) continue;
          if (progress >= 1) {
            token.accent.paint(canvas, origin);
          } else {
            canvas.save();
            canvas.clipRect(
              Rect.fromLTWH(
                placed.x,
                rowTop,
                token.width * progress + 0.35,
                row.height,
              ),
            );
            token.accent.paint(canvas, origin);
            canvas.restore();
          }
        }
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _LyricPainter oldDelegate) {
    return oldDelegate.layout != layout ||
        oldDelegate.offset != offset ||
        oldDelegate.colors != colors ||
        oldDelegate.scaleActive != scaleActive;
  }
}
