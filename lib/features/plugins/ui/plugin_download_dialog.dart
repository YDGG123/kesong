import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/artifacts/artifact_downloader.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_card.dart';
import 'plugin_widgets.dart';

class PluginDownloadOutcome<T> {
  const PluginDownloadOutcome._({
    this.result,
    this.error,
    this.cancelled = false,
  });

  const PluginDownloadOutcome.success(T result) : this._(result: result);
  const PluginDownloadOutcome.cancelled() : this._(cancelled: true);
  const PluginDownloadOutcome.failure(String error) : this._(error: error);

  final T? result;
  final String? error;
  final bool cancelled;
}

/// 带进度与取消的下载弹层；取消会触发 `isCancelled`，下载器负责清理临时文件。
Future<PluginDownloadOutcome<T>> showPluginDownloadDialog<T>(
  BuildContext context, {
  required String title,
  String? subtitle,
  required Future<T> Function(
    ArtifactProgressCallback onProgress,
    bool Function() isCancelled,
  )
  task,
}) {
  return showDialog<PluginDownloadOutcome<T>>(
    context: context,
    barrierDismissible: false,
    builder: (_) =>
        _PluginDownloadDialog<T>(title: title, subtitle: subtitle, task: task),
  ).then((outcome) => outcome ?? PluginDownloadOutcome<T>._(cancelled: true));
}

class _PluginDownloadDialog<T> extends ConsumerStatefulWidget {
  const _PluginDownloadDialog({
    required this.title,
    required this.subtitle,
    required this.task,
  });

  final String title;
  final String? subtitle;
  final Future<T> Function(
    ArtifactProgressCallback onProgress,
    bool Function() isCancelled,
  )
  task;

  @override
  ConsumerState<_PluginDownloadDialog<T>> createState() =>
      _PluginDownloadDialogState<T>();
}

class _PluginDownloadDialogState<T>
    extends ConsumerState<_PluginDownloadDialog<T>> {
  int _received = 0;
  int? _total;
  bool _cancelled = false;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  Future<void> _start() async {
    try {
      final result = await widget.task((received, total) {
        if (!mounted) return;
        setState(() {
          _received = received;
          _total = total;
        });
      }, () => _cancelled);
      _finish(PluginDownloadOutcome<T>.success(result));
    } on ArtifactCancelled {
      _finish(PluginDownloadOutcome<T>._(cancelled: true));
    } catch (error) {
      _finish(PluginDownloadOutcome<T>.failure(pluginErrorText(error)));
    }
  }

  void _finish(PluginDownloadOutcome<T> outcome) {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).pop(outcome);
  }

  String _progressText(KesongColors colors) {
    final total = _total;
    if (total != null && total > 0) {
      final percent = ((_received / total) * 100).clamp(0, 100).round();
      return '${formatPluginBytes(_received)} / ${formatPluginBytes(total)} · $percent%';
    }
    return '已下载 ${formatPluginBytes(_received)}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final total = _total;
    final progress = total != null && total > 0
        ? (_received / total).clamp(0.0, 1.0)
        : null;
    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: KesongGutter.page),
        child: KesongCard(
          color: colors.surfaceSolid,
          gradient: colors.isJelly
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: <Color>[
                    Color.alphaBlend(colors.glassShine, colors.surfaceSolid),
                    colors.surfaceSolid,
                    colors.surfaceSolid,
                  ],
                  stops: const <double>[0.0, 0.46, 1.0],
                )
              : null,
          padding: const EdgeInsets.all(KesongSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(KesongRadius.md),
                    ),
                    child: Icon(
                      Icons.cloud_download_rounded,
                      size: 21,
                      color: colors.accentInk,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(widget.title, style: theme.textTheme.titleMedium),
                        if (widget.subtitle != null &&
                            widget.subtitle!.trim().isNotEmpty) ...<Widget>[
                          const SizedBox(height: 2),
                          Text(
                            widget.subtitle!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: KesongSpace.lg),
              ClipRRect(
                borderRadius: BorderRadius.circular(KesongRadius.pill),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  backgroundColor: colors.surfaceSoft,
                  color: colors.accentInk,
                ),
              ),
              const SizedBox(height: KesongSpace.sm),
              Text(
                _cancelled ? '正在取消…' : _progressText(colors),
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
              const SizedBox(height: KesongSpace.lg),
              KesongGhostButton(
                key: const ValueKey<String>('plugin-download-cancel'),
                label: _cancelled ? '正在取消…' : '取消下载',
                onTap: _cancelled
                    ? null
                    : () => setState(() => _cancelled = true),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
