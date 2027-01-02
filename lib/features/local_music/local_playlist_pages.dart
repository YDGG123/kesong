import 'package:go_router/go_router.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/diagnostics/kesong_navigation_log.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_state_view.dart';
import '../account/widgets/account_track_tile.dart';
import '../player/models/track.dart';
import '../player/player_controller.dart';
import '../player/widgets/mini_player.dart';
import '../player/widgets/player_sheets.dart';
import 'local_music_controller.dart';
import 'local_music_models.dart';
import 'local_playlist_controller.dart';
import 'local_playlist_models.dart';

Future<String?> _showNameDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  required String confirmLabel,
  String hint = '给歌单起个名字',
  String keyPrefix = 'local-playlist-dialog',
}) {
  final controller = TextEditingController(text: initial);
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
          key: Key('$keyPrefix-input'),
          controller: controller,
          autofocus: true,
          maxLength: 24,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: hint,
            counterText: '',
            filled: true,
            fillColor: colors.surfaceSoft,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(KesongRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
          onSubmitted: (value) {
            final text = value.trim();
            if (text.isNotEmpty) Navigator.of(dialogContext).pop(text);
          },
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            key: Key('$keyPrefix-confirm'),
            onPressed: () {
              final text = controller.text.trim();
              if (text.isNotEmpty) Navigator.of(dialogContext).pop(text);
            },
            child: Text(confirmLabel),
          ),
        ],
      );
    },
  );
}

/// 新建本地歌单对话框，返回创建好的歌单（取消返回 null）。
Future<LocalPlaylist?> createLocalPlaylistInteractively(
  BuildContext context,
  WidgetRef ref,
) async {
  final name = await _showNameDialog(
    context,
    title: '新建本地歌单',
    confirmLabel: '创建',
  );
  if (name == null) return null;
  return ref
      .read(localPlaylistsControllerProvider.notifier)
      .createPlaylist(name);
}

/// 本地音乐页的「歌单」页签：展示本地歌单列表并提供新建入口。
class LocalPlaylistsTab extends ConsumerWidget {
  const LocalPlaylistsTab({super.key, this.landscape = false});

  final bool landscape;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(localPlaylistsControllerProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final playlists = state.playlists;

    final cards = <Widget>[
      Row(
        children: <Widget>[
          Expanded(
            child: Text(
              playlists.isEmpty
                  ? '本地歌单只存在这台手机上，不会同步到账号'
                  : '共 ${playlists.length} 个本地歌单 · 仅本机保存',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
          ),
          const SizedBox(width: 8),
          // 按内容自适应宽度（minWidth 120 + 左右内边距），避免固定窄宽度把
          // 「新建歌单」压成「+ 新…」。
          KesongPrimaryButton(
            key: const Key('local-playlist-create'),
            label: '新建歌单',
            icon: Icons.add_rounded,
            expand: false,
            onTap: () => createLocalPlaylistInteractively(context, ref),
          ),
        ],
      ),
      const SizedBox(height: KesongSpace.md),
      if (playlists.isEmpty)
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.lg),
          child: KesongStateView(
            icon: Icons.queue_music_rounded,
            mascot: KesongMascotPose.sleep,
            title: '还没有本地歌单',
            message: '新建歌单后，可以在歌曲的更多菜单里把本地歌曲加进来。',
            compact: landscape,
          ),
        )
      else
        KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: <Widget>[
              for (final playlist in playlists)
                _PlaylistRow(
                  key: Key('local-playlist-item-${playlist.id}'),
                  playlist: playlist,
                  onTap: () =>
                      context.push('/local-music/playlist/${playlist.id}'),
                ),
            ],
          ),
        ),
    ];

    return ListView(
      key: const ValueKey<String>('local-playlists-list'),
      padding: EdgeInsets.fromLTRB(
        landscape ? 0 : KesongGutter.page,
        KesongSpace.sm,
        landscape ? 0 : KesongGutter.page,
        landscape ? 12 : 24,
      ),
      children: cards,
    );
  }
}

class _PlaylistRow extends StatelessWidget {
  const _PlaylistRow({super.key, required this.playlist, required this.onTap});

  final LocalPlaylist playlist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return KesongPressable(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KesongSpace.md,
          vertical: 10,
        ),
        child: Row(
          children: <Widget>[
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.queue_music_rounded, color: colors.accentInk),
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
            Icon(Icons.chevron_right_rounded, color: colors.muted),
          ],
        ),
      ),
    );
  }
}

/// 本地歌单详情页：播放全部 / 随机播放、移除曲目、添加歌曲、改名与删除歌单。
class LocalPlaylistDetailPage extends ConsumerWidget {
  const LocalPlaylistDetailPage({super.key, required this.playlistId});

  final String playlistId;

  Future<void> _play(
    BuildContext context,
    WidgetRef ref,
    List<LocalMusicTrack> tracks,
    int index, {
    bool shuffle = false,
  }) async {
    if (tracks.isEmpty) return;
    var at = index;
    var items = tracks;
    if (shuffle) {
      final order = List<int>.generate(tracks.length, (i) => i)..shuffle();
      items = <LocalMusicTrack>[for (final i in order) tracks[i]];
      at = 0;
    }
    final queue = <Track>[for (final item in items) item.toTrack()];
    await ref
        .read(playerControllerProvider.notifier)
        .playTrack(queue[at], queue: queue, index: at, origin: 'local');
    if (!context.mounted) return;
    await openKesongPlayer<void>(context, 'local_playlist');
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final state = ref.read(localPlaylistsControllerProvider);
    final target = state.byId(playlistId);
    if (target == null) return;
    final name = await _showNameDialog(
      context,
      title: '重命名歌单',
      initial: target.name,
      confirmLabel: '保存',
    );
    if (name == null) return;
    await ref
        .read(localPlaylistsControllerProvider.notifier)
        .renamePlaylist(playlistId, name);
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final colors = KesongColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: colors.surfaceSolid,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KesongRadius.xl),
        ),
        title: const Text('删除这个本地歌单？'),
        content: const Text('只会移除歌单本身，不会删除手机里的音频文件。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('local-playlist-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(localPlaylistsControllerProvider.notifier)
        .deletePlaylist(playlistId);
    if (!context.mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/local-music');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final playlistsState = ref.watch(localPlaylistsControllerProvider);
    final playlist = playlistsState.byId(playlistId);
    final allTracks = ref.watch(
      localMusicControllerProvider.select((s) => s.tracks),
    );
    final hasPlayer = ref.watch(
      playerControllerProvider.select((s) => s.hasTrack),
    );
    final landscape = kesongIsCompactLandscape(context);

    if (playlist == null) {
      return Scaffold(
        backgroundColor: colors.bg,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
        ),
        body: Center(
          child: KesongStateView(
            icon: Icons.playlist_remove_rounded,
            title: '歌单不存在或已删除',
            message: '返回本地音乐页重新选择歌单。',
            actionLabel: '返回',
            onAction: () => context.canPop() ? context.pop() : null,
          ),
        ),
      );
    }

    final tracks = resolveLocalPlaylistTracks(playlist, allTracks);
    final actions = <Widget>[
      TextButton(
        key: const Key('local-playlist-add-songs'),
        onPressed: () => showLocalPlaylistAddTracksSheet(context, playlistId),
        child: const Text('添加歌曲'),
      ),
      TextButton(
        key: const Key('local-playlist-rename'),
        onPressed: () => _rename(context, ref),
        child: const Text('改名'),
      ),
      IconButton(
        key: const Key('local-playlist-delete'),
        tooltip: '删除歌单',
        onPressed: () => _delete(context, ref),
        icon: const Icon(Icons.delete_outline_rounded),
      ),
    ];

    final bodyContent = _buildBody(
      context,
      ref,
      playlist,
      tracks,
      landscape: landscape,
      onPlay: (index) => _play(context, ref, tracks, index),
      onShuffle: () => _play(context, ref, tracks, 0, shuffle: true),
      onRemove: (track) => ref
          .read(localPlaylistsControllerProvider.notifier)
          .removeTrack(playlistId, track.path),
      theme: theme,
    );

    if (landscape) {
      return Scaffold(
        backgroundColor: colors.bg,
        body: KesongLandscapeSecondaryScaffold(
          title: playlist.name,
          subtitle: '本地歌单 · ${tracks.length} 首（仅本机保存）',
          actions: <Widget>[
            KesongLandscapeActionPill(
              key: const Key('land-local-playlist-add'),
              label: '添加歌曲',
              icon: Icons.playlist_add_rounded,
              onTap: () => showLocalPlaylistAddTracksSheet(context, playlistId),
            ),
            KesongLandscapeActionPill(
              key: const Key('land-local-playlist-rename'),
              label: '改名',
              icon: Icons.edit_outlined,
              onTap: () => _rename(context, ref),
            ),
            KesongLandscapeActionPill(
              key: const Key('land-local-playlist-delete'),
              label: '删除',
              icon: Icons.delete_outline_rounded,
              onTap: () => _delete(context, ref),
            ),
          ],
          leftWidth: 200,
          left: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              KesongPrimaryButton(
                label: '播放全部',
                icon: Icons.play_arrow_rounded,
                onTap: tracks.isEmpty
                    ? null
                    : () => _play(context, ref, tracks, 0),
              ),
              const SizedBox(height: KesongSpace.xs),
              KesongGhostButton(
                label: '随机播放',
                icon: Icons.shuffle_rounded,
                expand: true,
                onTap: tracks.isEmpty
                    ? null
                    : () => _play(context, ref, tracks, 0, shuffle: true),
              ),
              const SizedBox(height: KesongSpace.sm),
              Text(
                '本地歌单不会同步到任何账号。',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                ),
              ),
            ],
          ),
          child: bodyContent,
        ),
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: SafeArea(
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
                title: playlist.name,
                subtitle: '本地歌单 · ${tracks.length} 首（仅本机保存）',
                trailing: Wrap(spacing: 0, children: actions),
              ),
            ),
            Expanded(child: bodyContent),
          ],
        ),
      ),
      bottomNavigationBar: hasPlayer
          ? const SafeArea(
              top: false,
              child: Padding(
                padding: EdgeInsets.only(bottom: 10),
                child: MiniPlayer(),
              ),
            )
          : null,
    );
  }

  Widget _buildBody(
    BuildContext context,
    WidgetRef ref,
    LocalPlaylist playlist,
    List<LocalMusicTrack> tracks, {
    required bool landscape,
    required ValueChanged<int> onPlay,
    required VoidCallback onShuffle,
    required ValueChanged<LocalMusicTrack> onRemove,
    required ThemeData theme,
  }) {
    final list = ListView(
      key: const ValueKey<String>('local-playlist-detail-list'),
      padding: EdgeInsets.fromLTRB(
        landscape ? 0 : KesongGutter.page,
        KesongSpace.md,
        landscape ? 0 : KesongGutter.page,
        landscape ? 12 : 24,
      ),
      children: <Widget>[
        if (!landscape)
          Row(
            children: <Widget>[
              Expanded(
                child: KesongGhostButton(
                  label: '随机播放',
                  icon: Icons.shuffle_rounded,
                  expand: true,
                  onTap: tracks.isEmpty ? null : onShuffle,
                ),
              ),
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: KesongPrimaryButton(
                  label: '播放全部',
                  icon: Icons.play_arrow_rounded,
                  onTap: tracks.isEmpty ? null : () => onPlay(0),
                ),
              ),
            ],
          ),
        if (tracks.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: KesongCard(
              padding: const EdgeInsets.all(KesongSpace.lg),
              child: KesongStateView(
                icon: Icons.music_note_rounded,
                title: '歌单里还没有歌曲',
                message: '点右上角「添加歌曲」挑几首本地歌进来。',
                actionLabel: '添加歌曲',
                onAction: () =>
                    showLocalPlaylistAddTracksSheet(context, playlist.id),
                compact: landscape,
              ),
            ),
          )
        else ...<Widget>[
          if (!landscape) const SizedBox(height: KesongSpace.md),
          KesongCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              children: <Widget>[
                for (var i = 0; i < tracks.length; i++)
                  _PlaylistTrackRow(
                    key: Key('local-playlist-track-${tracks[i].path}'),
                    track: tracks[i],
                    onTap: () => onPlay(i),
                    onRemove: () => onRemove(tracks[i]),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
    return landscape ? ClipRect(child: list) : list;
  }
}

class _PlaylistTrackRow extends StatelessWidget {
  const _PlaylistTrackRow({
    super.key,
    required this.track,
    required this.onTap,
    required this.onRemove,
  });

  final LocalMusicTrack track;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return AccountTrackTile(
      track: track.toTrack(),
      onTap: onTap,
      showMore: false,
      trailing: IconButton(
        key: Key('local-playlist-remove-${track.id}'),
        tooltip: '从歌单移除',
        onPressed: onRemove,
        icon: const Icon(Icons.remove_circle_outline_rounded, size: 20),
      ),
    );
  }
}

/// 加入本地歌单的选择弹层：已有歌单列表 + 新建歌单。
Future<void> showLocalPlaylistPickerSheet(
  BuildContext context,
  LocalMusicTrack track,
) async {
  final ref = ProviderScope.containerOf(context, listen: false);
  await ref.read(localPlaylistsControllerProvider.notifier).ensureLoaded();
  if (!context.mounted) return;
  await showKesongSheet<void>(
    context: context,
    builder: (sheetContext) {
      return Consumer(
        builder: (context, ref, child) {
          final state = ref.watch(localPlaylistsControllerProvider);
          final colors = KesongColors.of(context);
          final theme = Theme.of(context);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('加入本地歌单', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(
                    '仅保存在这台手机上，不上传、不参与账号歌单同步。',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final p in state.playlists)
                          Material(
                            color: Colors.transparent,
                            child: ListTile(
                              key: Key('local-playlist-pick-${p.id}'),
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                Icons.queue_music_rounded,
                                color: colors.accentInk,
                              ),
                              title: Text(p.name),
                              subtitle: Text('${p.count} 首'),
                              onTap: () async {
                                final added = await ref
                                    .read(
                                      localPlaylistsControllerProvider.notifier,
                                    )
                                    .addTracks(p.id, <LocalMusicTrack>[track]);
                                if (!sheetContext.mounted) return;
                                Navigator.of(sheetContext).pop();
                                if (!context.mounted) return;
                                ScaffoldMessenger.maybeOf(context)
                                  ?..hideCurrentSnackBar()
                                  ..showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        added > 0
                                            ? '已加入「${p.name}」'
                                            : '「${p.name}」里已经有这首歌了',
                                      ),
                                    ),
                                  );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  KesongPrimaryButton(
                    key: const Key('local-playlist-pick-create'),
                    label: '新建歌单并加入',
                    icon: Icons.add_rounded,
                    onTap: () async {
                      final name = await _showNameDialog(
                        context,
                        title: '新建本地歌单',
                        confirmLabel: '创建',
                      );
                      if (name == null || !sheetContext.mounted) return;
                      final created = await ref
                          .read(localPlaylistsControllerProvider.notifier)
                          .createPlaylist(name);
                      if (created == null || !sheetContext.mounted) return;
                      await ref
                          .read(localPlaylistsControllerProvider.notifier)
                          .addTracks(created.id, <LocalMusicTrack>[track]);
                      if (!sheetContext.mounted) return;
                      Navigator.of(sheetContext).pop();
                      if (!context.mounted) return;
                      ScaffoldMessenger.maybeOf(context)
                        ?..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(content: Text('已新建「$name」并加入')),
                        );
                    },
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// 往指定歌单添加本地歌曲（多选）。
Future<void> showLocalPlaylistAddTracksSheet(
  BuildContext context,
  String playlistId,
) async {
  await showKesongSheet<void>(
    context: context,
    builder: (sheetContext) => Consumer(
      builder: (context, ref, child) {
        final all = ref.watch(
          localMusicControllerProvider.select((s) => s.tracks),
        );
        final playlist = ref.watch(
          localPlaylistsControllerProvider.select((s) => s.byId(playlistId)),
        );
        final existing = playlist?.paths.toSet() ?? <String>{};
        final candidates = <LocalMusicTrack>[
          for (final t in all)
            if (!existing.contains(t.path)) t,
        ];
        final selected = <String>{};
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final colors = KesongColors.of(context);
            final theme = Theme.of(context);
            return SafeArea(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.72,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('添加本地歌曲', style: theme.textTheme.titleMedium),
                      const SizedBox(height: 4),
                      Text(
                        candidates.isEmpty
                            ? '本地曲库里的歌都已经在这个歌单里了'
                            : '可多选，已选 ${selected.length} 首',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView.builder(
                          itemCount: candidates.length,
                          itemBuilder: (context, index) {
                            final item = candidates[index];
                            final checked = selected.contains(item.path);
                            return Material(
                              color: Colors.transparent,
                              child: CheckboxListTile(
                                key: Key('local-playlist-candidate-${item.id}'),
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                value: checked,
                                title: Text(
                                  item.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  item.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onChanged: (value) {
                                  setSheetState(() {
                                    if (value == true) {
                                      selected.add(item.path);
                                    } else {
                                      selected.remove(item.path);
                                    }
                                  });
                                },
                              ),
                            );
                          },
                        ),
                      ),
                      KesongPrimaryButton(
                        key: const Key('local-playlist-add-confirm'),
                        label: '加入歌单',
                        onTap: selected.isEmpty
                            ? null
                            : () async {
                                final toAdd = <LocalMusicTrack>[
                                  for (final item in candidates)
                                    if (selected.contains(item.path)) item,
                                ];
                                await ref
                                    .read(
                                      localPlaylistsControllerProvider.notifier,
                                    )
                                    .addTracks(playlistId, toAdd);
                                if (!sheetContext.mounted) return;
                                Navigator.of(sheetContext).pop();
                              },
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}
