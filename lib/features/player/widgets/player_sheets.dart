import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_responsive.dart';
import '../models/track.dart';
import '../player_controller.dart';
import 'cover_art.dart';
import 'player_progress.dart';
import 'track_actions_sheet.dart';

const List<double> kSpeedOptions = <double>[
  0.5,
  0.75,
  1.0,
  1.25,
  1.5,
  1.75,
  2.0,
];

String formatSpeed(double speed) {
  if ((speed - speed.roundToDouble()).abs() < 0.001) {
    return '${speed.toStringAsFixed(1)}x';
  }
  return '${speed.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')}x';
}

Future<T?> showKesongSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool landscapeRightDrawer = true,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
}) {
  if (landscapeRightDrawer && kesongIsCompactLandscape(context)) {
    // 手机横屏右侧抽屉（画板 05B-05）：右滑入、394pt 宽玻璃面板，
    // 上下右各留安全边距，左侧保留柔和遮罩可点关闭；叠开子弹层同样 push 到根 Navigator。
    return showGeneralDialog<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: barrierDismissible,
      barrierLabel: '关闭弹层',
      barrierColor: Colors.black.withValues(alpha: 0.28),
      transitionDuration: KesongMotion.slow,
      pageBuilder: (sheetContext, _, _) {
        final media = MediaQuery.of(sheetContext);
        final size = media.size;
        final drawerW = kesongLandscapeDrawerWidth(size.width);
        final drawerH = math.max(240.0, size.height - 20);
        final rightPad = math.max(10.0, media.viewPadding.right);
        final innerH = math.max(220.0, drawerH);
        final colors = KesongColors.of(sheetContext);
        return Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: EdgeInsets.only(top: 10, bottom: 10, right: rightPad),
            child: SizedBox(
              width: drawerW,
              height: innerH,
              child: Material(
                type: MaterialType.transparency,
                child: Container(
                  key: const Key('kesong-sheet-landscape-drawer'),
                  decoration: BoxDecoration(
                    color: colors.surfaceSolid,
                    borderRadius: BorderRadius.circular(KesongRadius.xxl + 2),
                    border: Border.all(color: colors.glassLine),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: colors.shadowCard,
                        blurRadius: 32,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(KesongRadius.xxl + 2),
                    child: MediaQuery(
                      data: media.copyWith(
                        size: Size(drawerW, innerH),
                        padding: EdgeInsets.zero,
                        viewPadding: EdgeInsets.zero,
                      ),
                      child: builder(sheetContext),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, _, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: KesongMotion.emphasized,
          reverseCurve: KesongMotion.exit,
        );
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(1, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        );
      },
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    isScrollControlled: true,
    isDismissible: barrierDismissible,
    enableDrag: barrierDismissible,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.34),
    builder: (sheetContext) {
      final colors = KesongColors.of(sheetContext);
      final media = MediaQuery.of(sheetContext);
      final bottomInset = media.padding.bottom;
      if (kesongIsCompactLandscape(sheetContext)) {
        // 宽幅横屏浮层（如歌词海报）：水平居中，宽 680pt 保证左右双栏不挤。
        final wideW = math.min(680.0, media.size.width - 48);
        return Align(
          alignment: Alignment.center,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: math.min(wideW, media.size.width - 24),
                maxWidth: wideW,
                maxHeight: kesongLandscapeMaxSheetHeight(sheetContext),
              ),
              child: Container(
                key: const Key('kesong-sheet-landscape-frame'),
                decoration: BoxDecoration(
                  color: colors.surfaceSolid,
                  borderRadius: BorderRadius.circular(KesongRadius.xl),
                  border: Border.all(color: colors.lineSoft),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: colors.shadowCard,
                      blurRadius: 32,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(KesongRadius.xl),
                  child: SafeArea(
                    top: false,
                    left: false,
                    right: false,
                    child: builder(sheetContext),
                  ),
                ),
              ),
            ),
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          key: const Key('kesong-sheet-portrait-frame'),
          decoration: BoxDecoration(
            color: colors.surfaceSolid,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(KesongRadius.xl),
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 32,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: SafeArea(top: false, child: builder(sheetContext)),
        ),
      );
    },
  );
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      width: 38,
      height: 4.5,
      decoration: BoxDecoration(
        color: colors.line,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({required this.title, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.sm,
        KesongSpace.md,
        KesongSpace.sm,
      ),
      child: Column(
        children: <Widget>[
          const _SheetHandle(),
          const SizedBox(height: KesongSpace.md),
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: theme.textTheme.titleLarge),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...<Widget>[
                const SizedBox(width: KesongSpace.xs),
                trailing!,
              ],
            ],
          ),
        ],
      ),
    );
  }
}

// MARK: - 播放队列

Future<void> showQueueSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final state = ref.watch(playerControllerProvider);
        final controller = ref.read(playerControllerProvider.notifier);
        final upcoming = state.index >= 0
            ? state.queue.length - state.index - 1
            : state.queue.length;
        final canClear = upcoming > 0;
        return FractionallySizedBox(
          heightFactor: kesongIsCompactLandscape(context) ? 1.0 : 0.74,
          child: Column(
            children: <Widget>[
              _SheetHeader(
                title: '播放队列',
                subtitle:
                    '共 ${state.queue.length} 首 · ${state.mode.label} · 拖动右侧把手排序',
                trailing: KesongPressable(
                  haptic: false,
                  scale: 0.94,
                  semanticLabel: '清空待播',
                  onTap: canClear
                      ? () {
                          final removed = controller.clearUpcoming();
                          if (removed <= 0) return;
                          final messenger = ScaffoldMessenger.maybeOf(context);
                          messenger
                            ?..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(
                                content: Text('已清空 $removed 首待播'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                        }
                      : null,
                  child: ExcludeSemantics(
                    child: AnimatedContainer(
                      duration: KesongMotion.normal,
                      curve: KesongMotion.emphasized,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: canClear
                            ? colorsOf(context).accentSoft
                            : colorsOf(context).surfaceSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                      ),
                      child: Text(
                        '清空待播',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: canClear
                              ? colorsOf(context).accentInk
                              : colorsOf(context).muted,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Expanded(
                child: state.queue.isEmpty
                    ? const Center(child: Text('队列是空的'))
                    : ReorderableListView.builder(
                        buildDefaultDragHandles: false,
                        padding: const EdgeInsets.fromLTRB(
                          KesongSpace.md,
                          0,
                          KesongSpace.md,
                          KesongSpace.lg,
                        ),
                        itemCount: state.queue.length,
                        onReorderItem: (oldIndex, newIndex) =>
                            controller.reorderQueue(oldIndex, newIndex),
                        itemBuilder: (context, index) {
                          final track = state.queue[index];
                          final current = index == state.index;
                          return Padding(
                            key: ValueKey<String>('queue-${track.id}'),
                            padding: const EdgeInsets.only(
                              bottom: KesongSpace.xs,
                            ),
                            child: _QueueTile(
                              track: track,
                              index: index,
                              current: current,
                              playing: current && state.isPlaying,
                              onTap: () {
                                Navigator.of(sheetContext).pop();
                                if (!current) controller.playAt(index);
                              },
                              onRemove: current
                                  ? null
                                  : () => controller.removeFromQueue(index),
                              onMore: () => showTrackActionsSheet(
                                sheetContext,
                                track,
                                onRemove: current
                                    ? null
                                    : () {
                                        final live = ref
                                            .read(playerControllerProvider)
                                            .queue
                                            .indexWhere(
                                              (item) => item.id == track.id,
                                            );
                                        if (live >= 0) {
                                          controller.removeFromQueue(live);
                                        }
                                      },
                              ),
                            ),
                          );
                        },
                      ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

KesongColors colorsOf(BuildContext context) => KesongColors.of(context);

class _QueueTile extends StatelessWidget {
  const _QueueTile({
    required this.track,
    required this.index,
    required this.current,
    required this.playing,
    required this.onTap,
    required this.onRemove,
    required this.onMore,
  });

  final Track track;
  final int index;
  final bool current;
  final bool playing;
  final VoidCallback onTap;
  final VoidCallback? onRemove;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      onLongPress: onMore,
      haptic: false,
      semanticLabel: '播放 ${track.title}，长按更多操作',
      child: AnimatedContainer(
        duration: KesongMotion.normal,
        curve: KesongMotion.emphasized,
        padding: const EdgeInsets.fromLTRB(8, 7, 2, 7),
        decoration: BoxDecoration(
          color: current ? colors.accentSoft : colors.surfaceSoft,
          borderRadius: BorderRadius.circular(KesongRadius.md),
          border: Border.all(
            color: current
                ? colors.accent.withValues(alpha: 0.3)
                : colors.lineSoft,
          ),
        ),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 22,
              child: current
                  ? Icon(
                      playing
                          ? Icons.graphic_eq_rounded
                          : Icons.pause_circle_outline_rounded,
                      size: 19,
                      color: colors.accentInk,
                    )
                  : Text(
                      '${index + 1}',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.muted,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
            ),
            const SizedBox(width: 4),
            KesongCoverArt(cover: track.cover, size: 44, radius: 12),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: current ? colors.accentInk : colors.ink,
                      fontWeight: current ? FontWeight.w700 : FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    track.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (onRemove != null)
              Tooltip(
                message: '移出队列',
                child: Semantics(
                  button: true,
                  label: '把${track.title}移出队列',
                  child: KesongPressable(
                    onTap: onRemove,
                    haptic: false,
                    scale: 0.9,
                    child: SizedBox(
                      width: KesongTouch.minTarget,
                      height: KesongTouch.minTarget,
                      child: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: colors.muted,
                      ),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(width: 4),
            Tooltip(
              message: '更多操作',
              child: Semantics(
                button: true,
                label: '${track.title} 更多操作',
                child: KesongPressable(
                  onTap: onMore,
                  haptic: false,
                  scale: 0.9,
                  child: SizedBox(
                    width: KesongTouch.minTarget,
                    height: KesongTouch.minTarget,
                    child: Icon(
                      Icons.more_horiz_rounded,
                      size: 20,
                      color: colors.muted,
                    ),
                  ),
                ),
              ),
            ),
            ReorderableDragStartListener(
              index: index,
              child: Semantics(
                container: true,
                button: true,
                label: '拖动排序 ${track.title}',
                child: SizedBox(
                  width: 30,
                  height: 40,
                  child: Icon(
                    Icons.drag_handle_rounded,
                    size: 21,
                    color: colors.muted,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// MARK: - 倍速

Future<void> showSpeedSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final speed = ref.watch(
          playerControllerProvider.select((state) => state.speed),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: KesongSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const _SheetHeader(title: '播放倍速', subtitle: '保持原音调，不变成花栗鼠'),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    for (final option in kSpeedOptions)
                      _OptionRow(
                        label: option == 1.0
                            ? '1.0x · 原速'
                            : formatSpeed(option),
                        selected: (speed - option).abs() < 0.001,
                        onTap: () {
                          KesongHaptics.selection();
                          ref
                              .read(playerControllerProvider.notifier)
                              .setSpeed(option);
                          Navigator.of(sheetContext).pop();
                        },
                      ),
                    const SizedBox(height: KesongSpace.xs),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

enum _PlayerMoreAction { sleep, speed }

String _sleepStatusText(SleepTimerState? sleep) {
  if (sleep == null) return '未开启';
  if (sleep.atTrackEnd) return '本曲后';
  if (sleep.remaining != null) {
    return formatPlaybackTime(sleep.remaining!.inSeconds.toDouble());
  }
  return '已开启';
}

/// 横屏工具排「更多」弹层：把睡眠定时和播放倍速收在一处，避免第 6 枚工具胶囊。
Future<void> showPlayerMoreSheet(BuildContext context) async {
  final action = await showKesongSheet<_PlayerMoreAction>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final sleep = ref.watch(
          playerControllerProvider.select((state) => state.sleep),
        );
        final speed = ref.watch(
          playerControllerProvider.select((state) => state.speed),
        );
        return Padding(
          padding: const EdgeInsets.only(bottom: KesongSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const _SheetHeader(title: '更多', subtitle: '睡眠定时与播放倍速'),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    _OptionRow(
                      key: const ValueKey<String>('player-more-sleep-row'),
                      label: '睡眠定时',
                      icon: Icons.timer_outlined,
                      trailingText: _sleepStatusText(sleep),
                      selected: sleep != null,
                      onTap: () {
                        KesongHaptics.selection();
                        Navigator.of(sheetContext).pop(_PlayerMoreAction.sleep);
                      },
                    ),
                    _OptionRow(
                      key: const ValueKey<String>('player-more-speed-row'),
                      label: '播放倍速',
                      icon: Icons.speed_rounded,
                      trailingText: formatSpeed(speed),
                      selected: (speed - 1.0).abs() > 0.001,
                      onTap: () {
                        KesongHaptics.selection();
                        Navigator.of(sheetContext).pop(_PlayerMoreAction.speed);
                      },
                    ),
                    const SizedBox(height: KesongSpace.xs),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
  if (!context.mounted) return;
  switch (action) {
    case _PlayerMoreAction.sleep:
      await showSleepSheet(context);
    case _PlayerMoreAction.speed:
      await showSpeedSheet(context);
    case null:
      break;
  }
}

class _OptionRow extends StatelessWidget {
  const _OptionRow({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.trailingText,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final String? trailingText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(KesongSpace.md, 2, KesongSpace.md, 2),
      child: KesongPressable(
        onTap: onTap,
        haptic: false,
        semanticLabel: label,
        child: Container(
          height: 50,
          padding: const EdgeInsets.symmetric(horizontal: KesongSpace.md),
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(KesongRadius.md),
          ),
          child: Row(
            children: <Widget>[
              if (icon != null) ...<Widget>[
                Icon(
                  icon,
                  size: 20,
                  color: selected ? colors.accentInk : colors.inkSoft,
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.titleSmall?.copyWith(
                    color: selected ? colors.accentInk : colors.ink,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
              if (trailingText != null) ...<Widget>[
                const SizedBox(width: 8),
                Text(
                  trailingText!,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? colors.accentInk : colors.muted,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 19,
                  color: selected ? colors.accentInk : colors.muted,
                ),
              ] else if (selected)
                Icon(Icons.check_rounded, size: 20, color: colors.accentInk),
            ],
          ),
        ),
      ),
    );
  }
}

// MARK: - 睡眠定时

Future<void> showSleepSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final sleep = ref.watch(
          playerControllerProvider.select((state) => state.sleep),
        );
        final controller = ref.read(playerControllerProvider.notifier);
        String? status;
        if (sleep != null) {
          if (sleep.atTrackEnd) {
            status = '当前设置：播完本曲后暂停';
          } else if (sleep.remaining != null) {
            status =
                '剩余 ${formatPlaybackTime(sleep.remaining!.inSeconds.toDouble())}';
          }
        }
        void close() => Navigator.of(sheetContext).pop();
        return Padding(
          padding: const EdgeInsets.only(bottom: KesongSpace.sm),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _SheetHeader(title: '睡眠定时', subtitle: status ?? '到点自动暂停，安心睡着'),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: <Widget>[
                    for (final minutes in <int>[15, 30, 45, 60])
                      _OptionRow(
                        label: '$minutes 分钟',
                        selected: sleep?.totalMinutes == minutes,
                        onTap: () {
                          controller.startSleepTimer(
                            Duration(minutes: minutes),
                          );
                          close();
                        },
                      ),
                    _OptionRow(
                      label: '播完本曲后暂停',
                      selected: sleep?.atTrackEnd == true,
                      onTap: () {
                        controller.setSleepAtTrackEnd();
                        close();
                      },
                    ),
                    if (sleep != null)
                      _OptionRow(
                        label: '关闭定时',
                        selected: false,
                        onTap: () {
                          controller.cancelSleepTimer();
                          close();
                        },
                      ),
                    const SizedBox(height: KesongSpace.xs),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

// MARK: - 歌词校准

Future<void> showLyricOffsetSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, _) {
        final offset = ref.watch(
          playerControllerProvider.select((state) => state.lyricOffset),
        );
        final lyricStatus = ref.watch(
          playerControllerProvider.select((state) => state.lyricStatus),
        );
        final controller = ref.read(playerControllerProvider.notifier);
        final theme = Theme.of(sheetContext);
        final colors = KesongColors.of(sheetContext);
        final noLyric = lyricStatus != LyricLoadStatus.ready;
        final sign = offset > 0 ? '+' : '';
        return Padding(
          padding: const EdgeInsets.fromLTRB(
            KesongSpace.xl,
            KesongSpace.sm,
            KesongSpace.xl,
            KesongSpace.xl,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const _SheetHandle(),
                const SizedBox(height: KesongSpace.md),
                Text('歌词校准', style: theme.textTheme.titleLarge),
                const SizedBox(height: KesongSpace.xs),
                Text(
                  noLyric ? '这首歌暂时没有可用歌词，校准不会生效' : '歌词慢了就调大，歌词快了就调小',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: KesongSpace.lg),
                Text(
                  '$sign${offset.toStringAsFixed(1)}s',
                  style: theme.textTheme.displaySmall?.copyWith(
                    color: colors.accentInk,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
                const SizedBox(height: KesongSpace.lg),
                Row(
                  children: <Widget>[
                    for (final item in <(String, bool, VoidCallback)>[
                      (
                        '-0.5s',
                        !noLyric,
                        () => controller.nudgeLyricOffset(-0.5),
                      ),
                      (
                        '-0.1s',
                        !noLyric,
                        () => controller.nudgeLyricOffset(-0.1),
                      ),
                      (
                        '重置',
                        !noLyric && offset.abs() > 0.001,
                        controller.resetLyricOffset,
                      ),
                      (
                        '+0.1s',
                        !noLyric,
                        () => controller.nudgeLyricOffset(0.1),
                      ),
                      (
                        '+0.5s',
                        !noLyric,
                        () => controller.nudgeLyricOffset(0.5),
                      ),
                    ]) ...<Widget>[
                      if (item.$1 != '-0.5s') const SizedBox(width: 6),
                      Expanded(
                        child: _OffsetButton(
                          label: item.$1,
                          enabled: item.$2,
                          onTap: item.$3,
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: KesongSpace.lg),
                SizedBox(
                  width: double.infinity,
                  child: KesongPressable(
                    onTap: () => Navigator.of(sheetContext).pop(),
                    haptic: false,
                    semanticLabel: '完成歌词校准',
                    child: Container(
                      height: KesongTouch.comfortable,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: colors.accentInk,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                      ),
                      child: Text(
                        '完成',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onAccent,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _OffsetButton extends StatelessWidget {
  const _OffsetButton({
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: '调整歌词偏移 $label',
      child: KesongPressable(
        onTap: enabled
            ? () {
                KesongHaptics.selection();
                onTap();
              }
            : null,
        haptic: false,
        child: Opacity(
          opacity: enabled ? 1 : 0.4,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.surfaceSoft,
              borderRadius: BorderRadius.circular(KesongRadius.sm),
              border: Border.all(color: colors.line),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.ink,
                  fontFeatures: const <FontFeature>[
                    FontFeature.tabularFigures(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
