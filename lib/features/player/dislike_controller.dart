import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/key_value_store.dart';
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

/// 本地恶意歌曲列表的存储键（按 item 的 `src` 字段做来源隔离）。
const String kDislikeStoreKey = 'kesong.dislike.v1';

/// 每个来源最多保留的条数。
const int kDislikeLimit = 500;

@immutable
class DislikeState {
  const DislikeState({
    this.items = const <DislikedTrack>[],
    this.busyIds = const <String>{},
    this.syncing = false,
    this.syncError,
  });

  /// 当前账号来源的「不喜欢的歌」（已按 [DislikedTrack.sourceId] 隔离）。
  final List<DislikedTrack> items;

  /// 正在处理中的歌曲 id，防连点。
  final Set<String> busyIds;

  /// 是否正在从官方账号拉取。
  final bool syncing;

  /// 最近一次同步失败的原因（仅内部记录，不直接弹给用户）。
  final String? syncError;

  /// 当前账号来源的列表里是否已有这首歌。
  bool isDisliked(Track track) => items.any((item) => item.matches(track));

  /// 列表页条目是否就是当前列表里的一项。
  bool isEntryDisliked(DislikedTrack entry) =>
      items.any((item) => item == entry || identical(item, entry));

  /// 某首歌是否正在处理中。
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

/// 不喜欢同步后的场景反馈类型：没有账号级统一「不喜欢列表」的来源
/// （例如网易云）只能在具体场景里反馈，宿主按场景决定提示文案。
enum DislikeFeedbackScene { none, fm, daily }

@immutable
class DislikeOutcome {
  const DislikeOutcome({
    required this.loggedIn,
    required this.synced,
    required this.matchFailed,
    this.syncSupported = true,
    this.accountLabel = '酷狗',
    this.scene = DislikeFeedbackScene.none,
    this.sceneFeedbackFailed = false,
  });

  final bool loggedIn;
  final bool synced;
  final bool matchFailed;

  /// 当前账号来源的插件是否实现了官方「不喜欢」读写。
  final bool syncSupported;

  /// 当前账号的平台名（酷狗 / QQ 音乐 / …），用于提示文案。
  final String accountLabel;

  /// 本次「不喜欢」命中的场景反馈（私人漫游 / 每日推荐）。
  final DislikeFeedbackScene scene;

  /// 场景反馈是否失败（失败不阻断本地标记，只在提示里说明）。
  final bool sceneFeedbackFailed;

  DislikeOutcome copyWith({
    DislikeFeedbackScene? scene,
    bool? sceneFeedbackFailed,
  }) {
    return DislikeOutcome(
      loggedIn: loggedIn,
      synced: synced,
      matchFailed: matchFailed,
      syncSupported: syncSupported,
      accountLabel: accountLabel,
      scene: scene ?? this.scene,
      sceneFeedbackFailed: sceneFeedbackFailed ?? this.sceneFeedbackFailed,
    );
  }

  String get message {
    if (!syncSupported) {
      switch (scene) {
        case DislikeFeedbackScene.fm:
          if (sceneFeedbackFailed) {
            return '已标为不喜欢，但私人漫游反馈没成功，仅在本机生效';
          }
          return '已标为不喜欢，私人漫游会少推这类歌';
        case DislikeFeedbackScene.daily:
          if (sceneFeedbackFailed) {
            return '已标为不喜欢，但每日推荐反馈没成功，仅在本机生效';
          }
          return '已标为不喜欢，每日推荐会少推这类歌';
        case DislikeFeedbackScene.none:
          return '已标为不喜欢，当前账号仅在本机生效';
      }
    }
    if (!loggedIn) return '已标为不喜欢，登录$accountLabel账号后会同步到官方';
    if (matchFailed) {
      return '已标为不喜欢（$accountLabel曲库里没找到同款，仅在本机生效）';
    }
    return '已标为不喜欢，会少推类似的歌';
  }
}

/// 「不喜欢的歌」控制器（私人 FM / 每日推荐的黑名单）。
///
/// 每个平台账号各自一份列表，按 [activeAccountProvider] 的 `sourceId` 隔离：
/// 当前用哪个平台的账号，就只展示、只读写、只同步到该平台官方的「不喜欢」，
/// 不会写到其他平台。后续新增平台只要插件实现 `mutations@1` 的
/// `getDislikes` / `editDislikes` 就会自动接入同一套隔离逻辑。
final dislikeControllerProvider =
    NotifierProvider<DislikeController, DislikeState>(DislikeController.new);

class DislikeController extends Notifier<DislikeState> {
  late KeyValueStore _store;
  Future<void>? _restoreFuture;
  bool _loaded = false;
  String _accountKey = '';
  String _sourceId = kLegacyDislikeSourceId;
  final Map<String, List<DislikedTrack>> _itemsBySource =
      <String, List<DislikedTrack>>{};
  int _mutationSeq = 0;

  @override
  DislikeState build() {
    _store = ref.read(keyValueStoreProvider);
    final account = ref.watch(
      activeAccountProvider.select(
        (value) => (
          sourceId: value.sourceId,
          loggedIn: value.state.isLoggedIn,
          userId: value.state.isLoggedIn ? value.state.session.userid : '',
        ),
      ),
    );
    _sourceId = account.sourceId;
    if (!_loaded && _restoreFuture == null) {
      _restoreFuture = _restoreLocal();
    }
    final key = '${account.sourceId}:${account.loggedIn ? account.userId : ''}';
    if (key != _accountKey) {
      _accountKey = key;
      if (account.loggedIn) {
        unawaited(
          (_restoreFuture ?? Future<void>.value()).then((_) {
            if (!ref.mounted) return null;
            return refreshFromAccount();
          }),
        );
      }
    }
    final items = _itemsBySource[account.sourceId];
    return DislikeState(
      items: items == null
          ? const <DislikedTrack>[]
          : List<DislikedTrack>.unmodifiable(items),
    );
  }

  List<DislikedTrack> _listOf(String sourceId) =>
      _itemsBySource.putIfAbsent(sourceId, () => <DislikedTrack>[]);

  bool _syncSupported() {
    final active = ref.read(activeAccountProvider);
    if (!active.pluginReady) return active.sourceId == kLegacyDislikeSourceId;
    final gateway = ref.read(pluginCloudGatewayProvider);
    return gateway.supports(active.sourceId, 'mutations@1', 'getDislikes') &&
        gateway.supports(active.sourceId, 'mutations@1', 'editDislikes');
  }

  bool _canWriteRemote() {
    final active = ref.read(activeAccountProvider);
    if (!active.pluginReady || !active.state.isLoggedIn) return false;
    if (!ref.read(pluginCloudMutationsActiveProvider)) return false;
    return _syncSupported();
  }

  void _setBusy(String id, bool busy) {
    final next = Set<String>.of(state.busyIds);
    if (busy) {
      next.add(id);
    } else {
      next.remove(id);
    }
    state = state.copyWith(busyIds: next);
  }

  Future<void> _ensureLoaded() async {
    await (_restoreFuture ??= _restoreLocal());
  }

  static List<DislikedTrack> _trimmed(List<DislikedTrack> list) {
    final copy = List<DislikedTrack>.of(list)
      ..sort((a, b) => b.at.compareTo(a.at));
    if (copy.length <= kDislikeLimit) return copy;
    return copy.sublist(0, kDislikeLimit);
  }

  Future<void> _persist() async {
    try {
      final all = <DislikedTrack>[];
      for (final list in _itemsBySource.values) {
        all.addAll(list);
      }
      await _store.setString(
        kDislikeStoreKey,
        jsonEncode(<String, Object?>{
          'items': <Object?>[for (final item in all) item.toJson()],
        }),
      );
    } catch (_) {}
  }

  Future<void> _restoreLocal() async {
    try {
      final raw = await _store.getString(kDislikeStoreKey);
      if (raw != null && raw.isNotEmpty) {
        final parsed = jsonDecode(raw);
        final rows = parsed is Map ? parsed['items'] : parsed;
        if (rows is List) {
          var claimedLegacy = false;
          for (final row in rows) {
            final parsed = DislikedTrack.fromJson(row);
            if (parsed == null) continue;
            var entry = parsed;
            if (parsed.sourceId.isEmpty) {
              // 旧数据没记录来源：已同步过的官方条目归属酷狗（旧版只有酷狗能
              // 同步）；纯本地条目归当前账号来源，跨来源的旧 ref 清掉避免拿
              // 酷狗 hash 去写别的平台。
              if (parsed.synced) {
                entry = parsed.copyWith(sourceId: kLegacyDislikeSourceId);
              } else {
                entry = parsed.copyWith(
                  sourceId: _sourceId,
                  ref: _sourceId == kLegacyDislikeSourceId ? parsed.ref : '',
                );
              }
              claimedLegacy = true;
            }
            final list = _listOf(entry.sourceId);
            if (!list.any((existing) => existing.sameEntry(entry))) {
              list.add(entry);
            }
          }
          for (final sourceId in _itemsBySource.keys.toList()) {
            _itemsBySource[sourceId] = _trimmed(_itemsBySource[sourceId]!);
          }
          if (claimedLegacy) await _persist();
        }
      }
    } catch (_) {}
    _loaded = true;
    if (ref.mounted) {
      final list = _itemsBySource[_sourceId];
      if (list != null) {
        state = state.copyWith(items: List<DislikedTrack>.unmodifiable(list));
      }
    }
  }

  /// 标为「不喜欢」：先写入当前账号来源的本地列表，登录且当前平台支持时再
  /// 写入该平台官方黑名单；不会碰其他平台的账号或列表。
  Future<DislikeOutcome> dislike(Track track) async {
    await _ensureLoaded();
    final sourceId = _sourceId;
    final active = ref.read(activeAccountProvider);
    final account = active.state;
    final syncSupported = _syncSupported();
    final label = active.sourceName;
    final existing = _listOf(sourceId).any((item) => item.matches(track));
    if (existing) {
      return DislikeOutcome(
        loggedIn: account.isLoggedIn,
        synced: true,
        matchFailed: false,
        syncSupported: syncSupported,
        accountLabel: label,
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
      var entryRef = track.source.id == sourceId
          ? trackOfficialDislikeRef(track).toLowerCase()
          : '';
      var mixsongid = '';
      var synced = false;
      var matchFailed = false;
      if (_canWriteRemote()) {
        final matched = await _matchSourceTrack(track, sourceId);
        if (matched == null) {
          matchFailed = true;
        } else {
          final officialRef = trackOfficialDislikeRef(matched);
          if (officialRef.isEmpty) {
            matchFailed = true;
          } else {
            mixsongid = '${matched.cloudAudioId ?? ''}';
            await _editRemote(
              sourceId: sourceId,
              add: true,
              items: <({String hash, String name, String mixsongid})>[
                (
                  hash: officialRef,
                  name: _officialNameOf(matched),
                  mixsongid: mixsongid,
                ),
              ],
            );
            entryRef = officialRef.toLowerCase();
            synced = true;
          }
        }
      }
      final entry = DislikedTrack(
        sourceId: sourceId,
        ref: entryRef,
        title: track.title,
        artist: track.artist,
        at: DateTime.now().millisecondsSinceEpoch,
        mixsongid: mixsongid,
        synced: synced,
      );
      final current = _listOf(sourceId);
      final next = List<DislikedTrack>.of(current)
        ..removeWhere((item) => item.matches(track) || item.sameEntry(entry))
        ..insert(0, entry);
      _itemsBySource[sourceId] = _trimmed(next);
      _mutationSeq++;
      await _persist();
      if (ref.mounted && _sourceId == sourceId) {
        state = state.copyWith(
          items: List<DislikedTrack>.unmodifiable(_itemsBySource[sourceId]!),
          syncError: null,
        );
      }
      return DislikeOutcome(
        loggedIn: account.isLoggedIn,
        synced: synced,
        matchFailed: matchFailed,
        syncSupported: syncSupported,
        accountLabel: label,
      );
    } finally {
      if (ref.mounted) _setBusy(track.id, false);
    }
  }

  String _officialNameOf(Track track) {
    final artist = track.artist.trim();
    final title = track.title.trim();
    if (artist.isEmpty) return title;
    return '$artist - $title';
  }

  /// 把当前歌曲对应到当前账号来源官方曲库里的同款（拿官方条目标识）。
  ///
  /// 当前歌曲本身就来自这个来源且带官方 id 时直接用；否则用当前来源的搜索
  /// 客户端按「歌名 + 歌手」匹配。任何来源（酷狗、QQ、后续新增平台）都走这里。
  Future<Track?> _matchSourceTrack(Track track, String sourceId) async {
    if (track.source.id == sourceId &&
        trackOfficialDislikeRef(track).isNotEmpty) {
      return track;
    }
    final keyword = '${track.title} ${track.artist}'.trim();
    if (keyword.isEmpty) return null;
    final client = ref.read(
      sourceClientsProvider,
    )[MusicSource.fromId(sourceId)];
    if (client == null) return null;
    try {
      final result = await client.search(keyword, pageSize: 15);
      final wantTitle = normSongTitle(track.title);
      final wantArtist = normSongArtist(track.artist);
      Track? best;
      var bestScore = -1;
      for (final item in result.tracks) {
        if (trackOfficialDislikeRef(item).isEmpty) continue;
        final itemTitle = normSongTitle(item.title);
        if (itemTitle.isEmpty) continue;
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

  Future<List<DislikedTrack>> _fetchRemote(String sourceId) async {
    final raw = await ref
        .read(pluginCloudGatewayProvider)
        .getDislikes(sourceId);
    final out = <DislikedTrack>[];
    for (final item in raw) {
      // 每个条目统一盖上当前来源，防止远端条目被算到别的平台。
      final stamped = item.sourceId == sourceId
          ? item
          : item.copyWith(sourceId: sourceId);
      if (!out.any((existing) => existing.sameEntry(stamped))) out.add(stamped);
    }
    return out;
  }

  Future<void> _editRemote({
    required String sourceId,
    required bool add,
    required List<({String hash, String name, String mixsongid})> items,
  }) async {
    await ref
        .read(pluginCloudGatewayProvider)
        .editDislikes(sourceId, add: add, items: items);
  }

  Future<void> undislike(Track track) async {
    await _ensureLoaded();
    final sourceId = _sourceId;
    final hits = _listOf(sourceId)
        .where((item) => item.matches(track))
        .toList();
    if (hits.isEmpty) return;
    await _removeEntries(sourceId, hits);
  }

  /// 按条目精确移除（列表页带 at 时间戳，避免误删同名不同版本的歌）。
  Future<void> undislikeEntry(DislikedTrack entry) async {
    await _ensureLoaded();
    final sourceId = entry.sourceId.isEmpty ? _sourceId : entry.sourceId;
    final hits = _listOf(sourceId).where((item) {
      if (item.at != entry.at) return false;
      if (entry.ref.isNotEmpty && item.ref.isNotEmpty) {
        return item.ref == entry.ref;
      }
      return sameSongFields(item.title, item.artist, entry.title, entry.artist);
    }).toList();
    if (hits.isEmpty) return;
    await _removeEntries(sourceId, hits);
  }

  Future<void> _removeEntries(
    String sourceId,
    List<DislikedTrack> targets,
  ) async {
    if (_canWriteRemote() && _sourceId == sourceId) {
      final remote = targets
          .where((item) => item.synced && item.ref.isNotEmpty)
          .toList();
      if (remote.isNotEmpty) {
        await _editRemote(
          sourceId: sourceId,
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
    final list = _listOf(sourceId);
    final next = List<DislikedTrack>.of(list)..removeWhere(targets.contains);
    _itemsBySource[sourceId] = next;
    _mutationSeq++;
    await _persist();
    if (ref.mounted && _sourceId == sourceId) {
      state = state.copyWith(
        items: List<DislikedTrack>.unmodifiable(next),
        syncError: null,
      );
    }
  }

  /// 清空当前来源的全部条目：先删能同步的远端条目，再清本地。
  Future<void> clearAll() async {
    await _ensureLoaded();
    final sourceId = _sourceId;
    final current = List<DislikedTrack>.of(_listOf(sourceId));
    if (current.isEmpty) return;
    if (_canWriteRemote()) {
      final remote = current
          .where((item) => item.synced && item.ref.isNotEmpty)
          .toList();
      if (remote.isNotEmpty) {
        await _editRemote(
          sourceId: sourceId,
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
    _itemsBySource[sourceId] = <DislikedTrack>[];
    _mutationSeq++;
    await _persist();
    if (ref.mounted && _sourceId == sourceId) {
      state = state.copyWith(items: const <DislikedTrack>[], syncError: null);
    }
  }

  /// 从当前账号来源的官方黑名单拉取并合并（只处理当前来源，不影响其他来源）。
  Future<void> refreshFromAccount() async {
    final sourceId = _sourceId;
    final active = ref.read(activeAccountProvider);
    final account = active.state;
    if (!account.isLoggedIn ||
        active.sourceId != sourceId ||
        !_canWriteRemote() ||
        state.syncing) {
      return;
    }
    await _ensureLoaded();
    if (!ref.mounted || _sourceId != sourceId) return;
    if (!account.isLoggedIn || state.syncing) return;
    state = state.copyWith(syncing: true, syncError: null);
    final seqAtStart = _mutationSeq;
    try {
      final remote = await _fetchRemote(sourceId);
      if (!ref.mounted || _sourceId != sourceId) return;
      final changedDuringFetch = seqAtStart != _mutationSeq;
      final merged = <DislikedTrack>[];
      for (final entry in remote) {
        if (!merged.any((item) => item.sameEntry(entry))) merged.add(entry);
      }
      final current = _listOf(sourceId);
      final pending = <DislikedTrack>[];
      for (final local in current) {
        if (local.synced) {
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
      _itemsBySource[sourceId] = _trimmed(merged);
      await _persist();
      if (!ref.mounted || _sourceId != sourceId) return;
      state = state.copyWith(
        items: List<DislikedTrack>.unmodifiable(_itemsBySource[sourceId]!),
        syncing: false,
        syncError: null,
      );
      if (pending.isNotEmpty) {
        await _uploadPending(sourceId, pending);
      }
    } catch (error) {
      if (!ref.mounted || _sourceId != sourceId) return;
      state = state.copyWith(syncing: false, syncError: '$error');
    }
  }

  Future<void> _uploadPending(
    String sourceId,
    List<DislikedTrack> pending,
  ) async {
    if (!ref.mounted || _sourceId != sourceId || !_canWriteRemote()) return;
    try {
      await _editRemote(
        sourceId: sourceId,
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
      final updated = _listOf(sourceId)
          .map(
            (item) => refs.contains(item.ref) && !item.synced
                ? item.copyWith(synced: true)
                : item,
          )
          .toList();
      _itemsBySource[sourceId] = updated;
      await _persist();
      if (ref.mounted && _sourceId == sourceId) {
        state = state.copyWith(
          items: List<DislikedTrack>.unmodifiable(updated),
        );
      }
    } catch (_) {
      // 上传失败保留本地未同步状态，下次刷新再补传。
    }
  }
}
