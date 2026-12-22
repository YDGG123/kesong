import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/state/app_settings.dart';
import 'core/storage/key_value_store.dart';
import 'features/account/kugou_session_migration.dart';
import 'features/plugins/auth/plugin_account_manager.dart';
import 'features/plugins/manager/bundled_plugins.dart';
import 'features/plugins/manager/plugin_manager.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = NativeKeyValueStore();
  final settingsLoad = AppSettings.load(store);
  final initialSettings = await settingsLoad.timeout(
    const Duration(milliseconds: 800),
    onTimeout: AppSettings.new,
  );
  final container = ProviderContainer(
    overrides: [
      keyValueStoreProvider.overrideWithValue(store),
      initialAppSettingsProvider.overrideWithValue(initialSettings),
      initialAppSettingsLoadProvider.overrideWithValue(settingsLoad),
      pluginToastSinkProvider.overrideWithValue((pluginName, text) {
        final messenger = kesongScaffoldMessengerKey.currentState;
        messenger
          ?..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('$pluginName：$text')));
      }),
    ],
  );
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
