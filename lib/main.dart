import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/state/app_settings.dart';
import 'core/storage/key_value_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = NativeKeyValueStore();
  final settingsLoad = AppSettings.load(store);
  final initialSettings = await settingsLoad.timeout(
    const Duration(milliseconds: 800),
    onTimeout: AppSettings.new,
  );
  runApp(
    ProviderScope(
      overrides: [
        keyValueStoreProvider.overrideWithValue(store),
        initialAppSettingsProvider.overrideWithValue(initialSettings),
        initialAppSettingsLoadProvider.overrideWithValue(settingsLoad),
      ],
      child: const MoeApp(),
    ),
  );
}
