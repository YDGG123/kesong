// 插件签名密钥生成工具：生成 Ed25519 32 字节私钥种子并打印对应公钥。
//
// 用法：
//   dart run tool/generate_plugin_signing_key.dart --out ~/Desktop/KesongSigning/kesong-plugin-signing.seed
//   dart run tool/generate_plugin_signing_key.dart --out <seed 文件> --key-id my-plugin-key
//
// 注意：种子文件等同私钥，不要放进插件目录、仓库或分享给他人；工具不会覆盖已存在的文件。
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

Future<void> main(List<String> args) async {
  String? outPath;
  var keyId = 'kesong-official-v1';
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--out' || arg == '-o') {
      if (i + 1 >= args.length) _fail('--out 需要一个输出路径');
      outPath = args[++i];
    } else if (arg == '--key-id') {
      if (i + 1 >= args.length) _fail('--key-id 需要一个值');
      keyId = args[++i];
    } else if (arg == '--help' || arg == '-h') {
      stdout.writeln(
        '用法：dart run tool/generate_plugin_signing_key.dart --out <seed 文件> [--key-id <keyId>]',
      );
      return;
    } else {
      _fail('未知参数：$arg');
    }
  }
  if (outPath == null || outPath.trim().isEmpty) {
    _fail('请用 --out 指定私钥种子文件路径');
  }
  if (!RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$').hasMatch(keyId)) {
    _fail('keyId 只能包含字母、数字、点、下划线和连字符，长度 1..64');
  }
  final out = File(outPath);
  if (out.existsSync()) {
    _fail('文件已存在，拒绝覆盖：$outPath');
  }
  final random = Random.secure();
  final seed = List<int>.generate(32, (_) => random.nextInt(256));
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = await keyPair.extractPublicKey();
  out.parent.createSync(recursive: true);
  out.writeAsBytesSync(seed, flush: true);
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', <String>['600', out.path]);
    } catch (_) {
      // 权限设置失败不影响密钥生成，但提醒用户手动保护文件。
    }
  }
  stdout
    ..writeln('已生成签名私钥种子：${out.absolute.path}')
    ..writeln('请妥善离线备份，且不要提交到任何仓库。')
    ..writeln('keyId: $keyId')
    ..writeln('publicKey: ${base64Encode(publicKey.bytes)}');
}

Never _fail(String message) {
  stderr.writeln('错误：$message');
  exit(64);
}
