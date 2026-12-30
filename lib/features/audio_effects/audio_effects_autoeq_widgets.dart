import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_pressable.dart';
import 'audio_effect_autoeq.dart';
import 'audio_effect_autoeq_response.dart';
import 'audio_effects_controller.dart';

String formatAutoEqDb(double value) {
  final normalized = value.abs() < 0.05 ? 0.0 : value;
  final text = normalized.toStringAsFixed(1);
  final sign = normalized > 0 ? '+' : '';
  return '$sign${text.replaceFirst(RegExp(r'\.0$'), '')} dB';
}

String formatAutoEqNumber(double value, {int maxDecimals = 1}) {
  var text = value.toStringAsFixed(maxDecimals);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'\.?0+$'), '');
  }
  if (text == '-0') return '0';
  return text.isEmpty ? '0' : text;
}

String autoEqFilterSummary(List<AudioEffectAutoEqFilter> filters) {
  final counts = <AudioEffectFilterType, int>{};
  for (final filter in filters) {
    counts[filter.type] = (counts[filter.type] ?? 0) + 1;
  }
  final order = <AudioEffectFilterType>[
    AudioEffectFilterType.lowShelf,
    AudioEffectFilterType.peak,
    AudioEffectFilterType.highShelf,
  ];
  return order
      .where((type) => (counts[type] ?? 0) > 0)
      .map((type) => '${type.code} ×${counts[type]}')
      .join(' · ');
}

String autoEqTypeSummary(AudioEffectHeadphoneCorrection correction) =>
    autoEqFilterSummary(correction.filters);

String autoEqSourceLabel(AudioEffectCorrectionSource source) {
  return switch (source) {
    AudioEffectCorrectionSource.builtIn => '内置',
    AudioEffectCorrectionSource.plugin => '插件',
    AudioEffectCorrectionSource.imported => '导入',
  };
}

String autoEqTypeLabel(AudioEffectHeadphoneType type) {
  return switch (type) {
    AudioEffectHeadphoneType.overEar => '头戴式',
    AudioEffectHeadphoneType.inEar => '入耳式',
  };
}

/// 音效页竖屏耳机校正卡片：与当前预设的曲线卡片同风格。
class AudioEffectsAutoEqCard extends StatelessWidget {
  const AudioEffectsAutoEqCard({
    super.key,
    required this.state,
    required this.onPick,
    required this.onOpenDetail,
    required this.onToggle,
  });

  final AudioEffectsState state;
  final VoidCallback onPick;
  final ValueChanged<String> onOpenDetail;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final correction = state.selectedAutoEq;
    if (correction == null) {
      return KesongCard(
        radius: KesongRadius.xl,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: KesongPressable(
          key: const ValueKey<String>('audio-effects-autoeq-select'),
          onTap: onPick,
          haptic: false,
          scale: 0.985,
          button: false,
          child: Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                ),
                child: Icon(
                  Icons.headphones_rounded,
                  size: 19,
                  color: colors.accentInk,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '耳机校正',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '未选择 · 按耳机型号自动补偿频响',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                height: 30,
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.accentSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
                child: Text(
                  '选择',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    final configured = state.autoEqEnabled;
    final effective = configured && state.enabled;
    final subtitle = configured
        ? (effective ? '已开启 · AutoEq 频响补偿' : '总开关关闭 · 校正未生效')
        : '已关闭 · AutoEq 频响补偿';
    return KesongCard(
      radius: KesongRadius.xl,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: effective ? colors.accentSoft : colors.surfaceSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                ),
                child: Icon(
                  Icons.headphones_rounded,
                  size: 19,
                  color: effective ? colors.accentInk : colors.muted,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '耳机校正',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      key: const ValueKey<String>(
                        'audio-effects-autoeq-status',
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: effective ? colors.accentInk : colors.muted,
                        fontWeight: effective
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              _AutoEqSwitch(
                key: const ValueKey<String>('audio-effects-autoeq-switch'),
                value: configured,
                label: '耳机校正开关',
                onChanged: onToggle,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              color: colors.surfaceSoft.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(KesongRadius.lg),
            ),
            child: KesongPressable(
              key: const ValueKey<String>('audio-effects-autoeq-open-detail'),
              onTap: () => onOpenDetail(correction.id),
              haptic: false,
              scale: 0.99,
              button: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
                child: Row(
                  children: <Widget>[
                    AutoEqSparkBars(
                      correction: correction,
                      height: 30,
                      width: 48,
                      active: effective,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Flexible(
                                child: Text(
                                  correction.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              AutoEqSourceTag(source: correction.source),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${correction.filters.length} 段滤波 · 预衰减 ${formatAutoEqDb(correction.preampDb)} · 先于均衡器',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontSize: 11.5,
                              height: 1.25,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      height: 28,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.surfaceSolid.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                        border: Border.all(color: colors.lineSoft),
                      ),
                      child: Text(
                        '详情',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.muted,
                          fontWeight: FontWeight.w800,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 音效页横屏左栏的紧凑耳机校正行（型号 / 段数 / 预衰减 / 更换）。
class AudioEffectsAutoEqCompactRow extends StatelessWidget {
  const AudioEffectsAutoEqCompactRow({
    super.key,
    required this.state,
    required this.onPick,
    required this.onOpenDetail,
  });

  final AudioEffectsState state;
  final VoidCallback onPick;
  final ValueChanged<String> onOpenDetail;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final correction = state.selectedAutoEq;
    final configured = correction != null && state.autoEqEnabled;
    final active = configured && state.enabled;
    final subtitle = correction == null
        ? '未选择 · 按耳机型号自动补偿频响'
        : !configured
        ? '已关闭 · ${correction.name} · ${correction.filters.length} 段 · 预衰减 ${formatAutoEqDb(correction.preampDb)}'
        : !state.enabled
        ? '${correction.name} · 总开关关闭未生效'
        : '已开启 · ${correction.name} · ${correction.filters.length} 段 · 预衰减 ${formatAutoEqDb(correction.preampDb)}';
    return KesongCard(
      radius: KesongRadius.lg,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Row(
        children: <Widget>[
          Expanded(
            child: KesongPressable(
              key: const ValueKey<String>('audio-effects-autoeq-compact'),
              onTap: correction == null
                  ? onPick
                  : () => onOpenDetail(correction.id),
              haptic: false,
              scale: 0.99,
              button: false,
              child: Row(
                children: <Widget>[
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: active ? colors.accentSoft : colors.surfaceSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.sm + 2),
                    ),
                    child: Icon(
                      Icons.headphones_rounded,
                      size: 17,
                      color: active ? colors.accentInk : colors.muted,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Flexible(
                              child: Text(
                                '耳机校正',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (correction != null) ...<Widget>[
                              const SizedBox(width: 6),
                              AutoEqSourceTag(source: correction.source),
                            ],
                          ],
                        ),
                        const SizedBox(height: 1),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: active ? colors.accentInk : colors.muted,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (correction != null && active)
            Padding(
              padding: const EdgeInsets.only(left: 6),
              child: AutoEqSparkBars(
                correction: correction,
                height: 24,
                width: 32,
                active: true,
                barCount: 6,
              ),
            ),
          const SizedBox(width: 6),
          KesongPressable(
            key: const ValueKey<String>('audio-effects-autoeq-compact-change'),
            onTap: onPick,
            haptic: false,
            scale: 0.94,
            button: false,
            child: Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
              child: Text(
                correction == null ? '选择' : '更换',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.accentInk,
                  fontWeight: FontWeight.w800,
                  fontSize: 11.5,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 来源小标签：内置 / 插件 / 导入。
class AutoEqSourceTag extends StatelessWidget {
  const AutoEqSourceTag({super.key, required this.source});

  final AudioEffectCorrectionSource source;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final (bg, fg) = switch (source) {
      AudioEffectCorrectionSource.builtIn => (
        colors.accentSoft,
        colors.accentInk,
      ),
      AudioEffectCorrectionSource.plugin => (
        colors.coolInk.withValues(alpha: 0.12),
        colors.coolInk,
      ),
      AudioEffectCorrectionSource.imported => (
        colors.sage.withValues(alpha: 0.28),
        colors.inkSoft,
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Text(
        autoEqSourceLabel(source),
        style: theme.textTheme.labelSmall?.copyWith(
          color: fg,
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

/// 卡片与选择弹层中的紧凑柱状频响示意。
class AutoEqSparkBars extends StatelessWidget {
  const AutoEqSparkBars({
    super.key,
    required this.correction,
    this.height = 28,
    this.width = 44,
    this.active = true,
    this.color,
    this.barCount = 8,
  });

  final AudioEffectHeadphoneCorrection correction;
  final double height;
  final double width;
  final bool active;
  final Color? color;
  final int barCount;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final samples = sampleAudioEffectAutoEqResponse(
      correction,
      count: barCount,
    );
    final barColor =
        color ??
        (active ? colors.accent : colors.muted.withValues(alpha: 0.45));
    return SizedBox(
      width: width,
      height: height,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          for (var i = 0; i < samples.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: 2),
            Expanded(
              child: Align(
                alignment: Alignment.center,
                child: Container(
                  height: (4 + (height - 4) * _barFraction(samples[i])).clamp(
                    4.0,
                    height,
                  ),
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  double _barFraction(double db) {
    final normalized = ((db + 24) / 36).clamp(0.0, 1.0);
    return 0.18 + normalized * 0.82;
  }
}

class _AutoEqSwitch extends StatelessWidget {
  const _AutoEqSwitch({
    super.key,
    required this.value,
    required this.label,
    required this.onChanged,
  });

  final bool value;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      toggled: value,
      label: label,
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: () => onChanged(!value),
          haptic: false,
          scale: 0.92,
          button: false,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minWidth: KesongTouch.minTarget,
              minHeight: KesongTouch.minTarget,
            ),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: AnimatedContainer(
                duration: KesongMotion.fast,
                curve: KesongMotion.standard,
                width: 46,
                height: 28,
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: value ? colors.accent : colors.line,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
                child: AnimatedAlign(
                  duration: KesongMotion.fast,
                  curve: KesongMotion.standard,
                  alignment: value
                      ? Alignment.centerRight
                      : Alignment.centerLeft,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: colors.onAccent,
                      shape: BoxShape.circle,
                      boxShadow: <BoxShadow>[
                        BoxShadow(
                          color: colors.shadowSoft,
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 详情弹层里的频响曲线图（20 Hz – 20 kHz，纵轴 −24 – +12 dB）。
class AutoEqResponseChart extends StatelessWidget {
  const AutoEqResponseChart({super.key, required this.correction});

  final AudioEffectHeadphoneCorrection correction;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final samples = sampleAudioEffectAutoEqResponse(correction, count: 64);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          height: 128,
          decoration: BoxDecoration(
            color: colors.surfaceSoft.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(KesongRadius.lg),
            border: Border.all(color: colors.lineSoft),
          ),
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
          child: Column(
            children: <Widget>[
              Expanded(
                child: CustomPaint(
                  painter: _AutoEqChartPainter(
                    samples: samples,
                    lineColor: colors.accent,
                    zeroLine: colors.line,
                    gridLine: colors.lineSoft.withValues(alpha: 0.65),
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: <Widget>[
                  for (final label in const <String>[
                    '20 Hz',
                    '100 Hz',
                    '1 kHz',
                    '10 kHz',
                    '20 kHz',
                  ])
                    Text(
                      label,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.muted,
                        fontSize: 9.5,
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '曲线含预衰减，仅作示意；实际应用按下方原始参数逐段滤波。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.muted,
            fontSize: 11,
          ),
        ),
      ],
    );
  }
}

class _AutoEqChartPainter extends CustomPainter {
  const _AutoEqChartPainter({
    required this.samples,
    required this.lineColor,
    required this.zeroLine,
    required this.gridLine,
  });

  final List<double> samples;
  final Color lineColor;
  final Color zeroLine;
  final Color gridLine;

  static const double _minDb = -24;
  static const double _maxDb = 12;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final grid = Paint()
      ..color = gridLine
      ..strokeWidth = 1;
    for (final db in const <double>[-18, -12, -6, 0, 6]) {
      final y = _yFor(db, size.height);
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        db == 0
            ? (Paint()
                ..color = zeroLine
                ..strokeWidth = 1)
            : grid,
      );
    }
    for (final t in const <double>[0.25, 0.5, 0.75]) {
      final x = size.width * t;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
    }
    if (samples.length < 2) return;
    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = size.width * i / (samples.length - 1);
      final y = _yFor(samples[i], size.height);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final stroke = Paint()
      ..color = lineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, stroke);

    final fillPath = Path.from(path)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    final fill = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: <Color>[
          lineColor.withValues(alpha: 0.18),
          lineColor.withValues(alpha: 0.02),
        ],
      ).createShader(Offset.zero & size);
    canvas.drawPath(fillPath, fill);
    canvas.drawPath(path, stroke);
  }

  double _yFor(double db, double height) {
    final normalized = ((db - _minDb) / (_maxDb - _minDb)).clamp(0.0, 1.0);
    return height * (1 - normalized);
  }

  @override
  bool shouldRepaint(covariant _AutoEqChartPainter oldDelegate) {
    return oldDelegate.samples != samples ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.zeroLine != zeroLine ||
        oldDelegate.gridLine != gridLine;
  }
}
