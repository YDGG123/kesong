/// 解析器近况：连续失败次数与冷却截止时间。
class ResolverHealth {
  const ResolverHealth({
    this.failures = 0,
    this.preferredHits = 0,
    this.cooldownUntil,
  });

  final int failures;

  /// 近期满足目标音质偏好的成功次数（上限 [ResolverHealthTracker.maxPreferredHits]）。
  final int preferredHits;
  final DateTime? cooldownUntil;
}

/// 记录社区解析器（插件 / 洛雪脚本）最近的成败，供取流排序短暂降权。
///
/// 失败不永久拉黑：冷却期间排到健康解析器之后；冷却结束后回到由优先级和
/// 失败次数决定的位置，并且只要有一次成功就清零失败记录。
class ResolverHealthTracker {
  ResolverHealthTracker({
    DateTime Function()? now,
    this.cooldown = const Duration(seconds: 30),
    this.maxFailures = 8,
    this.maxPreferredHits = 12,
  }) : _now = now ?? DateTime.now;

  final DateTime Function() _now;
  final Duration cooldown;
  final int maxFailures;
  final int maxPreferredHits;

  final Map<String, ResolverHealth> _states = <String, ResolverHealth>{};

  ResolverHealth healthOf(String resolverId) =>
      _states[resolverId] ?? const ResolverHealth();

  bool isCooling(String resolverId) {
    final until = healthOf(resolverId).cooldownUntil;
    return until != null && _now().isBefore(until);
  }

  int failuresOf(String resolverId) => healthOf(resolverId).failures;

  int preferredHitsOf(String resolverId) => healthOf(resolverId).preferredHits;

  void recordSuccess(String resolverId) {
    final previous = healthOf(resolverId);
    _states[resolverId] = ResolverHealth(
      failures: 0,
      preferredHits: previous.preferredHits,
    );
  }

  /// 记录一次满足当前目标音质的成功（在 [recordSuccess] 之后调用）。
  void recordPreferredHit(String resolverId) {
    final previous = healthOf(resolverId);
    final hits = previous.preferredHits >= maxPreferredHits
        ? maxPreferredHits
        : previous.preferredHits + 1;
    _states[resolverId] = ResolverHealth(
      failures: previous.failures,
      preferredHits: hits,
      cooldownUntil: previous.cooldownUntil,
    );
  }

  void recordFailure(String resolverId) {
    final previous = healthOf(resolverId);
    final failures = previous.failures >= maxFailures
        ? maxFailures
        : previous.failures + 1;
    _states[resolverId] = ResolverHealth(
      failures: failures,
      preferredHits: previous.preferredHits,
      cooldownUntil: _now().add(cooldown),
    );
  }

  void reset() => _states.clear();
}
