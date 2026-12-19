import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:encrypt/encrypt.dart' as enc;

/// 酷狗账号接口用到的几种加密。

String md5Hex(String input) =>
    crypto.md5.convert(utf8.encode(input)).toString();

/// 安卓端通用签名：md5(盐 + 排序后的 k=v + body + 盐)。
String signSorted(
  String salt,
  Map<String, Object?> params, [
  String body = '',
]) {
  return md5Hex('$salt${sortedParams(params)}$body$salt');
}

String sortedParams(Map<String, Object?> params) {
  final keys = params.keys.toList()..sort();
  final buffer = StringBuffer();
  for (final key in keys) {
    final value = params[key];
    final text = value is Map || value is List ? jsonEncode(value) : '$value';
    buffer.write('$key=$text');
  }
  return buffer.toString();
}

String randomChars(
  int length,
  Random random, {
  String pool = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789',
}) {
  final buffer = StringBuffer();
  for (var i = 0; i < length; i++) {
    buffer.write(pool[random.nextInt(pool.length)]);
  }
  return buffer.toString();
}

String _bytesToHex(List<int> bytes) {
  final buffer = StringBuffer();
  for (final byte in bytes) {
    buffer.write((byte & 0xff).toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

Uint8List _hexToBytes(String hex) {
  final text = hex.length.isOdd ? '0$hex' : hex;
  final out = Uint8List(text.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(text.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

class AesResult {
  const AesResult({required this.cipherHex, required this.sessionKey});

  /// 密文十六进制。
  final String cipherHex;

  /// 明文会话密钥，再用 RSA 包一层送给服务端。
  final String sessionKey;
}

/// 不传 [key] 时随机生成 16 位会话密钥，AES key = md5(明文密钥)，iv = key 后 16 位。
AesResult aesEncrypt(String data, {String? key, String? iv, Random? random}) {
  final rng = random ?? Random.secure();
  final tempKey =
      key ?? randomChars(16, rng, pool: 'abcdefghijklmnopqrstuvwxyz0123456789');
  final realKey = key ?? md5Hex(tempKey);
  final realIv = iv ?? realKey.substring(realKey.length - 16);
  final encrypter = enc.Encrypter(
    enc.AES(enc.Key.fromUtf8(realKey), mode: enc.AESMode.cbc, padding: 'PKCS7'),
  );
  final encrypted = encrypter.encrypt(data, iv: enc.IV.fromUtf8(realIv));
  return AesResult(
    cipherHex: _bytesToHex(encrypted.bytes),
    sessionKey: tempKey,
  );
}

String aesDecrypt(String hex, String key, {String? iv}) {
  // 显式传入 iv 时按原始密钥解（设备注册的 16 字节 AES-128）。
  final realKey = iv != null || key.length == 32 ? key : md5Hex(key);
  final realIv = iv ?? realKey.substring(realKey.length - 16);
  final encrypter = enc.Encrypter(
    enc.AES(enc.Key.fromUtf8(realKey), mode: enc.AESMode.cbc, padding: 'PKCS7'),
  );
  final encrypted = enc.Encrypted(_hexToBytes(hex));
  return encrypter.decrypt(encrypted, iv: enc.IV.fromUtf8(realIv));
}

/// 酷狗概念版公钥的模数（1024 位，十六进制）。
const String rsaLiteModulusHex =
    'C40A2D0DA76511F3BB1CC2BBD3AFBD8BEA83B4D6B05B6C13EB8920C53F1AF767'
    '9B32BA0D0EDB843240EF1B836EFED3EE240734C14C1399FD6594D16AF22F5252'
    '5D14D72E0155C6DCC8638D4F7BB94F3A0B1F4C29F991972F2A160A25EB0A9E72'
    '4336BE7F69BBD319FFAB1C6DD8470B021DC434F3FABA89F4A2A01B33BDBDD08B';
final BigInt _rsaModulus = BigInt.parse(rsaLiteModulusHex, radix: 16);
final BigInt _rsaExponent = BigInt.from(65537);
const int _rsaBlockBytes = 128;

BigInt _modPow(BigInt base, BigInt exponent, BigInt modulus) {
  var result = BigInt.one;
  var b = base % modulus;
  var e = exponent;
  while (e > BigInt.zero) {
    if (e & BigInt.one == BigInt.one) result = (result * b) % modulus;
    b = (b * b) % modulus;
    e >>= 1;
  }
  return result;
}

String _rawRsa(List<int> messageBytes) {
  if (messageBytes.length > _rsaBlockBytes) {
    throw const FormatException('RSA 数据过长');
  }
  final block = Uint8List(_rsaBlockBytes)..setAll(0, messageBytes);
  var message = BigInt.zero;
  for (final byte in block) {
    message = (message << 8) | BigInt.from(byte);
  }
  return _modPow(
    message,
    _rsaExponent,
    _rsaModulus,
  ).toRadixString(16).padLeft(256, '0');
}

/// 裸 RSA（无填充）加密（概念版公钥），输出 256 位小写 hex，与酷狗 pk 字段一致。
String rsaRawEncrypt(String data) => _rawRsa(utf8.encode(data));

/// RSA PKCS#1 v1.5 加密，输出大写 hex（设备注册 p 字段）。
String rsaEncrypt(String data, {Random? random}) {
  final bytes = utf8.encode(data);
  if (bytes.length > _rsaBlockBytes - 11) {
    throw const FormatException('RSA 数据过长');
  }
  final rng = random ?? Random.secure();
  final paddingLength = _rsaBlockBytes - bytes.length - 3;
  final block = BytesBuilder()
    ..addByte(0x00)
    ..addByte(0x02);
  for (var i = 0; i < paddingLength; i++) {
    var value = 0;
    while (value == 0) {
      value = rng.nextInt(256);
    }
    block.addByte(value);
  }
  block.addByte(0x00);
  block.add(bytes);
  return _rawRsa(block.toBytes()).toUpperCase();
}

/// 短信登录 key 参数：md5(appid + 盐 + clientver + 时间戳)。
String signParamsKey(
  Object data, {
  int appid = 3116,
  int clientver = 11440,
  String salt = 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA',
}) {
  return md5Hex('$appid$salt$clientver$data');
}

String base64ToHex(String base64Text) {
  return _bytesToHex(base64Decode(base64Text));
}
