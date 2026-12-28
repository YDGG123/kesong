import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/key_value_store.dart';
import '../capabilities/plugin_secrets.dart';
import '../manager/plugin_manager.dart';
import '../manager/plugin_source_index.dart' show pluginClockProvider;
import '../models/plugin_error.dart';
import '../runtime/plugin_runtime.dart';
import 'plugin_account_store.dart';
import 'plugin_auth_models.dart';

/// 账号状态（只含公开资料；凭证在原生 secrets）。
@immutable
class PluginAccountsState {
  const PluginAccountsState({
    this.bootstrapped = false,
    this.accounts = const <String, PluginAccountRecord>{},
    this.refreshing = const <String>{},
    this.errors = const <String, String>{},
  });

  final bool bootstrapped;
  final Map<String, PluginAccountRecord> accounts;

  /// 正在恢复/续期的来源 id。
  final Set<String> refreshing;
  final Map<String, String> errors;

  PluginAccountsState copyWith({
    bool? bootstrapped,
    Map<String, PluginAccountRecord>? accounts,
    Set<String>? refreshing,
    Map<String, String>? errors,
  }) {
    return PluginAccountsState(
      bootstrapped: bootstrapped ?? this.bootstrapped,
      accounts: accounts ?? this.accounts,
      refreshing: refreshing ?? this.refreshing,
      errors: errors ?? this.errors,
    );
  }
}

/// `auth@1` 账号管理器：登录、恢复、单飞续期、退出与凭证隔离存储。
class PluginAccountsNotifier extends Notifier<PluginAccountsState> {
  static const String _credentialsSlot = 'credentials';

  bool _bootstrapped = false;
  final Map<String, Future<PluginAccountRecord?>> _inflightRestore =
      <String, Future<PluginAccountRecord?>>{};
  final Map<String, Future<PluginAccountRecord?>> _inflightRefresh =
      <String, Future<PluginAccountRecord?>>{};

  PluginAccountStore get _store =>
      PluginAccountStore(ref.read(keyValueStoreProvider));

  PluginSecretsStore get _secrets => ref.read(pluginSecretsStoreProvider);

  int _now() => ref.read(pluginClockProvider)();

  @override
  PluginAccountsState build() {
    _bootstrapped = false;
    _inflightRestore.clear();
    _inflightRefresh.clear();
    return const PluginAccountsState();
  }

  Future<void> bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    Map<String, PluginAccountRecord> accounts;
    try {
      accounts = await _store.load();
    } catch (_) {
      accounts = <String, PluginAccountRecord>{};
    }
    state = state.copyWith(
      bootstrapped: true,
      accounts: Map<String, PluginAccountRecord>.unmodifiable(accounts),
    );
  }

  String _namespace(String sourceId) => 'account.$sourceId';

  /// 找到正在运行、声明了该来源并具备账号能力的插件 id。
  String? pluginIdForSource(String sourceId) {
    final manager = ref.read(pluginManagerProvider);
    for (final entry in manager.entries) {
      if (entry.status != PluginStatus.running) continue;
      final manifest = entry.manifest;
      if (manifest == null) continue;
      if (manifest.sources.any(
        (source) => source.id == sourceId && source.requires.contains('auth@1'),
      )) {
        return entry.record.id;
      }
    }
    return null;
  }

  RegisteredCapability? _authCapabilityForPlugin(
    String pluginId,
    String sourceId,
  ) {
    return ref
        .read(pluginManagerProvider.notifier)
        .sourceCapability(pluginId, sourceId, 'auth@1');
  }

  bool _supportsKind(RegisteredCapability cap, String kind) {
    return switch (kind) {
      'qr' => cap.hasMethod('createQrLogin') && cap.hasMethod('pollQrLogin'),
      'sms' => cap.hasMethod('sendSmsCode') && cap.hasMethod('smsLogin'),
      'web' => cap.hasMethod('webLogin'),
      _ => false,
    };
  }

  List<PluginLoginMethod> _inferMethods(RegisteredCapability cap) {
    final out = <PluginLoginMethod>[];
    if (_supportsKind(cap, 'qr')) {
      out.add(
        PluginLoginMethod(
          id: 'qr',
          label: PluginLoginMethod.defaultLabel('qr'),
          kind: 'qr',
        ),
      );
    }
    if (_supportsKind(cap, 'sms')) {
      out.add(
        PluginLoginMethod(
          id: 'sms',
          label: PluginLoginMethod.defaultLabel('sms'),
          kind: 'sms',
        ),
      );
    }
    if (_supportsKind(cap, 'web')) {
      out.add(
        PluginLoginMethod(
          id: 'web',
          label: PluginLoginMethod.defaultLabel('web'),
          kind: 'web',
        ),
      );
    }
    return out;
  }

  Future<List<PluginLoginMethod>> loginMethods(
    String pluginId,
    String sourceId,
  ) async {
    final cap = _authCapabilityForPlugin(pluginId, sourceId);
    if (cap == null || cap.methods.isEmpty) return const <PluginLoginMethod>[];
    if (cap.hasMethod('getLoginMethods')) {
      final raw = await _invoke(pluginId, sourceId, 'getLoginMethods');
      if (raw is List) {
        final out = <PluginLoginMethod>[];
        final seen = <String>{};
        for (final item in raw) {
          if (item is! Map) continue;
          final rawId = item['id'];
          final id = rawId is String ? rawId.trim() : '';
          if (id.isEmpty || !seen.add(id)) continue;
          final rawKind = item['kind'] ?? item['type'];
          final kindText = rawKind is String
              ? rawKind.trim().toLowerCase()
              : '';
          final kind = PluginLoginMethod.supportedKinds.contains(kindText)
              ? kindText
              : PluginLoginMethod.inferKind(id);
          if (!_supportsKind(cap, kind)) continue;
          final rawLabel = item['label'] ?? item['name'];
          final label = rawLabel is String && rawLabel.trim().isNotEmpty
              ? rawLabel.trim()
              : PluginLoginMethod.defaultLabel(kind);
          out.add(
            PluginLoginMethod(
              id: id,
              label: label.length > 40 ? label.substring(0, 40) : label,
              kind: kind,
            ),
          );
        }
        if (out.isNotEmpty) return out;
      }
    }
    return _inferMethods(cap);
  }

  Future<Object?> _invoke(
    String pluginId,
    String sourceId,
    String method, {
    List<Object?> args = const <Object?>[],
    Duration timeout = const Duration(seconds: 20),
  }) {
    final cap = _authCapabilityForPlugin(pluginId, sourceId);
    if (cap == null || !cap.hasMethod(method)) {
      throw PluginException(PluginErrorCodes.unsupported, '插件未实现登录方法 $method');
    }
    return ref
        .read(pluginManagerProvider.notifier)
        .invokeSourceCapability(
          pluginId: pluginId,
          sourceId: sourceId,
          capability: 'auth@1',
          method: method,
          args: args,
          timeout: timeout,
        );
  }

  /// 登录流程门禁：仅在此后、结束前插件可调用 `host.ui.openWebSession`。
  void beginAuthFlow(String pluginId) {
    ref.read(pluginManagerProvider.notifier).beginLoginFlow(pluginId);
  }

  void endAuthFlow(String pluginId) {
    ref.read(pluginManagerProvider.notifier).endLoginFlow(pluginId);
  }

  Future<PluginQrLoginTicket> createQrLogin(
    String pluginId,
    String sourceId, {
    String? methodId,
  }) async {
    final method = methodId?.trim();
    final raw = await _invoke(
      pluginId,
      sourceId,
      'createQrLogin',
      args: method == null || method.isEmpty
          ? const <Object?>[]
          : <Object?>[method],
    );
    return PluginQrLoginTicket.parse(raw);
  }

  /// 轮询二维码状态；`confirmed` 时会自动保存账号资料与凭证。
  Future<PluginQrPollResult> pollQrLogin(
    String pluginId,
    String sourceId,
    String qrId, {
    String? methodId,
  }) async {
    final method = methodId?.trim();
    final raw = await _invoke(
      pluginId,
      sourceId,
      'pollQrLogin',
      args: <Object?>[qrId, if (method != null && method.isNotEmpty) method],
    );
    final result = PluginQrPollResult.parse(raw);
    final session = result.session;
    if (result.status == 'confirmed' && session != null) {
      await saveSession(sourceId, session);
    }
    return result;
  }

  /// 发送短信验证码；返回重发倒计时与可选的安全验证地址。
  Future<PluginSmsCodeResult> sendSmsCode(
    String pluginId,
    String sourceId,
    String phone,
  ) async {
    final normalized = _validatePhone(phone);
    // 发码可能触发人机验证，需要处于登录流程内。
    beginAuthFlow(pluginId);
    try {
      final raw = await _invoke(
        pluginId,
        sourceId,
        'sendSmsCode',
        args: <Object?>[normalized],
      );
      return PluginSmsCodeResult.parse(raw);
    } finally {
      endAuthFlow(pluginId);
    }
  }

  Future<PluginAccountRecord> smsLogin(
    String pluginId,
    String sourceId, {
    required String phone,
    required String code,
    String? selectedUserId,
  }) async {
    final normalized = _validatePhone(phone);
    final trimmedCode = code.trim();
    if (trimmedCode.isEmpty || trimmedCode.length > 16) {
      throw const PluginException(PluginErrorCodes.invalidArgument, '请输入短信验证码');
    }
    final picked = selectedUserId?.trim() ?? '';
    if (picked.length > 128) {
      throw const PluginException(PluginErrorCodes.invalidArgument, '账号标识不合法');
    }
    final raw = await _invoke(
      pluginId,
      sourceId,
      'smsLogin',
      args: <Object?>[normalized, trimmedCode, if (picked.isNotEmpty) picked],
    );
    final selection = PluginSmsAccountSelectionRequired.tryParse(raw);
    if (selection != null) throw selection;
    final captcha = PluginSmsCaptchaRequired.tryParse(raw);
    if (captcha != null) throw captcha;
    final webFallback = PluginSmsWebLoginRequired.tryParse(raw);
    if (webFallback != null) throw webFallback;
    final session = PluginAuthSession.parse(raw);
    return saveSession(sourceId, session);
  }

  Future<PluginAccountRecord> webLogin(String pluginId, String sourceId) async {
    beginAuthFlow(pluginId);
    try {
      final raw = await _invoke(
        pluginId,
        sourceId,
        'webLogin',
        timeout: const Duration(minutes: 16),
      );
      final session = PluginAuthSession.parse(raw);
      return await saveSession(sourceId, session);
    } finally {
      endAuthFlow(pluginId);
    }
  }

  /// 取消进行中的登录（尽力而为；插件未实现或失败都忽略）。
  Future<void> cancelLogin(String pluginId, String sourceId) async {
    final cap = _authCapabilityForPlugin(pluginId, sourceId);
    if (cap == null || !cap.hasMethod('cancelLogin')) return;
    try {
      await _invoke(pluginId, sourceId, 'cancelLogin');
    } catch (_) {
      // 取消是尽力操作。
    }
  }

  String _validatePhone(String phone) {
    final normalized = phone.replaceAll(RegExp(r'\s+'), '').trim();
    if (normalized.isEmpty || normalized.length > 32) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '请输入正确的手机号',
      );
    }
    return normalized;
  }

  /// 保存登录会话：资料写 KV，凭证写原生 secrets。
  Future<PluginAccountRecord> saveSession(
    String sourceId,
    PluginAuthSession session, {
    bool preserveCredentials = false,
  }) async {
    await bootstrap();
    final credentials = session.credentials;
    if (credentials != null) {
      String encoded;
      try {
        encoded = jsonEncode(credentials);
      } catch (_) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          '登录凭证无法序列化保存',
        );
      }
      try {
        await _secrets.set(_namespace(sourceId), _credentialsSlot, encoded);
      } catch (_) {
        throw const PluginException(PluginErrorCodes.unavailable, '无法安全保存登录凭证');
      }
    } else if (!preserveCredentials) {
      try {
        await _secrets.remove(_namespace(sourceId), _credentialsSlot);
      } catch (_) {
        // 旧凭证清理失败不阻塞新登录。
      }
    }
    final record = PluginAccountRecord.fromSession(
      sourceId: sourceId,
      session: session,
      nowMs: _now(),
    );
    final next = Map<String, PluginAccountRecord>.of(state.accounts)
      ..[sourceId] = record;
    await _store.save(next);
    final errors = Map<String, String>.of(state.errors)..remove(sourceId);
    state = state.copyWith(
      accounts: Map<String, PluginAccountRecord>.unmodifiable(next),
      errors: Map<String, String>.unmodifiable(errors),
    );
    return record;
  }

  Future<Object?> _readCredentials(String sourceId) async {
    try {
      final encoded = await _secrets.get(
        _namespace(sourceId),
        _credentialsSlot,
      );
      if (encoded == null || encoded.trim().isEmpty) return null;
      return jsonDecode(encoded);
    } catch (_) {
      return null;
    }
  }

  /// 启动时恢复会话；返回 null 表示账号已失效并被移除。
  Future<PluginAccountRecord?> restore(String sourceId) {
    final existing = _inflightRestore[sourceId];
    if (existing != null) return existing;
    final future = _doRestore(sourceId);
    _inflightRestore[sourceId] = future;
    unawaited(
      future.then<void>((_) {}, onError: (_) {}).whenComplete(() {
        if (identical(_inflightRestore[sourceId], future)) {
          _inflightRestore.remove(sourceId);
        }
      }),
    );
    return future;
  }

  Future<PluginAccountRecord?> _doRestore(String sourceId) async {
    await bootstrap();
    final record = state.accounts[sourceId];
    if (record == null) return null;
    final pluginId = pluginIdForSource(sourceId);
    if (pluginId == null) return record;
    final cap = _authCapabilityForPlugin(pluginId, sourceId);
    if (cap == null || !cap.hasMethod('restoreSession')) return record;
    return _runRefresh(
      sourceId: sourceId,
      pluginId: pluginId,
      method: 'restoreSession',
    );
  }

  /// 单飞续期：优先 `refreshSession`，没有则回退 `restoreSession`。
  Future<PluginAccountRecord?> refresh(String sourceId) {
    final existing = _inflightRefresh[sourceId];
    if (existing != null) return existing;
    final future = _doRefresh(sourceId);
    _inflightRefresh[sourceId] = future;
    unawaited(
      future.then<void>((_) {}, onError: (_) {}).whenComplete(() {
        if (identical(_inflightRefresh[sourceId], future)) {
          _inflightRefresh.remove(sourceId);
        }
      }),
    );
    return future;
  }

  /// 每日概念版 VIP 领取（插件可选实现 `auth@1.claimDailyVip`）。
  Future<({bool success, bool upgraded, String message})> claimDailyVip(
    String sourceId,
  ) async {
    await bootstrap();
    final pluginId = pluginIdForSource(sourceId);
    if (pluginId == null) {
      throw const PluginException(PluginErrorCodes.unavailable, '未找到可用的账号插件');
    }
    final cap = _authCapabilityForPlugin(pluginId, sourceId);
    if (cap == null || !cap.hasMethod('claimDailyVip')) {
      throw const PluginException(
        PluginErrorCodes.unavailable,
        '当前插件不支持领取每日 VIP',
      );
    }
    final raw = await _invoke(
      pluginId,
      sourceId,
      'claimDailyVip',
      timeout: const Duration(seconds: 20),
    );
    if (raw is! Map) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '领取结果格式不正确',
      );
    }
    final message =
        raw['message'] is String && (raw['message'] as String).trim().isNotEmpty
        ? (raw['message'] as String).trim()
        : '已领取';
    return (
      success: raw['success'] == true,
      upgraded: raw['upgraded'] == true,
      message: message,
    );
  }

  Future<PluginAccountRecord?> _doRefresh(String sourceId) async {
    await bootstrap();
    final record = state.accounts[sourceId];
    if (record == null) return null;
    final pluginId = pluginIdForSource(sourceId);
    if (pluginId == null) return record;
    final cap = _authCapabilityForPlugin(pluginId, sourceId);
    if (cap == null) return record;
    final method = cap.hasMethod('refreshSession')
        ? 'refreshSession'
        : (cap.hasMethod('restoreSession') ? 'restoreSession' : null);
    if (method == null) return record;
    return _runRefresh(sourceId: sourceId, pluginId: pluginId, method: method);
  }

  Future<PluginAccountRecord?> _runRefresh({
    required String sourceId,
    required String pluginId,
    required String method,
  }) async {
    final credentials = await _readCredentials(sourceId);
    state = state.copyWith(
      refreshing: Set<String>.unmodifiable(<String>{
        ...state.refreshing,
        sourceId,
      }),
      errors: Map<String, String>.unmodifiable(
        Map<String, String>.of(state.errors)..remove(sourceId),
      ),
    );
    try {
      final raw = await _invoke(
        pluginId,
        sourceId,
        method,
        args: <Object?>[credentials],
      );
      if (raw == null) {
        await _removeLocal(sourceId);
        return null;
      }
      final session = PluginAuthSession.parse(raw);
      return await saveSession(
        sourceId,
        session,
        preserveCredentials: credentials != null,
      );
    } catch (error) {
      final message = error is PluginException
          ? error.message
          : '恢复登录失败：$error';
      state = state.copyWith(
        errors: Map<String, String>.unmodifiable(
          Map<String, String>.of(state.errors)..[sourceId] = message,
        ),
      );
      rethrow;
    } finally {
      state = state.copyWith(
        refreshing: Set<String>.unmodifiable(
          Set<String>.of(state.refreshing)..remove(sourceId),
        ),
      );
    }
  }

  /// 退出登录：先尽力通知插件 `logout(credentials)`，再清除本地资料与凭证。
  Future<void> logout(String sourceId) async {
    await bootstrap();
    final exists = state.accounts.containsKey(sourceId);
    final pluginId = pluginIdForSource(sourceId);
    if (pluginId != null) {
      final cap = _authCapabilityForPlugin(pluginId, sourceId);
      if (cap != null && cap.hasMethod('logout')) {
        final credentials = await _readCredentials(sourceId);
        try {
          await _invoke(
            pluginId,
            sourceId,
            'logout',
            args: <Object?>[credentials],
          );
        } catch (_) {
          // 插件退出接口失败也要清本地。
        }
      }
    }
    await _removeLocal(sourceId);
    if (!exists) {
      final errors = Map<String, String>.of(state.errors)..remove(sourceId);
      state = state.copyWith(errors: Map<String, String>.unmodifiable(errors));
    }
  }

  Future<void> _removeLocal(String sourceId) async {
    try {
      await _secrets.remove(_namespace(sourceId), _credentialsSlot);
    } catch (_) {}
    try {
      final accounts = await _store.load();
      if (accounts.remove(sourceId) != null) {
        await _store.save(accounts);
      }
    } catch (_) {}
    final next = Map<String, PluginAccountRecord>.of(state.accounts)
      ..remove(sourceId);
    final errors = Map<String, String>.of(state.errors)..remove(sourceId);
    state = state.copyWith(
      accounts: Map<String, PluginAccountRecord>.unmodifiable(next),
      errors: Map<String, String>.unmodifiable(errors),
    );
  }
}

final pluginAccountManagerProvider =
    NotifierProvider<PluginAccountsNotifier, PluginAccountsState>(
      PluginAccountsNotifier.new,
    );
