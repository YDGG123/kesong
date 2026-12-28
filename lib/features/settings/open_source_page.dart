import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/project_links.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../plugins/manager/plugin_manager.dart';

/// 「开源主页」二级页：展示 GitHub 与 Gitee 两个公开仓库入口。
class OpenSourcePage extends ConsumerWidget {
  const OpenSourcePage({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref, {
    required String name,
    required String url,
  }) async {
    final opened = await ref.read(pluginHostProvider).openUrl(url);
    if (!context.mounted || opened) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        persist: false,
        content: Text('没能打开 $name，可复制链接到浏览器访问'),
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () => Clipboard.setData(ClipboardData(text: url)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    if (kesongIsCompactLandscape(context)) {
      final platformCards = ListView(
        key: const ValueKey<String>('open-source-landscape-list'),
        padding: const EdgeInsets.only(bottom: 4),
        children: <Widget>[
          _PlatformCard(
            key: const ValueKey<String>('open-source-github'),
            asset: 'assets/branding/github.webp',
            name: 'GitHub',
            repo: 'YDGG123/kesong',
            description: '源码、Issue 与版本更新记录',
            onTap: () =>
                _open(context, ref, name: 'GitHub', url: kKesongGitHubUrl),
          ),
          const SizedBox(height: KesongSpace.sm),
          _PlatformCard(
            key: const ValueKey<String>('open-source-gitee'),
            asset: 'assets/branding/gitee.webp',
            name: 'Gitee',
            repo: 'DsgGyida/kesong',
            description: '国内访问更快，源码与安装包同步发布',
            onTap: () =>
                _open(context, ref, name: 'Gitee', url: kKesongGiteeUrl),
          ),
          const SizedBox(height: KesongSpace.sm),
          Text(
            '可颂音乐以 GPL-3.0 开源，欢迎来看源码、提建议。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.muted,
              height: 1.5,
              fontSize: 11,
            ),
          ),
        ],
      );
      return Scaffold(
        backgroundColor: colors.bg,
        body: KesongBackground(
          child: SafeArea(
            bottom: false,
            left: false,
            right: false,
            child: KesongLandscapeSecondaryScaffold(
              title: '开源主页',
              subtitle: '源码、更新记录与问题反馈',
              leftWidth: 232,
              left: SingleChildScrollView(
                child: KesongCard(
                  padding: const EdgeInsets.all(KesongSpace.md),
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors.isJelly
                        ? <Color>[colors.warmStart, colors.sageStart]
                        : <Color>[colors.warmStart, colors.warmEnd],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const KesongMascot(
                        pose: KesongMascotPose.heart,
                        size: 56,
                      ),
                      const SizedBox(height: KesongSpace.xs),
                      Text(
                        '可颂音乐',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Kesong Music',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: KesongSpace.sm),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceAt(0.55),
                          borderRadius: BorderRadius.circular(
                            KesongRadius.pill,
                          ),
                        ),
                        child: Text(
                          'GPL-3.0 开源协议',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.inkSoft,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: KesongSpace.sm),
                      Text(
                        '两个仓库同步发布源码与安装包，欢迎来提 Issue 或建议。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.inkSoft,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              child: platformCards,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  KesongGutter.page,
                  12,
                  KesongGutter.page,
                  0,
                ),
                child: const KesongPageHeader(
                  title: '开源主页',
                  subtitle: '源码、更新记录与问题反馈',
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.lg,
                    KesongGutter.page,
                    KesongSpace.xxl,
                  ),
                  children: <Widget>[
                    _PlatformCard(
                      key: const ValueKey<String>('open-source-github'),
                      asset: 'assets/branding/github.webp',
                      name: 'GitHub',
                      repo: 'YDGG123/kesong',
                      description: '源码、Issue 与版本更新记录',
                      onTap: () => _open(
                        context,
                        ref,
                        name: 'GitHub',
                        url: kKesongGitHubUrl,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.md),
                    _PlatformCard(
                      key: const ValueKey<String>('open-source-gitee'),
                      asset: 'assets/branding/gitee.webp',
                      name: 'Gitee',
                      repo: 'DsgGyida/kesong',
                      description: '国内访问更快，源码与安装包同步发布',
                      onTap: () => _open(
                        context,
                        ref,
                        name: 'Gitee',
                        url: kKesongGiteeUrl,
                      ),
                    ),
                    const SizedBox(height: KesongSpace.md),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KesongSpace.xs,
                      ),
                      child: Text(
                        '可颂音乐以 GPL-3.0 开源，欢迎来看源码、提建议。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.muted,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlatformCard extends StatelessWidget {
  const _PlatformCard({
    super.key,
    required this.asset,
    required this.name,
    required this.repo,
    required this.description,
    required this.onTap,
  });

  final String asset;
  final String name;
  final String repo;
  final String description;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.99,
      semanticLabel: '$name 开源仓库',
      child: KesongCard(
        padding: const EdgeInsets.all(KesongSpace.md),
        child: Row(
          children: <Widget>[
            Image.asset(
              asset,
              width: 46,
              height: 46,
              cacheWidth: 46,
              cacheHeight: 46,
              useLogicalCacheSize: true,
              fit: BoxFit.cover,
              semanticLabel: name,
            ),
            const SizedBox(width: KesongSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(name, style: theme.textTheme.titleSmall),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          repo,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.muted,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    description,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.muted,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: KesongSpace.xs),
            Icon(Icons.open_in_new_rounded, size: 18, color: colors.muted),
          ],
        ),
      ),
    );
  }
}
