import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/state/app_settings.dart';
import 'core/app_info.dart';
import 'core/diagnostics/kesong_log.dart';
import 'core/diagnostics/kesong_log_runtime.dart';
import 'core/storage/key_value_store.dart';
import 'core/widgets/kesong_image_cache.dart';
import 'features/account/active_account.dart';
import 'features/account/kugou_session_migration.dart';
import 'features/account/plugin_account_cloud.dart';
import 'features/plugins/auth/plugin_account_manager.dart';
import 'features/plugins/manager/bundled_plugins.dart';
import 'features/plugins/manager/plugin_manager.dart';
import 'features/update/update_config.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  configureKesongImageCache();
  installKesongLogErrorHandlers();
  final logger = KesongLog.instance;
  logger.info(
    'app',
    'app.start',
    message: '可颂音乐启动',
    fields: <String, Object?>{
      'version': kAppVersion,
      'build': kAppBuild,
      'channel': kIsDevUpdateChannel ? 'dev' : 'release',
      'platform': Platform.operatingSystem,
      'osVersion': Platform.operatingSystemVersion,
    },
  );
  final store = NativeKeyValueStore();
  final settingsLoad = AppSettings.load(store);
  final discoveryCacheLoad = DiscoveryEntriesCache.load(store);
  final activeSourceLoad = store.getString(kActiveAccountSourceKey);
  final initialSettingsFuture = settingsLoad.timeout(
    const Duration(milliseconds: 800),
    onTimeout: AppSettings.new,
  );
  final initialDiscoveryCacheFuture = discoveryCacheLoad.timeout(
    const Duration(milliseconds: 400),
    onTimeout: DiscoveryEntriesCache.new,
  );
  final initialActiveSourceFuture = activeSourceLoad
      .timeout(const Duration(milliseconds: 400), onTimeout: () => null)
      .catchError((_) => null);
  final initialSettings = await initialSettingsFuture;
  final initialDiscoveryCache = await initialDiscoveryCacheFuture;
  final initialActiveSource = await initialActiveSourceFuture;
  final container = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(store),
      initialAppSettingsProvider.overrideWithValue(initialSettings),
      initialAppSettingsLoadProvider.overrideWithValue(settingsLoad),
      discoveryEntriesCacheProvider.overrideWithValue(initialDiscoveryCache),
      initialAccountSourceProvider.overrideWithValue(initialActiveSource),
      pluginToastSinkProvider.overrideWithValue((pluginName, text) {
        final messenger = kesongScaffoldMessengerKey.currentState;
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('$pluginName：$text')));
      }),
    ],
  );
  unawaited(_prepareDiagnosticLog(container));
  runApp(
    UncontrolledProviderScope(container: container, child: const KesongApp()),
  );
  // 首帧之后再启动插件并恢复已保存的账号会话（不 await，不阻塞启动）。
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(() async {
      try {
        final manager = container.read(pluginManagerProvider.notifier);
        await manager.bootstrap();
        await installBundledOfficialPlugins(
          manager,
          container.read(bundledPluginReaderProvider),
        );
      } catch (_) {}
      try {
        final hasKugouPlugin = container
            .read(pluginManagerProvider)
            .entries
            .any(
              (entry) =>
                  entry.manifest?.sources.any((s) => s.id == 'kugou') ?? false,
            );
        if (hasKugouPlugin) {
          try {
            await container
                .read(kugouLegacySessionMigratorProvider)
                .migrateIfNeeded();
          } catch (_) {}
        }
        final accounts = container.read(pluginAccountManagerProvider.notifier);
        await accounts.bootstrap();
        final sourceIds = container
            .read(pluginAccountManagerProvider)
            .accounts
            .keys
            .toList(growable: false);
        for (final sourceId in sourceIds) {
          unawaited(accounts.restore(sourceId).catchError((_) => null));
        }
      } catch (_) {}
    }());
  });
}

/// 在插件数据目录同级创建 `kesong-logs/` 落盘诊断日志；不可用时保持内存日志。
Future<void> _prepareDiagnosticLog(ProviderContainer container) async {
  final logger = KesongLog.instance;
  try {
    final dirs = await container
        .read(pluginHostProvider)
        .getDirs()
        .timeout(const Duration(milliseconds: 1200));
    if (dirs == null) return;
    final parent = Directory(dirs.dataDir).parent.path;
    await logger.configure(directory: Directory('$parent/kesong-logs'));
    logger.info(
      'app',
      'log.ready',
      message: logger.isPersistent ? '诊断日志已启用本地滚动保存' : '诊断日志仅在内存中保存',
      fields: <String, Object?>{'persistent': logger.isPersistent},
    );
  } catch (error) {
    logger.warn(
      'app',
      'log.storage_failed',
      message: '本地日志目录不可用，仅在内存中保存',
      fields: <String, Object?>{'error': '$error'},
    );
  }
}
