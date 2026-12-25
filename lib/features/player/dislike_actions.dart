import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../account/cloud_library_controller.dart';
import '../account/fm_controller.dart';
import 'dislike_controller.dart';
import 'models/track.dart';
import 'player_controller.dart';

/// 点「不喜欢」的统一入口：标记（本地/官方黑名单）+ 队列与 FM 联动 + 可撤销提示。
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
    final outcome = await container
        .read(dislikeControllerProvider.notifier)
        .dislike(track);
    final player = container.read(playerControllerProvider);
    final fm = container.read(fmControllerProvider);
    if (fm.active && player.queueOrigin == 'fm') {
      await container
          .read(fmControllerProvider.notifier)
          .onTrackDisliked(track);
    } else {
      await container
          .read(playerControllerProvider.notifier)
          .dismissTrack(track);
    }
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
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text('已恢复推荐《${track.title}》')));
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
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(content: Text('已撤销，恢复推荐《${track.title}》')),
    );
  } catch (error) {
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(SnackBar(content: Text('撤销没成功：$error')));
  }
}
