import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../account/active_account.dart';
import '../account/plugin_account_cloud.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import '../account/cloud_library_controller.dart';
import '../account/data/account_http.dart';
import 'data/prefs.dart';
import 'models/disliked_track.dart';
import 'models/song_match.dart';
import 'models/track.dart';
import 'player_controller.dart' show sourceClientsProvider;

/// 本地「不喜欢」列表存储键（含未登录时的本地条目与已同步条目的缓存）。
const String kDislikeStoreKey = 'kesong.dislike.v1';

/// 本地最多保留的「不喜欢」条目数，超出后按时间淘汰最旧的。
const int kDislikeLimit = 500;

@immutable
class DislikeState {
  const DislikeState({
    this.items = const <DislikedTrack>[],
    this.busyIds = const <String>{},
    this.syncing = false,
    this.syncError,
  });

  final List<DislikedTrack> items;

  /// 正在写入（账号或本地）的曲目 id，防连点重复提交。
  final Set<String> busyIds;

  /// 是否正在从官方账号拉取不喜欢列表。
  final bool syncing;
  final String? syncError;

  bool isDisliked(Track track) => items.any((item) => item.matches(track));

  bool isEntryDisliked(DislikedTrack entry) =>
      items.any((item) => item == entry || identical(item, entry));

  bool isBusy(Track track) => busyIds.contains(track.id);

  DislikeState copyWith({
    List<DislikedTrack>? items,
    Set<String>? busyIds,
    bool? syncing,
    Object? syncError = _unset,
  }) {
    return DislikeState(
      items: items ?? this.items,
      busyIds: busyIds ?? this.busyIds,
      syncing: syncing ?? this.syncing,
      syncError: identical(syncError, _unset)
          ? this.syncError
          : syncError as String?,
    );
  }
}

const Object _unset = Object();

/// 一次「不喜欢」的结果：给界面拼提示用，不包含内部异常。
@immutable
class DislikeOutcome {
  const DislikeOutcome({
    required this.loggedIn,
    required this.synced,
    required this.matchFailed,
    this.syncSupported = true,
    this.accountLabel = '酷狗',
  });

  /// 点的时候是否已登录当前账号。
  final bool loggedIn;

  /// 是否已写入官方账号内容黑名单。
  final bool synced;

  /// 已登录，但酷狗曲库里没匹配到同款，只能在本地屏蔽。
  final bool matchFailed;

  /// 当前账号来源是否支持官方「不喜欢」同步（目前仅酷狗）。
  final bool syncSupported;

  /// 当前账号展示名（「酷狗」「QQ 音乐」）。
  final String accountLabel;

  String get message {
    if (!syncSupported) return '已标为不喜欢，当前账号仅在本机生效';
    if (!loggedIn) return '已标为不喜欢，登录$accountLabel账号后会同步到官方';
    if (matchFailed) return '已标为不喜欢（酷狗没找到同款，仅在本机生效）';
    return '已标为不喜欢，会少推类似的歌';
  }
}

final dislikeControllerProvider =
    NotifierProvider<DislikeController, DislikeState>(DislikeController.new);

/// 「不喜欢」：本地持久化 + 登录后读写酷狗官方内容黑名单。
class DislikeController extends Notifier<DislikeState> {
  late KeyValueStore _store;
  Future<void>? _loadFuture;
  String _accountKey = '';

  /// 本地列表被用户改动的次数：拉取官方列表期间发生改动时，不能用旧快照把刚标的不喜欢丢掉。
  int _mutationSeq = 0;

  @override
  DislikeState build() {
    _store = ref.read(keyValueStoreProvider);
    _loadFuture = _restoreLocal();
    // 只订阅用户 id：token 续期/资料刷新会换 session 对象，盯着整个 session 会
    // 把当前列表重置成空再异步恢复，出现闪空。
    final key = ref.watch(
      activeAccountProvider.select(
        (value) => value.state.isLoggedIn
            ? '${value.sourceId}:${value.state.session.userid}'
            : '',
      ),
    );
    if (key != _accountKey) {
      _accountKey = key;
      if (key.isNotEmpty) {
        unawaited(_ensureLoaded().then((_) => refreshFromAccount()));
      }
    }
    return const DislikeState();
  }

  bool _syncSupported() => ref.read(dislikeSyncSupportedProvider);

  /// 真正调用官方读写前的能力与登录态检查。
  bool _canWriteRemote() {
    final active = ref.read(activeAccountProvider);
    if (!active.pluginReady || !active.state.isLoggedIn) return false;
    if (!ref.read(pluginCloudMutationsActiveProvider)) return false;
    return ref
        .read(pluginCloudGatewayProvider)
        .supports(active.sourceId, 'mutations@1', 'getDislikes');
  }

  Future<void> _restoreLocal() async {
    try {
      final raw = await _store.getString(kDislikeStoreKey);
      if (raw == null || raw.isEmpty) return;
      final parsed = jsonDecode(raw);
      final rows = parsed is Map ? parsed['items'] : parsed;
      if (rows is! List) return;
      final restored = rows
          .map(DislikedTrack.fromJson)
          .whereType<DislikedTrack>()
          .toList();
      if (!ref.mounted || restored.isEmpty) return;
      final merged = List<DislikedTrack>.of(restored);
      for (final item in state.items) {
        if (!merged.any((entry) => entry.sameEntry(item))) merged.add(item);
      }
      state = state.copyWith(
        items: List<DislikedTrack>.unmodifiable(_trimmed(merged)),
      );
    } catch (_) {
      // 本地数据损坏就当空列表；下一次操作会重新写入。
    }
  }

  Future<void> _ensureLoaded() async {
    final future = _loadFuture;
    if (future == null) return;
    await future;
    _loadFuture = null;
  }

  List<DislikedTrack> _trimmed(List<DislikedTrack> input) {
    final sorted = List<DislikedTrack>.of(input)
      ..sort((a, b) => b.at.compareTo(a.at));
    if (sorted.length <= kDislikeLimit) return sorted;
    return sorted.sublist(0, kDislikeLimit);
  }

  Future<void> _persist() async {
    try {
      await _store.setString(
        kDislikeStoreKey,
        jsonEncode(<String, Object?>{
          'items': state.items.map((item) => item.toJson()).toList(),
        }),
      );
    } catch (_) {
      // 落盘失败不影响本次会话内生效。
    }
  }

  void _setBusy(String id, bool busy) {
    final next = Set<String>.of(state.busyIds);
    if (busy) {
      next.add(id);
    } else {
      next.remove(id);
    }
    state = state.copyWith(busyIds: Set<String>.unmodifiable(next));
  }

  Future<Track?> _matchKugouTrack(Track track) async {
    if (track.source.id == 'kugou' && track.ref.isNotEmpty) return track;
    final keyword = '${track.title} ${track.artist}'.trim();
    if (keyword.isEmpty) return null;
    final client = ref.read(sourceClientsProvider)[MusicSource.kugou];
    if (client == null) return null;
    try {
      final result = await client.search(keyword, pageSize: 15);
      final wantTitle = normSongTitle(track.title);
      final wantArtist = normSongArtist(track.artist);
      Track? best;
      var bestScore = -1;
      for (final item in result.tracks) {
        if (item.ref.isEmpty) continue;
        final itemTitle = normSongTitle(item.title);
        final titleHit = itemTitle == wantTitle;
        final artistHit =
            wantArtist.isNotEmpty &&
            normSongArtist(item.artist).contains(wantArtist);
        if (!titleHit && !(artistHit && itemTitle.contains(wantTitle))) {
          continue;
        }
        final score = (titleHit ? 2 : 0) + (artistHit ? 1 : 0);
        if (score > bestScore) {
          bestScore = score;
          best = item;
        }
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  Future<void> _editRemote({
    required bool add,
    required List<({String hash, String name, String mixsongid})> items,
  }) async {
    final sourceId = ref.read(activeAccountProvider).sourceId;
    await ref
        .read(pluginCloudGatewayProvider)
        .editDislikes(sourceId, add: add, items: items);
  }

  Future<List<DislikedTrack>> _fetchRemote() async {
    final sourceId = ref.read(activeAccountProvider).sourceId;
    return ref.read(pluginCloudGatewayProvider).getDislikes(sourceId);
  }

  /// 标记「不喜欢」：已登录时写官方账号黑名单（失败抛错并保持原状态，不假装成功）。
  Future<DislikeOutcome> dislike(Track track) async {
    await _ensureLoaded();
    final active = ref.read(activeAccountProvider);
    final account = active.state;
    final syncSupported = _syncSupported();
    if (state.items.any((item) => item.matches(track))) {
      return DislikeOutcome(
        loggedIn: account.isLoggedIn,
        synced: true,
        matchFailed: false,
        syncSupported: syncSupported,
        accountLabel: active.sourceName,
      );
    }
    if (state.busyIds.contains(track.id)) {
      throw const AccountHttpException('正在处理这首歌，稍等一下');
    }
    _setBusy(track.id, true);
    try {
      // 喜欢 ↔ 不喜欢互斥：已喜欢的先取消喜欢，云端写失败就不继续标记。
      final cloud = ref.read(cloudLibraryControllerProvider);
      if (cloud.isLikedTrack(track)) {
        final nowLiked = await ref
            .read(cloudLibraryControllerProvider.notifier)
            .toggleLike(track);
        if (nowLiked) {
          throw const AccountHttpException('取消喜欢没成功，稍后再试');
        }
      }
      var hash = track.source.id == 'kugou'
          ? track.ref.trim().toLowerCase()
          : '';
      var mixsongid = '';
      var synced = false;
      var matchFailed = false;
      if (_canWriteRemote()) {
        final kugou = await _matchKugouTrack(track);
        if (kugou == null) {
          matchFailed = true;
        } else {
          await _editRemote(
            add: true,
            items: <({String hash, String name, String mixsongid})>[
              (
                hash: kugou.ref,
                name: '${kugou.artist} - ${kugou.title}'.trim(),
                mixsongid: '${kugou.cloudAudioId ?? ''}',
              ),
            ],
          );
          hash = kugou.ref.trim().toLowerCase();
          mixsongid = '${kugou.cloudAudioId ?? ''}';
          synced = true;
        }
      }
      final entry = DislikedTrack(
        ref: hash,
        title: track.title,
        artist: track.artist,
        at: DateTime.now().millisecondsSinceEpoch,
        mixsongid: mixsongid,
        synced: synced,
      );
      final next = List<DislikedTrack>.of(state.items)
        ..removeWhere((item) => item.matches(track) || item.sameEntry(entry))
        ..insert(0, entry);
      state = state.copyWith(
        items: List<DislikedTrack>.unmodifiable(_trimmed(next)),
        syncError: null,
      );
      _mutationSeq++;
      await _persist();
      return DislikeOutcome(
        loggedIn: account.isLoggedIn,
        synced: synced,
        matchFailed: matchFailed,
        syncSupported: syncSupported,
        accountLabel: active.sourceName,
      );
    } finally {
      if (ref.mounted) _setBusy(track.id, false);
    }
  }

  /// 取消「不喜欢」（恢复推荐）：登录时同步从官方账号黑名单删除，失败则保持原状态。
  Future<void> undislike(Track track) async {
    await _ensureLoaded();
    final hits = state.items.where((item) => item.matches(track)).toList();
    if (hits.isEmpty) return;
    await _removeEntries(hits);
  }

  /// 按条目恢复推荐（设置里「不喜欢的歌」管理页用）。
  Future<void> undislikeEntry(DislikedTrack entry) async {
    await _ensureLoaded();
    final hits = state.items
        .where(
          (item) =>
              item.ref == entry.ref &&
              item.title == entry.title &&
              item.artist == entry.artist &&
              item.at == entry.at,
        )
        .toList();
    if (hits.isEmpty) return;
    await _removeEntries(hits);
  }

  Future<void> _removeEntries(List<DislikedTrack> targets) async {
    if (_canWriteRemote()) {
      final remote = targets
          .where((item) => item.synced && item.ref.isNotEmpty)
          .toList();
      if (remote.isNotEmpty) {
        await _editRemote(
          add: false,
          items: <({String hash, String name, String mixsongid})>[
            for (final item in remote)
              (
                hash: item.ref,
                name: item.officialName,
                mixsongid: item.mixsongid,
              ),
          ],
        );
      }
    }
    if (!ref.mounted) return;
    final next = state.items
        .where((item) => !targets.contains(item))
        .toList(growable: false);
    state = state.copyWith(
      items: List<DislikedTrack>.unmodifiable(next),
      syncError: null,
    );
    _mutationSeq++;
    await _persist();
  }

  /// 清空全部「不喜欢」；登录时先删官方黑名单，失败则不清。
  Future<void> clearAll() async {
    await _ensureLoaded();
    if (_canWriteRemote()) {
      final remote = state.items
          .where((item) => item.synced && item.ref.isNotEmpty)
          .toList();
      if (remote.isNotEmpty) {
        await _editRemote(
          add: false,
          items: <({String hash, String name, String mixsongid})>[
            for (final item in remote)
              (
                hash: item.ref,
                name: item.officialName,
                mixsongid: item.mixsongid,
              ),
          ],
        );
      }
    }
    if (!ref.mounted) return;
    state = state.copyWith(items: const <DislikedTrack>[]);
    _mutationSeq++;
    await _persist();
  }

  /// 登录后拉取官方账号黑名单，合并本地未同步条目，并把可补传的本地条目传上去。
  Future<void> refreshFromAccount() async {
    final account = ref.read(activeAccountProvider).state;
    if (!account.isLoggedIn || !_canWriteRemote() || state.syncing) return;
    await _ensureLoaded();
    if (!ref.mounted) return;
    state = state.copyWith(syncing: true, syncError: null);
    final seqAtStart = _mutationSeq;
    try {
      final remote = await _fetchRemote();
      if (!ref.mounted) return;
      // 拉取期间用户改过列表：官方响应可能还没包含刚写入的条目，不能拿旧快照覆盖。
      final changedDuringFetch = seqAtStart != _mutationSeq;
      final merged = <DislikedTrack>[];
      for (final entry in remote) {
        if (!merged.any((item) => item.sameEntry(entry))) merged.add(entry);
      }
      final pending = <DislikedTrack>[];
      for (final local in state.items) {
        if (local.synced) {
          // 已同步但官方列表里已经没有：说明别的设备恢复了推荐，以官方为准；
          // 但拉取期间刚同步的条目保留，等下次同步再对齐。
          if (changedDuringFetch &&
              !merged.any((item) => item.sameEntry(local))) {
            merged.add(local);
          }
          continue;
        }
        if (merged.any((item) => item.sameEntry(local))) continue;
        merged.add(local);
        if (local.ref.isNotEmpty) pending.add(local);
      }
      state = state.copyWith(
        items: List<DislikedTrack>.unmodifiable(_trimmed(merged)),
        syncing: false,
        syncError: null,
      );
      await _persist();
      if (pending.isNotEmpty) await _uploadPending(pending);
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(syncing: false, syncError: '$error');
    }
  }

  Future<void> _uploadPending(List<DislikedTrack> pending) async {
    if (!_canWriteRemote()) return;
    try {
      await _editRemote(
        add: true,
        items: <({String hash, String name, String mixsongid})>[
          for (final item in pending)
            (
              hash: item.ref,
              name: item.officialName,
              mixsongid: item.mixsongid,
            ),
        ],
      );
      if (!ref.mounted) return;
      final refs = pending.map((item) => item.ref).toSet();
      state = state.copyWith(
        items: List<DislikedTrack>.unmodifiable(
          state.items
              .map(
                (item) => refs.contains(item.ref)
                    ? item.copyWith(synced: true)
                    : item,
              )
              .toList(growable: false),
        ),
      );
      await _persist();
    } catch (_) {
      // 补传失败不影响本地生效，下次登录/启动再试。
    }
  }
}
