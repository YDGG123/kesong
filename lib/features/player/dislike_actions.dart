import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/diagnostics/kesong_log.dart';
import '../account/active_account.dart';
import '../account/cloud_library_controller.dart';
import '../account/fm_controller.dart';
import '../account/plugin_account_cloud.dart';
import '../plugins/capabilities/plugin_cloud_adapter.dart';
import 'dislike_controller.dart';
import 'models/song_match.dart';
import 'models/track.dart';
import 'player_controller.dart';

/// 这首歌是否在今天的每日推荐里：先按曲库 id 匹配，再按同曲规则兜底。
bool _isInTodayDaily(List<Track> daily, Track track, String sourceId) {
  final sameSource = daily
      .where(
        (item) =>
            item.source.id == sourceId && item.source.id == track.source.id,
      )
      .toList(growable: false);
  for (final item in sameSource) {
    if (item.id == track.id) return true;
  }
  for (final item in sameSource) {
    if (sameTrack(item, track)) return true;
  }
  return false;
}

/// 点「不喜欢」的统一入口：标记（本地/官方黑名单）+ 场景反馈 + 队列与 FM 联动 + 可撤销提示。
///
/// 已经不喜欢时再点等于「恢复推荐」。
Future<void> toggleDislikeFromUi({
  required ProviderContainer container,
  required Track track,
  ScaffoldMessengerState? messenger,
}) async {
  final disliked = container.read(dislikeControllerProvider).isDisliked(track);
  if (disliked) {
    await restoreDislikedFromUi(
      container: container,
      track: track,
      messenger: messenger,
    );
    return;
  }
  await dislikeTrackFromUi(
    container: container,
    track: track,
    messenger: messenger,
  );
}

/// 标为「不喜欢」并立刻联动：正在播就切下一首，队列里的同款曲一并移除。
Future<void> dislikeTrackFromUi({
  required ProviderContainer container,
  required Track track,
  ScaffoldMessengerState? messenger,
}) async {
  final wasLiked = container
      .read(cloudLibraryControllerProvider)
      .isLikedTrack(track);
  try {
    var outcome = await container
        .read(dislikeControllerProvider.notifier)
        .dislike(track);
    final player = container.read(playerControllerProvider);
    final fm = container.read(fmControllerProvider);
    final inFm = fm.active && player.queueOrigin == 'fm';
    FmDislikeOutcome? fmDislike;
    if (inFm) {
      fmDislike = await container
          .read(fmControllerProvider.notifier)
          .onTrackDisliked(track);
    } else {
      await container
          .read(playerControllerProvider.notifier)
          .dismissTrack(track);
    }
    // 没有账号级统一「不喜欢列表」的来源按场景反馈（失败不阻断本地标记）：
    // 私人漫游走 reportFmFeedback(garbage)，每日推荐走 reportDailyFeedback。
    final active = container.read(activeAccountProvider);
    final sourceId = active.sourceId;
    var inDaily = false;
    var replacementsCount = 0;
    if (!outcome.syncSupported &&
        active.pluginReady &&
        active.state.isLoggedIn) {
      final gateway = container.read(pluginCloudGatewayProvider);
      if (inFm) {
        if (gateway.supports(
          sourceId,
          'recommendations@1',
          'reportFmFeedback',
        )) {
          final sent = fmDislike?.feedbackSent ?? false;
          final ok = fmDislike?.feedbackOk ?? false;
          outcome = outcome.copyWith(
            scene: DislikeFeedbackScene.fm,
            sceneFeedbackFailed: sent && !ok,
          );
        }
      } else if (gateway.supports(
        sourceId,
        'recommendations@1',
        'reportDailyFeedback',
      )) {
        final daily = container
            .read(cloudLibraryControllerProvider)
            .dailyTracks;
        if (_isInTodayDaily(daily, track, sourceId)) {
          inDaily = true;
          var failed = false;
          try {
            final replacements = await gateway.reportDailyFeedback(
              sourceId,
              track,
            );
            replacementsCount = replacements.length;
            if (replacements.isNotEmpty) {
              await container
                  .read(cloudLibraryControllerProvider.notifier)
                  .mergeDailyReplacements(replacements);
            }
          } catch (_) {
            failed = true;
          }
          outcome = outcome.copyWith(
            scene: DislikeFeedbackScene.daily,
            sceneFeedbackFailed: failed,
          );
        }
      }
    }
    KesongLog.instance.log(
      KesongLogLevel.info,
      'playback',
      'dislike.submit',
      message: '不喜欢：${track.title} · ${track.artist}',
      fields: <String, Object?>{
        'sourceId': sourceId,
        'inFm': inFm,
        'inDaily': inDaily,
        'syncSupported': outcome.syncSupported,
        'scene': outcome.scene.name,
        'sceneFeedbackFailed': outcome.sceneFeedbackFailed,
        'replacements': replacementsCount,
        'fmFeedbackSent': fmDislike?.feedbackSent ?? false,
        'fmFeedbackOk': fmDislike?.feedbackOk,
        'fmReturned': fmDislike?.returned ?? 0,
      },
    );
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        // material_ui 1.13 起带操作按钮的 SnackBar 默认 persist=true，不显式关掉会一直挂着。
        persist: false,
        content: Text(outcome.message),
        action: SnackBarAction(
          label: '撤销',
          onPressed: () {
            unawaited(
              _undoDislikeFromUi(
                container: container,
                track: track,
                wasLiked: wasLiked,
                messenger: messenger,
              ),
            );
          },
        ),
      ),
    );
  } catch (error) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text('$error')));
  }
}

/// 点了「喜欢」之后：这首歌若被标过「不喜欢」，顺手恢复推荐。
///
/// 尽力而为：官方黑名单删除失败不打断「喜欢」本身，下次同步以官方为准。
Future<void> clearDislikeAfterLike(
  ProviderContainer container,
  Track track,
) async {
  if (!container.read(dislikeControllerProvider).isDisliked(track)) return;
  try {
    await container.read(dislikeControllerProvider.notifier).undislike(track);
  } catch (_) {
    // 忽略，喜欢已经成功。
  }
}

/// 取消「不喜欢」恢复推荐。
Future<void> restoreDislikedFromUi({
  required ProviderContainer container,
  required Track track,
  ScaffoldMessengerState? messenger,
}) async {
  try {
    await container.read(dislikeControllerProvider.notifier).undislike(track);
    final localOnly = !container.read(dislikeSyncSupportedProvider);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          localOnly
              ? '已恢复推荐《${track.title}》，仅在本机恢复显示'
              : '已恢复推荐《${track.title}》',
        ),
      ),
    );
  } catch (error) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text('$error')));
  }
}

Future<void> _undoDislikeFromUi({
  required ProviderContainer container,
  required Track track,
  required bool wasLiked,
  ScaffoldMessengerState? messenger,
}) async {
  try {
    await container.read(dislikeControllerProvider.notifier).undislike(track);
    if (wasLiked) {
      // 之前是「喜欢」的，撤销不喜欢时把喜欢也重新点回来。
      await container
          .read(cloudLibraryControllerProvider.notifier)
          .toggleLike(track);
    }
    final localOnly = !container.read(dislikeSyncSupportedProvider);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          localOnly
              ? '已恢复推荐《${track.title}》，仅在本机恢复显示'
              : '已撤销，恢复推荐《${track.title}》',
        ),
      ),
    );
  } catch (error) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text('撤销没成功：$error')));
  }
}
