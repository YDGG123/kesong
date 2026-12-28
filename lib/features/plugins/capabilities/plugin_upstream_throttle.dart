import 'dart:async';
import 'dart:convert';

import '../models/plugin_error.dart';
import 'plugin_http_transport.dart';

/// 风控冷却时抛出的错误文案前缀（也供播放器失败链路识别，跳过原地立即重试）。
const String kUpstreamCooldownErrorPrefix = '上游接口风控冷却中';

/// 上游触发全局限速时的错误文案。
const String kUpstreamRateLimitError = '上游接口繁忙，请求过于频繁';

/// 判断错误信息是否属于上游限流/风控冷却类失败。
bool isUpstreamThrottleMessage(String? message) {
  if (message == null || message.isEmpty) return false;
  return message.contains(kUpstreamCooldownErrorPrefix) ||
      message.contains(kUpstreamRateLimitError) ||
      message.contains('账号被风控') ||
      message.contains('cookie异常');
}

class _UpstreamHostPolicy {
  const _UpstreamHostPolicy({
    required this.maxConcurrent,
    required this.burst,
    required this.refillPerSecond,
    required this.baseCooldown,
    required this.maxCooldown,
    this.minStartInterval = Duration.zero,
    this.cookieRiskCooldown = Duration.zero,
  });

  final int maxConcurrent;
  final int burst;
  final double refillPerSecond;
  final Duration baseCooldown;
  final Duration maxCooldown;

  /// 相邻两次真实请求发出的最小间隔，避免冷却刚结束一拥而上触发新一轮风控。
  final Duration minStartInterval;

  /// Cookie/账号级风控专用冷却时长（>0 时生效）：凭据失效不是降速能恢复的，
  /// 短冷却反复试探只会不断续风控，故拉长冷却等凭据恢复或手动重置。
  final Duration cookieRiskCooldown;
}

class _HostThrottleState {
  int active = 0;
  double tokens = -1; // 首次使用时按 burst 初始化
  DateTime? lastRefill;
  DateTime? lastSendStartedAt;
  DateTime? cooldownUntil;
  int cooldownLevel = 0;
}

/// 跨插件共享的上游接口限流与风控冷却器。
///
/// 背景：宇宙、拾光、内置 vkeys 等多个插件底层都打 `api.vkeys.cn`，各自独立重试会把
/// 共享 Cookie 打到「cookie异常：账号被风控无法获取 / 系统运行错误」，导致高音质大面积失败、
/// 被迫降档。这里按上游域名做全 App 共享的并发上限、令牌桶限速与风控冷却：
/// - 触发风控特征响应时进入冷却，冷却期内新请求快速失败（脚本会立即换下一个后端）；
/// - 普通 HTTP 429 对所有域名生效（尊重 `Retry-After`）。
/// 用 [clock] / [sleeper] 便于测试精确推进时间。
class PluginUpstreamThrottle {
  PluginUpstreamThrottle({
    DateTime Function()? clock,
    Future<void> Function(Duration)? sleeper,
    this.maxAcquireWait = const Duration(milliseconds: 2200),
    this.maxConcurrentOverride,
    this.minStartIntervalOverride,
    this.burstOverride,
  }) : _clock = clock ?? DateTime.now,
       _sleep = sleeper ?? Future<void>.delayed;

  /// 默认全 App 共享单例，让洛雪脚本与普通插件共用同一份上游预算。
  static final PluginUpstreamThrottle shared = PluginUpstreamThrottle();

  static final Map<String, _UpstreamHostPolicy> _hostPolicies =
      <String, _UpstreamHostPolicy>{
        // vkeys 对并发极敏感（多个洛雪脚本都会内置调用）：串行单发 + 最小间隔，
        // 配合 dedupKey 在途合并，避免多脚本并发把同一上游打到风控封号。
        'vkeys.cn': _UpstreamHostPolicy(
          maxConcurrent: 1,
          burst: 1,
          refillPerSecond: 2.5,
          minStartInterval: Duration(milliseconds: 400),
          cookieRiskCooldown: Duration(minutes: 30),
          baseCooldown: const Duration(seconds: 120),
          maxCooldown: const Duration(seconds: 300),
        ),
      };

  final DateTime Function() _clock;
  final Future<void> Function(Duration) _sleep;
  final Duration maxAcquireWait;

  // 仅测试覆盖并发保护细节时使用；生产保持 null 走上方域名策略。
  final int? maxConcurrentOverride;
  final Duration? minStartIntervalOverride;
  final int? burstOverride;

  final Map<String, _HostThrottleState> _states =
      <String, _HostThrottleState>{};

  /// 在途请求表（仅 policy 域名且显式传 dedupKey 的请求使用）：key → 进行中的 Future。
  final Map<String, Future<PluginHttpResponseData>> _inFlight =
      <String, Future<PluginHttpResponseData>>{};

  static _UpstreamHostPolicy? _policyForHost(String host) {
    final lower = host.toLowerCase();
    for (final entry in _hostPolicies.entries) {
      if (lower == entry.key || lower.endsWith('.${entry.key}')) {
        return entry.value;
      }
    }
    return null;
  }

  _HostThrottleState _stateOf(String host) =>
      _states.putIfAbsent(host, _HostThrottleState.new);

  /// 当前域名的剩余冷却时间；不在冷却中返回 `null`。
  Duration? cooldownRemaining(Uri uri) {
    final state = _states[uri.host.toLowerCase()];
    final until = state?.cooldownUntil;
    if (until == null) return null;
    final remain = until.difference(_clock());
    return remain.inMicroseconds > 0 ? remain : null;
  }

  /// 测试或恢复用：清空指定域名冷却与限速状态（不传 host 清空全部）。
  void reset([String? host]) {
    if (host == null) {
      _states.clear();
      _inFlight.clear();
    } else {
      _states.remove(host.toLowerCase());
      final prefix = '${host.toLowerCase()}\n';
      _inFlight.removeWhere((key, _) => key.startsWith(prefix));
    }
  }

  /// 判断一次 HTTP 响应是否是上游风控/限流信号（只认明确的报错文案或 429，不误判正常返回）。
  static bool isRiskResponse(PluginHttpResponseData response) {
    if (response.status == 429) return true;
    if (!_isJsonLikeSmall(response.body)) return false;
    final text = utf8.decode(response.body, allowMalformed: true);
    if (_strongRiskPattern.hasMatch(text)) return true;
    // vkeys 不同接口成功码有 0 和 200 两种，报错码（如 500011）伴随「系统运行错误」才算风控/上游异常。
    final codeMatch = _codePattern.firstMatch(text);
    final code = codeMatch == null ? null : int.tryParse(codeMatch.group(1)!);
    if (code != null && code != 0 && code != 200 && text.contains('系统运行错误')) {
      return true;
    }
    return false;
  }

  /// 判断响应是否为 Cookie 失效 / 账号级风控（区别于可短时恢复的 429 频率限流）。
  static bool isAccountRiskResponse(PluginHttpResponseData response) {
    if (response.status == 429) return false;
    if (!_isJsonLikeSmall(response.body)) return false;
    final text = utf8.decode(response.body, allowMalformed: true);
    return _accountRiskPattern.hasMatch(text);
  }

  static final RegExp _accountRiskPattern = RegExp(
    r'cookie异常|账号被风控|风控无法获取|被风控无法获取',
  );

  static final RegExp _strongRiskPattern = RegExp(
    r'cookie异常|账号被风控|风控无法获取|被风控无法获取|请求过于频繁|访问过于频繁',
  );
  static final RegExp _codePattern = RegExp(r'"code"\s*:\s*"?(-?\d+)"?');

  static bool _isJsonLikeSmall(List<int> body) {
    if (body.isEmpty || body.length > 32768) return false;
    // 避免整块解码非 JSON 大文本：取前 256 字节看是否 `{` 开头。
    final prefixLen = body.length < 256 ? body.length : 256;
    final prefix = utf8.decode(
      body.sublist(0, prefixLen),
      allowMalformed: true,
    );
    return prefix.trimLeft().startsWith('{');
  }

  /// 给一次实际传输套上按域名限流与风控冷却；[onCooldownStarted] 在真正触发新冷却时回调一次。
  ///
  /// [dedupKey] 非空时，对受策略管理的域名（如 vkeys.cn）做在途合并：同一时间窗口内
  /// 相同 dedupKey 的并发调用共享同一个 Future，只真正发出一次网络请求；请求结束即释放
  /// 合并槽，不做长期缓存。风控响应的冷却升级与回调只在领头请求里执行一次，跟随者只
  /// 共享返回结果（或领头者抛出的冷却/限流异常）。
  Future<PluginHttpResponseData> sendGuarded(
    Uri uri,
    Future<PluginHttpResponseData> Function() send, {
    void Function(Duration cooldown)? onCooldownStarted,
    String? dedupKey,
  }) async {
    final host = uri.host.toLowerCase();
    final policy = _policyForHost(host);
    if (policy == null) {
      // 非重点限流域：仅对 HTTP 429 做冷却保护，不做令牌桶限速。
      final existingCooldown = cooldownRemaining(uri);
      if (existingCooldown != null) {
        throw PluginException(
          PluginErrorCodes.network,
          '$kUpstreamCooldownErrorPrefix（${uri.host}，约 ${existingCooldown.inSeconds + 1}s 后恢复）',
        );
      }
      final response = await send();
      if (response.status == 429) {
        final duration = _cooldownDurationFrom(response);
        final alreadyCooling = cooldownRemaining(uri) != null;
        _enterCooldown(host, duration, policy: null, escalate: !alreadyCooling);
        if (!alreadyCooling) onCooldownStarted?.call(duration);
      }
      return response;
    }

    if (dedupKey != null && dedupKey.isNotEmpty) {
      final inFlightKey = '$host\n$dedupKey';
      final existing = _inFlight[inFlightKey];
      if (existing != null) {
        return await existing;
      }
      final future = _sendGuardedLimited(
        uri,
        policy,
        send,
        onCooldownStarted: onCooldownStarted,
      );
      _inFlight[inFlightKey] = future;
      try {
        return await future;
      } finally {
        if (identical(_inFlight[inFlightKey], future)) {
          _inFlight.remove(inFlightKey);
        }
      }
    }

    return _sendGuardedLimited(
      uri,
      policy,
      send,
      onCooldownStarted: onCooldownStarted,
    );
  }

  Future<PluginHttpResponseData> _sendGuardedLimited(
    Uri uri,
    _UpstreamHostPolicy policy,
    Future<PluginHttpResponseData> Function() send, {
    void Function(Duration cooldown)? onCooldownStarted,
  }) async {
    final host = uri.host.toLowerCase();
    final state = _stateOf(host);
    if (state.tokens < 0) {
      state.tokens = (burstOverride ?? policy.burst).toDouble();
    }

    final maxConcurrent = maxConcurrentOverride ?? policy.maxConcurrent;
    final minInterval = minStartIntervalOverride ?? policy.minStartInterval;

    final start = _clock();
    var acquired = false;
    while (true) {
      final cooldown = cooldownRemaining(uri);
      if (cooldown != null) {
        throw PluginException(
          PluginErrorCodes.network,
          '$kUpstreamCooldownErrorPrefix（${uri.host}，约 ${cooldown.inSeconds + 1}s 后恢复）',
        );
      }
      final now = _clock();
      _refillTokens(state, policy, now);
      Duration? intervalWait;
      final lastStart = state.lastSendStartedAt;
      if (minInterval > Duration.zero && lastStart != null) {
        final since = now.difference(lastStart);
        if (since < minInterval) intervalWait = minInterval - since;
      }
      if (state.active < maxConcurrent &&
          state.tokens >= 1.0 &&
          intervalWait == null) {
        state.tokens -= 1.0;
        state.active++;
        state.lastSendStartedAt = now;
        acquired = true;
        break;
      }
      final elapsed = now.difference(start);
      if (elapsed >= maxAcquireWait) {
        throw const PluginException(
          PluginErrorCodes.network,
          kUpstreamRateLimitError,
        );
      }
      final wait =
          intervalWait != null &&
              intervalWait < const Duration(milliseconds: 120)
          ? intervalWait
          : const Duration(milliseconds: 120);
      await _sleep(wait);
    }

    try {
      final response = await send();
      if (isRiskResponse(response)) {
        final accountRisk =
            policy.cookieRiskCooldown > Duration.zero &&
            isAccountRiskResponse(response);
        final duration = accountRisk
            ? policy.cookieRiskCooldown
            : response.status == 429
            ? _cooldownDurationFrom(response)
            : _nextCooldown(policy, state);
        final alreadyCooling = cooldownRemaining(uri) != null;
        _enterCooldown(
          host,
          duration,
          policy: policy,
          escalate: !alreadyCooling,
          escalateLevel: !accountRisk,
        );
        if (!alreadyCooling) onCooldownStarted?.call(duration);
      } else if (response.status >= 200 &&
          response.status < 300 &&
          cooldownRemaining(uri) == null) {
        // 冷却结束后的正常返回说明上游已恢复，清零退避级数。
        state.cooldownLevel = 0;
        state.cooldownUntil = null;
      }
      return response;
    } finally {
      if (acquired) {
        state.active = state.active > 0 ? state.active - 1 : 0;
      }
    }
  }

  Duration _cooldownDurationFrom(PluginHttpResponseData response) {
    final raw = response.headers['retry-after']?.trim();
    final secs = raw == null ? null : int.tryParse(raw);
    if (secs != null && secs > 0) {
      return Duration(seconds: secs.clamp(20, 300));
    }
    return const Duration(seconds: 60);
  }

  Duration _nextCooldown(_UpstreamHostPolicy policy, _HostThrottleState state) {
    final level = state.cooldownLevel;
    final seconds = policy.baseCooldown.inSeconds * (1 << level.clamp(0, 2));
    final maxSec = policy.maxCooldown.inSeconds;
    return Duration(seconds: seconds > maxSec ? maxSec : seconds);
  }

  void _enterCooldown(
    String host,
    Duration duration, {
    required _UpstreamHostPolicy? policy,
    bool escalate = true,
    bool escalateLevel = true,
  }) {
    if (!escalate) return;
    final state = _stateOf(host);
    final now = _clock();
    state.cooldownUntil = now.add(duration);
    if (escalateLevel) {
      state.cooldownLevel = (state.cooldownLevel + 1).clamp(0, 3);
    }
  }

  void _refillTokens(
    _HostThrottleState state,
    _UpstreamHostPolicy policy,
    DateTime now,
  ) {
    final last = state.lastRefill;
    state.lastRefill = now;
    if (last == null) return;
    final elapsedSec = now.difference(last).inMilliseconds / 1000.0;
    if (elapsedSec <= 0) return;
    state.tokens = (state.tokens + elapsedSec * policy.refillPerSecond)
        .clamp(0.0, policy.burst.toDouble())
        .toDouble();
  }
}
