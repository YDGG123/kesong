import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/storage/key_value_store.dart';
import '../player/data/playback_auth.dart';
import 'data/account_http.dart';
import 'data/account_repository.dart';
import 'data/kugou_account_api.dart';
import 'data/secure_session_store.dart';
import 'models/account_models.dart';

@immutable
class AccountState {
  const AccountState({
    this.session = AccountSession.empty,
    this.ready = false,
    this.vip,
    this.vipLoading = false,
    this.vipError,
    this.tokenDead = false,
  });

  final AccountSession session;
  final bool ready;
  final VipInfo? vip;
  final bool vipLoading;
  final String? vipError;
  final bool tokenDead;

  bool get isLoggedIn => session.isLoggedIn;
  String get displayName {
    if (!isLoggedIn) return '还没登录';
    if (session.nickname.isNotEmpty) return session.nickname;
    return '酷狗用户 ${session.userid}';
  }

  AccountState copyWith({
    AccountSession? session,
    bool? ready,
    Object? vip = _unset,
    bool? vipLoading,
    Object? vipError = _unset,
    bool? tokenDead,
  }) {
    return AccountState(
      session: session ?? this.session,
      ready: ready ?? this.ready,
      vip: identical(vip, _unset) ? this.vip : vip as VipInfo?,
      vipLoading: vipLoading ?? this.vipLoading,
      vipError: identical(vipError, _unset)
          ? this.vipError
          : vipError as String?,
      tokenDead: tokenDead ?? this.tokenDead,
    );
  }
}

const Object _unset = Object();

final accountNativeBridgeProvider = Provider<AccountNativeBridge>(
  (ref) => const MethodChannelAccountBridge(),
);

final secureSessionStoreProvider = Provider<SecureSessionStore>((ref) {
  return NativeSecureSessionStore(
    fallbackStore: ref.watch(keyValueStoreProvider),
  );
});

final kugouAccountApiProvider = Provider<KugouAccountApi>((ref) {
  return KugouAccountApi(store: ref.watch(keyValueStoreProvider));
});

final accountRepositoryProvider = Provider<AccountRepository>((ref) {
  return AccountRepository(
    api: ref.watch(kugouAccountApiProvider),
    sessionStore: ref.watch(secureSessionStoreProvider),
    store: ref.watch(keyValueStoreProvider),
    bridge: ref.watch(accountNativeBridgeProvider),
  );
});

/// 账号仓库到播放层的适配器：取流时只拿当前会话与续期/设备注册能力。
class RepositoryPlaybackAuth implements PlaybackAuthSource {
  RepositoryPlaybackAuth(this._repo);

  final AccountRepository _repo;

  @override
  PlaybackCredentials? get current {
    final session = _repo.session;
    if (!session.isLoggedIn) return null;
    return PlaybackCredentials(token: session.token, userid: session.userid);
  }

  @override
  Future<void> ensureDeviceRegistered(String token, String userid) {
    return _repo.ensureDeviceRegistered(token, userid);
  }

  @override
  Future<PlaybackCredentials?> refresh(String token, String userid) async {
    final next = await _repo.refreshSession(token, userid);
    if (next.token.isEmpty || next.userid.isEmpty) return null;
    return PlaybackCredentials(token: next.token, userid: next.userid);
  }

  @override
  Future<void> clearAuthCache() => _repo.store.remove(kKugouPlayAuthCacheKey);
}

final playbackAuthSourceProvider = Provider<PlaybackAuthSource>((ref) {
  return RepositoryPlaybackAuth(ref.watch(accountRepositoryProvider));
});

final accountControllerProvider =
    NotifierProvider<AccountController, AccountState>(AccountController.new);

class AccountController extends Notifier<AccountState> {
  late AccountRepository _repo;

  AccountRepository get repository => _repo;

  @override
  AccountState build() {
    _repo = ref.read(accountRepositoryProvider);
    _repo.onSessionUpdated = (session) {
      if (!ref.mounted) return;
      state = state.copyWith(session: session);
    };
    _repo.onTokenDead = (dead) {
      if (!ref.mounted) return;
      state = state.copyWith(tokenDead: dead);
    };
    unawaited(_restore());
    return const AccountState();
  }

  Future<void> _restore() async {
    await _repo.restore();
    if (!ref.mounted) return;
    state = state.copyWith(session: _repo.session, ready: true);
    if (!_repo.session.isLoggedIn) return;
    await _repo.prolongIfStale();
    if (!ref.mounted) return;
    state = state.copyWith(session: _repo.session);
    await Future.wait(<Future<void>>[refreshVip(), refreshProfile()]);
  }

  Future<void> acceptLogin({
    required String token,
    required String userid,
    String nickname = '',
    String avatar = '',
  }) async {
    state = state.copyWith(
      session: AccountSession(
        token: token,
        userid: userid,
        nickname: nickname,
        avatar: avatar,
      ),
      ready: true,
    );
    final session = await _repo.acceptLogin(
      token: token,
      userid: userid,
      nickname: nickname,
      avatar: avatar,
    );
    if (!ref.mounted) return;
    state = state.copyWith(session: session, tokenDead: false);
    // 登录已完成，会员/资料后台刷新，不拖住登录弹层关闭。
    unawaited(refreshVip());
    unawaited(refreshProfile());
  }

  Future<void> logout() async {
    await _repo.logout();
    if (!ref.mounted) return;
    state = const AccountState(ready: true);
  }

  Future<void> refreshVip() async {
    if (!state.isLoggedIn) return;
    state = state.copyWith(vipLoading: true, vipError: null);
    try {
      final info = await _repo.withAuth(
        (token, userid) => _repo.api.fetchVipInfo(token, userid),
      );
      if (!ref.mounted) return;
      state = state.copyWith(vip: info, vipLoading: false, vipError: null);
    } catch (error) {
      if (!ref.mounted) return;
      final message = '$error';
      final dead = isAuthDeadText(message);
      if (dead) state = state.copyWith(tokenDead: true);
      state = state.copyWith(
        vipLoading: false,
        vipError: dead ? '登录已失效，重新登录就能读到会员状态' : message,
      );
    }
  }

  Future<void> refreshProfile() async {
    if (!state.isLoggedIn) return;
    try {
      final profile = await _repo.withAuth(
        (token, userid) => _repo.api.fetchUserInfo(token, userid),
      );
      if (!ref.mounted) return;
      if (profile.nickname.isNotEmpty || profile.avatar.isNotEmpty) {
        await _repo.updateProfile(
          nickname: profile.nickname.isNotEmpty ? profile.nickname : null,
          avatar: profile.avatar.isNotEmpty ? profile.avatar : null,
        );
        if (!ref.mounted) return;
        state = state.copyWith(session: _repo.session);
      }
    } catch (_) {
      // 昵称拿不到不影响用，退化成 ID。
    }
  }

  Future<DailyVipResult> claimDailyVip() async {
    final session = state.session;
    if (!session.isLoggedIn) {
      return const DailyVipResult(upgraded: false, message: '登录后才能领取');
    }
    try {
      final result = await _repo.withAuth(
        (token, userid) => _repo.api.claimDailyVip(token, userid),
      );
      await refreshVip();
      return result;
    } catch (error) {
      return DailyVipResult(upgraded: false, message: '$error');
    }
  }

  Future<void> retryAll() async {
    await Future.wait(<Future<void>>[refreshVip(), refreshProfile()]);
  }

  /// 登录页用：官方网页登录（WKWebView），返回后走与扫码/短信相同的落地流程。
  Future<bool> loginWithOfficialWeb() async {
    try {
      final result = await _repo.bridge.loginWeb();
      if (result == null || result.token.isEmpty) return false;
      await acceptLogin(token: result.token, userid: result.userid);
      return true;
    } on AccountNativeException {
      rethrow;
    } on AccountHttpException {
      rethrow;
    }
  }
}
