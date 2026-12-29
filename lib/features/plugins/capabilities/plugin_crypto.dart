import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart' as cg;
import 'package:encrypt/encrypt.dart' as enc;
import 'package:pointycastle/export.dart' as pc;

import '../models/plugin_error.dart';

/// `host.crypto` 的纯 Dart 实现（全部同步计算；HostBridge 在调用侧负责异步调度）。
abstract final class PluginCrypto {
  static crypto.Hash _hash(String name) {
    switch (name.toLowerCase()) {
      case 'md5':
        return crypto.md5;
      case 'sha1':
      case 'sha-1':
        return crypto.sha1;
      case 'sha256':
      case 'sha-256':
        return crypto.sha256;
      case 'sha512':
      case 'sha-512':
        return crypto.sha512;
    }
    throw PluginException(PluginErrorCodes.invalidArgument, '不支持的哈希算法：$name');
  }

  static Uint8List digest(String algorithm, Uint8List data) =>
      Uint8List.fromList(_hash(algorithm).convert(data).bytes);

  static Uint8List hmacBytes(String algorithm, Uint8List key, Uint8List data) {
    final hmac = crypto.Hmac(_hash(algorithm), key);
    return Uint8List.fromList(hmac.convert(data).bytes);
  }

  static void _checkX25519Key(Uint8List key, String what) {
    if (key.length != 32) {
      throw PluginException(
        PluginErrorCodes.invalidArgument,
        '$what 必须是 32 字节',
      );
    }
  }

  /// X25519 公钥：私钥为任意 32 字节，返回原始 32 字节公钥。
  static Future<Uint8List> x25519PublicKey(Uint8List privateKey) async {
    _checkX25519Key(privateKey, 'X25519 私钥');
    final algorithm = cg.X25519();
    final keyPair = await algorithm.newKeyPairFromSeed(privateKey);
    final publicKey = await keyPair.extractPublicKey();
    return Uint8List.fromList(publicKey.bytes);
  }

  /// X25519 ECDH：返回 32 字节共享密钥。
  static Future<Uint8List> x25519SharedSecret(
    Uint8List privateKey,
    Uint8List peerPublicKey,
  ) async {
    _checkX25519Key(privateKey, 'X25519 私钥');
    _checkX25519Key(peerPublicKey, 'X25519 公钥');
    final algorithm = cg.X25519();
    final keyPair = await algorithm.newKeyPairFromSeed(privateKey);
    final secret = await algorithm.sharedSecretKey(
      keyPair: keyPair,
      remotePublicKey: cg.SimplePublicKey(
        peerPublicKey,
        type: cg.KeyPairType.x25519,
      ),
    );
    return Uint8List.fromList(await secret.extractBytes());
  }

  static Uint8List _normalizeAesKey(Uint8List key) {
    if (key.length != 16 && key.length != 24 && key.length != 32) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'AES 密钥长度必须是 16、24 或 32 字节',
      );
    }
    return key;
  }

  static Uint8List _paddingBlock(Uint8List data, int blockSize) {
    final padLen = blockSize - (data.length % blockSize);
    final out = Uint8List(data.length + padLen);
    out.setRange(0, data.length, data);
    out.fillRange(data.length, out.length, padLen);
    return out;
  }

  static Uint8List _unpadBlock(Uint8List data, int blockSize) {
    if (data.isEmpty || data.length % blockSize != 0) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '密文长度不对，解密失败（密钥或参数可能不对）',
      );
    }
    final pad = data.last;
    if (pad < 1 || pad > blockSize) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '解密失败（密钥或参数可能不对）',
      );
    }
    for (var i = data.length - pad; i < data.length; i++) {
      if (data[i] != pad) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          '解密失败（密钥或参数可能不对）',
        );
      }
    }
    return Uint8List.sublistView(data, 0, data.length - pad);
  }

  static Uint8List aesEncrypt({
    required Uint8List data,
    required Uint8List key,
    required String mode,
    Uint8List? iv,
    bool padding = true,
  }) {
    _normalizeAesKey(key);
    final m = mode.toLowerCase();
    final enc.Encrypter encrypter;
    switch (m) {
      case 'ecb':
        encrypter = enc.Encrypter(
          enc.AES(
            enc.Key(key),
            mode: enc.AESMode.ecb,
            padding: padding ? 'PKCS7' : null,
          ),
        );
      case 'cbc':
        encrypter = enc.Encrypter(
          enc.AES(
            enc.Key(key),
            mode: enc.AESMode.cbc,
            padding: padding ? 'PKCS7' : null,
          ),
        );
      case 'ctr':
        encrypter = enc.Encrypter(
          enc.AES(enc.Key(key), mode: enc.AESMode.ctr, padding: null),
        );
      case 'gcm':
        encrypter = enc.Encrypter(
          enc.AES(enc.Key(key), mode: enc.AESMode.gcm, padding: null),
        );
      default:
        throw PluginException(
          PluginErrorCodes.invalidArgument,
          '不支持的 AES 模式：$mode（支持 cbc/ecb/ctr/gcm）',
        );
    }
    final ivBytes = _resolveIv(iv, m);
    try {
      final out = encrypter.encryptBytes(data, iv: enc.IV(ivBytes));
      return out.bytes;
    } catch (error) {
      if (error is PluginException) rethrow;
      throw PluginException(
        PluginErrorCodes.invalidArgument,
        'AES 加密失败：$error',
      );
    }
  }

  static Uint8List aesDecrypt({
    required Uint8List data,
    required Uint8List key,
    required String mode,
    Uint8List? iv,
    bool padding = true,
  }) {
    _normalizeAesKey(key);
    final m = mode.toLowerCase();
    final enc.Encrypter encrypter;
    switch (m) {
      case 'ecb':
        encrypter = enc.Encrypter(
          enc.AES(
            enc.Key(key),
            mode: enc.AESMode.ecb,
            padding: padding ? 'PKCS7' : null,
          ),
        );
      case 'cbc':
        encrypter = enc.Encrypter(
          enc.AES(
            enc.Key(key),
            mode: enc.AESMode.cbc,
            padding: padding ? 'PKCS7' : null,
          ),
        );
      case 'ctr':
        encrypter = enc.Encrypter(
          enc.AES(enc.Key(key), mode: enc.AESMode.ctr, padding: null),
        );
      case 'gcm':
        encrypter = enc.Encrypter(
          enc.AES(enc.Key(key), mode: enc.AESMode.gcm, padding: null),
        );
      default:
        throw PluginException(
          PluginErrorCodes.invalidArgument,
          '不支持的 AES 模式：$mode（支持 cbc/ecb/ctr/gcm）',
        );
    }
    final ivBytes = _resolveIv(iv, m);
    try {
      final out = encrypter.decryptBytes(
        enc.Encrypted(data),
        iv: enc.IV(ivBytes),
      );
      return Uint8List.fromList(out);
    } catch (error) {
      if (error is PluginException) rethrow;
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'AES 解密失败（密钥、IV 或密文可能不对）',
      );
    }
  }

  static Future<Uint8List> aesGcmEncrypt({
    required Uint8List data,
    required Uint8List key,
    required Uint8List iv,
  }) async {
    final algorithm = _aesGcmFor(key);
    if (iv.length != 12) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'AES-GCM 的 iv 必须是 12 字节',
      );
    }
    final box = await algorithm.encrypt(
      data,
      secretKey: cg.SecretKey(key),
      nonce: iv,
    );
    final out = Uint8List(box.cipherText.length + box.mac.bytes.length);
    out.setRange(0, box.cipherText.length, box.cipherText);
    out.setRange(box.cipherText.length, out.length, box.mac.bytes);
    return out;
  }

  static Future<Uint8List> aesGcmDecrypt({
    required Uint8List data,
    required Uint8List key,
    required Uint8List iv,
  }) async {
    final algorithm = _aesGcmFor(key);
    if (iv.length != 12) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'AES-GCM 的 iv 必须是 12 字节',
      );
    }
    if (data.length < 16) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'AES-GCM 密文长度不对',
      );
    }
    final split = data.length - 16;
    try {
      final clear = await algorithm.decrypt(
        cg.SecretBox(
          data.sublist(0, split),
          nonce: iv,
          mac: cg.Mac(data.sublist(split)),
        ),
        secretKey: cg.SecretKey(key),
      );
      return Uint8List.fromList(clear);
    } catch (_) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'AES-GCM 解密失败（密钥、IV 或密文可能不对）',
      );
    }
  }

  static cg.AesGcm _aesGcmFor(Uint8List key) {
    _normalizeAesKey(key);
    switch (key.length) {
      case 16:
        return cg.AesGcm.with128bits();
      case 24:
        return cg.AesGcm.with192bits();
      case 32:
        return cg.AesGcm.with256bits();
    }
    throw const PluginException(
      PluginErrorCodes.invalidArgument,
      'AES 密钥长度必须是 16、24 或 32 字节',
    );
  }

  static Uint8List _resolveIv(Uint8List? iv, String mode) {
    if (iv == null || iv.isEmpty) {
      if (mode == 'gcm') {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'GCM 模式必须提供 iv（建议 12 字节）',
        );
      }
      return Uint8List(16);
    }
    if (mode == 'ecb') return Uint8List(16);
    return iv;
  }

  static Uint8List _desCrypt({
    required Uint8List data,
    required Uint8List key,
    Uint8List? iv,
    required String mode,
    required bool encrypt,
    required bool padding,
  }) {
    final m = mode.toLowerCase();
    if (m != 'ecb' && m != 'cbc') {
      throw PluginException(
        PluginErrorCodes.invalidArgument,
        '不支持的 DES 模式：$mode（支持 ecb/cbc）',
      );
    }
    final rawKey = key.length >= 8 ? key.sublist(0, 8) : key;
    if (rawKey.length != 8) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'DES 密钥长度必须是 8 字节',
      );
    }
    // pointycastle 只保留了三重 DES：把 8 字节密钥重复三次 K1=K2=K3，
    // EDE 退化为单次 DES，与标准 DES 完全一致。
    final keyBytes = Uint8List(24)
      ..setRange(0, 8, rawKey)
      ..setRange(8, 16, rawKey)
      ..setRange(16, 24, rawKey);
    final cipher = m == 'cbc'
        ? pc.CBCBlockCipher(pc.DESedeEngine())
        : pc.ECBBlockCipher(pc.DESedeEngine());
    final params = m == 'cbc'
        ? pc.ParametersWithIV(
            pc.KeyParameter(keyBytes),
            (iv == null || iv.isEmpty) ? Uint8List(8) : iv,
          )
        : pc.KeyParameter(keyBytes);
    cipher.init(encrypt, params);
    Uint8List input;
    if (encrypt) {
      input = padding || data.length % 8 != 0
          ? _paddingBlock(data, 8)
          : Uint8List.fromList(data);
    } else {
      if (data.length % 8 != 0) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'DES 密文长度不是 8 的倍数',
        );
      }
      input = data;
    }
    final out = Uint8List(input.length);
    for (var offset = 0; offset < input.length; offset += 8) {
      cipher.processBlock(input, offset, out, offset);
    }
    if (encrypt) return out;
    return padding ? _unpadBlock(out, 8) : out;
  }

  static Uint8List desEncrypt({
    required Uint8List data,
    required Uint8List key,
    required String mode,
    Uint8List? iv,
    bool padding = true,
  }) => _desCrypt(
    data: data,
    key: key,
    iv: iv,
    mode: mode,
    encrypt: true,
    padding: padding,
  );

  static Uint8List desDecrypt({
    required Uint8List data,
    required Uint8List key,
    required String mode,
    Uint8List? iv,
    bool padding = true,
  }) => _desCrypt(
    data: data,
    key: key,
    iv: iv,
    mode: mode,
    encrypt: false,
    padding: padding,
  );

  /// RSA 公钥加密。
  static Uint8List rsaEncrypt({
    required Uint8List data,
    required String keyOrPem,
    required String padding,
  }) {
    final trimmed = keyOrPem.trim();
    BigInt modulus;
    BigInt exponent;
    if (trimmed.contains('BEGIN')) {
      final parsed = _parseRsaPublicKeyPem(trimmed);
      modulus = parsed.$1;
      exponent = parsed.$2;
    } else {
      final hex = trimmed.replaceAll(RegExp(r'\s+'), '');
      if (hex.isEmpty || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'RSA 公钥格式不对：需要 PEM 或十六进制模数',
        );
      }
      modulus = BigInt.parse(hex, radix: 16);
      exponent = BigInt.from(65537);
    }
    final k = (modulus.bitLength + 7) >> 3;
    final Uint8List block;
    if (padding == 'none') {
      if (data.length > k) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'RSA 明文长度超过模数长度',
        );
      }
      block = Uint8List(k);
      block.setRange(k - data.length, k, data);
    } else if (padding == 'pkcs1') {
      if (data.length > k - 11) {
        throw const PluginException(
          PluginErrorCodes.invalidArgument,
          'RSA 明文太长（PKCS#1 最多 密钥长度-11 字节）',
        );
      }
      final padLen = k - data.length - 3;
      block = Uint8List(k);
      block[0] = 0x00;
      block[1] = 0x02;
      final random = Random.secure();
      for (var i = 0; i < padLen; i++) {
        var b = random.nextInt(255) + 1;
        block[2 + i] = b;
      }
      block[2 + padLen] = 0x00;
      block.setRange(3 + padLen, k, data);
    } else {
      throw PluginException(
        PluginErrorCodes.invalidArgument,
        '不支持的 RSA 填充：$padding（支持 pkcs1/none）',
      );
    }
    final m = _bytesToBigInt(block);
    final c = m.modPow(exponent, modulus);
    final out = Uint8List(k);
    var value = c;
    for (var i = k - 1; i >= 0; i--) {
      out[i] = (value & BigInt.from(0xff)).toInt();
      value = value >> 8;
    }
    return out;
  }

  static BigInt _bytesToBigInt(Uint8List bytes) {
    var result = BigInt.zero;
    for (final byte in bytes) {
      result = (result << 8) | BigInt.from(byte);
    }
    return result;
  }

  static (BigInt, BigInt) _parseRsaPublicKeyPem(String pem) {
    final body = pem
        .split('\n')
        .where((line) => !line.contains('-----'))
        .join()
        .trim();
    Uint8List der;
    try {
      der = base64Decode(body);
    } on FormatException {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'RSA 公钥 PEM 不是合法的 base64',
      );
    }
    try {
      // SubjectPublicKeyInfo ::= SEQUENCE { algorithm SEQUENCE, subjectPublicKey BIT STRING }
      var outer = _DerReader(der);
      final spki = outer.readSequence();
      final algorithm = spki.readSequence();
      algorithm.skipElement(); // OID
      if (!algorithm.isDone) algorithm.skipElement(); // NULL
      final bitString = spki.readElement();
      // BIT STRING 首字节是 unused bits 数（应为 0）
      final innerBytes = Uint8List.sublistView(bitString, 1);
      final rsaKey = _DerReader(innerBytes).readSequence();
      final n = rsaKey.readInteger();
      final e = rsaKey.readInteger();
      return (n, e);
    } catch (_) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'RSA 公钥 PEM 解析失败',
      );
    }
  }

  static Uint8List randomBytes(int length) {
    if (length < 0 || length > 1024 * 1024) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        'randomBytes 长度需在 0–1048576 之间',
      );
    }
    final random = Random.secure();
    final out = Uint8List(length);
    for (var i = 0; i < length; i++) {
      out[i] = random.nextInt(256);
    }
    return out;
  }

  static String uuidV4() {
    final random = Random.secure();
    final bytes = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      bytes[i] = random.nextInt(256);
    }
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  static String toHex(Uint8List bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static Uint8List fromHex(String hex) {
    final cleaned = hex.replaceAll(RegExp(r'\s+'), '');
    if (cleaned.length.isOdd || !RegExp(r'^[0-9a-fA-F]*$').hasMatch(cleaned)) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '不是合法的十六进制字符串',
      );
    }
    final out = Uint8List(cleaned.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = int.parse(cleaned.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static String toBase64(Uint8List bytes) => base64Encode(bytes);
}

/// 极简 DER 读取器（只处理 RSA 公钥需要的基本类型）。
class _DerReader {
  _DerReader(this.bytes);

  final Uint8List bytes;
  int _offset = 0;

  bool get isDone => _offset >= bytes.length;

  (int tag, Uint8List content) _readTlv() {
    if (_offset >= bytes.length) throw StateError('DER 越界');
    final tag = bytes[_offset++];
    if (_offset >= bytes.length) throw StateError('DER 越界');
    var length = bytes[_offset++];
    if (length & 0x80 != 0) {
      final count = length & 0x7f;
      if (count == 0 || count > 4) throw StateError('DER 长度不合法');
      length = 0;
      for (var i = 0; i < count; i++) {
        if (_offset >= bytes.length) throw StateError('DER 越界');
        length = (length << 8) | bytes[_offset++];
      }
    }
    if (_offset + length > bytes.length) throw StateError('DER 越界');
    final content = Uint8List.sublistView(bytes, _offset, _offset + length);
    _offset += length;
    return (tag, content);
  }

  _DerReader readSequence() {
    final (tag, content) = _readTlv();
    if (tag != 0x30) throw StateError('应为 SEQUENCE');
    return _DerReader(content);
  }

  Uint8List readElement() => _readTlv().$2;

  void skipElement() {
    _readTlv();
  }

  BigInt readInteger() {
    final (tag, content) = _readTlv();
    if (tag != 0x02) throw StateError('应为 INTEGER');
    return PluginCrypto._bytesToBigInt(Uint8List.fromList(content));
  }
}
