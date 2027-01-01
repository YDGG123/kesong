import 'dart:async';

import 'package:kesong/features/announcement/announcement_controller.dart';
import 'package:kesong/features/announcement/announcement_network.dart';

/// 可控的公告网络假实现：按地址返回文本或统一抛错，可加门控模拟慢请求。
class FakeAnnouncementNetwork implements AnnouncementNetwork {
  final Map<String, String> responses = <String, String>{};
  Object? error;
  Completer<void>? gate;
  int fetchCalls = 0;
  final List<Uri> fetchUris = <Uri>[];

  @override
  Future<String> fetchText(Uri uri) async {
    fetchCalls++;
    fetchUris.add(uri);
    final pending = gate;
    if (pending != null) await pending.future;
    final failure = error;
    if (failure != null) throw failure;
    final text = responses[uri.toString()];
    if (text == null) {
      throw const AnnouncementException('公告加载失败（HTTP 404）');
    }
    return text;
  }
}

/// 固定初始状态的公告控制器替身：用于只关心界面展示与本地已读变化的 Widget 测试，
/// 不触发真实网络与持久化。
class FakeAnnouncementController extends AnnouncementController {
  FakeAnnouncementController(this.initial);

  final AnnouncementState initial;

  @override
  AnnouncementState build() => initial;

  @override
  Future<void> bootstrap() async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> autoCheckIfDue({bool coldStart = false}) async {}

  @override
  Future<void> markRead(String id) async {
    if (state.readIds.contains(id)) return;
    state = state.copyWith(
      readIds: Set<String>.unmodifiable(<String>{...state.readIds, id}),
    );
  }

  @override
  Future<void> markAllRead() async {
    state = state.copyWith(
      readIds: Set<String>.unmodifiable(<String>{
        ...state.readIds,
        for (final item in state.items) item.id,
      }),
    );
  }

  @override
  Future<void> dismissBanner(String id) async {
    if (state.dismissedBannerIds.contains(id)) return;
    state = state.copyWith(
      dismissedBannerIds: Set<String>.unmodifiable(<String>{
        ...state.dismissedBannerIds,
        id,
      }),
    );
  }
}
