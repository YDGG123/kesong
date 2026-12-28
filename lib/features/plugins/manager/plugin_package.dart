import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';

import '../models/plugin_error.dart';

/// `.mplugin` 包体限制（§4.1）。
abstract final class PluginPackageLimits {
  static const int maxPackageBytes = 32 * 1024 * 1024;
  static const int maxUnpackedBytes = 64 * 1024 * 1024;
  static const int maxFiles = 1000;
  static const int maxFileBytes = 16 * 1024 * 1024;
  static const int maxManifestBytes = 256 * 1024;
}

/// 解析后的插件包：相对路径 → 文件字节（已过滤 `__MACOSX/`、`.DS_Store`）。
class ParsedPluginPackage {
  const ParsedPluginPackage({required this.files, required this.manifestJson});

  final Map<String, Uint8List> files;
  final Map<String, dynamic> manifestJson;

  Uint8List get manifestBytes => files['plugin.json']!;
}

/// 计算安装目录内容摘要（§4.3）：
/// 排除顶层 `kesong.sig.json`，按相对路径 UTF-8 字节序排序，拼接
/// `sha256hex(content) + "  " + relPath + "\n"` 后再取 sha256。
String contentDigestFromFiles(Map<String, Uint8List> files) {
  final keys = files.keys.where((path) => path != 'kesong.sig.json').toList()
    ..sort(compareUtf8Bytes);
  final buffer = StringBuffer();
  for (final path in keys) {
    buffer.write(_sha256Hex(files[path]!));
    buffer.write('  ');
    buffer.write(path);
    buffer.write('\n');
  }
  return _sha256Hex(Uint8List.fromList(utf8.encode(buffer.toString())));
}

String _sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

int compareUtf8Bytes(String a, String b) {
  final left = utf8.encode(a);
  final right = utf8.encode(b);
  final len = left.length < right.length ? left.length : right.length;
  for (var i = 0; i < len; i++) {
    if (left[i] != right[i]) return left[i] - right[i];
  }
  return left.length - right.length;
}

/// 解析并校验 `.mplugin`（zip）包体；不合规抛 [PluginException]。
ParsedPluginPackage parsePluginPackage(Uint8List bytes) {
  if (bytes.length > PluginPackageLimits.maxPackageBytes) {
    throw const PluginException('too-large', '插件包超过 32 MB 上限，无法安装');
  }
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes, verify: true);
  } catch (_) {
    throw const PluginException(
      'invalid-package',
      '不是有效的 .mplugin 插件包（zip 解析失败）',
    );
  }
  final files = <String, Uint8List>{};
  var totalBytes = 0;
  for (final entry in archive.files) {
    final rawName = entry.name.replaceAll('\\', '/');
    if (entry.isSymbolicLink) {
      throw PluginException('invalid-package', '插件包里不能包含符号链接：$rawName');
    }
    if (!entry.isFile) continue;
    if (rawName.startsWith('__MACOSX/') ||
        rawName == '__MACOSX' ||
        rawName.endsWith('/.DS_Store') ||
        rawName == '.DS_Store' ||
        rawName.endsWith('.DS_Store')) {
      continue;
    }
    final name = _validateEntryName(rawName);
    if (files.length >= PluginPackageLimits.maxFiles) {
      throw const PluginException('too-large', '插件包文件数超过 1000 个上限');
    }
    final Uint8List content;
    try {
      content = entry.content;
    } catch (_) {
      throw PluginException('invalid-package', '插件包里的文件解压失败：$name');
    }
    if (content.length > PluginPackageLimits.maxFileBytes) {
      throw PluginException('too-large', '插件包里的单个文件超过 16 MB：$name');
    }
    if (name == 'plugin.json' &&
        content.length > PluginPackageLimits.maxManifestBytes) {
      throw const PluginException('too-large', 'plugin.json 超过 256 KB 上限');
    }
    totalBytes += content.length;
    if (totalBytes > PluginPackageLimits.maxUnpackedBytes) {
      throw const PluginException('too-large', '插件包解压后超过 64 MB 上限');
    }
    files[name] = content;
  }
  final manifestBytes = files['plugin.json'];
  if (manifestBytes == null) {
    throw const PluginException('invalid-package', '插件包根目录缺少 plugin.json');
  }
  Object? decoded;
  try {
    var text = utf8.decode(manifestBytes);
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    decoded = jsonDecode(text);
  } on FormatException {
    throw const PluginException('invalid-package', 'plugin.json 不是合法的 JSON');
  }
  if (decoded is! Map) {
    throw const PluginException('invalid-package', 'plugin.json 顶层必须是对象');
  }
  return ParsedPluginPackage(
    files: Map<String, Uint8List>.unmodifiable(files),
    manifestJson: Map<String, dynamic>.from(decoded),
  );
}

String _validateEntryName(String name) {
  if (name.isEmpty ||
      name.startsWith('/') ||
      name.contains('\u0000') ||
      name.contains('\\')) {
    throw PluginException('invalid-package', '插件包里有不合法的文件路径：$name');
  }
  final segments = name.split('/');
  for (final segment in segments) {
    if (segment.isEmpty || segment == '.' || segment == '..') {
      throw PluginException('invalid-package', '插件包里有不合法的文件路径：$name');
    }
  }
  return name;
}
