/// 跨源同曲判定：三源（酷狗/QQ/酷我）搜索、收藏、「不喜欢」共用同一套规则。
///
/// 酷狗曲目之间按哈希判定；跨源按去掉括号备注后的歌名 + 歌手包含判定。
library;

import 'track.dart';

String normSongTitle(String input) {
  return input
      .replaceAll(RegExp(r'[（(\[【].*?[）)\]】]'), '')
      .replaceAll(RegExp(r'''[\s\-—_.·'"!?，,。、~～]'''), '')
      .toLowerCase();
}

String normSongArtist(String input) {
  return input
      .replaceAll(RegExp(r'feat\.?.*', caseSensitive: false), '')
      .replaceAll(RegExp(r'[/、,&]'), '')
      .replaceAll(RegExp(r'\s'), '')
      .toLowerCase();
}

/// 按歌名+歌手字段判断是否同一首歌（不认识 MusicSource，方便「不喜欢」条目复用）。
bool sameSongFields(
  String titleA,
  String artistA,
  String titleB,
  String artistB,
) {
  final titleKeyA = normSongTitle(titleA);
  final titleKeyB = normSongTitle(titleB);
  if (titleKeyA.isEmpty || titleKeyA != titleKeyB) return false;
  final artistKeyA = normSongArtist(artistA);
  final artistKeyB = normSongArtist(artistB);
  if (artistKeyA.isEmpty || artistKeyB.isEmpty) return false;
  return artistKeyA.contains(artistKeyB) || artistKeyB.contains(artistKeyA);
}

/// 两首曲目是否同一首歌：同源且都有 ref 时按 ref（忽略大小写）；
/// 否则（跨源或 ref 缺失）按歌名 + 歌手。对插件源同样成立——只要它给了 ref。
bool sameTrack(Track a, Track b) {
  if (a.source == b.source) {
    final left = a.ref.trim().toLowerCase();
    final right = b.ref.trim().toLowerCase();
    if (left.isNotEmpty && right.isNotEmpty) return left == right;
  }
  return sameSongFields(a.title, a.artist, b.title, b.artist);
}
