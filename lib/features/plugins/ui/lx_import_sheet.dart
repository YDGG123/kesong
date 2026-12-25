import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../lx/lx_script_meta.dart';
import '../manager/plugin_manager.dart';
import '../manager/plugin_source_index.dart';
import '../manager/plugin_storage_fs.dart';
import '../models/plugin_error.dart';
import '../models/plugin_record.dart';
import 'plugin_widgets.dart';

/// 弹出「导入洛雪音源」底部弹层；导入成功返回新记录，取消返回 null。
Future<InstalledPluginRecord?> showLxImportSheet(BuildContext context) {
  return showModalBottomSheet<InstalledPluginRecord>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const LxImportSheet(),
  );
}

class LxImportSheet extends ConsumerStatefulWidget {
  const LxImportSheet({super.key});

  @override
  ConsumerState<LxImportSheet> createState() => _LxImportSheetState();
}

class _LxImportSheetState extends ConsumerState<LxImportSheet> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();

  bool _picking = false;
  bool _fetching = false;
  bool _probing = false;
  bool _importing = false;
  String? _error;
  String? _pendingCode;
  PluginOrigin _origin = const PluginOrigin.file();
  LxScriptProbeResult? _probe;

  bool get _busy => _picking || _fetching || _probing || _importing;

  @override
  void dispose() {
    _urlController.dispose();
    _codeController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _setError(String? message) {
    if (!mounted) return;
    setState(() => _error = message);
  }

  Future<void> _pickFile() async {
    if (_busy) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final picked = await ref.read(pluginHostProvider).pickLxScriptFile();
      if (picked == null || !mounted) return;
      final bytes = await ref.read(pluginFileReaderProvider)(picked.path);
      final code = utf8.decode(bytes, allowMalformed: true);
      final fallback = picked.name.replaceAll(
        RegExp(r'\.(js|txt|json)$', caseSensitive: false),
        '',
      );
      if (mounted) setState(() => _picking = false);
      await _probeCode(
        code,
        fallbackName: fallback,
        origin: const PluginOrigin.file(),
      );
    } on PluginHostUnavailable catch (error) {
      _setError(error.message);
    } catch (error) {
      _setError('读取脚本文件失败：$error');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _loadUrl() async {
    if (_busy) return;
    final raw = _urlController.text.trim();
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      _setError('请输入 https:// 开头的洛雪脚本链接');
      return;
    }
    setState(() {
      _fetching = true;
      _error = null;
    });
    try {
      final code = await ref
          .read(pluginArtifactDownloaderProvider)
          .fetchText(
            uri,
            timeout: const Duration(seconds: 15),
            maxBytes: 4 * 1024 * 1024,
            allowUri: (u) => u.scheme == 'https',
          );
      if (!mounted) return;
      setState(() => _fetching = false);
      await _probeCode(code, origin: PluginOrigin.url(raw));
    } catch (error) {
      _setError('下载脚本失败：$error');
    } finally {
      if (mounted) setState(() => _fetching = false);
    }
  }

  Future<void> _probePasted() async {
    if (_busy) return;
    final code = _codeController.text;
    if (code.trim().isEmpty) {
      _setError('请先粘贴洛雪脚本代码');
      return;
    }
    await _probeCode(code, origin: const PluginOrigin.file());
  }

  Future<void> _probeCode(
    String code, {
    String? fallbackName,
    required PluginOrigin origin,
  }) async {
    if (_busy) return;
    setState(() {
      _probing = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(pluginManagerProvider.notifier)
          .probeLxScript(code);
      if (!mounted) return;
      final suggested = result.suggestedName;
      _nameController.text = suggested ?? fallbackName?.trim() ?? '';
      setState(() {
        _probe = result;
        _pendingCode = code;
        _origin = origin;
      });
    } on PluginException catch (error) {
      _setError(error.message);
    } catch (error) {
      _setError('脚本检测失败：$error');
    } finally {
      if (mounted) setState(() => _probing = false);
    }
  }

  Future<void> _confirmImport() async {
    if (_busy) return;
    final code = _pendingCode;
    final probe = _probe;
    if (code == null || probe == null) return;
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      _setError('请填写脚本名称');
      return;
    }
    setState(() {
      _importing = true;
      _error = null;
    });
    try {
      final record = await ref
          .read(pluginManagerProvider.notifier)
          .importLxScript(
            code: code,
            name: name,
            probeResult: probe,
            origin: _origin,
          );
      if (!mounted) return;
      Navigator.of(context).pop(record);
    } on PluginException catch (error) {
      _setError(error.message);
    } catch (error) {
      _setError('导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.9),
        child: Container(
          decoration: BoxDecoration(
            color: colors.surfaceSolid,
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
                    child: _probe == null
                        ? _buildInput(theme, colors)
                        : _buildConfirm(theme, colors),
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

  Widget _buildHeader(
    ThemeData theme,
    KesongColors colors,
    String title,
    String subtitle,
  ) {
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
            alignment: Alignment.center,
            child: Icon(
              Icons.music_note_rounded,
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

  Widget _buildError(ThemeData theme, KesongColors colors) {
    final error = _error;
    if (error == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: KesongSpace.md),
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
            child: Text(
              error,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.ink),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInput(ThemeData theme, KesongColors colors) {
    final decoration = InputDecoration(
      isDense: true,
      filled: true,
      fillColor: colors.surfaceSoft,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.md),
        borderSide: BorderSide(color: colors.lineSoft),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.md),
        borderSide: BorderSide(color: colors.lineSoft),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(theme, colors, '导入洛雪音源', '兼容 LX Music（洛雪）格式的第三方 .js 音源脚本'),
        _buildError(theme, colors),
        const PluginGuideRow(
          icon: Icons.shield_outlined,
          text: '脚本由第三方作者编写，未经可颂验证。导入前会在无网络沙箱里检测，确认后才会启用。',
        ),
        const SizedBox(height: KesongSpace.md),
        OutlinedButton.icon(
          key: const ValueKey<String>('lx-import-pick-file'),
          onPressed: _busy ? null : _pickFile,
          icon: Icon(
            _picking ? Icons.hourglass_top_rounded : Icons.upload_file_rounded,
          ),
          label: Text(_picking ? '正在打开文件选择器…' : '选择 .js 脚本文件'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(KesongRadius.md),
            ),
          ),
        ),
        const SizedBox(height: KesongSpace.lg),
        Text(
          '或从 HTTPS 链接读取',
          style: theme.textTheme.labelMedium?.copyWith(color: colors.muted),
        ),
        const SizedBox(height: KesongSpace.xs),
        TextField(
          key: const ValueKey<String>('lx-import-url-field'),
          controller: _urlController,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          decoration: decoration.copyWith(
            hintText: 'https://example.com/source.js',
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        KesongGhostButton(
          key: const ValueKey<String>('lx-import-url-submit'),
          expand: true,
          label: _fetching ? '正在下载…' : '读取并检测',
          onTap: _busy ? null : _loadUrl,
        ),
        const SizedBox(height: KesongSpace.lg),
        Text(
          '或直接粘贴脚本代码',
          style: theme.textTheme.labelMedium?.copyWith(color: colors.muted),
        ),
        const SizedBox(height: KesongSpace.xs),
        TextField(
          key: const ValueKey<String>('lx-import-code-field'),
          controller: _codeController,
          maxLines: 5,
          minLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          style: theme.textTheme.bodySmall,
          decoration: decoration.copyWith(hintText: '把洛雪音源脚本的完整 JS 代码粘贴到这里'),
        ),
        const SizedBox(height: KesongSpace.xs),
        KesongGhostButton(
          key: const ValueKey<String>('lx-import-code-submit'),
          expand: true,
          label: _probing ? '正在沙箱检测…' : '检测脚本',
          onTap: _busy ? null : _probePasted,
        ),
        const SizedBox(height: KesongSpace.xs),
        Text(
          '只支持取流（musicUrl）能力，暂不支持加密流（ekey）与搜索、歌单、歌词。',
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }

  Widget _buildConfirm(ThemeData theme, KesongColors colors) {
    final probe = _probe!;
    final meta = probe.meta;
    final unsupportedPlatforms = <String>[
      for (final name in probe.allPlatformNames)
        if (!probe.platforms.any((p) => p.displayName == name)) name,
    ];
    final decoration = InputDecoration(
      isDense: true,
      filled: true,
      fillColor: colors.surfaceSoft,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.md),
        borderSide: BorderSide(color: colors.lineSoft),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.md),
        borderSide: BorderSide(color: colors.lineSoft),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _buildHeader(theme, colors, '确认导入洛雪音源', '检查通过后才会安装并启用'),
        _buildError(theme, colors),
        Text(
          '脚本名称',
          style: theme.textTheme.labelMedium?.copyWith(color: colors.muted),
        ),
        const SizedBox(height: KesongSpace.xs),
        TextField(
          key: const ValueKey<String>('lx-import-name-field'),
          controller: _nameController,
          maxLength: 64,
          onChanged: (_) => setState(() {}),
          decoration: decoration.copyWith(
            counterText: '',
            hintText: '给这个音源脚本起个名字',
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Wrap(
          spacing: KesongSpace.xs,
          runSpacing: KesongSpace.xs,
          children: <Widget>[
            const PluginTag(label: '洛雪兼容'),
            const PluginTag(label: '未验证第三方脚本'),
            if (meta.version != null) PluginTag(label: 'v${meta.version}'),
          ],
        ),
        if (meta.author != null || meta.description != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          if (meta.author != null)
            Text(
              '作者：${meta.author}',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          if (meta.description != null) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              meta.description!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.inkSoft),
            ),
          ],
        ],
        const SizedBox(height: KesongSpace.md),
        Text(
          '可用平台与音质',
          style: theme.textTheme.labelMedium?.copyWith(color: colors.muted),
        ),
        const SizedBox(height: KesongSpace.xs),
        for (final platform in probe.platforms) ...<Widget>[
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: Text(
              '${platform.displayName} · ${platform.qualities.join(' / ')}',
              style: theme.textTheme.bodySmall?.copyWith(color: colors.ink),
            ),
          ),
        ],
        if (unsupportedPlatforms.isNotEmpty) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            '脚本还声明了 ${unsupportedPlatforms.join('、')}，可颂暂不支持这些平台，会自动忽略。',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
        ],
        const SizedBox(height: KesongSpace.md),
        const PluginGuideRow(
          icon: Icons.wifi_protected_setup_rounded,
          text: '兼容网络权限：默认允许脚本请求 HTTP 与 HTTPS，只允许公网地址，不会携带可颂的登录凭证。可在插件详情页关闭 HTTP。',
        ),
        const SizedBox(height: KesongSpace.xs),
        const PluginGuideRow(
          icon: Icons.warning_amber_rounded,
          text: '第三方脚本可能失效、变慢或返回非预期内容；只导入你信任的脚本。',
        ),
      ],
    );
  }

  Widget _buildFooter(ThemeData theme, KesongColors colors) {
    final confirm = _probe != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        KesongGutter.page,
        KesongSpace.xs,
        KesongGutter.page,
        KesongSpace.md,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 窄屏（如 320 宽）两份按钮等分后空间不足，隐藏主按钮图标避免横向溢出。
          final narrow = constraints.maxWidth < 320;
          return Row(
            children: <Widget>[
              Expanded(
                child: KesongGhostButton(
                  key: const ValueKey<String>('lx-import-cancel'),
                  expand: true,
                  label: confirm ? '返回' : '取消',
                  onTap: _busy
                      ? null
                      : () {
                          if (confirm) {
                            setState(() {
                              _probe = null;
                              _pendingCode = null;
                              _error = null;
                            });
                          } else {
                            Navigator.of(context).pop();
                          }
                        },
                ),
              ),
              if (confirm) ...<Widget>[
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: KesongPrimaryButton(
                    key: const ValueKey<String>('lx-import-confirm'),
                    label: _importing ? '正在导入…' : '导入并启用',
                    icon: narrow ? null : Icons.music_note_rounded,
                    enabled: !_busy && _nameController.text.trim().isNotEmpty,
                    onTap: _busy ? null : _confirmImport,
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
