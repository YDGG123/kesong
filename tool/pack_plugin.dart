// 插件打包工具：校验清单与包体限制、计算 contentDigest / packageSha256、生成 .mplugin。
//
// 用法：
//   dart run tool/pack_plugin.dart samples/hello-music
//   dart run tool/pack_plugin.dart samples/hello-music --out /tmp/hello-music.mplugin
//
// 输出：
//   - 生成 zip 包（默认 build/plugins/<id>-<version>.mplugin）
//   - 打印 id/version/contentDigest/packageSha256/文件数与大小，以及插件源条目
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:kesong/core/app_info.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

import 'signing_io.dart';

String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

Future<void> main(List<String> args) async {
  String? sourceDir;
  String? outPath;
  String? signKeyPath;
  var keyId = kOfficialPluginKeyId;
  for (var i = 0; i < args.length; i++) {
    final arg = args[i];
    if (arg == '--out' || arg == '-o') {
      if (i + 1 >= args.length) _fail('--out 需要一个输出路径');
      outPath = args[++i];
    } else if (arg == '--sign-key') {
      if (i + 1 >= args.length) _fail('--sign-key 需要一个私钥种子文件路径');
      signKeyPath = args[++i];
    } else if (arg == '--key-id') {
      if (i + 1 >= args.length) _fail('--key-id 需要一个值');
      keyId = args[++i];
    } else if (arg == '--help' || arg == '-h') {
      stdout.writeln(
        '用法：dart run tool/pack_plugin.dart <插件目录> [--out <输出.mplugin>] '
        '[--sign-key <私钥种子文件>] [--key-id <keyId>]',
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
    _fail('请提供插件目录，例如：dart run tool/pack_plugin.dart samples/hello-music');
  }
  final dir = Directory(sourceDir);
  if (!dir.existsSync()) _fail('插件目录不存在：$sourceDir');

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
    if (entity is Link) _fail('插件目录里不能包含符号链接：$rel');
    if (entity is! File) continue;
    if (rel == 'kesong.sig.json') {
      stdout.writeln('提示：$rel 不参与 contentDigest，将原样打入包内');
    }
    files[rel] = Uint8List.fromList(entity.readAsBytesSync());
  }
  if (files.isEmpty) _fail('插件目录里没有文件：$sourceDir');

  try {
    final manifestBytes = files['plugin.json'];
    if (manifestBytes == null) _fail('缺少 plugin.json');
    if (manifestBytes.length > PluginPackageLimits.maxManifestBytes) {
      _fail('plugin.json 超过 256 KB 上限');
    }
    final manifest = PluginManifest.parse(
      jsonDecode(utf8.decode(manifestBytes)),
      appVersion: kAppVersion,
      allowReservedSourceIds: true,
    );
    if (files.length > PluginPackageLimits.maxFiles) {
      _fail('文件数 ${files.length} 超过上限 ${PluginPackageLimits.maxFiles}');
    }
    var totalBytes = 0;
    for (final entry in files.entries) {
      totalBytes += entry.value.length;
      if (entry.value.length > PluginPackageLimits.maxFileBytes) {
        _fail('文件 ${entry.key} 超过 16 MB 上限');
      }
      if (entry.key == manifest.main && entry.key.isEmpty) {
        _fail('入口脚本路径为空');
      }
    }
    if (totalBytes > PluginPackageLimits.maxUnpackedBytes) {
      _fail('解包总大小超过 64 MB 上限');
    }
    if (!files.containsKey(manifest.main)) {
      _fail('清单里的 main 文件不存在：${manifest.main}');
    }
    final locales = manifest.locales;
    if (locales != null && locales.isNotEmpty) {
      final hasLocale = files.keys.any(
        (k) => k.startsWith('$locales/') && k.endsWith('.json'),
      );
      if (!hasLocale) _fail('locales 目录下没有语言文件：$locales');
    }

    var digest = contentDigestFromFiles(files);
    PluginSignatureFile? signature;
    if (signKeyPath != null) {
      final seed = readSigningSeed(signKeyPath);
      signature = await buildPluginSignature(
        files: files,
        seed: seed,
        keyId: keyId,
      );
      files[kPluginSignatureFileName] = encodePluginSignature(signature);
    } else if (files.containsKey(kPluginSignatureFileName)) {
      PluginSignatureFile parsed;
      try {
        parsed = PluginSignatureFile.parseBytes(
          files[kPluginSignatureFileName]!,
        );
        if (parsed.signedDigest != digest) {
          _fail(
            'kesong.sig.json 的 signedDigest 与当前内容摘要不一致（签名已过期，请重新运行 sign_plugin.dart）',
          );
        }
        await parsed.verifyAgainstDigest(digest);
      } on PluginException catch (e) {
        _fail('kesong.sig.json 校验失败 [${e.code}] ${e.message}');
      }
      signature = parsed;
    }
    final usesReserved = manifest.sources.any(
      (source) => kReservedSourceIds.contains(source.id),
    );
    if (usesReserved && (signature == null || !signature.signer.isOfficial)) {
      _fail('来源 id 属于保留来源时，必须带官方 Ed25519 签名（kesong.sig.json）');
    }
    final sortedNames = files.keys.toList()..sort(compareUtf8Bytes);
    final archive = Archive();
    for (final name in sortedNames) {
      final bytes = files[name]!;
      archive.addFile(ArchiveFile.bytes(name, bytes));
    }
    final zipBytes = ZipEncoder().encode(archive);
    if (zipBytes.length > PluginPackageLimits.maxPackageBytes) {
      _fail('压缩包超过 32 MB 上限');
    }
    final packageSha = _sha256Hex(zipBytes);

    final out =
        outPath ??
        '${Directory.current.path}/build/plugins/'
            '${manifest.id}-${manifest.version}.mplugin';
    final outFile = File(out);
    outFile.parent.createSync(recursive: true);
    outFile.writeAsBytesSync(zipBytes, flush: true);

    stdout
      ..writeln('已打包：${outFile.absolute.path}')
      ..writeln('id: ${manifest.id}')
      ..writeln('name: ${manifest.name}')
      ..writeln('version: ${manifest.version}')
      ..writeln('contentDigest: $digest')
      ..writeln('packageSha256: $packageSha')
      ..writeln(
        signature == null
            ? '签名：无（未签名插件）'
            : '签名：${signature.signer.isOfficial ? '官方签名' : '已验签'}'
                  '（keyId=${signature.keyId}）',
      )
      ..writeln(
        'files: ${files.length}（解包 $totalBytes 字节，包体 ${zipBytes.length} 字节）',
      )
      ..writeln('插件源条目：');
    for (final source in manifest.sources) {
      stdout
        ..writeln('  - ${source.id}（${source.name}，简称：${source.shortName}）')
        ..writeln('    能力：${source.requires.join(', ')}');
    }
    stdout.writeln('文件清单：');
    for (final name in sortedNames) {
      stdout.writeln('  $name (${files[name]!.length} 字节)');
    }
  } on PluginException catch (e) {
    _fail('校验失败 [${e.code}] ${e.message}');
  }
}

Never _fail(String message) {
  stderr.writeln('错误：$message');
  exit(64);
}
