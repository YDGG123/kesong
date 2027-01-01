import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/state/app_settings.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../player/data/kesong_http.dart';
import '../../player/data/source_models.dart';
import '../../player/models/quality_preference.dart';
import '../../player/models/track.dart';
import '../../player/player_controller.dart';
import '../../player/widgets/player_sheets.dart';
import '../cache_controller.dart';
import '../data/audio_export.dart';
import '../data/cache_native.dart';
import '../models/cache_models.dart';

/// 导出歌曲的完整流程：确认音质与预计来源 → 逐首准备缓存 → 交给原生导出。
Future<void> showAudioExportFlow(
  BuildContext context,
  List<Track> tracks, {
  AudioQualityPreference? initialPreference,
}) async {
  if (tracks.isEmpty) return;
  final container = ProviderScope.containerOf(context, listen: false);
  final prepared = await showKesongSheet<PreparedAudioExport>(
    context: context,
    builder: (_) => _AudioExportSheet(
      tracks: List<Track>.of(tracks),
      initialPreference: initialPreference,
    ),
  );
  if (prepared == null || !context.mounted) return;
  await _dispatchExport(context, container, prepared);
}

Future<void> _dispatchExport(
  BuildContext context,
  ProviderContainer container,
  PreparedAudioExport prepared,
) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final receipt = await container
        .read(audioExportServiceProvider)
        .exportFiles(prepared.files);
    if (!context.mounted) return;
    final target = defaultTargetPlatform == TargetPlatform.iOS
        ? '已打开系统分享，可存储到「文件」'
        : '已保存到「${receipt.directory ?? '音乐/可颂音乐'}」';
    final buffer = StringBuffer();
    if (prepared.totalTracks == 1 && prepared.firstTitle != null) {
      buffer.write('已导出《${prepared.firstTitle}》，$target');
    } else {
      buffer.write('已导出 ${receipt.count} 首，$target');
    }
    if (prepared.notes.isNotEmpty) {
      if (prepared.totalTracks == 1) {
        buffer.write(' · ${prepared.notes.first}');
      } else {
        buffer.write(' · ${prepared.notes.length} 首未达到所选音质');
      }
    }
    if (prepared.failures.isNotEmpty) {
      buffer.write(' · ${prepared.failures.length} 首失败');
    }
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(buffer.toString())));
  } catch (error) {
    if (!context.mounted) return;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          persist: false,
          content: Text('导出失败：${_exportErrorText(error)}'),
          action: SnackBarAction(
            label: '重试',
            onPressed: () {
              if (context.mounted) {
                unawaited(_dispatchExport(context, container, prepared));
              }
            },
          ),
        ),
      );
  }
}

String _exportErrorText(Object error) {
  if (error is AudioExportException) return error.message;
  if (error is CacheNativeException) return error.message;
  if (error is SourceException) return error.message;
  if (error is KesongHttpException) return error.message;
  return '请稍后再试';
}

@immutable
class PreparedAudioExport {
  const PreparedAudioExport({
    required this.files,
    required this.totalTracks,
    required this.firstTitle,
    required this.notes,
    required this.failures,
  });

  final List<AudioExportFile> files;
  final int totalTracks;
  final String? firstTitle;
  final List<String> notes;
  final List<String> failures;
}

class _AudioExportSheet extends ConsumerStatefulWidget {
  const _AudioExportSheet({required this.tracks, this.initialPreference});

  final List<Track> tracks;
  final AudioQualityPreference? initialPreference;

  @override
  ConsumerState<_AudioExportSheet> createState() => _AudioExportSheetState();
}

class _AudioExportSheetState extends ConsumerState<_AudioExportSheet> {
  late AudioQualityPreference _preference;
  bool _busy = false;
  int _done = 0;
  int _total = 0;
  String? _currentTitle;
  String? _error;

  @override
  void initState() {
    super.initState();
    _preference =
        widget.initialPreference ??
        ref.read(appSettingsProvider).qualityPreference;
    _total = widget.tracks.length;
  }

  Future<void> _start() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _done = 0;
      _total = widget.tracks.length;
      _currentTitle = null;
      _error = null;
    });
    final controller = ref.read(playerControllerProvider.notifier);
    final entries = <CacheEntry>[];
    final notes = <String>[];
    final failures = <String>[];
    for (var i = 0; i < widget.tracks.length; i++) {
      if (!mounted) return;
      final track = widget.tracks[i];
      setState(() {
        _done = i;
        _currentTitle = track.title;
      });
      try {
        final result = await controller.prepareExportEntry(
          track,
          preference: _preference,
        );
        entries.add(result.entry);
        if (result.note != null) notes.add(result.note!);
      } catch (error) {
        failures.add('《${track.title}》${_exportErrorText(error)}');
      }
    }
    if (!mounted) return;
    if (entries.isEmpty) {
      setState(() {
        _busy = false;
        _done = widget.tracks.length;
        _currentTitle = null;
        _error = widget.tracks.length == 1
            ? failures.first
            : '这 ${widget.tracks.length} 首都没准备好：${failures.first}';
      });
      return;
    }
    final files = buildAudioExportFiles(entries);
    if (files.isEmpty) {
      setState(() {
        _busy = false;
        _currentTitle = null;
        _error = '没有可导出的歌曲文件';
      });
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop(
      PreparedAudioExport(
        files: List<AudioExportFile>.unmodifiable(files),
        totalTracks: widget.tracks.length,
        firstTitle: widget.tracks.first.title,
        notes: List<String>.unmodifiable(notes),
        failures: List<String>.unmodifiable(failures),
      ),
    );
  }

  String _summaryText(CacheState cache) {
    final tracks = widget.tracks;
    final entries = [for (final track in tracks) cache.entries[track.id]];
    if (tracks.length == 1) {
      final entry = entries.first;
      if (entry == null || entry.file.isEmpty || entry.size <= 0) {
        return '尚未缓存，导出前会按所选音质下载一次';
      }
      if (entry.meetsPreference(_preference)) {
        return '已有${entry.qualityLabel}缓存 · ${formatCacheBytes(entry.size)}，可直接导出';
      }
      return '当前缓存${entry.qualityLabel}，低于所选音质，导出前会重新获取';
    }
    var ready = 0;
    var redo = 0;
    var missing = 0;
    for (final entry in entries) {
      if (entry == null || entry.file.isEmpty || entry.size <= 0) {
        missing += 1;
      } else if (entry.meetsPreference(_preference)) {
        ready += 1;
      } else {
        redo += 1;
      }
    }
    final parts = <String>['共 ${tracks.length} 首'];
    if (ready > 0) parts.add('$ready 首可直接导出');
    if (redo > 0) parts.add('$redo 首会重新获取');
    if (missing > 0) parts.add('$missing 首需下载');
    return parts.join(' · ');
  }

  String _tracksPreview() {
    final tracks = widget.tracks;
    if (tracks.length == 1) {
      return '${tracks.first.title} · ${tracks.first.artist}';
    }
    if (tracks.length == 2) {
      return '《${tracks[0].title}》《${tracks[1].title}》';
    }
    return '《${tracks[0].title}》《${tracks[1].title}》等 ${tracks.length} 首';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final cache = ref.watch(cacheControllerProvider);
    final progressValue = _total > 0
        ? (_done / _total).clamp(0.0, 1.0).toDouble()
        : null;
    final step = math.min(_done + 1, math.max(_total, 1));

    return PopScope(
      canPop: !_busy,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        child: SingleChildScrollView(
          key: const Key('audio-export-sheet'),
          padding: const EdgeInsets.fromLTRB(
            KesongSpace.xl,
            KesongSpace.sm,
            KesongSpace.xl,
            KesongSpace.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Center(
                child: Container(
                  width: 38,
                  height: 4.5,
                  decoration: BoxDecoration(
                    color: colors.line,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                  ),
                ),
              ),
              const SizedBox(height: KesongSpace.md),
              Row(
                children: <Widget>[
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(
                      Icons.file_upload_outlined,
                      color: colors.accentInk,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          widget.tracks.length == 1
                              ? '导出歌曲'
                              : '导出 ${widget.tracks.length} 首歌曲',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '导出原始音频，不转码、不压缩',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (!_busy)
                    KesongPressable(
                      key: const Key('audio-export-close'),
                      haptic: false,
                      scale: 0.9,
                      semanticLabel: '关闭导出',
                      onTap: () => Navigator.of(context).pop(),
                      child: SizedBox(
                        width: KesongTouch.minTarget,
                        height: KesongTouch.minTarget,
                        child: Icon(Icons.close_rounded, color: colors.muted),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: KesongSpace.lg),
              Container(
                key: const Key('audio-export-summary'),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.surfaceSoft,
                  borderRadius: BorderRadius.circular(KesongRadius.lg),
                  border: Border.all(color: colors.lineSoft),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: colors.accentSoft,
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        Icons.download_done_rounded,
                        size: 20,
                        color: colors.accentInk,
                      ),
                    ),
                    const SizedBox(width: KesongSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            _tracksPreview(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _summaryText(cache),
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
              const SizedBox(height: KesongSpace.lg),
              Text(
                '导出音质',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: KesongSpace.xs),
              Row(
                children: <Widget>[
                  for (var i = 0; i < AudioQualityPreference.values.length; i++)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: i == AudioQualityPreference.values.length - 1
                              ? 0
                              : KesongSpace.xs,
                        ),
                        child: _QualityChip(
                          preference: AudioQualityPreference.values[i],
                          selected:
                              _preference == AudioQualityPreference.values[i],
                          onTap: _busy
                              ? null
                              : () {
                                  setState(() {
                                    _preference =
                                        AudioQualityPreference.values[i];
                                  });
                                },
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: KesongSpace.xs),
              Text(
                '${_preference.description}；优先所选音质，音源没有时才降级并给出提示。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  height: 1.45,
                ),
              ),
              if (_busy) ...<Widget>[
                const SizedBox(height: KesongSpace.md),
                ClipRRect(
                  borderRadius: BorderRadius.circular(KesongRadius.pill),
                  child: LinearProgressIndicator(
                    key: const Key('audio-export-progress'),
                    value: progressValue,
                    minHeight: 6,
                    backgroundColor: colors.surfaceSoft,
                    valueColor: AlwaysStoppedAnimation<Color>(colors.accentInk),
                  ),
                ),
                const SizedBox(height: KesongSpace.xs),
                Text(
                  '正在准备 $step/$_total${_currentTitle == null ? '' : ' · $_currentTitle'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ],
              if (_error != null) ...<Widget>[
                const SizedBox(height: KesongSpace.md),
                Container(
                  key: const Key('audio-export-error'),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: colors.danger.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(KesongRadius.md),
                  ),
                  child: Row(
                    children: <Widget>[
                      Icon(
                        Icons.error_outline_rounded,
                        size: 18,
                        color: colors.danger,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.danger,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: KesongSpace.lg),
              KesongPressable(
                key: const Key('audio-export-confirm'),
                onTap: _busy ? null : _start,
                child: AnimatedContainer(
                  duration: KesongMotion.normal,
                  height: 50,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: _busy
                        ? colors.muted.withValues(alpha: 0.35)
                        : colors.accentInk,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                    boxShadow: _busy
                        ? null
                        : <BoxShadow>[
                            BoxShadow(
                              color: colors.accentInk.withValues(alpha: 0.22),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                  ),
                  child: Text(
                    _busy
                        ? '正在准备…'
                        : _error != null
                        ? (widget.tracks.length == 1 ? '重试导出' : '重试')
                        : widget.tracks.length == 1
                        ? '导出歌曲'
                        : '导出 ${widget.tracks.length} 首',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.onAccent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: KesongSpace.xs),
              Center(
                child: Text(
                  defaultTargetPlatform == TargetPlatform.iOS
                      ? '完成后会打开系统分享，可存储到「文件」'
                      : '完成后会保存到「音乐/可颂音乐」',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QualityChip extends StatelessWidget {
  const _QualityChip({
    required this.preference,
    required this.selected,
    required this.onTap,
  });

  final AudioQualityPreference preference;
  final bool selected;
  final VoidCallback? onTap;

  String get _shortLabel => switch (preference) {
    AudioQualityPreference.lossless => '无损优先',
    AudioQualityPreference.high => '高品优先',
    AudioQualityPreference.standard => '标准省流',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: '导出音质：$_shortLabel',
      child: KesongPressable(
        key: Key('audio-export-quality-${preference.name}'),
        onTap: onTap,
        haptic: false,
        scale: 0.96,
        child: AnimatedContainer(
          duration: KesongMotion.fast,
          height: KesongTouch.minTarget,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.pill),
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.55)
                  : colors.lineSoft,
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Text(
            _shortLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              color: selected ? colors.accentInk : colors.inkSoft,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
