import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/app_info.dart';
import '../../core/widgets/kesong_buttons.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_icon_button.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_pill_chip.dart';
import '../player/widgets/player_sheets.dart';
import 'update_controller.dart';
import 'update_format.dart';
import 'update_manifest.dart';

/// 打开「软件更新」面板：进入后自动检查一次，展示最新版本说明与下载/安装进度。
Future<void> showUpdateSheet(BuildContext context) {
  return showKesongSheet<void>(
    context: context,
    builder: (_) => const UpdateSheet(),
  );
}

class UpdateSheet extends ConsumerStatefulWidget {
  const UpdateSheet({super.key});

  @override
  ConsumerState<UpdateSheet> createState() => _UpdateSheetState();
}

class _UpdateSheetState extends ConsumerState<UpdateSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureChecked());
  }

  Future<void> _ensureChecked() async {
    if (!mounted) return;
    final state = ref.read(updateControllerProvider);
    if (state.phase == UpdatePhase.checking ||
        state.phase == UpdatePhase.downloading) {
      return;
    }
    if (state.phase == UpdatePhase.downloaded && state.filePath != null) {
      return;
    }
    // 已经拿到可更新的清单与安装包信息时直接用当前状态展示（例如从更新条进入），
    // 不再重复请求清单；这样点「查看」更快，也不会因临时断网把已发现的更新盖成错误。
    if (state.phase == UpdatePhase.available &&
        state.manifest != null &&
        state.artifact != null) {
      return;
    }
    await ref.read(updateControllerProvider.notifier).check();
  }

  void _close() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(updateControllerProvider);
    final versionAsync = ref.watch(appVersionProvider);
    final current =
        state.current ??
        versionAsync.asData?.value ??
        const AppVersion(version: kAppVersion, build: kAppBuild);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);

    return Padding(
      key: const Key('update-sheet'),
      padding: const EdgeInsets.fromLTRB(
        KesongSpace.xl,
        KesongSpace.sm,
        KesongSpace.xl,
        KesongSpace.xl,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.accentSoft,
                    borderRadius: BorderRadius.circular(KesongRadius.md),
                  ),
                  child: Icon(
                    Icons.system_update_alt_rounded,
                    size: 21,
                    color: colors.accentInk,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('软件更新', style: theme.textTheme.titleLarge),
                      const SizedBox(height: 2),
                      Text(
                        '当前版本 v${current.version}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                KesongIconButton(
                  icon: Icons.close_rounded,
                  tooltip: '关闭',
                  filled: false,
                  size: 36,
                  iconSize: 18,
                  onTap: _close,
                ),
              ],
            ),
            const SizedBox(height: KesongSpace.lg),
            _buildBody(context, state, current),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    UpdateState state,
    AppVersion current,
  ) {
    switch (state.phase) {
      case UpdatePhase.idle:
      case UpdatePhase.checking:
        return const _CheckingView();
      case UpdatePhase.unconfigured:
        return _MessageView(
          icon: Icons.cloud_off_rounded,
          title: '更新服务还没配置',
          message: state.error ?? '等托管地址定下来，把更新清单地址填上就能用。',
          primaryLabel: '知道了',
          onPrimary: _close,
        );
      case UpdatePhase.upToDate:
        return _MessageView(
          icon: Icons.check_rounded,
          title: '已经是最新版本',
          message: '当前版本 v${current.version} 就是最新版，先轻松听会儿歌吧。',
          primaryLabel: '好的',
          onPrimary: _close,
        );
      case UpdatePhase.error:
        return _MessageView(
          icon: Icons.cloud_off_rounded,
          pose: KesongMascotPose.sad,
          title: '检查更新没成功',
          message: state.error ?? '请稍后再试一次。',
          primaryLabel: '重试',
          primaryIcon: Icons.refresh_rounded,
          onPrimary: () => ref.read(updateControllerProvider.notifier).check(),
          secondaryLabel: '关闭',
          onSecondary: _close,
        );
      case UpdatePhase.available:
        return _AvailableView(
          state: state,
          onClose: _close,
          onHistory: () => _openHistory(context, state.manifest!),
        );
      case UpdatePhase.downloading:
        return _DownloadingView(state: state);
      case UpdatePhase.downloaded:
        return _DownloadedView(state: state, onClose: _close);
    }
  }

  Future<void> _openHistory(BuildContext context, UpdateManifest manifest) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) {
        final colors = KesongColors.of(dialogContext);
        final theme = Theme.of(dialogContext);
        return AlertDialog(
          backgroundColor: colors.surfaceSolid,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(KesongRadius.xl),
          ),
          title: Text('更新历史', style: theme.textTheme.titleLarge),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: SizedBox(
              width: 320,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var i = 0; i < manifest.history.length; i++) ...[
                      if (i > 0) Divider(height: 22, color: colors.lineSoft),
                      Text(
                        'v${manifest.history[i].version}',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        manifest.history[i].notes.isEmpty
                            ? '体验优化与问题修复。'
                            : manifest.history[i].notes,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkSoft,
                          height: 1.55,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text('关闭', style: TextStyle(color: colors.accentInk)),
            ),
          ],
        );
      },
    );
  }
}

class _CheckingView extends StatelessWidget {
  const _CheckingView();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: KesongSpace.xxl),
      child: Column(
        children: <Widget>[
          SizedBox(
            width: 30,
            height: 30,
            child: CircularProgressIndicator(
              strokeWidth: 2.8,
              color: colors.accent,
              backgroundColor: colors.surfaceSoft,
            ),
          ),
          const SizedBox(height: KesongSpace.md),
          Text('正在检查更新…', style: theme.textTheme.titleSmall),
          const SizedBox(height: 4),
          Text(
            '看看有没有新版本',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }
}

class _MessageView extends StatelessWidget {
  const _MessageView({
    required this.icon,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.onPrimary,
    this.primaryIcon,
    this.pose,
    this.secondaryLabel,
    this.onSecondary,
  });

  final IconData icon;
  final String title;
  final String message;
  final String primaryLabel;
  final VoidCallback onPrimary;
  final IconData? primaryIcon;
  final KesongMascotPose? pose;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Column(
      children: <Widget>[
        const SizedBox(height: KesongSpace.sm),
        if (pose != null)
          KesongMascot(pose: pose!, size: 78)
        else
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              color: colors.accentSoft,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 30, color: colors.accentInk),
          ),
        const SizedBox(height: KesongSpace.md),
        Text(title, style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(
          message,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.inkSoft,
            height: 1.55,
          ),
        ),
        const SizedBox(height: KesongSpace.xl),
        KesongPrimaryButton(
          key: const Key('update-primary'),
          label: primaryLabel,
          icon: primaryIcon,
          onTap: onPrimary,
        ),
        if (secondaryLabel != null) ...<Widget>[
          const SizedBox(height: KesongSpace.xs),
          KesongGhostButton(
            label: secondaryLabel!,
            expand: true,
            onTap: onSecondary,
          ),
        ],
      ],
    );
  }
}

class _AvailableView extends ConsumerWidget {
  const _AvailableView({
    required this.state,
    required this.onClose,
    required this.onHistory,
  });

  final UpdateState state;
  final VoidCallback onClose;
  final VoidCallback onHistory;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manifest = state.manifest!;
    final artifact = state.artifact!;
    final platform = ref.watch(updatePlatformProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final notes = manifest.notes.isEmpty ? '这次主要是稳定性修复和体验优化。' : manifest.notes;
    final artifactLabel = platform == UpdatePlatform.ios ? 'IPA' : 'APK';
    final sizeText = formatUpdateBytes(artifact.size);
    final meta = StringBuffer('安装包 $artifactLabel · $sizeText');
    if (manifest.publishedAt != null) {
      meta.write(' · ${manifest.publishedAt}');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: colors.accentSoft,
                borderRadius: BorderRadius.circular(KesongRadius.pill),
              ),
              child: Text(
                '发现新版本',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.accentInk,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'v${manifest.version}',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            KesongMascot(pose: KesongMascotPose.heart, size: 54),
          ],
        ),
        const SizedBox(height: KesongSpace.sm),
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.md),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 180),
            child: SingleChildScrollView(
              child: Text(
                notes,
                key: const Key('update-notes'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.inkSoft,
                  height: 1.6,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Text(
          meta.toString(),
          style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
        ),
        if (manifest.history.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: KesongPillChip(
              label: '查看更新历史',
              icon: Icons.history_rounded,
              selected: false,
              dense: true,
              onTap: onHistory,
            ),
          ),
        ],
        const SizedBox(height: KesongSpace.md),
        if (state.error != null) ...<Widget>[
          _NoticeBox(message: state.error!, isError: true),
          const SizedBox(height: KesongSpace.sm),
        ],
        _NoticeBox(
          message: platform == UpdatePlatform.ios
              ? '下载完成后会弹出系统分享，选择 TrollStore 覆盖安装；不用卸载，数据会保留。'
              : '下载完成后会打开系统安装器覆盖安装；不用卸载，数据会保留。',
        ),
        const SizedBox(height: KesongSpace.lg),
        KesongPrimaryButton(
          key: const Key('update-primary'),
          label: state.error == null ? '下载并安装' : '重新下载',
          icon: Icons.download_rounded,
          onTap: () =>
              ref.read(updateControllerProvider.notifier).startUpdate(),
        ),
        const SizedBox(height: KesongSpace.xs),
        KesongGhostButton(label: '暂不更新', expand: true, onTap: onClose),
      ],
    );
  }
}

class _DownloadingView extends ConsumerWidget {
  const _DownloadingView({required this.state});

  final UpdateState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(updatePlatformProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final progress = state.progress;
    final percent = progress == null ? null : (progress * 100).floor();
    final version = state.manifest?.version;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Text(
          version == null ? '正在下载安装包' : '正在下载 v$version',
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: KesongSpace.md),
        ClipRRect(
          borderRadius: BorderRadius.circular(KesongRadius.pill),
          child: LinearProgressIndicator(
            key: const Key('update-progress'),
            value: progress,
            minHeight: 10,
            backgroundColor: colors.surfaceSoft,
            color: colors.accent,
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Row(
          children: <Widget>[
            Text(
              percent == null ? '下载中…' : '$percent%',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.accentInk,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            Text(
              '${formatUpdateBytes(state.received)} / ${formatUpdateBytes(state.total)}',
              style: theme.textTheme.labelSmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
        const SizedBox(height: KesongSpace.md),
        _NoticeBox(
          message: platform == UpdatePlatform.ios
              ? '下载完成后会弹出系统分享，选择 TrollStore 覆盖安装；数据会保留。'
              : '下载完成后会打开系统安装器覆盖安装；数据会保留。',
        ),
        const SizedBox(height: KesongSpace.lg),
        KesongGhostButton(
          key: const Key('update-cancel'),
          label: '取消下载',
          expand: true,
          onTap: () =>
              ref.read(updateControllerProvider.notifier).cancelDownload(),
        ),
      ],
    );
  }
}

class _DownloadedView extends ConsumerWidget {
  const _DownloadedView({required this.state, required this.onClose});

  final UpdateState state;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final platform = ref.watch(updatePlatformProvider);
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final version = state.manifest?.version;
    final size = state.total ?? state.received;
    final isIos = platform == UpdatePlatform.ios;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: colors.accentSoft,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.check_rounded,
                color: colors.accentInk,
                size: 24,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('安装包已准备好', style: theme.textTheme.titleMedium),
                  if (version != null)
                    Text(
                      'v$version · ${formatUpdateBytes(size)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: KesongSpace.md),
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.md),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.inventory_2_outlined,
                size: 20,
                color: colors.accentInk,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      state.fileName ?? '可颂安装包',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      state.artifact?.sha256 != null ? '已下载 · 已校验' : '已下载',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.muted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.md),
        _NoticeBox(
          message: isIos
              ? '在系统分享里选择 TrollStore，覆盖安装即可；不用卸载，数据会保留。'
              : '打开系统安装器后点「更新」即可覆盖安装；不用卸载，数据会保留。',
        ),
        if (state.installError != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _NoticeBox(message: state.installError!, isError: true),
        ],
        if (!isIos && state.needsInstallPermission) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          KesongGhostButton(
            key: const Key('update-permission'),
            label: '去开启安装权限',
            icon: Icons.settings_outlined,
            expand: true,
            onTap: state.installBusy
                ? null
                : () => ref
                      .read(updateControllerProvider.notifier)
                      .openInstallPermissionSettings(),
          ),
        ],
        const SizedBox(height: KesongSpace.lg),
        KesongPrimaryButton(
          key: const Key('update-primary'),
          label: state.installBusy
              ? '正在打开…'
              : isIos
              ? '分享到 TrollStore'
              : state.needsInstallPermission
              ? '重试安装'
              : '打开系统安装器',
          icon: isIos
              ? Icons.ios_share_rounded
              : Icons.system_update_alt_rounded,
          enabled: !state.installBusy,
          onTap: () =>
              ref.read(updateControllerProvider.notifier).startUpdate(),
        ),
        const SizedBox(height: KesongSpace.xs),
        KesongGhostButton(label: '完成', expand: true, onTap: onClose),
      ],
    );
  }
}

class _NoticeBox extends StatelessWidget {
  const _NoticeBox({required this.message, this.isError = false});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final fg = isError ? colors.danger : colors.inkSoft;
    return Container(
      padding: const EdgeInsets.all(KesongSpace.sm),
      decoration: BoxDecoration(
        color: isError
            ? colors.danger.withValues(alpha: 0.10)
            : colors.surfaceSoft,
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(
          color: isError
              ? colors.danger.withValues(alpha: 0.28)
              : colors.lineSoft,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              isError
                  ? Icons.error_outline_rounded
                  : Icons.info_outline_rounded,
              size: 16,
              color: isError ? colors.danger : colors.accentInk,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
