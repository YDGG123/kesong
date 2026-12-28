/// 插件相关的统一错误类型：`code` 是稳定的机器可读错误码，`message` 可直接给用户看。
///
/// 语义码（插件通过 `host.sources.error(code, message)` 抛出）与宿主自身错误码共用同一个类。
class PluginException implements Exception {
  const PluginException(this.code, this.message, {this.stack});

  factory PluginException.fromJson(Object? raw) {
    if (raw is Map) {
      final code = raw['code'];
      final message = raw['message'];
      return PluginException(
        code is String && code.isNotEmpty ? code : PluginErrorCodes.script,
        message is String && message.isNotEmpty ? message : '插件运行出错',
        stack: raw['stack'] is String ? raw['stack'] as String : null,
      );
    }
    return const PluginException(PluginErrorCodes.script, '插件运行出错');
  }

  final String code;
  final String message;
  final String? stack;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'code': code,
    'message': message,
    if (stack != null && stack!.isNotEmpty) 'stack': stack,
  };

  /// 插件自己抛出的语义错误（来自 `host.sources.error`）。
  bool get isSemantic => PluginErrorCodes.semantic.contains(code);

  @override
  String toString() => 'PluginException($code): $message';
}

/// 错误码常量（§7.7）。
abstract final class PluginErrorCodes {
  // 宿主自身抛出的码
  static const String permissionDenied = 'permission-denied';
  static const String hostNotAllowed = 'host-not-allowed';
  static const String timeout = 'timeout';
  static const String invalidArgument = 'invalid-argument';
  static const String storageFull = 'storage-full';
  static const String secretsUndeclared = 'secrets-undeclared';
  static const String cancelled = 'cancelled';
  static const String script = 'script';
  static const String pluginStopped = 'plugin-stopped';
  static const String unavailable = 'unavailable';
  static const String digestMismatch = 'digest-mismatch';
  static const String signatureInvalid = 'signature-invalid';
  static const String signatureDigestMismatch = 'signature-digest-mismatch';
  static const String signatureRequired = 'signature-required';
  static const String signatureKeyMismatch = 'signature-key-mismatch';
  static const String officialSignatureRequired = 'official-signature-required';

  // 插件可抛出的语义码
  static const String authRequired = 'auth-required';
  static const String membershipRequired = 'membership-required';
  static const String regionBlocked = 'region-blocked';
  static const String notFound = 'not-found';
  static const String noStream = 'no-stream';
  static const String unsupported = 'unsupported';
  static const String rateLimited = 'rate-limited';
  static const String network = 'network';

  static const Set<String> semantic = <String>{
    authRequired,
    membershipRequired,
    regionBlocked,
    notFound,
    noStream,
    unsupported,
    rateLimited,
    network,
  };

  static const Set<String> all = <String>{
    permissionDenied,
    hostNotAllowed,
    timeout,
    invalidArgument,
    storageFull,
    secretsUndeclared,
    cancelled,
    script,
    pluginStopped,
    digestMismatch,
    signatureInvalid,
    signatureDigestMismatch,
    signatureRequired,
    signatureKeyMismatch,
    officialSignatureRequired,
    ...semantic,
  };
}
