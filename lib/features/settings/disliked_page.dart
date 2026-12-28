import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/active_account.dart';
import '../account/plugin_account_cloud.dart';
import '../player/dislike_controller.dart';
import '../player/models/disliked_track.dart';

/// 「不喜欢的歌」管理页：查看、单首恢复推荐、清空。
///
/// 每个平台账号各自一份列表：登录哪个平台的账号，这份列表就是该平台官方
/// 「不喜欢」的镜像，增删只会同步到当前账号，不会写到其他平台。
class DislikedPage extends ConsumerStatefulWidget {
  const DislikedPage({super.key});

  @override
  ConsumerState<DislikedPage> createState() => _DislikedPageState();
}

class _DislikedPageState extends ConsumerState<DislikedPage> {
  final Set<String> _busy = <String>{};

  String _entryKey(DislikedTrack entry) =>
      '${entry.ref}|${entry.title}|${entry.artist}|${entry.at}';

  Future<void> _restore(DislikedTrack entry) async {
    final key = _entryKey(entry);
    if (_busy.contains(key)) return;
    setState(() => _busy.add(key));
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(dislikeControllerProvider.notifier).undislikeEntry(entry);
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('已恢复推荐《${entry.title}》')));
    } catch (error) {
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('恢复没成功：$error')));
    } finally {
      if (mounted) setState(() => _busy.remove(key));
    }
  }

  Future<void> _clearAll() async {
    final label = ref.read(activeAccountProvider).sourceName;
    final syncSupported = ref.read(dislikeSyncSupportedProvider);
    final dialogText = syncSupported
        ? '清空后这些歌会重新参与私人 FM 和每日推荐；已登录时会一并清掉$label账号里的「不喜欢」。'
        : '清空后这些歌会重新参与私人 FM 和每日推荐。';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清空不喜欢的歌？'),
        content: Text(dialogText),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await ref.read(dislikeControllerProvider.notifier).clearAll();
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('已清空，这些歌会重新参与推荐')));
    } catch (error) {
      if (!mounted) return;
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('清空没成功：$error')));
    }
  }

  Future<void> _retrySync() async {
    await ref.read(dislikeControllerProvider.notifier).refreshFromAccount();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final dislike = ref.watch(dislikeControllerProvider);
    final loggedIn = ref.watch(
      activeAccountProvider.select((state) => state.state.isLoggedIn),
    );
    final syncSupported = ref.watch(dislikeSyncSupportedProvider);
    final label = ref.watch(
      activeAccountProvider.select((state) => state.sourceName),
    );
    final entries = dislike.items;

    final String subtitle;
    if (entries.isEmpty) {
      subtitle = syncSupported
          ? '标过「不喜欢」的歌会收在这里，并同步$label账号'
          : loggedIn
          ? '标过「不喜欢」的歌会收在这里，当前账号仅在本机生效'
          : '标过「不喜欢」的歌会收在这里，仅本机生效';
    } else {
      final synced = entries.where((entry) => entry.synced).length;
      subtitle = !syncSupported
          ? '共 ${entries.length} 首 · 仅本机生效'
          : synced == entries.length
          ? '共 ${entries.length} 首 · 已同步$label账号'
          : '共 ${entries.length} 首 · $synced 首已同步，其余仅本机生效';
    }

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        colors: colors,
        theme: theme,
        dislike: dislike,
        entries: entries,
        subtitle: subtitle,
        loggedIn: loggedIn,
        label: label,
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: KesongPageHeader(
                  title: '不喜欢的歌',
                  subtitle: subtitle,
                  trailing: entries.isEmpty
                      ? null
                      : TextButton(
                          onPressed: _clearAll,
                          child: const Text('清空'),
                        ),
                ),
              ),
              if (dislike.syncing)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: KesongGutter.page),
                  child: LinearProgressIndicator(minHeight: 2),
                ),
              if (dislike.syncError != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.xs,
                    KesongGutter.page,
                    0,
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '账号同步没成功：${dislike.syncError}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: loggedIn ? _retrySync : null,
                        child: const Text('重试'),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: entries.isEmpty
                    ? KesongStateView(
                        icon: Icons.thumb_down_outlined,
                        mascot: KesongMascotPose.sad,
                        title: '还没有不喜欢的歌',
                        message:
                            '在播放页点「不喜欢」，或在歌曲的更多操作里选择「不喜欢这首歌」，它们会收在这里，随时可以恢复推荐。',
                        actionLabel: '去听几首歌',
                        actionIcon: Icons.search_rounded,
                        onAction: () => context.go('/search'),
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          12,
                          KesongSpace.md,
                          12,
                          120,
                        ),
                        children: <Widget>[
                          KesongCard(
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            child: Column(
                              children: <Widget>[
                                for (final entry in entries)
                                  _DislikedRow(
                                    key: ValueKey<String>(_entryKey(entry)),
                                    entry: entry,
                                    busy: _busy.contains(_entryKey(entry)),
                                    onRestore: () => _restore(entry),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: KesongSpace.sm),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: KesongSpace.xs,
                            ),
                            child: Text(
                              loggedIn
                                  ? '这里的增删会同步到$label账号的「不喜欢」；恢复推荐后，这些歌会重新出现在私人 FM 与每日推荐里。'
                                  : '未登录时只在本机生效；登录$label账号后会把能匹配到的歌补传到官方「不喜欢」。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLandscape(
    BuildContext context, {
    required KesongColors colors,
    required ThemeData theme,
    required DislikeState dislike,
    required List<DislikedTrack> entries,
    required String subtitle,
    required bool loggedIn,
    required String label,
  }) {
    final synced = entries.where((entry) => entry.synced).length;
    final note = loggedIn
        ? '这里的增删会同步到$label账号的「不喜欢」；恢复推荐后，这些歌会重新出现在私人 FM 与每日推荐里。'
        : '未登录时只在本机生效；登录$label账号后会把能匹配到的歌补传到官方「不喜欢」。';

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          left: false,
          right: false,
          child: KesongLandscapeSecondaryScaffold(
            title: '不喜欢的歌',
            subtitle: subtitle,
            actions: <Widget>[
              if (entries.isNotEmpty)
                KesongLandscapeActionPill(
                  key: const ValueKey<String>('dislikes-landscape-clear'),
                  label: '清空',
                  icon: Icons.delete_outline_rounded,
                  tone: KesongLandscapeActionTone.danger,
                  onTap: _clearAll,
                ),
            ],
            leftWidth: 222,
            left: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  KesongCard(
                    padding: const EdgeInsets.all(KesongSpace.md),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: colors.isJelly
                          ? <Color>[colors.sageStart, colors.coolStart]
                          : <Color>[colors.warmStart, colors.warmEnd],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            const KesongMascot(
                              pose: KesongMascotPose.sad,
                              size: 48,
                            ),
                            const SizedBox(width: KesongSpace.xs),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(
                                    '已标不喜欢',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.inkSoft,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    '${entries.length} 首',
                                    style: theme.textTheme.headlineSmall
                                        ?.copyWith(
                                          fontWeight: FontWeight.w800,
                                          height: 1.15,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        if (entries.isNotEmpty) ...<Widget>[
                          const SizedBox(height: KesongSpace.sm),
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: _StatCell(
                                  label: '已同步',
                                  value: '$synced',
                                ),
                              ),
                              Expanded(
                                child: _StatCell(
                                  label: '仅本机',
                                  value: '${entries.length - synced}',
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: KesongSpace.sm),
                        Text(
                          '恢复推荐后，这些歌会重新参与私人 FM 与每日推荐。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.inkSoft,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (dislike.syncing)
                    Padding(
                      padding: const EdgeInsets.only(top: KesongSpace.xs),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                        child: const LinearProgressIndicator(minHeight: 4),
                      ),
                    ),
                  if (dislike.syncError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: KesongSpace.xs),
                      child: KesongCard(
                        padding: const EdgeInsets.symmetric(
                          horizontal: KesongSpace.sm,
                          vertical: 4,
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Text(
                                '账号同步没成功：${dislike.syncError}',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.danger,
                                  fontSize: 11,
                                ),
                              ),
                            ),
                            KesongPressable(
                              onTap: loggedIn ? _retrySync : null,
                              haptic: false,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  minWidth: KesongTouch.minTarget,
                                  minHeight: KesongTouch.minTarget,
                                ),
                                child: Center(
                                  child: Text(
                                    '重试',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.accentInk,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: KesongSpace.xs),
                  KesongCard(
                    padding: const EdgeInsets.all(KesongSpace.sm),
                    child: Text(
                      note,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                        fontSize: 11,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            child: entries.isEmpty
                ? KesongLandscapeStatePane(
                    child: KesongStateView(
                      compact: true,
                      icon: Icons.thumb_down_outlined,
                      mascot: KesongMascotPose.sad,
                      title: '还没有不喜欢的歌',
                      message:
                          '在播放页点「不喜欢」，或在歌曲的更多操作里选择「不喜欢这首歌」，它们会收在这里，随时可以恢复推荐。',
                      actionLabel: '去听几首歌',
                      actionIcon: Icons.search_rounded,
                      onAction: () => context.go('/search'),
                    ),
                  )
                : ListView.builder(
                    key: const ValueKey<String>('dislikes-landscape-list'),
                    padding: const EdgeInsets.only(bottom: 4),
                    itemCount: entries.length,
                    itemBuilder: (context, index) {
                      final entry = entries[index];
                      final key = _entryKey(entry);
                      return _DislikedLandscapeRow(
                        key: ValueKey<String>(key),
                        entry: entry,
                        busy: _busy.contains(key),
                        onRestore: () => _restore(entry),
                      );
                    },
                  ),
          ),
        ),
      ),
    );
  }
}

class _StatCell extends StatelessWidget {
  const _StatCell({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          value,
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w800,
            color: colors.ink,
          ),
        ),
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.inkSoft,
            fontSize: 10,
          ),
        ),
      ],
    );
  }
}

class _DislikedLandscapeRow extends StatelessWidget {
  const _DislikedLandscapeRow({
    super.key,
    required this.entry,
    required this.busy,
    required this.onRestore,
  });

  final DislikedTrack entry;
  final bool busy;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final title = entry.title.isEmpty ? '未知歌曲' : entry.title;
    final artist = entry.artist.isEmpty ? '未知歌手' : entry.artist;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Container(
        height: 46,
        padding: const EdgeInsets.only(left: 8),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(KesongRadius.md),
          border: Border.all(color: colors.lineSoft),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: colors.surfaceSoft,
                borderRadius: BorderRadius.circular(KesongRadius.xs),
              ),
              child: Icon(
                Icons.thumb_down_outlined,
                size: 16,
                color: colors.muted,
              ),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    entry.synced ? '$artist · 已同步' : '$artist · 仅本机',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                      fontSize: 10,
                      height: 1.25,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Semantics(
              button: true,
              enabled: !busy,
              label: '把${entry.title}恢复推荐',
              child: KesongPressable(
                onTap: busy ? null : onRestore,
                haptic: false,
                scale: 0.95,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: KesongTouch.minTarget,
                    minHeight: KesongTouch.minTarget,
                  ),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: busy ? colors.surfaceSoft : colors.accentSoft,
                        borderRadius: BorderRadius.circular(KesongRadius.pill),
                      ),
                      child: Text(
                        busy ? '恢复中…' : '恢复推荐',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: busy ? colors.muted : colors.accentInk,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 2),
          ],
        ),
      ),
    );
  }
}

class _DislikedRow extends StatelessWidget {
  const _DislikedRow({
    super.key,
    required this.entry,
    required this.busy,
    required this.onRestore,
  });

  final DislikedTrack entry;
  final bool busy;
  final VoidCallback onRestore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.sm,
        vertical: 4,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.surfaceSoft,
              borderRadius: BorderRadius.circular(KesongRadius.sm),
            ),
            child: Icon(
              Icons.thumb_down_outlined,
              size: 19,
              color: colors.muted,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  entry.title.isEmpty ? '未知歌曲' : entry.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: 2),
                Text(
                  entry.artist.isEmpty ? '未知歌手' : entry.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            button: true,
            enabled: !busy,
            label: '把${entry.title}恢复推荐',
            child: KesongPressable(
              onTap: busy ? null : onRestore,
              haptic: false,
              scale: 0.95,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: busy ? colors.surfaceSoft : colors.accentSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                ),
                child: Text(
                  busy ? '恢复中…' : '恢复推荐',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: busy ? colors.muted : colors.accentInk,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
