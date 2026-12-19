import 'dart:async';

import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'router.dart';
import 'state/app_settings.dart';
import 'theme/theme.dart';

class MoeApp extends ConsumerStatefulWidget {
  const MoeApp({super.key});

  @override
  ConsumerState<MoeApp> createState() => _MoeAppState();
}

class _MoeAppState extends ConsumerState<MoeApp> {
  late final GoRouter _router = createMoeRouter();

  @override
  void initState() {
    super.initState();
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
  }

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);

    return MaterialApp.router(
      title: '可颂音乐',
      debugShowCheckedModeBanner: false,
      theme: moeThemeFor(settings.themeStyle, Brightness.light),
      darkTheme: moeThemeFor(settings.themeStyle, Brightness.dark),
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
