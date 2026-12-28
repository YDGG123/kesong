import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'plugin_error.dart';

/// 插件包顶层签名文件名（不参与 `contentDigest` 计算）。
const String kPluginSignatureFileName = 'kesong.sig.json';

/// 当前唯一支持的签名算法。
const String kPluginSignatureAlgorithm = 'ed25519';

/// 签名文件大小上限（正常约 300 字节）。
const int kPluginSignatureMaxBytes = 4096;

/// 官方签名 keyId（App 内置官方公钥配套）。
const String kOfficialPluginKeyId = 'kesong-official-v1';

/// 官方插件签名公钥（Ed25519 原始 32 字节，标准 Base64）。
///
/// 对应私钥种子只保存在开发机 `~/Desktop/KesongSigning/kesong-plugin-signing.seed`
/// 与离线备份中，绝不入库；丢失后只能通过发版轮换内置公钥。
const String kOfficialPluginPublicKey =
    'twoob0AnTI+OBr1vb/LHRNfk+HWPpJfZBhTjMp4rYHI=';

/// 官方公钥配置；测试可替换成临时密钥对验证官方签名路径。
class PluginOfficialKey {
  const PluginOfficialKey({required this.keyId, required this.publicKeyBase64});

  final String keyId;
  final String publicKeyBase64;

  bool matches(PluginSignerInfo signer) =>
      signer.keyId == keyId && signer.publicKeyBase64 == publicKeyBase64;
}

const PluginOfficialKey kOfficialPluginKey = PluginOfficialKey(
  keyId: kOfficialPluginKeyId,
  publicKeyBase64: kOfficialPluginPublicKey,
);

/// 插件签名者身份（`kesong.sig.json` 的 keyId + publicKey）。
class PluginSignerInfo {
  const PluginSignerInfo({required this.keyId, required this.publicKeyBase64});

  final String keyId;
  final String publicKeyBase64;

  bool get isOfficial =>
      keyId == kOfficialPluginKeyId &&
      publicKeyBase64 == kOfficialPluginPublicKey;

  bool isOfficialFor(PluginOfficialKey officialKey) =>
      officialKey.matches(this);

  bool sameKeyAs(PluginSignerInfo other) =>
      keyId == other.keyId && publicKeyBase64 == other.publicKeyBase64;

  Map<String, dynamic> toJson() => <String, dynamic>{
    'keyId': keyId,
    'publicKey': publicKeyBase64,
  };

  static PluginSignerInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final keyId = raw['keyId'];
    final publicKey = raw['publicKey'];
    if (keyId is! String || keyId.isEmpty) return null;
    if (publicKey is! String || publicKey.isEmpty) return null;
    return PluginSignerInfo(keyId: keyId, publicKeyBase64: publicKey);
  }

  @override
  String toString() => 'PluginSignerInfo($keyId)';
}

/// 解析后的 `kesong.sig.json`。
///
/// 签名对象是 `signedDigest`（即 §10.3 的 `contentDigest`）的 UTF-8 字节；
/// `publicKey` / `signature` 为标准 Base64；`signedDigest` 为小写 64 位十六进制。
class PluginSignatureFile {
  const PluginSignatureFile({
    required this.algorithm,
    required this.keyId,
    required this.publicKeyBase64,
    required this.signedDigest,
    required this.signatureBase64,
  });

  final String algorithm;
  final String keyId;
  final String publicKeyBase64;
  final String signedDigest;
  final String signatureBase64;

  PluginSignerInfo get signer =>
      PluginSignerInfo(keyId: keyId, publicKeyBase64: publicKeyBase64);

  static final RegExp _keyIdPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$',
  );
  static final RegExp _digestPattern = RegExp(r'^[0-9a-f]{64}$');

  /// 严格解析签名文件；字段缺失、算法不支持、Base64 非法或长度不对都抛
  /// `signature-invalid`（统一中文提示，避免把细节当可用信息）。
  static PluginSignatureFile parseBytes(Uint8List bytes) {
    if (bytes.length > kPluginSignatureMaxBytes) {
      throw const PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名文件过大，无法校验',
      );
    }
    Object? decoded;
    try {
      var text = utf8.decode(bytes);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      decoded = jsonDecode(text);
    } on FormatException {
      throw const PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名文件不是合法的 JSON',
      );
    }
    if (decoded is! Map) {
      throw const PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名文件顶层必须是对象',
      );
    }
    final map = Map<String, dynamic>.from(decoded);
    String requiredString(String key) {
      final value = map[key];
      if (value is! String || value.trim().isEmpty) {
        throw PluginException(
          PluginErrorCodes.signatureInvalid,
          '插件签名文件缺少字段：$key',
        );
      }
      return value.trim();
    }

    final algorithm = requiredString('algorithm');
    if (algorithm != kPluginSignatureAlgorithm) {
      throw PluginException(
        PluginErrorCodes.signatureInvalid,
        '不支持的插件签名算法：$algorithm',
      );
    }
    final keyId = requiredString('keyId');
    if (!_keyIdPattern.hasMatch(keyId)) {
      throw const PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名 keyId 格式不正确',
      );
    }
    final publicKeyBase64 = requiredString('publicKey');
    final signatureBase64 = requiredString('signature');
    final signedDigest = requiredString('signedDigest').toLowerCase();
    if (!_digestPattern.hasMatch(signedDigest)) {
      throw const PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名 signedDigest 必须是 64 位十六进制',
      );
    }
    _decodeBase64(publicKeyBase64, field: 'publicKey', expectedLength: 32);
    _decodeBase64(signatureBase64, field: 'signature', expectedLength: 64);
    return PluginSignatureFile(
      algorithm: algorithm,
      keyId: keyId,
      publicKeyBase64: publicKeyBase64,
      signedDigest: signedDigest,
      signatureBase64: signatureBase64,
    );
  }

  static Uint8List _decodeBase64(
    String raw, {
    required String field,
    required int expectedLength,
  }) {
    try {
      final normalized = base64.normalize(raw);
      final bytes = base64.decode(normalized);
      if (bytes.length != expectedLength) {
        throw PluginException(
          PluginErrorCodes.signatureInvalid,
          '插件签名文件字段长度不正确：$field',
        );
      }
      return Uint8List.fromList(bytes);
    } on PluginException {
      rethrow;
    } catch (_) {
      throw PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名文件字段不是合法的 Base64：$field',
      );
    }
  }

  /// 校验 `signedDigest` 与内容摘要一致，并验证 Ed25519 签名。
  Future<void> verifyAgainstDigest(String contentDigest) async {
    final expected = contentDigest.trim().toLowerCase();
    if (signedDigest != expected) {
      throw const PluginException(
        PluginErrorCodes.signatureDigestMismatch,
        '签名摘要与插件内容不一致，插件包可能已被修改',
      );
    }
    final publicKeyBytes = _decodeBase64(
      publicKeyBase64,
      field: 'publicKey',
      expectedLength: 32,
    );
    final signatureBytes = _decodeBase64(
      signatureBase64,
      field: 'signature',
      expectedLength: 64,
    );
    bool valid;
    try {
      valid = await Ed25519().verify(
        utf8.encode(signedDigest),
        signature: Signature(
          signatureBytes,
          publicKey: SimplePublicKey(publicKeyBytes, type: KeyPairType.ed25519),
        ),
      );
    } catch (_) {
      valid = false;
    }
    if (!valid) {
      throw const PluginException(
        PluginErrorCodes.signatureInvalid,
        '插件签名校验失败，内容或签名已被修改',
      );
    }
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'algorithm': algorithm,
    'keyId': keyId,
    'publicKey': publicKeyBase64,
    'signedDigest': signedDigest,
    'signature': signatureBase64,
  };
}

/// 占位类型，仅为保持 `parseBytes` 参数签名稳定（当前不使用）。
class PluginErrorCodesView {
  const PluginErrorCodesView();
}
