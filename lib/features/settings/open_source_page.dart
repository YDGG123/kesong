import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/project_links.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_page_header.dart';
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
                      asset: 'assets/branding/github.png',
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
                      asset: 'assets/branding/gitee.png',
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
