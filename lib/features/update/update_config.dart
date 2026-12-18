/// 更新清单地址，支持用英文逗号分隔多个。
const String kUpdateManifestUrlsRaw = String.fromEnvironment(
  'MOE_UPDATE_MANIFEST_URL',
  defaultValue:
      'https://gitee.com/DsgGyida/kesong/raw/main/update.json,'
      'https://raw.githubusercontent.com/YDGG123/kesong/main/update.json',
);

/// 把原始配置拆成去重后的合法清单地址列表（只接受 http/https，忽略空项与非法项）。
List<Uri> parseUpdateManifestUris(String raw) {
  final result = <Uri>[];
  for (final part in raw.split(',')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      continue;
    }
    if (result.contains(uri)) continue;
    result.add(uri);
  }
  return List<Uri>.unmodifiable(result);
}
