import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_playlist_cover.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../../../core/widgets/kesong_mascot.dart';
import '../../../core/widgets/kesong_state_view.dart';
import '../../account/active_account.dart';
import '../../account/cloud_library_controller.dart';
import '../../account/models/account_models.dart';
import '../../player/models/track.dart';

/// 新建账号歌单输入框，返回去掉首尾空格的名称。
Future<String?> showPlaylistNameDialog(
  BuildContext context, {
  required String title,
  String initialName = '',
  String confirmLabel = '创建',
}) {
  final controller = TextEditingController(text: initialName);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      final colors = KesongColors.of(dialogContext);
      return AlertDialog(
        backgroundColor: colors.surfaceSolid,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KesongRadius.xl),
        ),
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 24,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: '给歌单起个名字',
            counterText: '',
            filled: true,
            fillColor: colors.surfaceSoft,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(KesongRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (value) {
            final name = value.trim();
            if (name.isNotEmpty) Navigator.of(dialogContext).pop(name);
          },
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              final name = controller.text.trim();
              if (name.isNotEmpty) Navigator.of(dialogContext).pop(name);
            },
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
}

/// 把一首歌加入酷狗账号歌单；未登录先引导登录，也可当场新建账号歌单。
Future<void> showAddToPlaylistSheet(BuildContext context, Track track) async {
  final result = await showModalBottomSheet<_PickResult>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        _AddToCloudPlaylistSheet(track: track, hostContext: context),
  );
  if (result == null || !context.mounted) return;
  final message = result.added
      ? '已把 1 首加入「${result.playlistName}」'
      : '这首歌已经在「${result.playlistName}」里了';
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));
}

class _PickResult {
  const _PickResult(this.playlistName, {required this.added});
  final String playlistName;
  final bool added;
}

class _AddToCloudPlaylistSheet extends ConsumerStatefulWidget {
  const _AddToCloudPlaylistSheet({
    required this.track,
    required this.hostContext,
  });

  final Track track;
  final BuildContext hostContext;

  @override
  ConsumerState<_AddToCloudPlaylistSheet> createState() =>
      _AddToCloudPlaylistSheetState();
}

class _AddToCloudPlaylistSheetState
    extends ConsumerState<_AddToCloudPlaylistSheet> {
  String? _busyId;
  String? _error;

  Future<void> _createAndAdd() async {
    if (_busyId != null) return;
    final name = await showPlaylistNameDialog(context, title: '新建账号歌单');
    if (name == null || !mounted) return;
    setState(() {
      _busyId = '__create__';
      _error = null;
    });
    try {
      final cloud = ref.read(cloudLibraryControllerProvider.notifier);
      final playlist = await cloud.createPlaylist(name);
      if (!mounted) return;
      final added = await cloud.addTrackToPlaylist(widget.track, playlist);
      if (!mounted) return;
      Navigator.of(context).pop(_PickResult(playlist.name, added: added));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busyId = null;
        _error = '$error';
      });
    }
  }

  Future<void> _pick(CloudPlaylist playlist) async {
    if (_busyId != null) return;
    setState(() {
      _busyId = playlist.listid;
      _error = null;
    });
    try {
      final added = await ref
          .read(cloudLibraryControllerProvider.notifier)
          .addTrackToPlaylist(widget.track, playlist);
      if (!mounted) return;
      Navigator.of(context).pop(_PickResult(playlist.name, added: added));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _busyId = null;
        _error = '$error';
      });
    }
  }

  Future<void> _login() async {
    final host = widget.hostContext;
    Navigator.of(context).pop();
    if (!host.mounted) return;
    await showActiveLoginSheet(host);
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final account = ref.watch(activeAccountProvider).state;
    final cloud = ref.watch(cloudLibraryControllerProvider);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
    final own = cloud.ownPlaylists;
    final liked = cloud.likedPlaylist;
    final busy = _busyId != null;
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: colors.surfaceSolid,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(KesongRadius.xxl),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: colors.line,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                KesongGutter.page,
                KesongSpace.md,
                KesongSpace.sm,
                KesongSpace.xs,
              ),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('加入账号歌单', style: theme.textTheme.titleLarge),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.track.title} · ${widget.track.artist}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: busy ? null : () => Navigator.of(context).pop(),
                    icon: Icon(Icons.close_rounded, color: colors.inkSoft),
                  ),
                ],
              ),
            ),
            if (!account.isLoggedIn)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  0,
                  KesongGutter.page,
                  KesongSpace.lg,
                ),
                child: KesongStateView(
                  compact: true,
                  icon: Icons.cloud_outlined,
                  mascot: KesongMascotPose.sun,
                  title: '登录后同步账号歌单',
                  message: '登录酷狗账号后，收藏和歌单都会保存到云端。',
                  actionLabel: '去登录',
                  onAction: _login,
                ),
              )
            else ...<Widget>[
              if (_error != null)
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
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.danger,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              if (busy)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: KesongGutter.page,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                    child: LinearProgressIndicator(
                      minHeight: 2,
                      color: colors.accentInk,
                      backgroundColor: colors.surfaceSoft,
                    ),
                  ),
                ),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.xs,
                    KesongGutter.page,
                    KesongSpace.md,
                  ),
                  children: <Widget>[
                    _PlaylistActionRow(
                      icon: Icons.add_rounded,
                      title: '新建账号歌单',
                      subtitle: '新建后直接把这首歌放进去',
                      busy: _busyId == '__create__',
                      onTap: busy ? null : _createAndAdd,
                    ),
                    if (cloud.listsLoading && cloud.playlists.isEmpty)
                      const _PlaylistPickSkeleton()
                    else if (cloud.listsError != null &&
                        cloud.playlists.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: KesongSpace.xs),
                        child: KesongStateView(
                          compact: true,
                          icon: Icons.cloud_off_rounded,
                          mascot: KesongMascotPose.sad,
                          title: '账号歌单没读到',
                          message: cloud.listsError!,
                          actionLabel: '重试',
                          onAction: () => ref
                              .read(cloudLibraryControllerProvider.notifier)
                              .refreshAll(),
                        ),
                      )
                    else ...<Widget>[
                      const SizedBox(height: KesongSpace.xs),
                      if (liked != null)
                        _PlaylistPickRow(
                          playlist: liked,
                          busy: _busyId == liked.listid,
                          onTap: busy ? null : () => _pick(liked),
                        ),
                      for (final playlist in own)
                        _PlaylistPickRow(
                          playlist: playlist,
                          busy: _busyId == playlist.listid,
                          onTap: busy ? null : () => _pick(playlist),
                        ),
                      if (own.isEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            '还没有自己的账号歌单，新建一张就会自动同步到酷狗。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PlaylistActionRow extends StatelessWidget {
  const _PlaylistActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      child: Container(
        constraints: const BoxConstraints(minHeight: KesongTouch.comfortable),
        padding: const EdgeInsets.symmetric(
          horizontal: KesongSpace.sm,
          vertical: 8,
        ),
        decoration: BoxDecoration(
          color: colors.accentSoft.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(KesongRadius.md),
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: colors.accentInk,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: colors.onAccent, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (busy)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.chevron_right_rounded, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

class _PlaylistPickRow extends StatelessWidget {
  const _PlaylistPickRow({
    required this.playlist,
    required this.onTap,
    this.busy = false,
  });

  final CloudPlaylist playlist;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: <Widget>[
            SizedBox(
              width: 42,
              height: 42,
              child: KesongPlaylistCover(
                name: playlist.name,
                cover: playlist.cover,
                isLike: playlist.isLike,
                radius: 11,
                iconSize: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    playlist.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${playlist.count} 首',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            if (busy)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            else
              Icon(Icons.add_rounded, color: colors.accentInk, size: 20),
          ],
        ),
      ),
    );
  }
}

/// 加入歌单弹层里账号歌单加载时的占位骨架。
class _PlaylistPickSkeleton extends StatelessWidget {
  const _PlaylistPickSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      key: const ValueKey<String>('playlist-pick-skeleton'),
      children: <Widget>[
        const SizedBox(height: KesongSpace.xs),
        for (var i = 0; i < 3; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: <Widget>[
                const KesongSkeleton(width: 42, height: 42, radius: 11),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: const <Widget>[
                      KesongSkeleton(width: 110, height: 14),
                      SizedBox(height: 6),
                      KesongSkeleton(width: 64, height: 11),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
