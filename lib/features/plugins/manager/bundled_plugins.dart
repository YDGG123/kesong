import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/plugin_record.dart';
import 'plugin_manager.dart';

/// 随安装包内置的官方签名插件包（与 `kesong-plugins` 仓库构建产物一致）。
const List<String> kBundledOfficialPluginAssets = <String>[
  'assets/plugins/kesong-qq-1.4.5.mplugin',
  'assets/plugins/kesong-netease-0.8.2.mplugin',
  'assets/plugins/kesong-qqbackup-1.0.0.mplugin',
  'assets/plugins/kesong-kugou-1.2.0.mplugin',
  'assets/plugins/kesong-jbsou-1.0.3.mplugin',
  'assets/plugins/kesong-buguyy-1.0.2.mplugin',
  'assets/plugins/kesong-mitu-1.0.3.mplugin',
];

/// 读取内置插件包字节；测试可覆盖为空列表避免真实资源 IO。
final bundledPluginReaderProvider =
    Provider<Future<Uint8List?> Function(String)>((ref) {
      return (String asset) async {
        final data = await rootBundle.load(asset);
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      };
    });

int _compareVersion(String a, String b) {
  final left = a.split(RegExp(r'[.\-+]'));
  final right = b.split(RegExp(r'[.\-+]'));
  final len = left.length > right.length ? left.length : right.length;
  for (var i = 0; i < len; i++) {
    final av = i < left.length ? int.tryParse(left[i]) : 0;
    final bv = i < right.length ? int.tryParse(right[i]) : 0;
    final cmp = (av ?? 0).compareTo(bv ?? 0);
    if (cmp != 0) return cmp;
  }
  return 0;
}

/// 首次启动时把随包内置的官方插件验签安装并启用；已安装更高版本时保留用户版本，
/// 用户主动停用的插件也不会被强制重新启用。
Future<void> installBundledOfficialPlugins(
  PluginManagerNotifier manager,
  Future<Uint8List?> Function(String asset) readAsset, {
  List<String> assets = kBundledOfficialPluginAssets,
}) async {
  for (final asset in assets) {
    try {
      final bytes = await readAsset(asset);
      if (bytes == null || bytes.isEmpty) continue;
      final staged = await manager.stageFromBytes(bytes);
      final id = staged.manifest.id;
      PluginEntryState? existing;
      for (final entry in manager.entries) {
        if (entry.id == id) {
          existing = entry;
          break;
        }
      }
      if (existing != null &&
          _compareVersion(existing.record.version, staged.manifest.version) >=
              0) {
        await manager.discardStaged(staged);
        continue;
      }
      final wasEnabled = existing?.record.enabled ?? false;
      if (existing != null) {
        await manager.disablePlugin(id);
      }
      await manager.installStaged(staged, origin: const PluginOrigin.bundled());
      if (existing == null || wasEnabled) {
        await manager.enablePlugin(id);
      }
    } catch (error) {
      debugPrint('内置插件 $asset 安装失败：$error');
    }
  }
}
