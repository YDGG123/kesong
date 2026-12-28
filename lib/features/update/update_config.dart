/// 更新通道：默认正式通道；构建时传 `--dart-define=KESONG_UPDATE_CHANNEL=dev`
/// 打开开发通道，只读开发仓库的清单与安装包。
const String kUpdateChannel = String.fromEnvironment(
  'KESONG_UPDATE_CHANNEL',
  defaultValue: 'release',
);

/// 是否为开发通道构建；只有开发版会检查开发清单。
const bool kIsDevUpdateChannel = kUpdateChannel == 'dev';

/// 正式通道清单地址：Gitee 发布仓主清单 + GitHub 主仓回退清单。
const String kReleaseUpdateManifestUrlsRaw =
    'https://gitee.com/DsgGyida/kesong/raw/main/update.json,'
    'https://raw.githubusercontent.com/YDGG123/kesong/main/update.json';

/// 开发通道清单地址：只指向开发仓库的 update-dev.json。
const String kDevUpdateManifestUrlsRaw =
    'https://gitee.com/DsgGyida/kesong-dev/raw/master/update-dev.json';

/// 更新清单地址，支持用英文逗号分隔多个：
/// 第一个是主清单，其余是回退清单。正式版只读发布仓，开发版只读开发清单。
///
/// 可以用 `--dart-define=KESONG_UPDATE_MANIFEST_URL=https://.../update.json`
/// 覆盖成单个地址或自定义列表；传空值可以关闭检查更新。
const String kUpdateManifestUrlsRaw = String.fromEnvironment(
  'KESONG_UPDATE_MANIFEST_URL',
  defaultValue: kIsDevUpdateChannel
      ? kDevUpdateManifestUrlsRaw
      : kReleaseUpdateManifestUrlsRaw,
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
