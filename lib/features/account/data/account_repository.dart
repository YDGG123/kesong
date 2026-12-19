import 'dart:async';
import 'dart:convert';

import '../../player/data/device_identity.dart';
import '../../player/data/playback_auth.dart';
import '../../player/data/prefs.dart';
import '../models/account_models.dart';
import 'account_http.dart';
import 'kugou_account_api.dart';
import 'secure_session_store.dart';

typedef SessionUpdated = void Function(AccountSession session);
typedef TokenDeadChanged = void Function(bool dead);

/// 账号会话管理：安全存储、登录落地、设备注册（单飞）、token 续期（单飞 + 失败冷却）。
class AccountRepository {
  AccountRepository({
    required this.api,
    required this.sessionStore,
    required this.store,
    AccountNativeBridge? bridge,
    DateTime Function()? now,
  }) : bridge = bridge ?? const MethodChannelAccountBridge(),
       _now = now ?? DateTime.now;

  final KugouAccountApi api;
  final SecureSessionStore sessionStore;
  final KeyValueStore store;
  final AccountNativeBridge bridge;
  final DateTime Function() _now;

  static const String metaKey = 'moe.login.meta.v1';

  /// 登录身份标记：全账号体系已切到酷狗概念版；旧版标准版登录态（无此标记）升级后需重新登录。
  static const String loginIdentityKey = 'moe.login.identity.v1';
  static const String loginIdentityConcept = 'concept';
  static const int refreshGapMs = 30 * 60 * 1000;
  static const int refreshStaleMs = 12 * 3600 * 1000;
  static const int failCooldownMs = 5 * 60 * 1000;

  SessionUpdated? onSessionUpdated;
  TokenDeadChanged? onTokenDead;

  AccountSession _session = AccountSession.empty;
  AccountMeta _meta = const AccountMeta();
  Future<void>? _registering;
  Future<RefreshedSession>? _refreshing;
  String _refreshingKey = '';
  int _lastFailAt = 0;
  String _lastFailMessage = '';
  bool _tokenDead = false;

  AccountSession get session => _session;
  AccountMeta get meta => _meta;
  bool get tokenDead => _tokenDead;
  String get lastRefreshFailureMessage => _lastFailMessage;

  int _nowMs() => _now().millisecondsSinceEpoch;

  void _setTokenDead(bool dead) {
    if (_tokenDead == dead) return;
    _tokenDead = dead;
    onTokenDead?.call(dead);
  }

  Future<void> restore() async {
    _session = await sessionStore.load();
    _meta = await _readMeta();
    if (!_session.isLoggedIn) return;
    String identity = '';
    try {
      identity = await store.getString(loginIdentityKey) ?? '';
    } catch (_) {
      identity = '';
    }
    if (identity == loginIdentityConcept) return;
    // 旧版本存的是酷狗标准版 token：概念版接口不认（35005 token invalid）。
    await sessionStore.clear();
    _session = AccountSession.empty;
    await store.remove(kKugouPlayAuthCacheKey);
    await resetMeta();
  }

  Future<AccountMeta> _readMeta() async {
    try {
      final raw = await store.getString(metaKey);
      if (raw == null || raw.isEmpty) return const AccountMeta();
      return AccountMeta.fromJson(jsonDecode(raw));
    } catch (_) {
      return const AccountMeta();
    }
  }

  Future<void> _writeMeta(AccountMeta next) async {
    _meta = next;
    try {
      await store.setString(metaKey, jsonEncode(next.toJson()));
    } catch (_) {
      // 记不下不影响登录本身。
    }
  }

  Future<void> recordLogin() async {
    final device = await loadOrCreateDeviceIdentity(store);
    await _writeMeta(AccountMeta(loginAt: _nowMs(), dfidAtLogin: device.dfid));
  }

  Future<void> resetMeta() async {
    _meta = const AccountMeta();
    try {
      await store.remove(metaKey);
    } catch (_) {
      // 忽略。
    }
  }

  Future<bool> dfidDrifted() async {
    if (_meta.dfidAtLogin.isEmpty) return false;
    final device = await loadOrCreateDeviceIdentity(store);
    return _meta.dfidAtLogin != device.dfid;
  }

  bool refreshDue() {
    if (_meta.refreshedAt == 0) return true;
    return _nowMs() - _meta.refreshedAt > refreshGapMs;
  }

  /// 接受一次登录：先落盘 token，再注册设备（换正式 dfid），最后记登录时间。
  Future<AccountSession> acceptLogin({
    required String token,
    required String userid,
    String nickname = '',
    String avatar = '',
  }) async {
    final next = AccountSession(
      token: token,
      userid: userid,
      nickname: nickname,
      avatar: avatar,
    );
    _session = next;
    await sessionStore.save(next);
    try {
      await store.setString(loginIdentityKey, loginIdentityConcept);
    } catch (_) {
      // 标记存不下不影响本次登录。
    }
    await store.remove(kKugouPlayAuthCacheKey);
    _setTokenDead(false);
    onSessionUpdated?.call(next);
    // 先把登录落稳并返回，设备注册/续期放后台：第三方接口慢或挂起都不该卡住登录弹层。
    await recordLogin();
    unawaited(_finishDeviceSetup(next.token, next.userid));
    return _session;
  }

  Future<void> _finishDeviceSetup(String token, String userid) async {
    try {
      await ensureDeviceRegistered(token, userid);
      if (!_session.isLoggedIn) return;
      if (_session.token != token) {
        await sessionStore.save(_session);
      }
      final device = await loadOrCreateDeviceIdentity(store);
      if (_session.isLoggedIn) {
        await _writeMeta(_meta.copyWith(dfidAtLogin: device.dfid));
      }
    } catch (_) {
      // 注册/续期失败不挡登录，后续仍会用当前可用凭证。
    }
  }

  Future<void> updateProfile({String? nickname, String? avatar}) async {
    if (!_session.isLoggedIn) return;
    final next = _session.copyWith(nickname: nickname, avatar: avatar);
    if (next.nickname == _session.nickname && next.avatar == _session.avatar) {
      return;
    }
    _session = next;
    await sessionStore.save(next);
    onSessionUpdated?.call(next);
  }

  Future<void> logout() async {
    _session = AccountSession.empty;
    await sessionStore.clear();
    await store.remove(kKugouPlayAuthCacheKey);
    await resetMeta();
    _setTokenDead(false);
    onSessionUpdated?.call(AccountSession.empty);
  }

  Future<RefreshedSession> refreshSession(String token, String userid) {
    final key = '$userid:${token.length >= 8 ? token.substring(0, 8) : token}';
    if (_refreshing != null && _refreshingKey == key) return _refreshing!;
    if (_lastFailAt > 0 && _nowMs() - _lastFailAt < failCooldownMs) {
      final left = ((failCooldownMs - (_nowMs() - _lastFailAt)) / 60000).ceil();
      return Future<RefreshedSession>.error(
        AccountHttpException('刚续期失败过，$left 分钟后再试（$_lastFailMessage）'),
      );
    }
    late final Future<RefreshedSession> future;
    future = _doRefresh(token, userid)
        .then((result) {
          _lastFailAt = 0;
          _lastFailMessage = '';
          return result;
        })
        .catchError((Object error) {
          _lastFailAt = _nowMs();
          _lastFailMessage = '$error';
          throw error;
        })
        .whenComplete(() {
          if (_refreshing == future) {
            _refreshing = null;
            _refreshingKey = '';
          }
        });
    _refreshing = future;
    _refreshingKey = key;
    return future;
  }

  Future<RefreshedSession> _doRefresh(String token, String userid) async {
    final next = await api.refreshToken(token, userid);
    await _writeMeta(
      _meta.copyWith(
        refreshedAt: _nowMs(),
        refreshCount: _meta.refreshCount + 1,
      ),
    );
    final updated = _session.copyWith(token: next.token, userid: next.userid);
    _session = updated;
    await sessionStore.save(updated);
    await store.remove(kKugouPlayAuthCacheKey);
    _setTokenDead(false);
    onSessionUpdated?.call(updated);
    return next;
  }

  Future<void> prolongIfStale() async {
    if (!_session.isLoggedIn) return;
    final last = _meta.refreshedAt > 0 ? _meta.refreshedAt : _meta.loginAt;
    if (last > 0 && _nowMs() - last <= refreshStaleMs) return;
    try {
      await refreshSession(_session.token, _session.userid);
    } catch (_) {
      // 续不上就照旧用，真失效时界面提示重登。
    }
  }

  Future<T> withAuth<T>(
    Future<T> Function(String token, String userid) run,
  ) async {
    final current = _session;
    if (!current.isLoggedIn) {
      throw const AccountHttpException('还没登录酷狗账号');
    }
    try {
      return await run(current.token, current.userid);
    } catch (error) {
      if (!isAuthDeadText('$error')) rethrow;
      if (!refreshDue()) {
        _setTokenDead(true);
        throw const AccountHttpException('酷狗登录已失效，刚续过期也不行，重新登录一次吧');
      }
      RefreshedSession next;
      try {
        next = await refreshSession(current.token, current.userid);
      } catch (refreshError) {
        _setTokenDead(true);
        throw AccountHttpException('酷狗登录已失效，续期也没成（$refreshError）');
      }
      try {
        return await run(next.token, next.userid);
      } catch (retryError) {
        if (isAuthDeadText('$retryError')) {
          _setTokenDead(true);
          throw const AccountHttpException('酷狗登录已失效，重新登录一次吧');
        }
        rethrow;
      }
    }
  }

  /// 确保设备已注册（服务端只认正式 dfid）；并发只发一次。
  Future<void> ensureDeviceRegistered(String token, String userid) async {
    final current = await loadOrCreateDeviceIdentity(store);
    if (current.registered) return;
    final before = current.dfid;
    _registering ??= _registerOnce(token, userid).whenComplete(() {
      _registering = null;
    });
    await _registering;
    final after = await loadOrCreateDeviceIdentity(store);
    if (after.dfid != before &&
        token.isNotEmpty &&
        userid.isNotEmpty &&
        _session.isLoggedIn &&
        refreshDue()) {
      try {
        await refreshSession(_session.token, _session.userid);
      } catch (_) {
        // 续不上继续用旧凭证。
      }
    }
  }

  Future<void> _registerOnce(String token, String userid) async {
    await api.registerDevice(token, userid);
  }
}
