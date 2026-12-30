import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_card.dart';
import '../../../core/artifacts/artifact_downloader.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../manager/plugin_manager.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import '../models/plugin_signature.dart';

/// 把下载/安装/网络错误转成可直接展示的中文提示。
String pluginErrorText(Object error) {
  if (error is PluginException) return error.message;
  if (error is ArtifactDownloadException) return error.message;
  if (error is ArtifactCancelled) return '已取消下载';
  final text = error.toString();
  return text.startsWith('Exception: ') ? text.substring(11) : text;
}

/// 插件权限的人类可读名称（§10.4）。
String pluginPermissionLabel(String permission) {
  return switch (permission) {
    'net' => '访问网络',
    'storage' => '本机存储',
    'secrets' => '安全存储',
    'ui.web' => '打开登录网页',
    _ => permission,
  };
}

/// 能力 key（`search@1` 等）的人类可读名称。
String pluginCapabilityLabel(String capability) {
  final base = capability.contains('@')
      ? capability.substring(0, capability.indexOf('@'))
      : capability;
  return switch (base) {
    'search' => '搜索',
    'songs' => '歌曲详情',
    'playback.audio' => '取流',
    'lyrics' => '歌词',
    'auth' => '登录',
    'library' => '音乐库',
    'recommendations' => '推荐',
    'mutations' => '收藏与歌单',
    'comments' => '评论',
    'playback.effects' => '音效数据',
    _ => capability,
  };
}

/// 是否是可以任意访问域名的通配写法。
bool pluginHostOpensEverything(String host) => host.trim() == '*';

/// 把字节数格式化为易读文本。
String formatPluginBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(bytes < 10 * 1024 ? 1 : 0)} KB';
  }
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

/// 把毫秒时间戳格式化为 `yyyy-MM-dd HH:mm`；无效时间返回 `—`。
String formatPluginDateTime(int ms) {
  if (ms <= 0) return '—';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
}

/// 日志时间 `HH:mm:ss`。
String formatPluginLogTime(int ms) {
  if (ms <= 0) return '--:--:--';
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// 插件角色标签：账号插件 / 音源插件 / 音源补源 / 账号 · 音源。
String pluginRoleLabel(PluginManifest? manifest) {
  if (manifest == null) return '插件';
  if (manifest.isPureEffectsDataPlugin) return '音效数据插件';
  if (manifest.isLxScript) return '洛雪兼容脚本';
  final base = _pluginSourceRoleLabel(manifest);
  if (manifest.hasPlaybackEffectsCapability) return '$base · 音效数据';
  return base;
}

String _pluginSourceRoleLabel(PluginManifest manifest) {
  if (manifest.sources.isEmpty) return '插件';
  final requirements = manifest.sources
      .expand((source) => source.requires)
      .toSet();
  final hasAuth = requirements.any((cap) => cap.startsWith('auth@'));
  final hasSource = requirements.any(
    (cap) =>
        cap.startsWith('search@') ||
        cap.startsWith('playback.audio@') ||
        cap.startsWith('lyrics@'),
  );
  if (hasAuth && hasSource) return '账号 · 音源';
  if (hasAuth) return '账号插件';
  if (requirements.isNotEmpty &&
      requirements.every((cap) => cap.startsWith('playback.audio@'))) {
    return '音源补源';
  }
  return '音源插件';
}

/// 是否归入「账号插件」分组（含「账号 · 音源」）；其余统一归入「音源插件」分组。
bool pluginInAccountGroup(PluginManifest? manifest) =>
    manifest != null &&
    !manifest.isPureEffectsDataPlugin &&
    pluginRoleLabel(manifest).contains('账号');

/// 是否归入「音效数据」分组：仅纯音效数据插件（不提供账号 / 搜索 / 播放源）。
bool pluginInEffectsDataGroup(PluginManifest? manifest) =>
    manifest?.isPureEffectsDataPlugin == true;

/// 成功状态（运行中）用的前景色：把浅色 sage 往正文色方向压一压，
Color pluginSuccessTone(KesongColors colors) =>
    Color.lerp(colors.sage, colors.ink, 0.55)!;

/// 分组色：账号插件用品牌暖色，音源插件用清冷蓝，方便一眼区分两类。
class PluginGroupTone {
  const PluginGroupTone({required this.background, required this.foreground});

  final Color background;
  final Color foreground;
}

PluginGroupTone pluginGroupTone(
  KesongColors colors, {
  required bool account,
  bool effectsData = false,
}) {
  if (account) {
    return PluginGroupTone(
      background: colors.accentSoft,
      foreground: colors.accentInk,
    );
  }
  if (effectsData) {
    return PluginGroupTone(
      background: colors.sage.withValues(alpha: colors.isJelly ? 0.32 : 0.5),
      foreground: colors.inkSoft,
    );
  }
  return PluginGroupTone(
    background: colors.coolStart.withValues(
      alpha: colors.isJelly ? 0.28 : 0.55,
    ),
    foreground: colors.coolInk,
  );
}

/// 与插件角色对应的图标，列表和详情共用。
IconData pluginRoleIcon(PluginManifest? manifest) {
  if (manifest?.isPureEffectsDataPlugin == true) {
    return Icons.graphic_eq_rounded;
  }
  final label = pluginRoleLabel(manifest);
  if (label.contains('账号')) return Icons.account_circle_rounded;
  if (label.startsWith('音源补源')) return Icons.auto_fix_high_rounded;
  return Icons.library_music_rounded;
}

/// 各插件对应的图标资源；未收录的插件回退到角色图标。
const Map<String, String> _kPluginIconAssets = <String, String>{
  'kugou': 'assets/branding/accounts/kugou.webp',
  'qq': 'assets/branding/accounts/qq.webp',
  'netease': 'assets/branding/accounts/netease.webp',
  'kuwo': 'assets/branding/plugins/kuwo.webp',
  'haitang': 'assets/branding/plugins/haitang.webp',
  'vkeys': 'assets/branding/plugins/vkeys.webp',
  'qqbackup': 'assets/branding/plugins/qqbackup.webp',
  'jbsou': 'assets/branding/plugins/jbsou.webp',
  'buguyy': 'assets/branding/plugins/buguyy.webp',
  'mitu': 'assets/branding/plugins/mitu.webp',
};

const Map<String, String> _kPluginLibraryLabels = <String, String>{
  'kugou': '酷狗',
  'qq': 'QQ 音乐',
  'netease': '网易云',
  'kuwo': '酷我',
  'haitang': '酷我',
  'vkeys': 'QQ 音乐',
  'qqbackup': 'QQ 音乐',
  'jbsou': 'QQ 音乐 / 网易云 / 酷狗 / 酷我',
  'buguyy': 'QQ 音乐 / 网易云 / 酷狗 / 酷我',
  'mitu': 'QQ 音乐 / 网易云 / 酷狗 / 酷我',
};

Iterable<String> _pluginLookupKeys(
  PluginManifest? manifest, {
  String? pluginId,
}) sync* {
  if (pluginId != null && pluginId.trim().isNotEmpty) {
    yield pluginId.trim().toLowerCase();
  }
  if (manifest != null) {
    for (final source in manifest.sources) {
      yield source.id.trim().toLowerCase();
    }
    yield manifest.id.trim().toLowerCase();
  }
}

String? pluginIconAsset(PluginManifest? manifest, {String? pluginId}) {
  for (final key in _pluginLookupKeys(manifest, pluginId: pluginId)) {
    final direct = _kPluginIconAssets[key];
    if (direct != null) return direct;
    if (key.startsWith('kesong-')) {
      final stripped = _kPluginIconAssets[key.substring('kesong-'.length)];
      if (stripped != null) return stripped;
    }
  }
  return null;
}

/// 官方插件支持的曲库说明（只列曲库，不展开用途）；未知插件不显示。
String? pluginLibraryLabel(PluginManifest? manifest, {String? pluginId}) {
  for (final key in _pluginLookupKeys(manifest, pluginId: pluginId)) {
    final direct = _kPluginLibraryLabels[key];
    if (direct != null) return direct;
    if (key.startsWith('kesong-')) {
      final stripped = _kPluginLibraryLabels[key.substring('kesong-'.length)];
      if (stripped != null) return stripped;
    }
  }
  return null;
}

/// 最高音质徽标文案；没有声明或只声明了未知档位时返回 null（不显示）。
String? pluginQualityBadgeLabel(Iterable<String> qualities) {
  if (qualities.contains('lossless')) return '最高无损';
  if (qualities.contains('high')) return '最高 320K';
  if (qualities.contains('standard')) return '最高标准';
  return null;
}

/// 插件图标：有专属图标时铺满圆角图标位，否则显示按角色兜底的图标块。
class PluginIcon extends StatelessWidget {
  const PluginIcon({
    super.key,
    required this.manifest,
    this.pluginId,
    this.size = 40,
    this.radius = KesongRadius.sm,
    this.iconSize = 20,
    this.background,
    this.foreground,
    this.fallbackIcon,
  });

  final PluginManifest? manifest;
  final String? pluginId;
  final double size;
  final double radius;
  final double iconSize;
  final Color? background;
  final Color? foreground;
  final IconData? fallbackIcon;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: background ?? colors.accentSoft,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(
        fallbackIcon ?? pluginRoleIcon(manifest),
        size: iconSize,
        color: foreground ?? colors.accentInk,
      ),
    );
    final asset = pluginIconAsset(manifest, pluginId: pluginId);
    if (asset == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset(
        asset,
        width: size,
        height: size,
        cacheWidth: size.ceil(),
        cacheHeight: size.ceil(),
        useLogicalCacheSize: true,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        semanticLabel: manifest?.name,
        errorBuilder: (context, error, stackTrace) => fallback,
      ),
    );
  }
}

/// 插件角色徽标：一眼分辨账号插件与音源插件。
class PluginRoleBadge extends StatelessWidget {
  const PluginRoleBadge({super.key, required this.manifest});

  final PluginManifest? manifest;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final label = pluginRoleLabel(manifest);
    final tone = label.contains('账号')
        ? colors.accentInk
        : (manifest?.isPureEffectsDataPlugin == true
              ? pluginSuccessTone(colors)
              : colors.coolInk);
    return Semantics(
      label: '插件类型：$label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: colors.isJelly ? 0.16 : 0.11),
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(color: tone.withValues(alpha: 0.28)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(pluginRoleIcon(manifest), size: 12, color: tone),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tone,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 最高音质徽标：按插件自己声明的音质档位自动生成。
class PluginQualityBadge extends StatelessWidget {
  const PluginQualityBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final tone = switch (label) {
      '最高无损' => colors.accentInk,
      '最高 320K' => colors.coolInk,
      _ => colors.muted,
    };
    return Semantics(
      label: '插件最高音质：$label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: colors.isJelly ? 0.16 : 0.11),
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(color: tone.withValues(alpha: 0.28)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.graphic_eq_rounded, size: 12, color: tone),
            const SizedBox(width: 4),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tone,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 状态徽标：运行中 / 已停用 / 错误 / 需重新确认 / 启动中。
class PluginStatusBadge extends StatelessWidget {
  const PluginStatusBadge({super.key, required this.entry});

  final PluginEntryState entry;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);

    final String label;
    final Color tone;
    if (entry.digestMismatch || (entry.error?.contains('需重新确认') ?? false)) {
      label = '需重新确认';
      tone = colors.danger;
    } else {
      switch (entry.status) {
        case PluginStatus.running:
          label = '运行中';
          tone = pluginSuccessTone(colors);
        case PluginStatus.starting:
          label = '启动中';
          tone = colors.accentInk;
        case PluginStatus.error:
          label = '错误';
          tone = colors.danger;
        case PluginStatus.disabled:
          label = '已停用';
          tone = colors.muted;
      }
    }

    return Semantics(
      label: '插件状态：$label',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: tone.withValues(alpha: colors.isJelly ? 0.16 : 0.11),
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          border: Border.all(color: tone.withValues(alpha: 0.28)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: tone, shape: BoxShape.circle),
            ),
            const SizedBox(width: 5),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tone,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 小标签（域名、能力、权限等）。
String pluginSignatureLabel(PluginSignerInfo? signer) {
  if (signer == null) return '未签名';
  return signer.isOfficial ? '官方签名' : '已验签';
}

IconData pluginSignatureIcon(PluginSignerInfo? signer) {
  return signer == null
      ? Icons.remove_circle_outline_rounded
      : Icons.verified_rounded;
}

class PluginTag extends StatelessWidget {
  const PluginTag({
    super.key,
    required this.label,
    this.icon,
    this.warning = false,
  });

  final String label;
  final IconData? icon;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final tone = warning ? colors.danger : colors.inkSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: warning
            ? colors.danger.withValues(alpha: 0.10)
            : colors.surfaceSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        border: Border.all(
          color: warning
              ? colors.danger.withValues(alpha: 0.30)
              : colors.lineSoft,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, size: 13, color: warning ? colors.danger : colors.muted),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: tone,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 页面顶部的安全说明卡片。
class PluginSafetyNotice extends StatelessWidget {
  const PluginSafetyNotice({super.key});

  static const String text =
      '可颂音乐不提供插件市场，也不对第三方插件做审核。只安装你信任的插件。插件可以访问你在清单中确认的域名，并读取它自己的存储。';

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.sm,
        vertical: 10,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceAt(colors.isJelly ? 0.66 : 0.72),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(
          color: colors.isJelly
              ? Color.alphaBlend(colors.lineSoft, colors.glassLine)
              : colors.lineSoft,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Icons.verified_user_rounded,
              size: 16,
              color: pluginSuccessTone(colors),
            ),
          ),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.inkSoft,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 标题 + 内容的小区块（详情页共用）。
class PluginInfoCard extends StatelessWidget {
  const PluginInfoCard({
    super.key,
    required this.title,
    required this.children,
    this.icon,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(
              left: KesongSpace.xs,
              bottom: KesongSpace.xs,
            ),
            child: Row(
              children: <Widget>[
                if (icon != null) ...<Widget>[
                  Icon(icon, size: 16, color: colors.accentInk),
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: colors.muted,
                      letterSpacing: 0.6,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          KesongCard(
            padding: const EdgeInsets.all(KesongSpace.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
  }
}

/// 详情页里的「标签：值」信息行。
class PluginMetaRow extends StatelessWidget {
  const PluginMetaRow({
    super.key,
    required this.label,
    required this.value,
    this.trailing,
    this.valueColor,
    this.valueSelectable = false,
  });

  final String label;
  final String value;
  final Widget? trailing;
  final Color? valueColor;
  final bool valueSelectable;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final valueWidget = valueSelectable
        ? SelectableText(
            value,
            style: theme.textTheme.bodySmall?.copyWith(color: valueColor),
          )
        : Text(
            value,
            style: theme.textTheme.bodySmall?.copyWith(color: valueColor),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 78,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ),
          Expanded(child: valueWidget),
          ?trailing,
        ],
      ),
    );
  }
}

/// 可点击的说明文字行（列表里的空态引导）。
class PluginGuideRow extends StatelessWidget {
  const PluginGuideRow({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 16, color: colors.accentInk),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.inkSoft,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 圆形图标按钮（行内更多操作等，触控区域 ≥ 44pt）。
class PluginRoundIconButton extends StatelessWidget {
  const PluginRoundIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Tooltip(
      message: tooltip,
      child: KesongPressable(
        onTap: onTap,
        semanticLabel: tooltip,
        button: true,
        child: SizedBox(
          width: KesongTouch.minTarget,
          height: KesongTouch.minTarget,
          child: Center(
            child: Icon(
              icon,
              size: 20,
              color: onTap == null ? colors.muted : colors.inkSoft,
            ),
          ),
        ),
      ),
    );
  }
}
