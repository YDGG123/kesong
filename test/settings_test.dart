import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/player/models/quality_preference.dart';

void main() {
  group('AppSettings 持久化', () {
    test('从存储里的 JSON 还原全部设置', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'dark',
        'themeStyle': 'jelly',
        'hapticsEnabled': false,
        'reduceMotion': true,
        'lyricTextSize': 'large',
        'qualityPreference': 'high',
      });

      final loaded = await AppSettings.load(store);
      expect(
        loaded,
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: MoeThemeStyle.jelly,
          hapticsEnabled: false,
          reduceMotion: true,
          lyricTextSize: LyricTextSize.large,
          qualityPreference: AudioQualityPreference.high,
        ),
      );
    });

    test('旧设置没有 themeStyle 或值未知时回退奶油烘焙', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'light',
        'themeStyle': 'neon',
      });
      final loaded = await AppSettings.load(store);
      expect(loaded.themeMode, ThemeMode.light);
      expect(loaded.themeStyle, MoeThemeStyle.cream);

      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'light',
      });
      expect((await AppSettings.load(store)).themeStyle, MoeThemeStyle.cream);
    });

    test('没存过或 JSON 损坏时回到默认设置，不抛异常', () async {
      final store = MemoryKeyValueStore();
      expect(await AppSettings.load(store), const AppSettings());

      store.values[kAppSettingsKey] = '{not valid json';
      expect(await AppSettings.load(store), const AppSettings());
    });

    test('字段类型不对或枚举值未知时逐项回退默认', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'neon',
        'themeStyle': 'glitter',
        'hapticsEnabled': 'yes',
        'reduceMotion': 3,
        'lyricTextSize': 'huge',
        'qualityPreference': 'ultra',
      });

      final loaded = await AppSettings.load(store);
      expect(loaded, const AppSettings());
    });

    test('存储里是数组而不是对象时也回到默认设置', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = '[1, 2, 3]';
      expect(await AppSettings.load(store), const AppSettings());
    });

    test('启动前预读的设置会作为 Notifier 初始状态', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'light',
        'hapticsEnabled': true,
        'reduceMotion': true,
        'lyricTextSize': 'compact',
      });
      final initial = await AppSettings.load(store);
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          initialAppSettingsProvider.overrideWithValue(initial),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(appSettingsProvider), initial);
      expect(container.read(appSettingsProvider).lyricTextSize.scale, 0.9);
    });

    test('修改主题、触感、动效、歌词字号都会落盘并可重新读出', () async {
      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);

      final notifier = container.read(appSettingsProvider.notifier);
      notifier.setThemeMode(ThemeMode.dark);
      notifier.setThemeStyle(MoeThemeStyle.jelly);
      notifier.setHapticsEnabled(false);
      notifier.setReduceMotion(true);
      notifier.setLyricTextSize(LyricTextSize.large);
      notifier.setQualityPreference(AudioQualityPreference.standard);
      await Future<void>.delayed(Duration.zero);

      final raw = store.values[kAppSettingsKey];
      expect(raw, isNotNull);
      expect(
        await AppSettings.load(store),
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: MoeThemeStyle.jelly,
          hapticsEnabled: false,
          reduceMotion: true,
          lyricTextSize: LyricTextSize.large,
          qualityPreference: AudioQualityPreference.standard,
        ),
      );
      // 同一个风格重复设置不重复写盘，切回奶油烘焙会落盘。
      notifier.setThemeStyle(MoeThemeStyle.jelly);
      notifier.setThemeStyle(MoeThemeStyle.cream);
      await Future<void>.delayed(Duration.zero);
      expect((await AppSettings.load(store)).themeStyle, MoeThemeStyle.cream);
    });

    test('迟到的本地设置会补挂，但不会覆盖用户刚改过的设置', () {
      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(appSettingsProvider.notifier);

      notifier.adoptLoaded(
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: MoeThemeStyle.jelly,
        ),
      );
      expect(
        container.read(appSettingsProvider).themeStyle,
        MoeThemeStyle.jelly,
      );
      expect(container.read(appSettingsProvider).themeMode, ThemeMode.dark);

      notifier.setThemeStyle(MoeThemeStyle.cream);
      notifier.adoptLoaded(
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: MoeThemeStyle.jelly,
        ),
      );
      expect(
        container.read(appSettingsProvider).themeStyle,
        MoeThemeStyle.cream,
      );
      expect(container.read(appSettingsProvider).themeMode, ThemeMode.dark);
    });

    test('歌词字号档位倍率与未知名称回退', () {
      expect(LyricTextSize.compact.scale, 0.9);
      expect(LyricTextSize.standard.scale, 1.0);
      expect(LyricTextSize.large.scale, 1.15);
      expect(LyricTextSize.fromName('unknown'), LyricTextSize.standard);
      expect(LyricTextSize.fromName(null), LyricTextSize.standard);
      expect(LyricTextSize.fromName('large'), LyricTextSize.large);
    });
  });
}
