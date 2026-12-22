// 插件签名工具共用：读取密钥种子、遍历插件目录、Ed25519 签名。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

final RegExp kKeyIdPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');

/// 读取 32 字节 Ed25519 私钥种子文件（原始 32 字节或 Base64 文本均可）。
List<int> readSigningSeed(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    throw FormatException('签名私钥种子文件不存在：$path');
  }
  final bytes = file.readAsBytesSync();
  if (bytes.length == 32) return bytes;
  try {
    final text = utf8.decode(bytes).trim();
    final decoded = base64.decode(base64.normalize(text));
    if (decoded.length == 32) return decoded;
  } catch (_) {
    // 落到下面统一报错。
  }
  throw FormatException('签名私钥种子必须是 32 字节原始数据或 Base64 编码的 32 字节');
}

Map<String, Uint8List> collectPluginDir(String sourceDir) {
  final dir = Directory(sourceDir);
  if (!dir.existsSync()) {
    throw FormatException('插件目录不存在：$sourceDir');
  }
  final files = <String, Uint8List>{};
  final root = dir.absolute.path;
  final rootPrefix = root.endsWith(Platform.pathSeparator)
      ? root
      : '$root${Platform.pathSeparator}';
  final entities = dir.absolute.listSync(recursive: true, followLinks: false)
    ..sort((a, b) => a.path.compareTo(b.path));
  for (final entity in entities) {
    final rel = entity.path.startsWith(rootPrefix)
        ? entity.path.substring(rootPrefix.length).replaceAll('\\', '/')
        : entity.path.replaceAll('\\', '/');
    if (rel.startsWith('__MACOSX/') || rel == '__MACOSX') continue;
    final base = rel.split('/').last;
    if (base == '.DS_Store') continue;
    if (entity is Link) {
      throw FormatException('插件目录里不能包含符号链接：$rel');
    }
    if (entity is! File) continue;
    files[rel] = Uint8List.fromList(entity.readAsBytesSync());
  }
  if (files.isEmpty) {
    throw FormatException('插件目录里没有文件：$sourceDir');
  }
  return files;
}

/// 计算内容摘要并生成 `kesong.sig.json` 字节。
Future<PluginSignatureFile> buildPluginSignature({
  required Map<String, Uint8List> files,
  required List<int> seed,
  required String keyId,
}) async {
  if (!kKeyIdPattern.hasMatch(keyId)) {
    throw const FormatException('keyId 只能包含字母、数字、点、下划线和连字符，长度 1..64');
  }
  if (seed.length != 32) {
    throw const FormatException('Ed25519 私钥种子必须是 32 字节');
  }
  final digest = contentDigestFromFiles(files);
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = await keyPair.extractPublicKey();
  final signature = await Ed25519().sign(utf8.encode(digest), keyPair: keyPair);
  return PluginSignatureFile(
    algorithm: kPluginSignatureAlgorithm,
    keyId: keyId,
    publicKeyBase64: base64Encode(publicKey.bytes),
    signedDigest: digest,
    signatureBase64: base64Encode(signature.bytes),
  );
}

Uint8List encodePluginSignature(PluginSignatureFile signature) {
  final encoder = const JsonEncoder.withIndent('  ');
  return Uint8List.fromList(
    utf8.encode('${encoder.convert(signature.toJson())}\n'),
  );
}
