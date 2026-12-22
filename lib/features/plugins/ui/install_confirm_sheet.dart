import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import '../models/plugin_record.dart';
import '../manager/plugin_manager.dart';
import '../manager/plugin_repository.dart';
import 'plugin_widgets.dart';

/// 弹出「安装确认」底部弹层；用户确认并安装成功后返回新记录，取消/关闭返回 null。
Future<InstalledPluginRecord?> showInstallConfirmSheet(
  BuildContext context, {
  required String filePath,
  required String fileName,
  required int fileSize,
  PluginOrigin origin = const PluginOrigin.file(),
  String? expectedPackageSha256,
}) {
  return showModalBottomSheet<InstalledPluginRecord>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => InstallConfirmSheet(
      filePath: filePath,
      fileName: fileName,
      fileSize: fileSize,
      origin: origin,
      expectedPackageSha256: expectedPackageSha256,
    ),
  );
}

/// 安装确认弹层（§10.4）。
class InstallConfirmSheet extends ConsumerStatefulWidget {
  const InstallConfirmSheet({
    super.key,
    required this.filePath,
    required this.fileName,
    required this.fileSize,
    this.origin = const PluginOrigin.file(),
    this.expectedPackageSha256,
  });

  final String filePath;
  final String fileName;
  final int fileSize;
  final PluginOrigin origin;
  final String? expectedPackageSha256;

  @override
  ConsumerState<InstallConfirmSheet> createState() =>
      _InstallConfirmSheetState();
}

class _InstallConfirmSheetState extends ConsumerState<InstallConfirmSheet> {
  StagedPlugin? _staged;
  bool _parsing = true;
  bool _installing = false;
  String? _stageErrorCode;
  String? _stageErrorMessage;
  String? _installError;
  bool _closing = false;
  bool _committed = false;
  late final PluginManagerNotifier _manager;
  final FocusNode _cancelFocus = FocusNode(debugLabel: 'plugin-install-cancel');

  @override
  void initState() {
    super.initState();
    _manager = ref.read(pluginManagerProvider.notifier);
    _stage();
  }

  @override
  void dispose() {
    _cancelFocus.dispose();
    // 未完成安装就离开（含手势下滑关闭）：把暂存目录清掉。
    if (!_committed && !_installing && _staged != null) {
      final staged = _staged!;
      _staged = null;
      _manager.discardStaged(staged);
    }
    super.dispose();
  }

  Future<void> _stage() async {
    setState(() {
      _parsing = true;
      _stageErrorCode = null;
      _stageErrorMessage = null;
      _installError = null;
    });
    try {
      final staged = await ref
          .read(pluginManagerProvider.notifier)
          .stageFromFile(
            widget.filePath,
            expectedPackageSha256: widget.expectedPackageSha256,
          );
      if (!mounted) {
        await _manager.discardStaged(staged);
        return;
      }
      setState(() {
        _staged = staged;
        _parsing = false;
      });
    } on PluginException catch (error) {
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _stageErrorCode = error.code;
        _stageErrorMessage = error.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _parsing = false;
        _stageErrorCode = 'unknown';
        _stageErrorMessage = '读取插件包失败：$error';
      });
    }
  }

  Future<void> _install() async {
    final staged = _staged;
    if (staged == null || _installing || _closing) return;
    setState(() {
      _installing = true;
      _installError = null;
    });
    try {
      final manager = _manager;
      final record = await manager.installStaged(staged, origin: widget.origin);
      _committed = true; // 已提交，不再需要清理
      await manager.enablePlugin(record.id);
      if (!mounted) return;
      final entry = ref.read(pluginManagerProvider).entry(record.id);
      setState(() {
        _installing = false;
        _closing = true;
      });
      Navigator.of(context).pop(entry?.record ?? record);
    } on PluginException catch (error) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _installError = '${error.message}（${error.code}）';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _installing = false;
        _installError = '安装失败：$error';
      });
    }
  }

  Future<void> _cancel() async {
    if (_installing || _closing) return;
    _closing = true;
    final staged = _staged;
    _staged = null;
    if (staged != null) {
      await _manager.discardStaged(staged);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);

    Widget body;
    if (_parsing) {
      body = _buildParsing(theme, colors);
    } else if (_stageErrorMessage != null) {
      body = _buildStageError(theme, colors);
    } else if (_staged == null) {
      body = _buildParsing(theme, colors);
    } else {
      body = _buildConfirm(theme, colors);
    }

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.88),
        child: Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(KesongRadius.xxl),
            ),
            border: Border.all(
              color: colors.isJelly ? colors.glassLine : colors.lineSoft,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 30,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.line,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      KesongGutter.page,
                      KesongSpace.xs,
                      KesongGutter.page,
                      KesongSpace.md,
                    ),
                    child: body,
                  ),
                ),
                _buildFooter(theme, colors),
              ],
            ),
          ),
        ),
      ),
    );
  }

  PluginApprovalChange? get _approvalChange {
    final staged = _staged;
    final old = staged?.replaces;
    if (staged == null || old == null) return null;
    return PluginApprovalChange.assess(
      approved: old.approved,
      next: staged.manifest,
      fromVersion: old.version,
    );
  }

  bool get _isSimpleUpdate {
    final change = _approvalChange;
    return change != null && !change.requiresFullConfirm;
  }

  Widget _buildHeader(ThemeData theme, KesongColors colors, String title) {
    final staged = _staged;
    final subtitle = staged == null
        ? '安装插件'
        : staged.isUpdate
        ? (_isSimpleUpdate ? '更新插件 · 权限无变化' : '更新插件 · 请确认新的权限')
        : '安装插件';
    return Padding(
      padding: const EdgeInsets.only(bottom: KesongSpace.md),
      child: Row(
        children: <Widget>[
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.accentSoft,
              borderRadius: BorderRadius.circular(KesongRadius.md),
            ),
            child: Icon(
              staged?.isUpdate == true
                  ? Icons.system_update_alt_rounded
                  : Icons.extension_rounded,
              size: 21,
              color: colors.accentInk,
            ),
          ),
          const SizedBox(width: KesongSpace.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildParsing(ThemeData theme, KesongColors colors) {
    return Semantics(
      label: '正在解析插件包',
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildHeader(theme, colors, '正在检查插件包…'),
          const SizedBox(height: KesongSpace.xs),
          const KesongSkeleton(height: 18, width: 180),
          const SizedBox(height: KesongSpace.sm),
          const KesongSkeleton(height: 14),
          const SizedBox(height: KesongSpace.xs),
          const KesongSkeleton(height: 14),
          const SizedBox(height: KesongSpace.xs),
          const KesongSkeleton(height: 14, width: 220),
          const SizedBox(height: KesongSpace.lg),
          Text(
            '正在校验清单、文件大小与内容摘要。',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildStageError(ThemeData theme, KesongColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(theme, colors, '无法安装这个插件包'),
        Container(
          padding: const EdgeInsets.all(KesongSpace.md),
          decoration: BoxDecoration(
            color: colors.danger.withValues(alpha: 0.09),
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.danger.withValues(alpha: 0.25)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.error_outline_rounded, size: 20, color: colors.danger),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      _stageErrorMessage!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '错误码：${_stageErrorCode ?? 'unknown'}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Text(
          '文件：${widget.fileName} · ${formatPluginBytes(widget.fileSize)}',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
        const SizedBox(height: KesongSpace.xs),
        const PluginGuideRow(
          icon: Icons.info_outline_rounded,
          text: '请确认选择的是完整的 .mplugin 或 .zip 插件包，且插件声明的版本与本机匹配。',
        ),
      ],
    );
  }

  Widget _buildConfirm(ThemeData theme, KesongColors colors) {
    final staged = _staged!;
    final manifest = staged.manifest;
    final author = manifest.author?.trim();
    final description = manifest.description?.trim();
    final opensEverything = manifest.hosts.any(pluginHostOpensEverything);
    final change = _approvalChange;
    final simpleUpdate = change != null && !change.requiresFullConfirm;

    if (simpleUpdate) {
      return _buildSimpleUpdate(
        theme,
        colors,
        staged,
        manifest,
        change,
        description,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(theme, colors, manifest.name),
        Wrap(
          spacing: KesongSpace.xs,
          runSpacing: KesongSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            PluginTag(label: 'v${manifest.version}', icon: Icons.sell_rounded),
            PluginTag(label: 'ID ${manifest.id}'),
            PluginTag(
              label: '来源：${widget.origin.label}',
              icon: widget.origin.type == 'file'
                  ? Icons.insert_drive_file_rounded
                  : Icons.link_rounded,
            ),
            PluginTag(
              label: pluginSignatureLabel(staged.signer),
              icon: pluginSignatureIcon(staged.signer),
            ),
            PluginTag(label: formatPluginBytes(staged.totalBytes)),
          ],
        ),
        const SizedBox(height: KesongSpace.sm),
        if (author != null && author.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '作者：$author',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ),
        if (description != null && description.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              description,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.ink,
                height: 1.45,
              ),
            ),
          ),
        if (staged.isUpdate)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '将替换已安装的 v${staged.replaces!.version}，插件数据会保留。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.accentInk,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        if (change != null) ...<Widget>[
          const SizedBox(height: KesongSpace.md),
          _buildApprovalChanges(theme, colors, change, manifest),
        ],
        const SizedBox(height: KesongSpace.md),
        _blockTitle(theme, colors, '提供的平台与能力'),
        for (final source in manifest.sources)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '${source.name}（${source.id}）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.ink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final capability in source.requires)
                      PluginTag(
                        label: pluginCapabilityLabel(capability),
                        icon: Icons.auto_awesome_rounded,
                      ),
                  ],
                ),
              ],
            ),
          ),
        const SizedBox(height: KesongSpace.sm),
        _blockTitle(theme, colors, '权限'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final permission in manifest.permissions)
              PluginTag(
                label: pluginPermissionLabel(permission),
                icon: Icons.key_rounded,
              ),
            if (manifest.permissions.isEmpty) const PluginTag(label: '无'),
          ],
        ),
        if (manifest.secrets.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _blockTitle(theme, colors, '安全存储槽位'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (final slot in manifest.secrets)
                PluginTag(label: slot, icon: Icons.lock_rounded),
            ],
          ),
        ],
        const SizedBox(height: KesongSpace.sm),
        _blockTitle(theme, colors, '可访问域名'),
        if (opensEverything)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(
              '可访问任意域名',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.danger,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: <Widget>[
            for (final host in manifest.hosts)
              PluginTag(
                label: host,
                icon: pluginHostOpensEverything(host)
                    ? Icons.warning_amber_rounded
                    : Icons.public_rounded,
                warning: pluginHostOpensEverything(host),
              ),
            if (manifest.hosts.isEmpty) const PluginTag(label: '无网络访问'),
          ],
        ),
        const SizedBox(height: KesongSpace.md),
        Container(
          padding: const EdgeInsets.all(KesongSpace.sm),
          decoration: BoxDecoration(
            color: colors.warmStart.withValues(
              alpha: colors.isJelly ? 0.20 : 0.6,
            ),
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.warning_amber_rounded, size: 18, color: colors.danger),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Text(
                  '插件是第三方代码，运行在你的设备上。只安装来自可信作者的插件。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.ink,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_installError != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Text(
            _installError!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.danger,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: KesongSpace.sm),
        Text(
          '文件：${widget.fileName} · 内容摘要 ${staged.digest.substring(0, 12)}…',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }

  Widget _buildSimpleUpdate(
    ThemeData theme,
    KesongColors colors,
    StagedPlugin staged,
    PluginManifest manifest,
    PluginApprovalChange change,
    String? description,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(theme, colors, '发现新版本'),
        Wrap(
          spacing: KesongSpace.xs,
          runSpacing: KesongSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            PluginTag(
              label: 'v${change.fromVersion} → v${change.toVersion}',
              icon: Icons.system_update_alt_rounded,
            ),
            PluginTag(label: manifest.name),
            PluginTag(
              label: '来源：${widget.origin.label}',
              icon: widget.origin.type == 'file'
                  ? Icons.insert_drive_file_rounded
                  : Icons.link_rounded,
            ),
            PluginTag(
              label: pluginSignatureLabel(staged.signer),
              icon: pluginSignatureIcon(staged.signer),
            ),
            PluginTag(label: formatPluginBytes(staged.totalBytes)),
          ],
        ),
        const SizedBox(height: KesongSpace.md),
        Container(
          padding: const EdgeInsets.all(KesongSpace.md),
          decoration: BoxDecoration(
            color: colors.accentSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.verified_rounded, size: 20, color: colors.accentInk),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      '新版本 ${manifest.version}，权限无变化',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: colors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '将替换已安装的 v${change.fromVersion}，插件数据与登录状态会保留。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.inkSoft,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (description != null && description.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Text(
            description,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.ink,
              height: 1.45,
            ),
          ),
        ],
        if (_installError != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Text(
            _installError!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.danger,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: KesongSpace.sm),
        Text(
          '文件：${widget.fileName} · 内容摘要 ${staged.digest.substring(0, 12)}…',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }

  Widget _buildApprovalChanges(
    ThemeData theme,
    KesongColors colors,
    PluginApprovalChange change,
    PluginManifest manifest,
  ) {
    final sourceNames = <String>[
      for (final source in manifest.sources)
        if (change.addedSourceIds.contains(source.id)) source.name,
    ];
    Widget row(String label, List<String> values, {bool warning = false}) {
      if (values.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 64,
              child: Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final value in values)
                    PluginTag(
                      label: value,
                      icon: Icons.add_rounded,
                      warning: warning,
                    ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(KesongSpace.sm),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.danger.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '权限变化（v${change.fromVersion} → v${change.toVersion}）',
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.danger,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.4,
            ),
          ),
          const SizedBox(height: KesongSpace.xs),
          row(
            '新增权限',
            change.addedPermissions
                .map(pluginPermissionLabel)
                .toList(growable: false),
          ),
          row(
            '新增域名',
            change.addedHosts,
            warning: change.addedHosts.any(pluginHostOpensEverything),
          ),
          row('新增槽位', change.addedSecrets),
          row('新增来源', sourceNames),
          row(
            '新增能力',
            change.addedRequires
                .map((item) => pluginCapabilityLabel(item.split(':').last))
                .toSet()
                .toList(growable: false),
          ),
        ],
      ),
    );
  }

  Widget _blockTitle(ThemeData theme, KesongColors colors, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: theme.textTheme.labelMedium?.copyWith(
          color: colors.muted,
          letterSpacing: 0.4,
        ),
      ),
    );
  }

  Widget _buildFooter(ThemeData theme, KesongColors colors) {
    final stageFailed = _stageErrorMessage != null && !_parsing;
    final canInstall =
        !_parsing && !_installing && !_closing && _staged != null;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        KesongGutter.page,
        KesongSpace.sm,
        KesongGutter.page,
        KesongSpace.sm,
      ),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: colors.lineSoft)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: FocusableActionDetector(
              focusNode: _cancelFocus,
              autofocus: true,
              enabled: !(_installing || _closing),
              actions: <Type, Action<Intent>>{
                ActivateIntent: CallbackAction<ActivateIntent>(
                  onInvoke: (_) {
                    _cancel();
                    return null;
                  },
                ),
              },
              child: KesongGhostButton(
                key: const ValueKey<String>('plugin-install-cancel'),
                label: stageFailed ? '关闭' : '取消',
                onTap: (_installing || _closing) ? null : _cancel,
              ),
            ),
          ),
          const SizedBox(width: KesongSpace.sm),
          Expanded(
            flex: 2,
            child: stageFailed
                ? KesongPrimaryButton(
                    label: '重试',
                    icon: Icons.refresh_rounded,
                    expand: true,
                    onTap: _parsing ? null : _stage,
                  )
                : KesongPrimaryButton(
                    key: const ValueKey<String>('plugin-install-confirm'),
                    label: _installing
                        ? (_staged?.isUpdate == true ? '更新中…' : '安装中…')
                        : (_staged?.isUpdate ?? false)
                        ? (_isSimpleUpdate ? '更新' : '更新并启用')
                        : '安装并启用',
                    icon: _installing ? null : Icons.download_rounded,
                    expand: true,
                    onTap: canInstall ? _install : null,
                  ),
          ),
        ],
      ),
    );
  }
}
