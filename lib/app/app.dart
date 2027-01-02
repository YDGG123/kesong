import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/diagnostics/kesong_log.dart';
import '../features/account/fm_controller.dart';
import '../features/plugins/manager/plugin_manager.dart';
import '../features/plugins/models/plugin_record.dart';
import '../features/plugins/ui/install_confirm_sheet.dart';
import 'router.dart';
import 'state/app_lifecycle.dart';
import 'state/app_settings.dart';
import 'theme/theme.dart';

/// 全局 ScaffoldMessenger key：插件 `host.ui.toast` 通过它弹 SnackBar。
final GlobalKey<ScaffoldMessengerState> kesongScaffoldMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

class KesongApp extends ConsumerStatefulWidget {
  const KesongApp({super.key});

  @override
  ConsumerState<KesongApp> createState() => _KesongAppState();
}

class _KesongAppState extends ConsumerState<KesongApp>
    with WidgetsBindingObserver {
  final ValueNotifier<int> _shellPopupCount = ValueNotifier<int>(0);
  late GoRouter _router;
  late bool _routerLocalMusicTab;
  int _routerGeneration = 0;
  StreamSubscription<void>? _pluginImportSub;
  bool _handlingPluginImport = false;

  @override
  void initState() {
    super.initState();
    _routerLocalMusicTab = ref.read(
      appSettingsProvider.select((settings) => settings.bottomNavLocalMusic),
    );
    _router = createKesongRouter(
      shellPopupCount: _shellPopupCount,
      localMusicTab: _routerLocalMusicTab,
    );
    WidgetsBinding.instance.addObserver(this);
    // 启动即挂起私人 FM 控制器：冷启动恢复「私人 FM / 猜你喜欢」会话后，
    // 播放到队尾时需要它继续按原频道和账号补歌，不能等进 FM 页面才初始化。
    ref.listenManual<int>(fmControllerProvider.select((_) => 0), (_, _) {});
    // 首帧预读如果超时，等本地设置真正读出来后再补挂，避免每次都回退默认皮肤。
    final pending = ref.read(initialAppSettingsLoadProvider);
    if (pending != null) {
      unawaited(
        pending.then((loaded) {
          if (!mounted) return;
          ref.read(appSettingsProvider.notifier).adoptLoaded(loaded);
        }),
      );
    }
    final host = ref.read(pluginHostProvider);
    _pluginImportSub = host.importNotifications.listen((_) {
      unawaited(_consumePluginImports());
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_consumePluginImports());
    });
  }

  /// 处理系统分享 /「用可颂打开」交给应用的 `.mplugin`：走同一个安装确认弹层。
  Future<void> _consumePluginImports() async {
    if (_handlingPluginImport || !mounted) return;
    _handlingPluginImport = true;
    try {
      final host = ref.read(pluginHostProvider);
      final files = await host.takePendingImports();
      if (files.isEmpty || !mounted) return;
      await ref.read(pluginManagerProvider.notifier).bootstrap();
      for (final file in files) {
        if (!mounted) break;
        var attempts = 0;
        while (kesongNavigatorKey.currentContext == null && attempts < 20) {
          attempts += 1;
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (!mounted) break;
        }
        final navContext = kesongNavigatorKey.currentContext;
        if (!mounted || navContext == null || !navContext.mounted) break;
        final record = await showInstallConfirmSheet(
          navContext,
          filePath: file.path,
          fileName: file.name,
          fileSize: file.size,
          origin: const PluginOrigin.file(),
        );
        if (!mounted) break;
        if (record != null) {
          final entry = ref.read(pluginManagerProvider).entry(record.id);
          final name = entry?.name ?? record.id;
          final error = entry?.error;
          kesongScaffoldMessengerKey.currentState
            ?..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  error == null ? '已导入并启用「$name」' : '已导入「$name」，但启动失败：$error',
                ),
              ),
            );
          _router.go('/plugins/${record.id}');
        }
        try {
          final imported = File(file.path);
          final dir = imported.parent;
          if (dir.path.contains('kesong-plugin')) {
            // 文件选择器复制的单文件临时目录：整目录删除。
            await dir.delete(recursive: true);
          } else if (dir.uri.pathSegments.contains('plugin-import')) {
            // 原生分享导入队列目录：只删当前文件，目录空了再顺手删掉。
            if (await imported.exists()) await imported.delete();
            try {
              if (await dir.list().isEmpty) await dir.delete();
            } catch (_) {
              // 目录里还有排队中的导入文件，保留即可。
            }
          }
        } catch (_) {
          // 临时目录清理失败不影响主流程。
        }
      }
    } finally {
      _handlingPluginImport = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    ref.read(appLifecycleProvider.notifier).update(state);
    KesongLog.instance.info(
      'app',
      'app.lifecycle',
      message: '应用生命周期：${state.name}',
    );
    if (state == AppLifecycleState.resumed) {
      unawaited(ref.read(fmControllerProvider.notifier).onAppResumed());
    }
  }

  /// 「底栏显示本地音乐」切换后重建路由：双 Tab / 三 Tab 的 StatefulShellRoute
  void _syncRouterForLocalTab(bool enabled) {
    if (enabled == _routerLocalMusicTab) return;
    final previous = _router;
    final previousConfig = previous.routerDelegate.currentConfiguration;
    final previousLocation = previousConfig.isEmpty
        ? '/search'
        : previousConfig.last.matchedLocation;
    final branchRoots = enabled
        ? const <String>{'/search', '/local-music', '/library'}
        : const <String>{'/search', '/library'};
    var initial = previousLocation;
    String? pushAfter;
    if (!branchRoots.contains(previousLocation)) {
      initial = '/library';
      if (!previousLocation.startsWith('/local-music')) {
        pushAfter = previousLocation;
      }
    }
    _routerLocalMusicTab = enabled;
    _routerGeneration += 1;
    final next = createKesongRouter(
      shellPopupCount: _shellPopupCount,
      localMusicTab: enabled,
      initialLocation: initial,
    );
    _router = next;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      previous.dispose();
      final target = pushAfter;
      if (target != null && target.isNotEmpty) {
        unawaited(next.push(target));
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pluginImportSub?.cancel();
    _router.dispose();
    _shellPopupCount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    _syncRouterForLocalTab(settings.bottomNavLocalMusic);

    return MaterialApp.router(
      key: ValueKey<String>('kesong-router-$_routerGeneration'),
      scaffoldMessengerKey: kesongScaffoldMessengerKey,
      title: '可颂音乐',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const <Locale>[Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: kesongThemeFor(settings.themeStyle, Brightness.light),
      darkTheme: kesongThemeFor(settings.themeStyle, Brightness.dark),
      themeMode: settings.themeMode,
      routerConfig: _router,
      builder: (context, child) {
        // 强制亮/暗主题时，保证状态栏图标与小部件亮度一致。
        final brightness = Theme.of(context).brightness;
        final overlayStyle = brightness == Brightness.dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle.copyWith(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
    );
  }
}
