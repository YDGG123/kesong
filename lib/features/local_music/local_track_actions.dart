import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../player/models/track.dart';
import 'data/local_music_repository.dart';
import 'local_music_controller.dart';
import 'local_music_models.dart';
import 'local_playlist_pages.dart';

/// 本地曲目「更多」菜单在原有队列操作基础上附加的本地管理能力。
List<Widget> buildLocalTrackActionRows({
  required BuildContext context,
  required BuildContext hostContext,
  required WidgetRef ref,
  required Track track,
  required VoidCallback closeSheet,
}) {
  final colors = KesongColors.of(context);
  final theme = Theme.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  final local = _resolveLocalTrack(ref, track);
  final supportsManage = ref
      .watch(localMusicRepositoryProvider)
      .supportsFileManagement;
  final canEditFile = !local.isSystemLibrary;
  // 只有 audio_metadata_reader 有 writer 的容器才给编辑标签入口，避免写不进去还提示成功。
  final canEditTags = canEditFile && isEditableTagExtension(local.extension);

  Widget row({
    required Key key,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? iconColor,
    Color? textColor,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.md,
        0,
        KesongSpace.md,
        KesongSpace.xs,
      ),
      child: KesongPressable(
        key: key,
        onTap: onTap,
        haptic: false,
        semanticLabel: label,
        child: Container(
          height: 46,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
          ),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 20, color: iconColor ?? colors.muted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: textColor ?? colors.inkSoft,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void showResult(String message) {
    if (!hostContext.mounted) return;
    ScaffoldMessenger.maybeOf(hostContext)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String? errorOf() => container.read(localMusicControllerProvider).error;

  void afterClose(Future<void> Function() action) {
    closeSheet();
    Future<void>.microtask(() async {
      if (!hostContext.mounted) return;
      await action();
    });
  }

  return <Widget>[
    const SizedBox(height: KesongSpace.xs),
    row(
      key: const Key('local-action-add-playlist'),
      icon: Icons.queue_music_rounded,
      label: '加入本地歌单',
      onTap: () =>
          afterClose(() => showLocalPlaylistPickerSheet(hostContext, local)),
    ),
    if (canEditTags)
      row(
        key: const Key('local-action-edit-tags'),
        icon: Icons.edit_note_rounded,
        label: '编辑信息（标签）',
        onTap: () => afterClose(() async {
          final result = await _showTagEditDialog(hostContext, local);
          if (result == null) return;
          if (!hostContext.mounted) return;
          final updated = await container
              .read(localMusicControllerProvider.notifier)
              .updateTags(
                local,
                title: result.title,
                artist: result.artist,
                album: result.album,
              );
          showResult(updated != null ? '已保存标签' : (errorOf() ?? '保存标签失败'));
        }),
      ),
    if (canEditFile && supportsManage)
      row(
        key: const Key('local-action-rename-file'),
        icon: Icons.drive_file_rename_outline_rounded,
        label: '重命名文件',
        onTap: () => afterClose(() async {
          final name = await _showRenameFileDialog(hostContext, local);
          if (name == null) return;
          if (!hostContext.mounted) return;
          final updated = await container
              .read(localMusicControllerProvider.notifier)
              .renameTrack(local, name);
          showResult(updated != null ? '已重命名文件' : (errorOf() ?? '重命名失败'));
        }),
      ),
    if (canEditFile && supportsManage)
      row(
        key: const Key('local-action-delete-file'),
        icon: Icons.delete_outline_rounded,
        label: '删除文件',
        iconColor: colors.danger,
        textColor: colors.danger,
        onTap: () => afterClose(() async {
          final confirmed = await showDialog<bool>(
            context: hostContext,
            builder: (dialogContext) {
              final c = KesongColors.of(dialogContext);
              return AlertDialog(
                backgroundColor: c.surfaceSolid,
                surfaceTintColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(KesongRadius.xl),
                ),
                title: const Text('删除这个本地文件？'),
                content: Text('「${local.fileName}」会从设备中删除，无法恢复。'),
                actions: <Widget>[
                  TextButton(
                    onPressed: () => Navigator.of(dialogContext).pop(false),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    key: const Key('local-delete-confirm'),
                    onPressed: () => Navigator.of(dialogContext).pop(true),
                    child: const Text('删除'),
                  ),
                ],
              );
            },
          );
          if (confirmed != true) return;
          final deleted = await container
              .read(localMusicControllerProvider.notifier)
              .deleteTracks(<LocalMusicTrack>[local]);
          showResult(
            deleted.contains(local.path) ? '已删除本地文件' : (errorOf() ?? '未删除文件'),
          );
        }),
      ),
    Padding(
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.md,
        KesongSpace.xs,
        KesongSpace.md,
        KesongSpace.xs,
      ),
      child: Text(
        local.isSystemLibrary
            ? '这首歌来自系统音乐资料库，只可在可颂播放；文件请在系统「音乐」App 中管理。'
            : '本地文件不参与在线下载、音质切换、评论与云端歌单。',
        style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
      ),
    ),
  ];
}

LocalMusicTrack _resolveLocalTrack(WidgetRef ref, Track track) {
  final rawPath = track.data['localPath'];
  final path = rawPath is String && rawPath.trim().isNotEmpty
      ? rawPath.trim()
      : track.ref.trim();
  final tracks = ref.read(localMusicControllerProvider).tracks;
  for (final item in tracks) {
    if (item.path == path) return item;
  }
  final localId = track.data['localId'];
  return LocalMusicTrack(
    id: localId is String && localId.isNotEmpty ? localId : track.id,
    path: path,
    fileName: path.split('/').last,
    title: track.title,
    artist: track.artist,
    album: track.album ?? '',
    durationMs: ((track.duration ?? 0) * 1000).round(),
    sizeBytes: 0,
    modifiedAtMs: DateTime.now().millisecondsSinceEpoch,
    extension: path.contains('.') ? path.split('.').last.toLowerCase() : 'mp3',
  );
}

class _TagEditResult {
  const _TagEditResult(this.title, this.artist, this.album);
  final String title;
  final String artist;
  final String album;
}

Future<_TagEditResult?> _showTagEditDialog(
  BuildContext context,
  LocalMusicTrack track,
) {
  final titleController = TextEditingController(text: track.title);
  final artistController = TextEditingController(text: track.artist);
  final albumController = TextEditingController(text: track.album);
  return showDialog<_TagEditResult>(
    context: context,
    builder: (dialogContext) {
      final colors = KesongColors.of(dialogContext);
      InputDecoration deco(String hint) => InputDecoration(
        hintText: hint,
        isDense: true,
        filled: true,
        fillColor: colors.surfaceSoft,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(KesongRadius.md),
          borderSide: BorderSide.none,
        ),
      );
      return AlertDialog(
        backgroundColor: colors.surfaceSolid,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(KesongRadius.xl),
        ),
        title: const Text('编辑标签'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('local-tags-title'),
              controller: titleController,
              decoration: deco('歌名'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('local-tags-artist'),
              controller: artistController,
              decoration: deco('歌手'),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('local-tags-album'),
              controller: albumController,
              decoration: deco('专辑'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('local-tags-confirm'),
            onPressed: () {
              final title = titleController.text.trim();
              if (title.isEmpty) return;
              Navigator.of(dialogContext).pop(
                _TagEditResult(
                  title,
                  artistController.text.trim(),
                  albumController.text.trim(),
                ),
              );
            },
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
}

Future<String?> _showRenameFileDialog(
  BuildContext context,
  LocalMusicTrack track,
) {
  final dot = track.fileName.lastIndexOf('.');
  final initial = dot > 0 ? track.fileName.substring(0, dot) : track.fileName;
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
        title: const Text('重命名文件'),
        content: TextField(
          key: const Key('local-rename-input'),
          controller: controller,
          autofocus: true,
          maxLength: 80,
          decoration: InputDecoration(
            hintText: '文件名（不含扩展名 .${track.extension}）',
            helperText: '扩展名保持 .${track.extension} 不变',
          ),
          onSubmitted: (value) {
            if (value.trim().isNotEmpty) {
              Navigator.of(dialogContext).pop(value.trim());
            }
          },
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('local-rename-confirm'),
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.of(dialogContext).pop(value);
            },
            child: const Text('保存'),
          ),
        ],
      );
    },
  );
}
