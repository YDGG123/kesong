// 插件签名工具：为插件目录生成 `kesong.sig.json`（Ed25519）。
//
// 用法：
//   dart run tool/sign_plugin.dart <插件目录> --key <私钥种子文件> [--key-id <keyId>]
//   KESONG_PLUGIN_SIGNING_KEY=<种子文件> dart run tool/sign_plugin.dart <插件目录>
//
// 官方插件：使用内置官方公钥对应的私钥与 keyId `kesong-official-v1`。
// 签名只覆盖插件内容摘要（排除顶层 kesong.sig.json）；私钥文件不要放进插件目录或仓库。
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

import 'signing_io.dart';

Future<void> main(List<String> args) async {
  String? sourceDir;
  String? keyPath;
  var keyId = kOfficialPluginKeyId;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--key' || arg == '-k') {
      if (i + 1 >= args.length) _fail('--key 需要一个私钥种子文件路径');
      keyPath = args[++i];
    } else if (arg == '--key-id') {
      if (i + 1 >= args.length) _fail('--key-id 需要一个值');
      keyId = args[++i];
    } else if (arg == '--help' || arg == '-h') {
      stdout.writeln(
        '用法：dart run tool/sign_plugin.dart <插件目录> --key <私钥种子文件> [--key-id <keyId>]',
      );
      return;
    } else if (arg.startsWith('--')) {
      _fail('未知参数：$arg');
    } else if (sourceDir == null) {
      sourceDir = arg;
    } else {
      _fail('多余的参数：$arg');
    }
  }
  if (sourceDir == null) {
    _fail(
      '请提供插件目录，例如：dart run tool/sign_plugin.dart samples/hello-music --key <seed>',
    );
  }
  keyPath ??= Platform.environment['KESONG_PLUGIN_SIGNING_KEY'];
  if (keyPath == null || keyPath.trim().isEmpty) {
    _fail('请用 --key 指定 Ed25519 私钥种子文件，或设置 KESONG_PLUGIN_SIGNING_KEY');
  }
  try {
    final files = collectPluginDir(sourceDir);
    final manifestBytes = files['plugin.json'];
    if (manifestBytes == null) _fail('插件目录缺少 plugin.json');
    final manifestJson = jsonDecode(utf8.decode(manifestBytes));
    if (manifestJson is! Map) _fail('plugin.json 顶层必须是对象');
    final manifest = PluginManifest.parse(
      Map<String, dynamic>.from(manifestJson),
      allowReservedSourceIds: true,
    );
    final seed = readSigningSeed(keyPath);
    final keyPair = await _publicKeyForSeed(seed);
    final usesReserved = manifest.sources.any(
      (source) => kReservedSourceIds.contains(source.id),
    );
    if (usesReserved &&
        (keyId != kOfficialPluginKeyId ||
            base64Encode(keyPair) != kOfficialPluginPublicKey)) {
      _fail(
        '插件声明了保留来源 id（${manifest.sources.map((s) => s.id).join(', ')}），'
        '只能使用官方 keyId 与官方私钥签名',
      );
    }
    final signature = await buildPluginSignature(
      files: files,
      seed: seed,
      keyId: keyId,
    );
    final out = File('$sourceDir/$kPluginSignatureFileName');
    out.writeAsBytesSync(encodePluginSignature(signature), flush: true);
    stdout
      ..writeln('已签名：${out.path}')
      ..writeln('keyId: ${signature.keyId}')
      ..writeln('publicKey: ${signature.publicKeyBase64}')
      ..writeln('contentDigest: ${signature.signedDigest}')
      ..writeln('下一步：dart run tool/pack_plugin.dart $sourceDir');
  } on FormatException catch (error) {
    _fail(error.message);
  }
}

Future<List<int>> _publicKeyForSeed(List<int> seed) async {
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = await keyPair.extractPublicKey();
  return publicKey.bytes;
}

Never _fail(String message) {
  stderr.writeln('错误：$message');
  exit(64);
}
