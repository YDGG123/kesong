import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/state/app_settings.dart';
import '../../../app/theme/tokens.dart';
import '../../../core/haptics.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_pill_chip.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../account/active_account.dart';
import '../../plugins/ui/plugin_login_sheet.dart';
import '../../player/models/quality_preference.dart';
import '../../player/models/track.dart';
import '../../player/widgets/player_sheets.dart';
import '../cache_controller.dart';
import '../data/cache_native.dart';
import '../download_queue_controller.dart';
import '../models/cache_models.dart';
import '../models/download_queue_models.dart';

@immutable
class DownloadBatchChoice {
  const DownloadBatchChoice({
    required this.tracks,
    required this.preference,
    required this.wifiOnly,
  });

  final List<Track> tracks;
  final AudioQualityPreference preference;
  final bool wifiOnly;
}

/// 歌单 /「我喜欢」的下载入口：先选音质、看体积估算和仅 Wi-Fi 选项，再加入下载队列。
Future<bool> showPlaylistDownloadFlow(
  BuildContext context,
  List<Track> tracks, {
  String? sourceName,
  String? platformSourceId,
  String? platformSourceLabel,
}) async {
  if (tracks.isEmpty) return false;
  final container = ProviderScope.containerOf(context, listen: false);
  final choice = await showKesongSheet<DownloadBatchChoice>(
    context: context,
    builder: (_) => DownloadBatchSheet(
      tracks: List<Track>.of(tracks),
      sourceName: sourceName,
      platformSourceId: platformSourceId,
      platformSourceLabel: platformSourceLabel,
    ),
  );
  if (choice == null || !context.mounted) return false;
  container
      .read(appSettingsProvider.notifier)
      .setDownloadWifiOnly(choice.wifiOnly);
  final result = await container
      .read(downloadQueueProvider.notifier)
      .enqueueTracks(choice.tracks, preference: choice.preference);
  if (!context.mounted) return result.totalAdded > 0;
  final messenger = ScaffoldMessenger.maybeOf(context);
  final String message;
  if (result.totalAdded > 0) {
    final extra = <String>[
      if (result.skippedDownloaded > 0) '跳过 ${result.skippedDownloaded} 首已下载',
      if (result.skippedQueued > 0) '${result.skippedQueued} 首已在队列',
    ];
    message =
        '已加入下载队列 ${result.totalAdded} 首'
        '${extra.isEmpty ? '' : '，${extra.join('，')}'}';
  } else if (result.skippedDownloaded > 0 && result.skippedQueued > 0) {
    message = '这些歌都已下载过了';
  } else if (result.skippedQueued > 0) {
    message = '这些歌已经在下载队列里了';
  } else if (result.skippedDownloaded > 0) {
    message = '这些歌都已下载过了';
  } else {
    message = '没有可加入队列的歌曲';
  }
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(message),
        action: result.totalAdded > 0
            ? SnackBarAction(
                label: '查看队列',
                onPressed: () {
                  if (context.mounted) context.push('/cache');
                },
              )
            : null,
      ),
    );
  return result.totalAdded > 0;
}

class DownloadBatchSheet extends ConsumerStatefulWidget {
  const DownloadBatchSheet({
    super.key,
    required this.tracks,
    this.sourceName,
    this.platformSourceId,
    this.platformSourceLabel,
  });

  final List<Track> tracks;
  final String? sourceName;

  /// 曲目所属平台来源（酷狗 / QQ / 网易云…）。公开歌单从搜索进入，
  final String? platformSourceId;

  /// 平台来源展示名，例如「网易云音乐」；缺省时按账号来源兜底。
  final String? platformSourceLabel;

  @override
  ConsumerState<DownloadBatchSheet> createState() => _DownloadBatchSheetState();
}

class _DownloadBatchSheetState extends ConsumerState<DownloadBatchSheet> {
  late AudioQualityPreference _preference;
  late bool _wifiOnly;
  CacheStorageInfo? _storage;
  bool _loadingStorage = true;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appSettingsProvider);
    _preference = settings.qualityPreference;
    _wifiOnly = settings.downloadWifiOnly;
    unawaited(_loadStorage());
  }

  Future<void> _loadStorage() async {
    CacheStorageInfo? info;
    try {
      info = await ref.read(cacheNativeProvider).storage();
    } catch (_) {
      info = null;
    }
    if (!mounted) return;
    setState(() {
      _storage = info;
      _loadingStorage = false;
    });
  }

  Future<void> _loginPlatform(AccountSourceOption option) async {
    final record = await showPluginLoginSheet(
      context,
      pluginId: option.pluginId,
      sourceId: option.sourceId,
      sourceName: option.name,
    );
    if (!mounted || record == null) return;
    // 账号状态由 pluginAccountManagerProvider 驱动，监听中的提示会自动消失。
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final cache = ref.watch(cacheControllerProvider);
    AccountSourceOption? platformSource;
    if (widget.platformSourceId != null) {
      for (final option in ref.watch(accountSourceOptionsProvider)) {
        if (option.sourceId == widget.platformSourceId) {
          platformSource = option;
          break;
        }
      }
    }
    final platformLabel = (widget.platformSourceLabel ?? '').trim().isNotEmpty
        ? widget.platformSourceLabel!.trim()
        : (platformSource?.accountLabel ?? widget.platformSourceId ?? '当前来源');
    final showSourceLoginHint =
        widget.platformSourceId != null && !(platformSource?.loggedIn ?? false);
    final canLoginPlatform = platformSource != null && platformSource.running;
    final queue = ref.watch(downloadQueueProvider);
    final queuedIds = <String>{
      for (final job in queue.jobs)
        if (job.status != DownloadJobStatus.failed) job.id,
    };
    final downloadedCount = widget.tracks
        .where((track) => cache.entries[track.id]?.downloaded == true)
        .length;
    final inQueueCount = widget.tracks
        .where(
          (track) =>
              cache.entries[track.id]?.downloaded != true &&
              queuedIds.contains(track.id),
        )
        .length;
    final pending = <Track>[
      for (final track in widget.tracks)
        if (cache.entries[track.id]?.downloaded != true &&
            !queuedIds.contains(track.id))
          track,
    ];
    final estimate = estimateDownloadBytes(pending, _preference);
    final freeBytes = _storage?.freeBytes ?? 0;
    final lowSpace = freeBytes > 0 && estimate > freeBytes;
    final summary = <String>[
      '共 ${widget.tracks.length} 首',
      if (downloadedCount > 0) '已下载 $downloadedCount 首',
      if (inQueueCount > 0) '队列中 $inQueueCount 首',
      '本次下载 ${pending.length} 首',
    ].join(' · ');

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: SingleChildScrollView(
        key: const Key('download-batch-sheet'),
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
                    Icons.download_for_offline_outlined,
                    color: colors.accentInk,
                    size: 23,
                  ),
                ),
                const SizedBox(width: KesongSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        widget.sourceName == null
                            ? '下载到本机'
                            : '下载《${widget.sourceName}》',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '下载后离线也能听，清缓存不会删除',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                KesongPressable(
                  key: const Key('download-batch-close'),
                  haptic: false,
                  scale: 0.9,
                  semanticLabel: '关闭下载',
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
              key: const Key('download-batch-summary'),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: colors.surfaceSoft,
                borderRadius: BorderRadius.circular(KesongRadius.lg),
                border: Border.all(color: colors.lineSoft),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    summary,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(
                        lowSpace
                            ? Icons.warning_amber_rounded
                            : Icons.sd_storage_outlined,
                        size: 16,
                        color: lowSpace ? colors.danger : colors.accentInk,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _spaceText(
                            estimate: estimate,
                            freeBytes: freeBytes,
                            lowSpace: lowSpace,
                          ),
                          key: const Key('download-batch-space'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: lowSpace ? colors.danger : colors.inkSoft,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (showSourceLoginHint) ...<Widget>[
              const SizedBox(height: KesongSpace.sm),
              _SourceLoginHint(
                key: const Key('download-batch-source-hint'),
                sourceLabel: platformLabel,
                canLogin: canLoginPlatform,
                onLogin: canLoginPlatform
                    ? () => _loginPlatform(platformSource!)
                    : null,
              ),
            ],
            const SizedBox(height: KesongSpace.lg),
            Text(
              '下载音质',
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
                      child: _BatchQualityOption(
                        key: Key(
                          'download-quality-${AudioQualityPreference.values[i].name}',
                        ),
                        preference: AudioQualityPreference.values[i],
                        estimateBytes: estimateDownloadBytes(
                          pending,
                          AudioQualityPreference.values[i],
                        ),
                        selected:
                            _preference == AudioQualityPreference.values[i],
                        onTap: () {
                          KesongHaptics.selection();
                          setState(() {
                            _preference = AudioQualityPreference.values[i];
                          });
                        },
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: KesongSpace.xs),
            Text(
              '${_preference.description}；已下载的歌曲会跳过，低档自动缓存会尝试升级。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.muted,
                height: 1.45,
              ),
            ),
            const SizedBox(height: KesongSpace.md),
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
              decoration: BoxDecoration(
                color: colors.surfaceSoft,
                borderRadius: BorderRadius.circular(KesongRadius.lg),
                border: Border.all(color: colors.lineSoft),
              ),
              child: Row(
                children: <Widget>[
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colors.accentSoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.wifi_rounded,
                      size: 19,
                      color: colors.accentInk,
                    ),
                  ),
                  const SizedBox(width: KesongSpace.sm),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '仅 Wi-Fi 下载',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '用移动网络时暂停队列，连上 Wi-Fi 后继续',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Switch.adaptive(
                    key: const Key('download-wifi-only-switch'),
                    value: _wifiOnly,
                    onChanged: (value) {
                      KesongHaptics.selection();
                      setState(() => _wifiOnly = value);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(height: KesongSpace.lg),
            KesongPrimaryButton(
              key: const Key('download-batch-confirm'),
              label: pending.isEmpty
                  ? '全部已下载'
                  : '下载 ${pending.length} 首 · 约 ${formatCacheBytes(estimate)}',
              icon: Icons.download_rounded,
              enabled: pending.isNotEmpty,
              onTap: pending.isEmpty
                  ? null
                  : () {
                      Navigator.of(context).pop(
                        DownloadBatchChoice(
                          tracks: List<Track>.unmodifiable(pending),
                          preference: _preference,
                          wifiOnly: _wifiOnly,
                        ),
                      );
                    },
            ),
            if (pending.isEmpty) ...<Widget>[
              const SizedBox(height: KesongSpace.xs),
              Center(
                child: Text(
                  '这张歌单里的歌都已下载或在队列里了',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _spaceText({
    required int estimate,
    required int freeBytes,
    required bool lowSpace,
  }) {
    final need = '预计占用约 ${formatCacheBytes(estimate)}';
    if (_loadingStorage) return '$need · 正在查看本机剩余空间…';
    if (freeBytes <= 0) return '$need · 暂时读不到本机剩余空间';
    final free = '本机剩余 ${formatCacheBytes(freeBytes)}';
    if (lowSpace) return '$need · $free，空间可能不够，建议先清理一些下载';
    return '$need · $free，空间充足';
  }
}

class _SourceLoginHint extends StatelessWidget {
  const _SourceLoginHint({
    super.key,
    required this.sourceLabel,
    required this.canLogin,
    required this.onLogin,
  });

  final String sourceLabel;
  final bool canLogin;
  final VoidCallback? onLogin;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: colors.accentSoft.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(KesongRadius.lg),
        border: Border.all(color: colors.accent.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: <Widget>[
          Icon(Icons.lock_outline_rounded, size: 18, color: colors.accentInk),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  canLogin ? '还没登录 $sourceLabel' : '$sourceLabel 暂不支持这里登录',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.accentInk,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  canLogin
                      ? '会员曲可能无法下载；建议先登录，或选 320K 走补源'
                      : '会员曲可能无法下载，可以选 320K 试试补源',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          if (canLogin && onLogin != null) ...<Widget>[
            const SizedBox(width: KesongSpace.xs),
            KesongPillChip(
              key: const Key('download-batch-source-login'),
              label: '去登录',
              selected: false,
              dense: true,
              onTap: onLogin!,
            ),
          ],
        ],
      ),
    );
  }
}

class _BatchQualityOption extends StatelessWidget {
  const _BatchQualityOption({
    super.key,
    required this.preference,
    required this.estimateBytes,
    required this.selected,
    required this.onTap,
  });

  final AudioQualityPreference preference;
  final int estimateBytes;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final fg = selected ? colors.accentInk : colors.inkSoft;
    return Semantics(
      button: true,
      selected: selected,
      label: '${preference.label}，约 ${formatCacheBytes(estimateBytes)}',
      child: KesongPressable(
        onTap: onTap,
        scale: 0.96,
        child: AnimatedContainer(
          duration: KesongMotion.normal,
          curve: KesongMotion.emphasized,
          padding: const EdgeInsets.symmetric(
            horizontal: KesongSpace.xs,
            vertical: 10,
          ),
          decoration: BoxDecoration(
            color: selected ? colors.accentSoft : colors.surface,
            borderRadius: BorderRadius.circular(KesongRadius.lg),
            border: Border.all(
              color: selected
                  ? colors.accent.withValues(alpha: 0.4)
                  : colors.line,
            ),
          ),
          child: Column(
            children: <Widget>[
              Text(
                preference.label,
                style: theme.textTheme.titleSmall?.copyWith(
                  color: fg,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                switch (preference) {
                  AudioQualityPreference.lossless => 'FLAC',
                  AudioQualityPreference.high => '320K',
                  AudioQualityPreference.standard => '128K',
                },
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '约 ${formatCacheBytes(estimateBytes)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.muted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
