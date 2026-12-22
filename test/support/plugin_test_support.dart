import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/manager/plugin_storage_fs.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

/// 内存 KeyValueStore（测试用）。
class MemoryKeyValueStore implements KeyValueStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<String?> getString(String key) async => values[key];

  @override
  Future<void> setString(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> remove(String key) async {
    values.remove(key);
  }
}

/// 内存文件系统：路径用 `/` 分隔，不依赖 dart:io 与原生通道。
class MemoryPluginStorageFs implements PluginStorageFs {
  MemoryPluginStorageFs({
    this.pluginsDir = '/mem/kesong-plugins',
    this.dataDir = '/mem/kesong-plugin-data',
  });

  final String pluginsDir;
  final String dataDir;
  final Map<String, Uint8List> files = <String, Uint8List>{};
  final Set<String> dirs = <String>{};

  String _norm(String path) {
    var p = path.replaceAll('\\', '/');
    while (p.length > 1 && p.endsWith('/')) {
      p = p.substring(0, p.length - 1);
    }
    return p;
  }

  @override
  Future<String> ensureDirs() async {
    dirs
      ..add(pluginsDir)
      ..add(dataDir);
    return pluginsDir;
  }

  @override
  Future<String> pluginsRoot() async => pluginsDir;

  @override
  Future<String> dataRoot() async => dataDir;

  @override
  Future<bool> exists(String path) async {
    final p = _norm(path);
    if (files.containsKey(p) || dirs.contains(p)) return true;
    final prefix = '$p/';
    return files.keys.any((key) => key.startsWith(prefix)) ||
        dirs.any((dir) => dir == p || dir.startsWith(prefix));
  }

  @override
  Future<void> writeBytes(String path, List<int> bytes) async {
    final p = _norm(path);
    var parent = p.contains('/') ? p.substring(0, p.lastIndexOf('/')) : '';
    while (parent.isNotEmpty) {
      dirs.add(parent);
      if (!parent.contains('/')) break;
      parent = parent.substring(0, parent.lastIndexOf('/'));
    }
    files[p] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List?> readBytes(String path) async {
    final data = files[_norm(path)];
    return data == null ? null : Uint8List.fromList(data);
  }

  @override
  Future<List<String>> listDir(String path) async {
    final p = _norm(path);
    final prefix = p.endsWith('/') ? p : '$p/';
    final names = <String>{};
    for (final key in files.keys) {
      if (key.startsWith(prefix)) {
        final rest = key.substring(prefix.length);
        if (rest.isEmpty) continue;
        names.add(rest.split('/').first);
      }
    }
    for (final dir in dirs) {
      if (dir.startsWith(prefix)) {
        final rest = dir.substring(prefix.length);
        if (rest.isNotEmpty) names.add(rest.split('/').first);
      }
    }
    final list = names.toList()..sort();
    return list;
  }

  @override
  Future<void> deleteRecursive(String path) async {
    final p = _norm(path);
    final prefix = '$p/';
    files.removeWhere((key, _) => key == p || key.startsWith(prefix));
    dirs.removeWhere((dir) => dir == p || dir.startsWith(prefix));
  }

  @override
  Future<void> rename(String from, String to) async {
    final a = _norm(from);
    final b = _norm(to);
    final prefix = '$a/';
    final movingFiles = <String, Uint8List>{};
    files.forEach((key, value) {
      if (key == a) {
        movingFiles[b] = value;
      } else if (key.startsWith(prefix)) {
        movingFiles['$b/${key.substring(prefix.length)}'] = value;
      }
    });
    final movingDirs = dirs
        .where((dir) => dir == a || dir.startsWith(prefix))
        .map((dir) => dir == a ? b : '$b/${dir.substring(prefix.length)}')
        .toSet();
    files.removeWhere((key, _) => key == a || key.startsWith(prefix));
    dirs.removeWhere((dir) => dir == a || dir.startsWith(prefix));
    files.addAll(movingFiles);
    dirs.addAll(movingDirs);
    dirs.add(b);
  }
}

/// 测试用 HTTP 响应构造。
PluginHttpResponseData responseData(
  int status, {
  String body = '',
  Map<String, String> headers = const <String, String>{},
  List<String> setCookies = const <String>[],
}) {
  return PluginHttpResponseData(
    status: status,
    headers: headers,
    setCookies: setCookies,
    body: Uint8List.fromList(utf8.encode(body)),
  );
}

/// 把文件表打成 `.mplugin`（zip）。
Uint8List packTestPlugin(Map<String, String> textFiles) {
  final files = <String, Uint8List>{
    for (final entry in textFiles.entries)
      entry.key: Uint8List.fromList(utf8.encode(entry.value)),
  };
  return packTestPluginBytes(files);
}

Uint8List packTestPluginBytes(Map<String, Uint8List> files) {
  final names = files.keys.toList()..sort(compareUtf8Bytes);
  final archive = Archive();
  for (final name in names) {
    archive.addFile(ArchiveFile.bytes(name, files[name]!));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

/// 一份合法的 hello-music 清单（测试可覆盖字段）。
Map<String, dynamic> sampleManifestMap({
  String id = 'hello-music',
  String version = '1.0.0',
  String? host = '>=1.0.3 <2.0.0',
  List<String> permissions = const <String>['net', 'storage'],
  List<String>? hosts,
  List<String>? secrets,
  List<Map<String, dynamic>>? sources,
  String? locales = 'locales',
}) {
  return <String, dynamic>{
    'plugin': 1,
    'id': id,
    'name': 'iTunes 试听',
    'version': version,
    'host': ?host,
    'main': 'index.js',
    'author': 'Kesong',
    'description': '示例插件：使用公开的 iTunes Search API 搜索歌曲并播放 30 秒试听片段。',
    'homepage': 'https://example.com/hello-music',
    'permissions': permissions,
    'hosts': hosts ?? const <String>['itunes.apple.com', '*.apple.com'],
    'secrets': ?secrets,
    'locales': ?locales,
    'sources':
        sources ??
        <Map<String, dynamic>>[
          <String, dynamic>{
            'id': id,
            'name': 'iTunes 试听',
            'shortName': 'iTunes',
            'color': '#0E7490',
            'requires': <String>['search@1', 'playback.audio@1', 'lyrics@1'],
            'enableNotice': '示例插件，仅用于验证插件系统。',
          },
        ],
  };
}

/// 一份最小可用的 `.mplugin` 文本文件表。
Map<String, String> samplePluginFiles({
  Map<String, dynamic>? manifest,
  String code = 'module.exports.activate = function (host) {};',
}) {
  return <String, String>{
    'plugin.json': const JsonEncoder.withIndent('  ')
        .convert(manifest ?? sampleManifestMap()),
    'index.js': code,
    'locales/zh-Hans.json': '{"plugin.ready":"就绪"}',
    'locales/en.json': '{"plugin.ready":"ready"}',
  };
}

/// 测试用 Ed25519 私钥种子（32 字节，仅测试）。
final List<int> kTestSigningSeed = List<int>.generate(32, (i) => i + 1);
final List<int> kOtherSigningSeed = List<int>.generate(32, (i) => 200 - i);

Future<String> testPublicKeyBase64(List<int> seed) async {
  final pair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = await pair.extractPublicKey();
  return base64Encode(publicKey.bytes);
}

/// 给文本文件表加 `kesong.sig.json`（Ed25519 签 contentDigest）。
Future<Map<String, String>> signTestPluginFiles(
  Map<String, String> files, {
  required List<int> seed,
  required String keyId,
}) async {
  final bytes = <String, Uint8List>{
    for (final entry in files.entries)
      entry.key: Uint8List.fromList(utf8.encode(entry.value)),
  };
  final digest = contentDigestFromFiles(bytes);
  final pair = await Ed25519().newKeyPairFromSeed(seed);
  final publicKey = await pair.extractPublicKey();
  final signature = await Ed25519().sign(utf8.encode(digest), keyPair: pair);
  final sigFile = PluginSignatureFile(
    algorithm: kPluginSignatureAlgorithm,
    keyId: keyId,
    publicKeyBase64: base64Encode(publicKey.bytes),
    signedDigest: digest,
    signatureBase64: base64Encode(signature.bytes),
  );
  return <String, String>{
    ...files,
    kPluginSignatureFileName: const JsonEncoder.withIndent('  ')
        .convert(sigFile.toJson()),
  };
}
