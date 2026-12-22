import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_card.dart';
import '../manager/plugin_channel_config.dart';
import '../manager/plugin_manager.dart';
import '../manager/plugin_source_index.dart';
import '../manager/plugin_sources.dart';
import '../manager/plugin_update.dart';
import '../models/plugin_manifest.dart';
import 'plugin_widgets.dart';

enum PluginUpdateKind { source, url }

/// 插件页「可更新」段的统一条目（插件源或 updateURL）。
class PluginUpdateItem {
  const PluginUpdateItem({
    required this.pluginId,
    required this.pluginName,
    required this.installedVersion,
    required this.newVersion,
    required this.sourceLabel,
    required this.kind,
    this.sourceConfig,
    this.sourceEntry,
    this.updateInfo,
  });

  final String pluginId;
  final String pluginName;
  final String installedVersion;
  final String newVersion;
  final String sourceLabel;
  final PluginUpdateKind kind;
  final PluginSourceConfig? sourceConfig;
  final PluginSourceEntry? sourceEntry;
  final PluginUpdateInfo? updateInfo;
}

class PluginUpdatesSection extends StatelessWidget {
  const PluginUpdatesSection({
    super.key,
    required this.updates,
    required this.busyIds,
    required this.onUpdate,
  });

  final List<PluginUpdateItem> updates;
  final Set<String> busyIds;
  final void Function(PluginUpdateItem item) onUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(
            left: KesongSpace.xs,
            bottom: KesongSpace.xs,
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.system_update_alt_rounded,
                size: 15,
                color: colors.accentInk,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  '可更新',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.muted,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Text(
                '${updates.length} 个',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
        KesongCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: <Widget>[
              for (var i = 0; i < updates.length; i++) ...<Widget>[
                if (i > 0)
                  Divider(height: 1, indent: 66, color: colors.lineSoft),
                _UpdateRow(
                  item: updates[i],
                  busy: busyIds.contains(updates[i].pluginId),
                  onUpdate: () => onUpdate(updates[i]),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.lg),
      ],
    );
  }
}

class _UpdateRow extends StatelessWidget {
  const _UpdateRow({
    required this.item,
    required this.busy,
    required this.onUpdate,
  });

  final PluginUpdateItem item;
  final bool busy;
  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.md,
        10,
        KesongSpace.xs,
        10,
      ),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.accentSoft,
              borderRadius: BorderRadius.circular(KesongRadius.sm),
            ),
            child: Icon(
              Icons.system_update_alt_rounded,
              size: 20,
              color: colors.accentInk,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  item.pluginName,
                  style: theme.textTheme.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  'v${item.installedVersion} → v${item.newVersion} · ${item.sourceLabel}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else
            TextButton(
              key: ValueKey<String>('plugin-update-${item.pluginId}'),
              onPressed: onUpdate,
              child: const Text('更新'),
            ),
        ],
      ),
    );
  }
}

/// 「从网址安装」展开后的内联表单（放在安装与管理手风琴里，不再单独套卡片）。
class PluginUrlInstallForm extends StatelessWidget {
  const PluginUrlInstallForm({
    super.key,
    required this.controller,
    required this.busy,
    required this.allowInsecure,
    required this.onInstall,
  });

  final TextEditingController controller;
  final bool busy;
  final bool allowInsecure;
  final VoidCallback? onInstall;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          allowInsecure
              ? '粘贴 .mplugin 下载链接；正式版仅支持 HTTPS，开发版允许 http:// 与本机地址。'
              : '粘贴 .mplugin 下载链接，仅支持 HTTPS；下载后会先让你确认权限与域名。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.muted,
            height: 1.45,
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        TextField(
          key: const ValueKey<String>('plugins-url-input'),
          controller: controller,
          enabled: !busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onInstall?.call(),
          style: theme.textTheme.bodyMedium,
          decoration: const InputDecoration(
            hintText: 'https://example.com/plugin.mplugin',
            prefixIcon: Icon(Icons.public_rounded, size: 19),
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        KesongPrimaryButton(
          key: const ValueKey<String>('plugins-url-install'),
          label: busy ? '正在下载…' : '下载并安装',
          icon: Icons.cloud_download_rounded,
          expand: true,
          onTap: busy ? null : onInstall,
        ),
      ],
    );
  }
}

class PluginSourceSection extends StatelessWidget {
  const PluginSourceSection({
    super.key,
    required this.sourcesState,
    required this.installedEntries,
    required this.controller,
    required this.adding,
    required this.refreshingAll,
    required this.busyIds,
    required this.onAdd,
    required this.onRefresh,
    required this.onRefreshAll,
    required this.onRemove,
    required this.onInstallEntry,
  });

  final PluginSourcesState sourcesState;
  final List<PluginEntryState> installedEntries;
  final TextEditingController controller;
  final bool adding;
  final bool refreshingAll;
  final Set<String> busyIds;
  final VoidCallback? onAdd;
  final void Function(PluginSourceConfig config) onRefresh;
  final VoidCallback? onRefreshAll;
  final void Function(PluginSourceConfig config) onRemove;
  final void Function(PluginSourceConfig config, PluginSourceEntry entry)
  onInstallEntry;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final sources = sourcesState.sources;
    final installedById = <String, PluginEntryState>{
      for (final entry in installedEntries) entry.id: entry,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          '已内置当前渠道的官方插件源，也可粘贴 HTTPS 插件源 JSON 地址添加更多；进入本页超过 30 分钟或启动时会自动检查更新。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.muted,
            height: 1.45,
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        TextField(
          key: const ValueKey<String>('plugin-source-url-input'),
          controller: controller,
          enabled: !adding,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => onAdd?.call(),
          style: theme.textTheme.bodyMedium,
          decoration: const InputDecoration(
            hintText: 'https://example.com/plugins.json',
            prefixIcon: Icon(Icons.rss_feed_rounded, size: 19),
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Row(
          children: <Widget>[
            Expanded(
              child: KesongGhostButton(
                key: const ValueKey<String>('plugin-source-add'),
                label: adding ? '正在添加…' : '添加插件源',
                expand: true,
                onTap: adding ? null : onAdd,
              ),
            ),
            if (sources.isNotEmpty) ...<Widget>[
              const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: KesongGhostButton(
                  key: const ValueKey<String>('plugin-source-refresh-all'),
                  label: refreshingAll ? '刷新中…' : '全部刷新',
                  expand: true,
                  onTap: refreshingAll ? null : onRefreshAll,
                ),
              ),
            ],
          ],
        ),
        if (sources.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: KesongSpace.md),
            child: Text(
              '还没有添加插件源。',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          )
        else ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          for (final config in sources) ...<Widget>[
            Divider(height: 1, color: colors.lineSoft),
            _SourceCard(
              config: config,
              index: sourcesState.indexFor(config.url),
              refreshing: sourcesState.refreshing.contains(config.url),
              installedById: installedById,
              busyIds: busyIds,
              onRefresh: () => onRefresh(config),
              onRemove: () => onRemove(config),
              onInstallEntry: (entry) => onInstallEntry(config, entry),
            ),
          ],
        ],
      ],
    );
  }
}

class _SourceCard extends StatelessWidget {
  const _SourceCard({
    required this.config,
    required this.index,
    required this.refreshing,
    required this.installedById,
    required this.busyIds,
    required this.onRefresh,
    required this.onRemove,
    required this.onInstallEntry,
  });

  final PluginSourceConfig config;
  final PluginSourceIndex? index;
  final bool refreshing;
  final Map<String, PluginEntryState> installedById;
  final Set<String> busyIds;
  final VoidCallback onRefresh;
  final VoidCallback onRemove;
  final void Function(PluginSourceEntry entry) onInstallEntry;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final title = config.name?.trim();
    final host = Uri.tryParse(config.url)?.host ?? config.url;
    final entries = (index?.plugins.values.toList() ?? <PluginSourceEntry>[])
      ..sort((a, b) => (a.name ?? a.id).compareTo(b.name ?? b.id));
    final fetched = config.lastFetchedAt;
    final status = fetched == null
        ? '尚未刷新'
        : '上次刷新 ${formatPluginDateTime(fetched)}';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KesongSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      title == null || title.isEmpty ? host : title,
                      style: theme.textTheme.titleSmall,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      config.url,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      status,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (refreshing)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                )
              else
                IconButton(
                  key: ValueKey<String>('plugin-source-refresh-${config.url}'),
                  tooltip: '刷新插件源',
                  onPressed: onRefresh,
                  icon: Icon(Icons.refresh_rounded, color: colors.accentInk),
                ),
              if (!isDefaultOfficialPluginSource(config.url))
                IconButton(
                  key: ValueKey<String>('plugin-source-remove-${config.url}'),
                  tooltip: '移除插件源',
                  onPressed: onRemove,
                  icon: Icon(Icons.delete_outline_rounded, color: colors.muted),
                ),
            ],
          ),
          if (config.lastError != null &&
              config.lastError!.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: KesongSpace.xs),
            Container(
              padding: const EdgeInsets.all(KesongSpace.sm),
              decoration: BoxDecoration(
                color: colors.danger.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(KesongRadius.sm),
              ),
              child: Text(
                '刷新失败：${config.lastError}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.danger,
                  fontWeight: FontWeight.w600,
                  height: 1.4,
                ),
              ),
            ),
          ],
          const SizedBox(height: KesongSpace.sm),
          if (entries.isEmpty)
            Text(
              index == null ? '暂无索引内容，点右上角刷新试试。' : '这个插件源里暂时没有插件。',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            )
          else
            for (final entry in entries) ...<Widget>[
              _SourceEntryRow(
                entry: entry,
                installed: installedById[entry.id],
                busy: busyIds.contains(entry.id),
                onInstall: () => onInstallEntry(entry),
              ),
              if (entry != entries.last) const SizedBox(height: 6),
            ],
        ],
      ),
    );
  }
}

class _SourceEntryRow extends StatelessWidget {
  const _SourceEntryRow({
    required this.entry,
    required this.installed,
    required this.busy,
    required this.onInstall,
  });

  final PluginSourceEntry entry;
  final PluginEntryState? installed;
  final bool busy;
  final VoidCallback onInstall;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final installedVersion = installed?.record.version;
    final hasUpdate =
        installedVersion != null &&
        comparePluginVersions(entry.version, installedVersion) > 0;
    final upToDate =
        installedVersion != null && !hasUpdate ||
        installedVersion == entry.version;
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                entry.name ?? entry.id,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                [
                  'v${entry.version}',
                  entry.id,
                  if (entry.author != null) entry.author!,
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
        if (busy)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 12),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (hasUpdate)
          TextButton(
            key: ValueKey<String>('plugin-source-update-${entry.id}'),
            onPressed: onInstall,
            child: const Text('更新'),
          )
        else if (upToDate)
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: PluginTag(label: '已安装 v$installedVersion'),
          )
        else
          TextButton(
            key: ValueKey<String>('plugin-source-install-${entry.id}'),
            onPressed: onInstall,
            child: const Text('安装'),
          ),
      ],
    );
  }
}
