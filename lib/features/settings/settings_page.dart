import 'dart:ui' show ImageFilter;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/state/app_settings.dart';
import '../../app/theme/tokens.dart';
import '../../core/app_info.dart';
import '../../core/contact_links.dart';
import '../../core/haptics.dart';
import '../../core/project_links.dart';
import '../../core/widgets/kesong_mascot.dart';
import '../../core/widgets/kesong_background.dart';
import '../../core/widgets/kesong_card.dart';
import '../../core/widgets/kesong_landscape_secondary.dart';
import '../../core/widgets/kesong_page_header.dart';
import '../../core/widgets/kesong_responsive.dart';
import '../../core/widgets/kesong_pressable.dart';
import '../announcement/announcement_controller.dart';
import '../announcement/announcement_sheet.dart';
import '../audio_effects/audio_effects_controller.dart';
import '../plugins/manager/plugin_manager.dart';
import '../player/models/quality_preference.dart';
import '../update/update_config.dart';
import '../update/update_controller.dart';
import '../update/update_sheet.dart';

enum _SettingsCategory { plugins, appearance, playback, experience, about }

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  _SettingsCategory _category = _SettingsCategory.plugins;

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final versionAsync = ref.watch(appVersionProvider);
    final version =
        versionAsync.asData?.value ??
        const AppVersion(version: kAppVersion, build: kAppBuild);
    final updateNoticeVersion = ref.watch(
      updateControllerProvider.select((state) => state.noticeVersion),
    );
    final announcementUnreadCount = ref.watch(
      announcementControllerProvider.select((state) => state.unreadCount),
    );
    final pluginState = ref.watch(pluginManagerProvider);
    final pluginSubtitle = pluginState.runningCount > 0
        ? '已启用 ${pluginState.runningCount} 个'
        : pluginState.entries.isEmpty
        ? '未安装插件'
        : '已安装 ${pluginState.entries.length} 个，均未启用';
    final audioEffects = ref.watch(audioEffectsControllerProvider);
    final audioEffectsDetail =
        '${audioEffects.activePreset?.name ?? audioEffects.activePluginPreset?.name ?? '原声'} · ${audioEffects.enabled ? '已开启' : '已关闭'}';
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);

    if (kesongIsCompactLandscape(context)) {
      return _buildLandscape(
        context,
        ref,
        settings: settings,
        notifier: notifier,
        colors: colors,
        theme: theme,
        version: version,
        updateNoticeVersion: updateNoticeVersion,
        announcementUnreadCount: announcementUnreadCount,
        pluginSubtitle: pluginSubtitle,
        audioEffectsDetail: audioEffectsDetail,
        audioEffectsEnabled: audioEffects.enabled,
      );
    }

    return Scaffold(
      backgroundColor: colors.bg,
      body: KesongBackground(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              const _SettingsHeader(),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    KesongSpace.lg,
                    KesongGutter.page,
                    KesongSpace.xxl,
                  ),
                  children: <Widget>[
                    const _SectionLabel('插件与扩展'),
                    KesongCard(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: _SettingRow(
                        key: const ValueKey<String>('settings-plugins-row'),
                        icon: Icons.extension_rounded,
                        title: '插件',
                        subtitle: pluginSubtitle,
                        onTap: () => context.push('/plugins'),
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xl),
                    const _SectionLabel('外观'),
                    KesongCard(
                      padding: const EdgeInsets.all(KesongSpace.md),
                      child: Column(
                        children: <Widget>[
                          _ThemeStylePicker(
                            value: settings.themeStyle,
                            onChanged: (style) {
                              KesongHaptics.selection();
                              notifier.setThemeStyle(style);
                            },
                          ),
                          const SizedBox(height: KesongSpace.md),
                          Divider(height: 1, color: colors.lineSoft),
                          const SizedBox(height: KesongSpace.md),
                          _ThemePicker(
                            value: settings.themeMode,
                            onChanged: (mode) {
                              KesongHaptics.selection();
                              notifier.setThemeMode(mode);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xl),
                    const _SectionLabel('播放'),
                    KesongCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: <Widget>[
                          Padding(
                            padding: const EdgeInsets.all(KesongSpace.md),
                            child: _LyricSizePicker(
                              value: settings.lyricTextSize,
                              onChanged: (size) {
                                KesongHaptics.selection();
                                notifier.setLyricTextSize(size);
                              },
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-local-online-lyric-switch',
                            ),
                            icon: Icons.subtitles_rounded,
                            title: '本地音乐在线补歌词',
                            subtitle: '没有内嵌歌词时按歌名、歌手匹配在线歌词',
                            value: settings.localOnlineLyricFallback,
                            onChanged: notifier.setLocalOnlineLyricFallback,
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-local-online-cover-switch',
                            ),
                            icon: Icons.image_rounded,
                            title: '本地音乐在线补封面',
                            subtitle: '没有内嵌或同目录封面时按歌名、歌手匹配在线封面',
                            value: settings.localOnlineCoverFallback,
                            onChanged: notifier.setLocalOnlineCoverFallback,
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          Padding(
                            padding: const EdgeInsets.all(KesongSpace.md),
                            child: _QualityPicker(
                              value: settings.qualityPreference,
                              onChanged: (preference) {
                                KesongHaptics.selection();
                                notifier.setQualityPreference(preference);
                              },
                            ),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            key: const ValueKey<String>(
                              'settings-audio-effects-row',
                            ),
                            icon: Icons.tune_rounded,
                            title: '音效',
                            subtitle: '10 段均衡、声场宽度与前级限幅',
                            trailingText: audioEffectsDetail,
                            trailingEmphasis: audioEffects.enabled,
                            onTap: () => context.push('/audio-effects'),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-download-wifi-switch',
                            ),
                            icon: Icons.wifi_rounded,
                            title: '仅 Wi-Fi 下载',
                            subtitle: '歌单批量下载在移动网络下暂停，连上 Wi-Fi 后继续',
                            value: settings.downloadWifiOnly,
                            onChanged: notifier.setDownloadWifiOnly,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xl),
                    const _SectionLabel('体验'),
                    KesongCard(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        children: <Widget>[
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-haptics-switch',
                            ),
                            icon: Icons.vibration_rounded,
                            title: '触感反馈',
                            subtitle: '点按与选择时给出轻微震动',
                            value: settings.hapticsEnabled,
                            onChanged: (value) {
                              notifier.setHapticsEnabled(value);
                              if (value) KesongHaptics.selection();
                            },
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-swipe-switch',
                            ),
                            icon: Icons.swipe_rounded,
                            title: '左右滑动切换页面',
                            subtitle: '在底栏页面之间左右滑着切换',
                            value: settings.swipeSwitchEnabled,
                            onChanged: notifier.setSwipeSwitchEnabled,
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-bottom-nav-local-music-switch',
                            ),
                            icon: Icons.library_music_rounded,
                            title: '底栏显示本地音乐',
                            subtitle: '开启后底栏为 发现 / 本地 / 我的，共三项',
                            value: settings.bottomNavLocalMusic,
                            onChanged: notifier.setBottomNavLocalMusic,
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingSwitchRow(
                            key: const ValueKey<String>(
                              'settings-reduce-motion-switch',
                            ),
                            icon: Icons.animation_rounded,
                            title: '减弱动效',
                            subtitle: '关闭按压缩放与部分转场',
                            value: settings.reduceMotion,
                            onChanged: notifier.setReduceMotion,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xl),
                    _SectionLabel(
                      '关于',
                      trailing: kIsDevUpdateChannel
                          ? 'v${version.version} · 开发通道'
                          : 'v${version.version}',
                    ),
                    KesongCard(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        children: <Widget>[
                          _buildAnnouncementRow(
                            context,
                            colors,
                            unreadCount: announcementUnreadCount,
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            key: const ValueKey<String>('settings-website-row'),
                            icon: Icons.language_rounded,
                            title: '官网',
                            subtitle: 'ydgg123.cv · 下载与更新说明',
                            onTap: () => _openWebsite(context, ref),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            key: const ValueKey<String>(
                              'settings-qq-group-row',
                            ),
                            icon: Icons.forum_rounded,
                            title: '加入 QQ 群',
                            subtitle:
                                '$kKesongQqGroupName · 群号 $kKesongQqGroupNumber',
                            onTap: () => _openQqGroup(context, ref),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            key: const ValueKey<String>(
                              'settings-diagnostics-row',
                            ),
                            icon: Icons.receipt_long_rounded,
                            title: '诊断与日志',
                            subtitle: '导出播放、换源和插件运行记录',
                            onTap: () => context.push('/diagnostics'),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            key: const ValueKey<String>(
                              'settings-open-source-row',
                            ),
                            leading: _IconBadge(
                              glyph: Image.asset(
                                'assets/branding/github_mark.webp',
                                key: const ValueKey<String>(
                                  'settings-open-source-icon',
                                ),
                                width: 20,
                                height: 20,
                                cacheWidth: 20,
                                cacheHeight: 20,
                                useLogicalCacheSize: true,
                                color: colors.accentInk,
                                colorBlendMode: BlendMode.srcIn,
                                semanticLabel: 'GitHub',
                              ),
                            ),
                            title: '开源主页',
                            subtitle: 'GitHub · Gitee',
                            onTap: () => context.push('/open-source'),
                          ),
                          Divider(
                            height: 1,
                            indent: 58,
                            color: colors.lineSoft,
                          ),
                          _SettingRow(
                            icon: Icons.system_update_alt_rounded,
                            title: '检查更新',
                            subtitle: '整包下载并覆盖安装，保留本地数据',
                            trailingText: updateNoticeVersion == null
                                ? null
                                : '有新版本 $updateNoticeVersion',
                            trailingEmphasis: updateNoticeVersion != null,
                            onTap: () => showUpdateSheet(context),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: KesongSpace.xl),
                    Center(
                      child: Column(
                        children: <Widget>[
                          const KesongMascotTip(
                            pose: KesongMascotPose.heart,
                            text: '先别急，歌单我来翻；你只管点播放。',
                            mascotSize: 46,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '可颂音乐 · Kesong Music',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                              fontSize: 11,
                              letterSpacing: 0.2,
                            ),
                          ),
                          const SizedBox(height: 2),
                          TextButton(
                            onPressed: () => showLicensePage(
                              context: context,
                              applicationName: '可颂音乐',
                              applicationVersion: version.version,
                              applicationLegalese: '本页仅列示所用第三方组件的许可声明。',
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: colors.muted,
                              minimumSize: const Size(
                                KesongTouch.minTarget,
                                KesongTouch.minTarget,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: KesongSpace.xs,
                                vertical: 6,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              textStyle: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                letterSpacing: 0.2,
                              ),
                            ),
                            child: const Text('第三方组件许可'),
                          ),
                        ],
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

  Widget _buildLandscape(
    BuildContext context,
    WidgetRef ref, {
    required AppSettings settings,
    required AppSettingsNotifier notifier,
    required KesongColors colors,
    required ThemeData theme,
    required AppVersion version,
    required String? updateNoticeVersion,
    required int announcementUnreadCount,
    required String pluginSubtitle,
    required String audioEffectsDetail,
    required bool audioEffectsEnabled,
  }) {
    final items = <(_SettingsCategory, IconData, String, String)>[
      (
        _SettingsCategory.plugins,
        Icons.extension_rounded,
        '插件与扩展',
        pluginSubtitle,
      ),
      (_SettingsCategory.appearance, Icons.palette_rounded, '外观', '主题风格与明暗'),
      (_SettingsCategory.playback, Icons.graphic_eq_rounded, '播放', '歌词字号与音质'),
      (_SettingsCategory.experience, Icons.touch_app_rounded, '体验', '触感、滑动与动效'),
      (
        _SettingsCategory.about,
        Icons.info_rounded,
        '关于',
        kIsDevUpdateChannel
            ? 'v${version.version} · 开发通道'
            : 'v${version.version}',
      ),
    ];

    final left = SingleChildScrollView(
      child: Column(
        children: <Widget>[
          for (final item in items)
            _SettingsNavItem(
              key: ValueKey<String>('settings-landscape-nav-${item.$1.name}'),
              icon: item.$2,
              label: item.$3,
              caption: item.$4,
              selected: _category == item.$1,
              onTap: () {
                KesongHaptics.selection();
                setState(() => _category = item.$1);
              },
            ),
        ],
      ),
    );

    final List<Widget> panel = switch (_category) {
      _SettingsCategory.plugins => <Widget>[
        const _SectionLabel('插件与扩展'),
        KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: _SettingRow(
            key: const ValueKey<String>('settings-plugins-row'),
            icon: Icons.extension_rounded,
            title: '插件',
            subtitle: pluginSubtitle,
            onTap: () => context.push('/plugins'),
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.sm),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const KesongMascot(pose: KesongMascotPose.heart, size: 40),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Text(
                  '账号插件、音源插件和洛雪音源都在「插件」里管理；装好中意的音源后，回到首页就能用。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                    fontSize: 11,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
      _SettingsCategory.appearance => <Widget>[
        const _SectionLabel('外观'),
        KesongCard(
          padding: const EdgeInsets.all(KesongSpace.md),
          child: Column(
            children: <Widget>[
              _ThemeStylePicker(
                value: settings.themeStyle,
                onChanged: (style) {
                  KesongHaptics.selection();
                  notifier.setThemeStyle(style);
                },
              ),
              const SizedBox(height: KesongSpace.md),
              Divider(height: 1, color: colors.lineSoft),
              const SizedBox(height: KesongSpace.md),
              _ThemePicker(
                value: settings.themeMode,
                onChanged: (mode) {
                  KesongHaptics.selection();
                  notifier.setThemeMode(mode);
                },
              ),
            ],
          ),
        ),
      ],
      _SettingsCategory.playback => <Widget>[
        const _SectionLabel('播放'),
        KesongCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(KesongSpace.md),
                child: _LyricSizePicker(
                  value: settings.lyricTextSize,
                  onChanged: (size) {
                    KesongHaptics.selection();
                    notifier.setLyricTextSize(size);
                  },
                ),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingSwitchRow(
                key: const ValueKey<String>(
                  'settings-local-online-lyric-switch',
                ),
                icon: Icons.subtitles_rounded,
                title: '本地音乐在线补歌词',
                subtitle: '没有内嵌歌词时按歌名、歌手匹配在线歌词',
                value: settings.localOnlineLyricFallback,
                onChanged: notifier.setLocalOnlineLyricFallback,
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingSwitchRow(
                key: const ValueKey<String>(
                  'settings-local-online-cover-switch',
                ),
                icon: Icons.image_rounded,
                title: '本地音乐在线补封面',
                subtitle: '没有内嵌或同目录封面时按歌名、歌手匹配在线封面',
                value: settings.localOnlineCoverFallback,
                onChanged: notifier.setLocalOnlineCoverFallback,
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              Padding(
                padding: const EdgeInsets.all(KesongSpace.md),
                child: _QualityPicker(
                  value: settings.qualityPreference,
                  onChanged: (preference) {
                    KesongHaptics.selection();
                    notifier.setQualityPreference(preference);
                  },
                ),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingRow(
                key: const ValueKey<String>('settings-audio-effects-row'),
                icon: Icons.tune_rounded,
                title: '音效',
                subtitle: '10 段均衡、声场宽度与前级限幅',
                trailingText: audioEffectsDetail,
                trailingEmphasis: audioEffectsEnabled,
                onTap: () => context.push('/audio-effects'),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingSwitchRow(
                key: const ValueKey<String>('settings-download-wifi-switch'),
                icon: Icons.wifi_rounded,
                title: '仅 Wi-Fi 下载',
                subtitle: '歌单批量下载在移动网络下暂停，连上 Wi-Fi 后继续',
                value: settings.downloadWifiOnly,
                onChanged: notifier.setDownloadWifiOnly,
              ),
            ],
          ),
        ),
      ],
      _SettingsCategory.experience => <Widget>[
        const _SectionLabel('体验'),
        KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: <Widget>[
              _SettingSwitchRow(
                key: const ValueKey<String>('settings-haptics-switch'),
                icon: Icons.vibration_rounded,
                title: '触感反馈',
                subtitle: '点按与选择时给出轻微震动',
                value: settings.hapticsEnabled,
                onChanged: (value) {
                  notifier.setHapticsEnabled(value);
                  if (value) KesongHaptics.selection();
                },
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingSwitchRow(
                key: const ValueKey<String>('settings-swipe-switch'),
                icon: Icons.swipe_rounded,
                title: '左右滑动切换页面',
                subtitle: '在底栏页面之间左右滑着切换',
                value: settings.swipeSwitchEnabled,
                onChanged: notifier.setSwipeSwitchEnabled,
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingSwitchRow(
                key: const ValueKey<String>(
                  'settings-bottom-nav-local-music-switch',
                ),
                icon: Icons.library_music_rounded,
                title: '底栏显示本地音乐',
                subtitle: '开启后底栏为 发现 / 本地 / 我的，共三项',
                value: settings.bottomNavLocalMusic,
                onChanged: notifier.setBottomNavLocalMusic,
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingSwitchRow(
                key: const ValueKey<String>('settings-reduce-motion-switch'),
                icon: Icons.animation_rounded,
                title: '减弱动效',
                subtitle: '关闭按压缩放与部分转场',
                value: settings.reduceMotion,
                onChanged: notifier.setReduceMotion,
              ),
            ],
          ),
        ),
      ],
      _SettingsCategory.about => <Widget>[
        _SectionLabel(
          '关于',
          trailing: kIsDevUpdateChannel
              ? 'v${version.version} · 开发通道'
              : 'v${version.version}',
        ),
        KesongCard(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: <Widget>[
              _buildAnnouncementRow(
                context,
                colors,
                unreadCount: announcementUnreadCount,
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingRow(
                key: const ValueKey<String>('settings-website-row'),
                icon: Icons.language_rounded,
                title: '官网',
                subtitle: 'ydgg123.cv · 下载与更新说明',
                onTap: () => _openWebsite(context, ref),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingRow(
                key: const ValueKey<String>('settings-qq-group-row'),
                icon: Icons.forum_rounded,
                title: '加入 QQ 群',
                subtitle: '$kKesongQqGroupName · 群号 $kKesongQqGroupNumber',
                onTap: () => _openQqGroup(context, ref),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingRow(
                key: const ValueKey<String>('settings-diagnostics-row'),
                icon: Icons.receipt_long_rounded,
                title: '诊断与日志',
                subtitle: '导出播放、换源和插件运行记录',
                onTap: () => context.push('/diagnostics'),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingRow(
                key: const ValueKey<String>('settings-open-source-row'),
                leading: _IconBadge(
                  glyph: Image.asset(
                    'assets/branding/github_mark.webp',
                    key: const ValueKey<String>('settings-open-source-icon'),
                    width: 20,
                    height: 20,
                    cacheWidth: 20,
                    cacheHeight: 20,
                    useLogicalCacheSize: true,
                    color: colors.accentInk,
                    colorBlendMode: BlendMode.srcIn,
                    semanticLabel: 'GitHub',
                  ),
                ),
                title: '开源主页',
                subtitle: 'GitHub · Gitee',
                onTap: () => context.push('/open-source'),
              ),
              Divider(height: 1, indent: 58, color: colors.lineSoft),
              _SettingRow(
                icon: Icons.system_update_alt_rounded,
                title: '检查更新',
                subtitle: '整包下载并覆盖安装，保留本地数据',
                trailingText: updateNoticeVersion == null
                    ? null
                    : '有新版本 $updateNoticeVersion',
                trailingEmphasis: updateNoticeVersion != null,
                onTap: () => showUpdateSheet(context),
              ),
            ],
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Center(
          child: Column(
            children: <Widget>[
              const KesongMascotTip(
                pose: KesongMascotPose.heart,
                text: '先别急，歌单我来翻；你只管点播放。',
                mascotSize: 40,
              ),
              Text(
                '可颂音乐 · Kesong Music',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.muted,
                  fontSize: 10.5,
                  letterSpacing: 0.2,
                ),
              ),
              TextButton(
                onPressed: () => showLicensePage(
                  context: context,
                  applicationName: '可颂音乐',
                  applicationVersion: version.version,
                  applicationLegalese: '本页仅列示所用第三方组件的许可声明。',
                ),
                style: TextButton.styleFrom(
                  foregroundColor: colors.muted,
                  minimumSize: const Size(
                    KesongTouch.minTarget,
                    KesongTouch.minTarget,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: KesongSpace.xs,
                    vertical: 6,
                  ),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  textStyle: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0.2,
                  ),
                ),
                child: const Text('第三方组件许可'),
              ),
            ],
          ),
        ),
      ],
    };

    return KesongLandscapeSecondaryPage(
      title: '设置',
      subtitle: '按你的习惯调整外观、播放与体验',
      leftWidth: 186,
      left: left,
      child: ListView(
        key: const ValueKey<String>('settings-landscape-panel'),
        padding: const EdgeInsets.only(bottom: 4),
        children: panel,
      ),
    );
  }

  Widget _buildAnnouncementRow(
    BuildContext context,
    KesongColors colors, {
    required int unreadCount,
  }) {
    return _SettingRow(
      key: const ValueKey<String>('settings-announcements-row'),
      icon: Icons.campaign_rounded,
      iconBackground: colors.coolStart.withValues(
        alpha: colors.isJelly ? 0.52 : 0.62,
      ),
      iconForeground: colors.coolInk,
      title: '公告',
      subtitle: '官方通知与更新',
      highlighted: unreadCount > 0,
      trailingWidget: unreadCount > 0
          ? _AnnouncementUnreadPill(
              key: const Key('settings-announcements-unread'),
              count: unreadCount,
            )
          : null,
      onTap: () => _openAnnouncements(context, ref),
    );
  }

  Future<void> _openAnnouncements(BuildContext context, WidgetRef ref) async {
    KesongHaptics.selection();
    final result = await showAnnouncementSheet(context);
    if (!context.mounted) return;
    switch (result) {
      case AnnouncementSheetResult.plugins:
        context.push('/plugins');
      case AnnouncementSheetResult.update:
        await showUpdateSheet(context);
      case null:
        break;
    }
  }

  Future<void> _openWebsite(BuildContext context, WidgetRef ref) async {
    KesongHaptics.selection();
    final opened = await ref
        .read(pluginHostProvider)
        .openUrl(kKesongWebsiteUrl);
    if (!context.mounted || opened) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        persist: false,
        content: const Text('没能打开官网，可复制链接到浏览器访问'),
        action: SnackBarAction(
          label: '复制链接',
          onPressed: () {
            Clipboard.setData(const ClipboardData(text: kKesongWebsiteUrl));
          },
        ),
      ),
    );
  }

  Future<void> _openQqGroup(BuildContext context, WidgetRef ref) async {
    KesongHaptics.selection();
    final opened = await ref
        .read(pluginHostProvider)
        .openUrl(kKesongQqGroupUrl);
    if (!context.mounted || opened) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        persist: false,
        content: const Text('没能拉起 QQ，可复制群号到 QQ 里搜索加入'),
        action: SnackBarAction(
          label: '复制群号',
          onPressed: () {
            Clipboard.setData(const ClipboardData(text: kKesongQqGroupNumber));
          },
        ),
      ),
    );
  }
}

/// 设置页横屏左列的分类导航项：圆角浅底，选中态主色浅底。
class _SettingsNavItem extends StatelessWidget {
  const _SettingsNavItem({
    super.key,
    required this.icon,
    required this.label,
    required this.caption,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String caption;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.98,
          child: Container(
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: selected ? colors.accentSoft : colors.surface,
              borderRadius: BorderRadius.circular(KesongRadius.md),
              border: Border.all(
                color: selected
                    ? colors.accent.withValues(alpha: 0.28)
                    : colors.lineSoft,
              ),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.accent.withValues(alpha: 0.18)
                        : colors.surfaceSoft,
                    borderRadius: BorderRadius.circular(KesongRadius.xs),
                  ),
                  child: Icon(
                    icon,
                    size: 15,
                    color: selected ? colors.accentInk : colors.inkSoft,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: selected ? colors.accentInk : colors.ink,
                        ),
                      ),
                      Text(
                        caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontSize: 10,
                          height: 1.2,
                          color: colors.muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 固定在顶部的设置页头：半透明毛玻璃底 + 底部分隔线，
class _SettingsHeader extends StatelessWidget {
  const _SettingsHeader();

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return ClipRect(
      key: const ValueKey<String>('settings-sticky-header'),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.bg.withValues(alpha: 0.86),
            border: Border(bottom: BorderSide(color: colors.line)),
          ),
          child: const Padding(
            padding: EdgeInsets.symmetric(
              horizontal: KesongGutter.page,
              vertical: KesongSpace.xs,
            ),
            child: KesongPageHeader(title: '设置与外观', subtitle: '把可颂音乐调成你最舒服的样子'),
          ),
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text, {this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final labelStyle = theme.textTheme.labelMedium?.copyWith(
      color: colors.muted,
      letterSpacing: 0.6,
    );
    return Padding(
      padding: const EdgeInsets.only(
        left: KesongSpace.xs,
        bottom: KesongSpace.xs,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Text(text, style: labelStyle),
          if (trailing != null) ...<Widget>[
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                trailing!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 设置卡片里的控件标题：图标徽章 + 标题 + 可选说明，外观与播放区共用。
class _ControlHeader extends StatelessWidget {
  const _ControlHeader({
    required this.icon,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        _IconBadge(icon: icon),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: theme.textTheme.titleSmall),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(subtitle!, style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 统一的分段选择项：歌词字号、音质偏好、明暗模式共用同一种胶囊样式，
class _SegmentOption extends StatelessWidget {
  const _SegmentOption({
    required this.title,
    required this.selected,
    required this.onTap,
    required this.semanticsLabel,
    this.caption,
  });

  final String title;
  final String? caption;
  final bool selected;
  final VoidCallback onTap;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: semanticsLabel,
      onTap: onTap,
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.96,
          child: AnimatedContainer(
            duration: KesongMotion.normal,
            curve: KesongMotion.emphasized,
            constraints: const BoxConstraints(minHeight: KesongTouch.minTarget),
            padding: const EdgeInsets.symmetric(
              horizontal: KesongSpace.xs,
              vertical: 10,
            ),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: selected ? colors.accentSoft : colors.surfaceSoft,
              borderRadius: BorderRadius.circular(KesongRadius.md),
              border: Border.all(
                color: selected ? colors.accent : colors.lineSoft,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: selected ? colors.accentInk : colors.inkSoft,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
                if (caption != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    caption!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      letterSpacing: 0.6,
                      color: selected ? colors.accentInk : colors.muted,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ThemeStylePicker extends StatelessWidget {
  const _ThemeStylePicker({required this.value, required this.onChanged});

  final KesongThemeStyle value;
  final ValueChanged<KesongThemeStyle> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _ControlHeader(
          icon: Icons.palette_outlined,
          title: '主题风格',
          subtitle: '两套风格，点选立即生效',
        ),
        const SizedBox(height: KesongSpace.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            for (final style in KesongThemeStyle.values) ...<Widget>[
              if (style != KesongThemeStyle.values.first)
                const SizedBox(width: KesongSpace.sm),
              Expanded(
                child: _ThemeStyleOption(
                  style: style,
                  selected: value == style,
                  onTap: () => onChanged(style),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _ThemeStyleOption extends StatelessWidget {
  const _ThemeStyleOption({
    required this.style,
    required this.selected,
    required this.onTap,
  });

  final KesongThemeStyle style;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);

    return Semantics(
      button: true,
      selected: selected,
      label: '主题风格：${style.label}',
      onTap: onTap,
      child: ExcludeSemantics(
        child: KesongPressable(
          onTap: onTap,
          haptic: false,
          scale: 0.97,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AnimatedContainer(
                duration: KesongMotion.normal,
                curve: KesongMotion.emphasized,
                height: 88,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                  border: Border.all(
                    color: selected ? colors.accent : colors.line,
                    width: selected ? 2 : 1,
                  ),
                  boxShadow: selected
                      ? <BoxShadow>[
                          BoxShadow(
                            color: colors.accent.withValues(alpha: 0.2),
                            blurRadius: 14,
                            offset: const Offset(0, 5),
                          ),
                        ]
                      : null,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(KesongRadius.md - 2),
                  child: Stack(
                    fit: StackFit.expand,
                    children: <Widget>[
                      _ThemeStyleScene(style: style),
                      if (selected)
                        Positioned(
                          right: 6,
                          top: 6,
                          child: Container(
                            width: 20,
                            height: 20,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: colors.accent,
                              border: Border.all(
                                color: Colors.white,
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 13,
                              color: colors.onAccent,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              AnimatedDefaultTextStyle(
                duration: KesongMotion.normal,
                textAlign: TextAlign.center,
                style: theme.textTheme.labelMedium!.copyWith(
                  color: selected ? colors.accentInk : colors.inkSoft,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
                child: Text(style.label),
              ),
              const SizedBox(height: 2),
              Text(
                style.blurb,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ThemePicker extends StatelessWidget {
  const _ThemePicker({required this.value, required this.onChanged});

  final ThemeMode value;
  final ValueChanged<ThemeMode> onChanged;

  @override
  Widget build(BuildContext context) {
    const options = <(ThemeMode, String)>[
      (ThemeMode.system, '跟随系统'),
      (ThemeMode.light, '浅色'),
      (ThemeMode.dark, '深色'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _ControlHeader(icon: Icons.contrast_rounded, title: '明暗模式'),
        const SizedBox(height: KesongSpace.sm),
        Row(
          children: <Widget>[
            for (var i = 0; i < options.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: _SegmentOption(
                  title: options[i].$2,
                  semanticsLabel: '主题：${options[i].$2}',
                  selected: value == options[i].$1,
                  onTap: () => onChanged(options[i].$1),
                ),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

class _LyricSizePicker extends StatelessWidget {
  const _LyricSizePicker({required this.value, required this.onChanged});

  final LyricTextSize value;
  final ValueChanged<LyricTextSize> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _ControlHeader(
          icon: Icons.format_size_rounded,
          title: '歌词字号',
          subtitle: '只调整播放页歌词，系统字体缩放仍会叠加',
        ),
        const SizedBox(height: KesongSpace.sm),
        Row(
          children: <Widget>[
            for (var i = 0; i < LyricTextSize.values.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: _SegmentOption(
                  title: LyricTextSize.values[i].label,
                  semanticsLabel: '歌词字号：${LyricTextSize.values[i].label}',
                  selected: value == LyricTextSize.values[i],
                  onTap: () => onChanged(LyricTextSize.values[i]),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: KesongSpace.sm),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: AnimatedDefaultTextStyle(
            duration: KesongMotion.normal,
            curve: KesongMotion.emphasized,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium!.copyWith(
              fontSize: 17 * value.scale,
              fontWeight: FontWeight.w700,
              height: 1.36,
            ),
            child: Text.rich(
              TextSpan(
                children: <InlineSpan>[
                  TextSpan(
                    text: '春风再美',
                    style: TextStyle(color: colors.accentInk),
                  ),
                  TextSpan(
                    text: '也比不上你的笑',
                    style: TextStyle(color: colors.muted),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
    );
  }
}

class _QualityPicker extends StatelessWidget {
  const _QualityPicker({required this.value, required this.onChanged});

  final AudioQualityPreference value;
  final ValueChanged<AudioQualityPreference> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _ControlHeader(
          icon: Icons.high_quality_rounded,
          title: '音质偏好',
          subtitle: '取流按偏好选档位，降级在播放页如实提示',
        ),
        const SizedBox(height: KesongSpace.sm),
        Row(
          children: <Widget>[
            for (var i = 0; i < AudioQualityPreference.values.length; i++) ...[
              if (i > 0) const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: _SegmentOption(
                  title: AudioQualityPreference.values[i].label,
                  caption: switch (AudioQualityPreference.values[i]) {
                    AudioQualityPreference.lossless => 'FLAC',
                    AudioQualityPreference.high => '320K',
                    AudioQualityPreference.standard => '128K',
                  },
                  semanticsLabel:
                      '音质偏好：${AudioQualityPreference.values[i].label}',
                  selected: value == AudioQualityPreference.values[i],
                  onTap: () => onChanged(AudioQualityPreference.values[i]),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            children: <Widget>[
              Icon(
                Icons.info_outline_rounded,
                size: 16,
                color: colors.accentInk,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  value.description,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ThemeStyleScene extends StatelessWidget {
  const _ThemeStyleScene({required this.style});

  final KesongThemeStyle style;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.forTheme(style, Brightness.light);
    final jelly = style == KesongThemeStyle.jelly;
    return Container(
      key: ValueKey<String>('theme-style-scene-${style.name}'),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: jelly
              ? const <Color>[
                  Color(0xFFE2F7F0),
                  Color(0xFFD3EDF2),
                  Color(0xFFF8EBDE),
                ]
              : <Color>[colors.bg, Color(0xFFF8E6D4)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          if (jelly) ...<Widget>[
            Positioned(
              right: -16,
              top: -18,
              child: _sceneBlob(58, const Color(0x33FFFFFF)),
            ),
            Positioned(
              left: -20,
              bottom: -22,
              child: _sceneBlob(58, const Color(0x2E5BDCC4)),
            ),
          ] else ...<Widget>[
            Positioned(
              right: -14,
              top: -16,
              child: _sceneBlob(54, colors.warmStart.withValues(alpha: 0.55)),
            ),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 6, 7, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                _ThemeSceneHeader(style: style, colors: colors),
                const SizedBox(height: 4),
                Expanded(
                  child: jelly
                      ? _JellySceneBody(colors: colors)
                      : _CreamSceneBody(colors: colors),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

Widget _sceneBlob(double size, Color color) {
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}

Widget _sceneBar(Color color, double width, double height) {
  return Container(
    width: width,
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(height),
    ),
  );
}

Widget _sceneMascot(KesongThemeStyle style, String pose, double size) {
  final dir = style == KesongThemeStyle.jelly ? 'jelly' : 'cream';
  return Image.asset(
    'assets/mascot/$dir/$pose.webp',
    width: size,
    height: size,
    cacheWidth: size.ceil(),
    cacheHeight: size.ceil(),
    useLogicalCacheSize: true,
    fit: BoxFit.contain,
  );
}

class _ThemeSceneHeader extends StatelessWidget {
  const _ThemeSceneHeader({required this.style, required this.colors});

  final KesongThemeStyle style;
  final KesongColors colors;

  @override
  Widget build(BuildContext context) {
    final jelly = style == KesongThemeStyle.jelly;
    return Row(
      children: <Widget>[
        Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: jelly
                ? Colors.white.withValues(alpha: 0.58)
                : colors.surface,
            shape: jelly ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: jelly ? null : BorderRadius.circular(6),
            border: Border.all(
              color: jelly ? colors.glassLine : colors.lineSoft,
            ),
          ),
          padding: const EdgeInsets.all(1),
          child: _sceneMascot(style, 'hero', 14),
        ),
        const SizedBox(width: 4),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _sceneBar(colors.ink.withValues(alpha: 0.72), 20, 3),
            const SizedBox(height: 2.5),
            _sceneBar(colors.inkSoft.withValues(alpha: 0.5), 13, 2),
          ],
        ),
        const Spacer(),
        Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: jelly
                ? Colors.white.withValues(alpha: 0.55)
                : colors.surface,
            shape: BoxShape.circle,
            border: Border.all(
              color: jelly ? colors.glassLine : colors.lineSoft,
            ),
          ),
          alignment: Alignment.center,
          child: Icon(Icons.tune_rounded, size: 7, color: colors.inkSoft),
        ),
      ],
    );
  }
}

class _CreamSceneBody extends StatelessWidget {
  const _CreamSceneBody({required this.colors});

  final KesongColors colors;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _BakedCard(
            colors: colors,
            start: colors.warmStart,
            end: colors.warmEnd,
            pose: 'sun',
            icon: Icons.wb_sunny_rounded,
            iconColor: colors.accentInk,
          ),
        ),
        const SizedBox(width: 5),
        Expanded(
          child: _BakedCard(
            colors: colors,
            start: colors.coolStart,
            end: colors.coolEnd,
            pose: 'radio',
            icon: Icons.radio_rounded,
            iconColor: colors.coolInk,
          ),
        ),
      ],
    );
  }
}

class _BakedCard extends StatelessWidget {
  const _BakedCard({
    required this.colors,
    required this.start,
    required this.end,
    required this.pose,
    required this.icon,
    required this.iconColor,
  });

  final KesongColors colors;
  final Color start;
  final Color end;
  final String pose;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[start, end],
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: colors.shadowSoft,
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          Positioned(
            left: 4,
            top: 4,
            child: Container(
              width: 11,
              height: 11,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: colors.surfaceAt(0.55),
              ),
              alignment: Alignment.center,
              child: Icon(icon, size: 6.5, color: iconColor),
            ),
          ),
          Positioned(
            right: -2,
            bottom: -3,
            child: IgnorePointer(
              child: _sceneMascot(KesongThemeStyle.cream, pose, 28),
            ),
          ),
          Positioned(
            left: 4,
            bottom: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                _sceneBar(colors.ink.withValues(alpha: 0.78), 16, 2.6),
                const SizedBox(height: 2),
                _sceneBar(colors.inkSoft.withValues(alpha: 0.55), 11, 2),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _JellySceneBody extends StatelessWidget {
  const _JellySceneBody({required this.colors});

  final KesongColors colors;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: <Widget>[
        Align(
          alignment: Alignment.center,
          child: Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.44),
              border: Border.all(color: colors.glassLine, width: 1.4),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.16),
                  blurRadius: 10,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.all(4),
            child: _sceneMascot(KesongThemeStyle.jelly, 'radio', 38),
          ),
        ),
        Positioned(
          left: 0,
          top: 1,
          child: Container(
            width: 36,
            height: 11,
            padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.52),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: colors.glassLine),
            ),
            child: Row(
              children: <Widget>[
                Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: colors.accent,
                  ),
                ),
                const SizedBox(width: 2),
                _sceneBar(colors.inkSoft.withValues(alpha: 0.6), 20, 2.2),
              ],
            ),
          ),
        ),
        Positioned(
          right: 1,
          top: 0,
          child: Container(
            width: 15,
            height: 15,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white.withValues(alpha: 0.5),
              border: Border.all(color: colors.glassLine),
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.arrow_outward_rounded,
              size: 8,
              color: colors.inkSoft,
            ),
          ),
        ),
        Positioned(
          left: 1,
          bottom: 5,
          child: Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 3,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(2),
                  gradient: LinearGradient(
                    colors: <Color>[colors.accent, colors.accent2],
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: colors.accent,
                ),
              ),
            ],
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[colors.accent, colors.accent2],
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: colors.accent.withValues(alpha: 0.28),
                  blurRadius: 7,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Icon(
              Icons.play_arrow_rounded,
              size: 13,
              color: colors.onAccent,
            ),
          ),
        ),
      ],
    );
  }
}

class _SettingSwitchRow extends StatelessWidget {
  const _SettingSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);
    final dark = theme.brightness == Brightness.dark;
    // 整行都可点按切换，不用非得精准点到右侧开关。
    return KesongPressable(
      onTap: () => onChanged(!value),
      haptic: false,
      scale: 0.99,
      button: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KesongSpace.md,
          vertical: 10,
        ),
        child: Row(
          children: <Widget>[
            _IconBadge(icon: icon),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title, style: theme.textTheme.titleSmall),
                  const SizedBox(height: 2),
                  Text(subtitle, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
            Switch.adaptive(
              value: value,
              onChanged: onChanged,
              activeTrackColor: colors.accent,
              activeThumbColor: Colors.white,
              inactiveTrackColor: colors.surfaceSoft,
              // 琉璃深色 surface 只有 7% 白，直接当滑块会几乎透明。
              inactiveThumbColor: dark ? colors.ink : colors.surfaceSolid,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  const _SettingRow({
    super.key,
    this.icon,
    this.iconBackground,
    this.iconForeground,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailingText,
    this.trailingWidget,
    this.trailingEmphasis = false,
    this.highlighted = false,
    this.onTap,
  });

  final IconData? icon;
  final Color? iconBackground;
  final Color? iconForeground;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? trailingText;
  final Widget? trailingWidget;
  final bool trailingEmphasis;

  /// 有未读等重要提示时，行底加一层很淡的浅蓝渐变，不影响其它普通行。
  final bool highlighted;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = KesongColors.of(context);

    final content = Container(
      decoration: highlighted
          ? BoxDecoration(
              borderRadius: BorderRadius.circular(KesongRadius.md),
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                stops: const <double>[0.0, 0.86],
                colors: <Color>[
                  Color.alphaBlend(
                    colors.coolStart.withValues(
                      alpha: colors.isJelly ? 0.55 : 0.62,
                    ),
                    colors.surface,
                  ),
                  colors.surfaceAt(0),
                ],
              ),
            )
          : null,
      padding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.md,
        vertical: 13,
      ),
      child: Row(
        children: <Widget>[
          if (leading != null)
            leading!
          else if (icon != null)
            _IconBadge(
              icon: icon!,
              background: iconBackground,
              foreground: iconForeground,
            ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleSmall),
                if (subtitle != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(subtitle!, style: theme.textTheme.bodySmall),
                ],
              ],
            ),
          ),
          ?trailingWidget,
          if (trailingText != null)
            Text(
              trailingText!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: trailingEmphasis ? colors.accentInk : colors.muted,
                fontWeight: trailingEmphasis ? FontWeight.w700 : null,
              ),
            ),
          if (onTap != null) ...<Widget>[
            const SizedBox(width: 2),
            Icon(Icons.chevron_right_rounded, size: 20, color: colors.muted),
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return KesongPressable(
      onTap: onTap,
      haptic: false,
      scale: 0.99,
      child: content,
    );
  }
}

class _AnnouncementUnreadPill extends StatelessWidget {
  const _AnnouncementUnreadPill({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final label = count > 99 ? '99+ 条未读' : '$count 条未读';
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: colors.accent,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: colors.accentInk,
              fontWeight: FontWeight.w800,
              fontSize: 10.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _IconBadge extends StatelessWidget {
  const _IconBadge({this.icon, this.glyph, this.background, this.foreground})
    : assert(icon != null || glyph != null);

  final IconData? icon;
  final Widget? glyph;
  final Color? background;
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    return Container(
      width: 34,
      height: 34,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: background ?? colors.surfaceSoft,
        borderRadius: BorderRadius.circular(KesongRadius.sm),
      ),
      child:
          glyph ?? Icon(icon!, size: 18, color: foreground ?? colors.accentInk),
    );
  }
}
