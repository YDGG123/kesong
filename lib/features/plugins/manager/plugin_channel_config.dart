import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../update/update_config.dart';

/// 官方插件源地址覆盖（可选），构建时传 `--dart-define=KESONG_PLUGIN_SOURCE_URL=https://...`。
const String kPluginSourceUrlOverride = String.fromEnvironment(
  'KESONG_PLUGIN_SOURCE_URL',
  defaultValue: '',
);

/// 正式通道插件源：正式插件仓库的 `index.json`。
const String kReleasePluginSourceIndexUrl =
    'https://raw.githubusercontent.com/YDGG123/kesong-plugins/main/index.json';

/// 开发通道插件源：只指向开发插件仓库的 `index-dev.json`。
const String kDevPluginSourceIndexUrl =
    'https://gitee.com/DsgGyida/kesong-plugins-dev/raw/master/index-dev.json';

/// 默认官方插件源：与 App 更新渠道一致，开发版只读开发插件源，正式版只读正式插件源。
const String kDefaultOfficialPluginSourceUrl = kPluginSourceUrlOverride != ''
    ? kPluginSourceUrlOverride
    : (kIsDevUpdateChannel
          ? kDevPluginSourceIndexUrl
          : kReleasePluginSourceIndexUrl);

const String kDefaultOfficialPluginSourceName = kIsDevUpdateChannel
    ? '可颂官方插件（开发版）'
    : '可颂官方插件';

/// 两个内置渠道的官方插件源地址；切换正式/开发渠道后用于清理旧渠道残留。
const Set<String> kBuiltInOfficialPluginSourceUrls = <String>{
  kReleasePluginSourceIndexUrl,
  kDevPluginSourceIndexUrl,
};

/// 判断 [url] 是否是另一个渠道（或旧 override）留下的官方插件源。
/// 自定义插件源地址不命中内置官方地址或当前默认地址，不会被误清理。
bool isStaleOfficialPluginSource(String url, String currentDefaultUrl) {
  final value = url.trim();
  final current = currentDefaultUrl.trim();
  if (value.isEmpty || value == current) return false;
  if (kBuiltInOfficialPluginSourceUrls.contains(value)) return true;
  final override = kPluginSourceUrlOverride.trim();
  return override.isNotEmpty && value == override;
}

/// 按当前构建渠道判断是否是另一个渠道的官方插件源。
bool isStaleOfficialPluginSourceForCurrentChannel(String url) {
  return isStaleOfficialPluginSource(url, kDefaultOfficialPluginSourceUrl);
}

/// 允许测试覆盖默认官方插件源；返回 null 表示不预置官方源（例如单元测试）。
final defaultOfficialPluginSourceUrlProvider = Provider<String?>((ref) {
  final raw = kDefaultOfficialPluginSourceUrl.trim();
  if (raw.isEmpty) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
  return uri.toString();
});

bool isDefaultOfficialPluginSource(String url) {
  final raw = kDefaultOfficialPluginSourceUrl.trim();
  if (raw.isEmpty) return false;
  final uri = Uri.tryParse(raw);
  return uri != null && uri.toString() == url;
}
