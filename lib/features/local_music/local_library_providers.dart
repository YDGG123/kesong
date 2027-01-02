import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'local_library_models.dart';
import 'local_music_controller.dart';

/// 按当前本地曲库聚合的专辑列表（不随搜索词/排序变化重复计算）。
final localAlbumGroupsProvider = Provider<List<LocalAlbumGroup>>((ref) {
  final tracks = ref.watch(
    localMusicControllerProvider.select((state) => state.tracks),
  );
  return groupLocalAlbums(tracks);
});

/// 按当前本地曲库聚合的歌手列表。
final localArtistGroupsProvider = Provider<List<LocalArtistGroup>>((ref) {
  final tracks = ref.watch(
    localMusicControllerProvider.select((state) => state.tracks),
  );
  return groupLocalArtists(tracks);
});

/// 按当前本地曲库聚合的文件夹列表。
final localFolderGroupsProvider = Provider<List<LocalFolderGroup>>((ref) {
  final tracks = ref.watch(
    localMusicControllerProvider.select((state) => state.tracks),
  );
  return groupLocalFolders(tracks);
});
