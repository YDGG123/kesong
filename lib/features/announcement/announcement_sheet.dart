import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_skeleton.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../player/widgets/player_sheets.dart';
import '../plugins/manager/plugin_manager.dart';
import 'announcement_controller.dart';
import 'announcement_format.dart';
import 'announcement_models.dart';

/// 公告弹层里点「查看插件 / 去更新」时先关闭弹层，把跳转结果交还给调用方处理。
enum AnnouncementSheetResult { plugins, update }

/// 打开公告弹层（公告中心）。[expandId] 非空时直接展开该条并标记已读。
Future<AnnouncementSheetResult?> showAnnouncementSheet(
  BuildContext context, {
  String? expandId,
}) {
  return showKesongSheet<AnnouncementSheetResult>(
    context: context,
    builder: (_) => AnnouncementSheet(initialExpandId: expandId),
  );
}

class AnnouncementSheet extends ConsumerStatefulWidget {
  const AnnouncementSheet({super.key, this.initialExpandId});

  final String? initialExpandId;

  @override
  ConsumerState<AnnouncementSheet> createState() => _AnnouncementSheetState();
}

class _AnnouncementSheetState extends ConsumerState<AnnouncementSheet> {
  String? _expandedId;
  bool _didAutoExpand = false;
  bool _openedRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _onOpened());
  }

  Future<void> _onOpened() async {
    if (_openedRequested) return;
    _openedRequested = true;
    final notifier = ref.read(announcementControllerProvider.notifier);
    await notifier.bootstrap();
    if (!mounted) return;
    await notifier.refresh();
  }

  void _maybeAutoExpand(AnnouncementState state) {
    final target = widget.initialExpandId;
    if (target == null || _didAutoExpand) return;
    if (!state.items.any((item) => item.id == target)) return;
    _didAutoExpand = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() => _expandedId = target);
      ref.read(announcementControllerProvider.notifier).markRead(target);
    });
  }

  void _toggle(Announcement item) {
    final willExpand = _expandedId != item.id;
    setState(() => _expandedId = willExpand ? item.id : null);
    if (willExpand) {
      ref.read(announcementControllerProvider.notifier).markRead(item.id);
    }
  }

  void _close() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  /// 「知道了」：从「我的」页重要提醒进入并聚焦该条时直接关闭弹层；
  void _acknowledge(Announcement item) {
    if (widget.initialExpandId == item.id) {
      _close();
      return;
    }
    setState(() => _expandedId = null);
  }

  Future<void> _openAction(Announcement item) async {
    final action = item.action;
    if (action == null) return;
    switch (action.type) {
      case AnnouncementActionType.plugins:
        Navigator.of(context).pop(AnnouncementSheetResult.plugins);
      case AnnouncementActionType.update:
        Navigator.of(context).pop(AnnouncementSheetResult.update);
      case AnnouncementActionType.url:
        final url = action.url;
        if (url == null) return;
        await _confirmAndOpenUrl(url);
    }
  }

  Future<void> _confirmAndOpenUrl(Uri url) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = KesongColors.of(dialogContext);
        return AlertDialog(
          backgroundColor: colors.surfaceSolid,
          title: const Text('打开外部链接？'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '将离开可颂音乐，打开以下官方链接：',
                style: Theme.of(dialogContext).textTheme.bodyMedium,
              ),
              const SizedBox(height: KesongSpace.sm),
              SelectableText(
                url.toString(),
                style: Theme.of(dialogContext).textTheme.bodySmall
                    ?.copyWith(color: colors.accentInk),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('打开'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    final opened = await ref.read(pluginHostProvider).openUrl(url.toString());
    if (!mounted || opened) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        persist: false,
        content: const Text('没能打开链接，可复制链接到浏览器访问'),
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () {
            Clipboard.setData(ClipboardData(text: url.toString()));
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(announcementControllerProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final now = ref.watch(announcementClockProvider)();
    _maybeAutoExpand(state);

    final unread = state.unreadCount;
    final canReadAll = unread > 0 && !state.isInitialLoading;

    return Padding(
      key: const Key('announcement-sheet'),
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.sm,
        KesongSpace.xl,
        KesongSpace.md,
      ),
      child: SingleChildScrollView(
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
            Row(
              children: <Widget>[
                Text(
                  '公告',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                if (unread > 0) ...<Widget>[
                  const SizedBox(width: 6),
                  _UnreadCountPill(
                    key: const Key('announcement-unread-pill'),
                    count: unread,
                  ),
                ],
                const Spacer(),
                _ReadAllPill(
                  key: const Key('announcement-read-all'),
                  enabled: canReadAll,
                  onTap: canReadAll
                      ? () => ref
                            .read(announcementControllerProvider.notifier)
                            .markAllRead()
                      : null,
                ),
                const SizedBox(width: 4),
                KesongIconButton(
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  filled: false,
                  size: 36,
                  iconSize: 18,
                  onTap: _close,
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              '来自可颂音乐的通知与更新 · 过期会自动收起',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                fontWeight: FontWeight.w600,
              ),
            ),
            if (state.offline && state.hasItems) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              _OfflineBar(
                key: const Key('announcement-offline-bar'),
                fetchedAt: state.fetchedAt,
                now: now,
                onRetry: () =>
                    ref.read(announcementControllerProvider.notifier).refresh(),
              ),
            ],
            const SizedBox(height: KesongSpace.sm),
            _buildBody(context, state, now),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AnnouncementState state,
    DateTime now,
  ) {
    if (state.isInitialLoading) {
      return const _DelayedSkeleton(key: Key('announcement-loading'));
    }
    if (state.phase == AnnouncementPhase.error && !state.hasItems) {
      return Padding(
        key: const Key('announcement-error'),
        padding: const EdgeInsets.only(bottom: KesongSpace.lg),
        child: KesongStateView(
          icon: Icons.cloud_off_rounded,
          mascot: KesongMascotPose.sad,
          title: '公告没加载出来',
          message: '网络好像开小差了。先照常听歌，稍后再试一次就好。',
          actionLabel: '重试',
          actionIcon: Icons.refresh_rounded,
          onAction: () =>
              ref.read(announcementControllerProvider.notifier).refresh(),
          compact: true,
        ),
      );
    }
    if (!state.hasItems) {
      return const Padding(
        key: Key('announcement-empty'),
        padding: EdgeInsets.only(bottom: KesongSpace.lg),
        child: KesongStateView(
          icon: Icons.campaign_rounded,
          mascot: KesongMascotPose.sun,
          title: '暂时没有公告',
          message: '有新动态会第一时间出现在这里，\n先去听首歌吧。',
          compact: true,
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < state.items.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          _AnnouncementCard(
            key: ValueKey<String>('announcement-card-${state.items[i].id}'),
            item: state.items[i],
            read: state.isRead(state.items[i].id),
            expanded: _expandedId == state.items[i].id,
            now: now,
            onToggle: () => _toggle(state.items[i]),
            onDismiss: () => _acknowledge(state.items[i]),
            onAction: () => _openAction(state.items[i]),
          ),
        ],
      ],
    );
  }
}

class _UnreadCountPill extends StatelessWidget {
  const _UnreadCountPill({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final label = count > 99 ? '99+ 条未读' : '$count 条未读';
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(Icons.campaign_rounded, size: 12, color: colors.accentInk),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.accentInk,
              fontWeight: FontWeight.w800,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReadAllPill extends StatelessWidget {
  const _ReadAllPill({super.key, required this.enabled, this.onTap});

  final bool enabled;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Opacity(
      opacity: enabled ? 1 : 0.42,
      child: KesongPressable(
        onTap: enabled ? onTap : null,
        haptic: false,
        scale: 0.96,
        semanticLabel: '全部已读',
        button: enabled,
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.pill),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.check_circle_rounded,
                size: 13,
                color: enabled ? colors.accentInk : colors.muted,
              ),
              const SizedBox(width: 4),
              Text(
                '全部已读',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.inkSoft,
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OfflineBar extends StatelessWidget {
  const _OfflineBar({
    super.key,
    required this.fetchedAt,
    required this.now,
    required this.onRetry,
  });

  final DateTime? fetchedAt;
  final DateTime now;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final background = Color.alphaBlend(
      colors.warmStart.withValues(alpha: dark ? 0.34 : 0.42),
      colors.surfaceSolid,
    );
    final dateText = fetchedAt == null
        ? ''
        : ' ${formatAnnouncementCacheDate(fetchedAt!, now: now)}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(13),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.wifi_off_rounded, size: 15, color: colors.accentInk),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '当前离线 · 显示$dateText缓存的内容',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: colors.ink,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          KesongPressable(
            onTap: onRetry,
            haptic: false,
            scale: 0.95,
            semanticLabel: '重试加载公告',
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                '重试',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.accentInk,
                  fontWeight: FontWeight.w800,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AnnouncementCard extends ConsumerWidget {
  const _AnnouncementCard({
    super.key,
    required this.item,
    required this.read,
    required this.expanded,
    required this.now,
    required this.onToggle,
    required this.onDismiss,
    required this.onAction,
  });

  final Announcement item;
  final bool read;
  final bool expanded;
  final DateTime now;
  final VoidCallback onToggle;
  final VoidCallback onDismiss;
  final VoidCallback onAction;

  IconData _actionIcon(AnnouncementActionType type) {
    return switch (type) {
      AnnouncementActionType.update => Icons.system_update_alt_rounded,
      AnnouncementActionType.plugins => Icons.extension_rounded,
      AnnouncementActionType.url => Icons.open_in_new_rounded,
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final reduceMotion = ref.watch(
      appSettingsProvider.select((settings) => settings.reduceMotion),
    );
    final important = item.isImportant;
    final skySoft = Color.alphaBlend(
      colors.coolStart.withValues(alpha: colors.isJelly ? 0.55 : 0.62),
      colors.surface,
    );

    final Color background;
    Gradient? gradient;
    Color borderColor;
    List<BoxShadow>? shadows;
    if (important) {
      gradient = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const <double>[0.0, 0.74],
        colors: <Color>[skySoft, colors.glassStrong],
      );
      background = colors.surface;
      borderColor = expanded
          ? colors.accent.withValues(alpha: 0.38)
          : colors.glassLine;
      shadows = <BoxShadow>[
        BoxShadow(
          color: expanded ? colors.shadowCard : colors.shadowSoft,
          blurRadius: expanded ? 20 : 12,
          offset: const Offset(0, 4),
        ),
      ];
    } else if (!read) {
      background = colors.glassStrong;
      borderColor = expanded
          ? colors.accent.withValues(alpha: 0.38)
          : colors.glassLine;
      shadows = <BoxShadow>[
        BoxShadow(
          color: expanded ? colors.shadowCard : colors.shadowSoft,
          blurRadius: expanded ? 20 : 12,
          offset: const Offset(0, 4),
        ),
      ];
    } else {
      background = colors.surface;
      borderColor = expanded
          ? colors.accent.withValues(alpha: 0.30)
          : colors.lineSoft;
      shadows = expanded
          ? <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ]
          : null;
    }

    final titleColor = expanded || !read ? colors.ink : colors.inkSoft;
    final bodyColor = expanded || !read ? colors.inkSoft : colors.muted;
    final duration = reduceMotion ? Duration.zero : KesongMotion.normal;

    return Container(
      decoration: BoxDecoration(
        color: gradient == null ? background : null,
        gradient: gradient,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
        boxShadow: shadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          KesongPressable(
            onTap: onToggle,
            haptic: false,
            scale: 0.995,
            semanticLabel: '${item.title}，${expanded ? '收起' : '展开'}',
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 11, 12, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      if (important) ...<Widget>[
                        Container(
                          height: 20,
                          padding: const EdgeInsets.symmetric(horizontal: 7),
                          decoration: BoxDecoration(
                            color: colors.surfaceSolid,
                            borderRadius: BorderRadius.circular(
                              KesongRadius.pill,
                            ),
                            border: Border.all(color: colors.glassLine),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Icon(
                                Icons.campaign_rounded,
                                size: 11,
                                color: colors.coolInk,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '重要',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.coolInk,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                      ],
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: titleColor,
                            fontWeight: expanded || !read
                                ? FontWeight.w800
                                : FontWeight.w700,
                          ),
                        ),
                      ),
                      if (!read) ...<Widget>[
                        const SizedBox(width: 5),
                        Container(
                          key: ValueKey<String>(
                            'announcement-unread-dot-${item.id}',
                          ),
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: colors.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                      const SizedBox(width: 3),
                      AnimatedRotation(
                        turns: expanded ? 0.5 : 0,
                        duration: duration,
                        curve: KesongMotion.standard,
                        child: Icon(
                          Icons.expand_more_rounded,
                          size: 18,
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  AnimatedSize(
                    duration: duration,
                    curve: KesongMotion.standard,
                    alignment: Alignment.topCenter,
                    child: Text(
                      item.body,
                      maxLines: expanded ? null : 2,
                      overflow: expanded
                          ? TextOverflow.visible
                          : TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: bodyColor,
                        height: 1.62,
                        fontWeight: FontWeight.w500,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(height: 7),
                  Text(
                    formatAnnouncementListTime(item.publishedAt, now: now),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                      fontWeight: FontWeight.w600,
                      fontSize: 10.5,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          ),
          if (expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 11),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: <Widget>[
                  Flexible(
                    child: KesongGhostButton(label: '知道了', onTap: onDismiss),
                  ),
                  if (item.action != null) ...<Widget>[
                    const SizedBox(width: 8),
                    Flexible(
                      child: KesongPrimaryButton(
                        key: ValueKey<String>('announcement-action-${item.id}'),
                        label: item.action!.label,
                        icon: _actionIcon(item.action!.type),
                        expand: false,
                        onTap: onAction,
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 冷启动没有缓存时延迟 300ms 再显示骨架，避免毫秒级返回时闪一下。
class _DelayedSkeleton extends StatefulWidget {
  const _DelayedSkeleton({super.key});

  @override
  State<_DelayedSkeleton> createState() => _DelayedSkeletonState();
}

class _DelayedSkeletonState extends State<_DelayedSkeleton> {
  Timer? _timer;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) setState(() => _visible = true);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return const SizedBox(height: 80);
    final colors = KesongColors.of(context);
    const rows = <List<double>>[
      <double>[0.40, 0.94, 0.68],
      <double>[0.34, 0.88, 0.54],
      <double>[0.46, 0.90, 0.73],
    ];
    return Column(
      key: const Key('announcement-skeleton'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (var i = 0; i < rows.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 13),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: colors.lineSoft),
            ),
            child: LayoutBuilder(
              builder: (context, box) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    for (var j = 0; j < rows[i].length; j++) ...<Widget>[
                      if (j > 0) const SizedBox(height: 9),
                      KesongSkeleton(
                        width: box.maxWidth * rows[i][j],
                        height: 10,
                        radius: KesongRadius.pill,
                      ),
                    ],
                  ],
                );
              },
            ),
          ),
        ],
      ],
    );
  }
}
