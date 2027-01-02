import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:kesong/app/state/app_settings.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/contact_links.dart';
import 'package:kesong/core/project_links.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/features/library/models/cache_limit.dart';
import 'package:kesong/features/player/models/quality_preference.dart';

void main() {
  group('官方 QQ 群联系方式', () {
    test('分享链接是 https，且 busi_data 里的群号与展示群号一致', () {
      final uri = Uri.parse(kKesongQqGroupUrl);
      expect(uri.scheme, 'https');
      expect(uri.host, 'qun.qq.com');
      final busiData = uri.queryParameters['busi_data'];
      expect(busiData, isNotNull);
      final decoded = jsonDecode(
        utf8.decode(base64Decode(busiData!)),
      ) as Map<String, dynamic>;
      expect(decoded['groupCode'], kKesongQqGroupNumber);
      expect(kKesongQqGroupName, '可颂音乐的面包房');
      expect(kKesongQqGroupNumber, '1138822027');
    });
  });

  group('新用户默认音质', () {
    test('默认走 320K 高品优先，存盘值缺失或未知时也回到高品', () {
      expect(
        const AppSettings().qualityPreference,
        AudioQualityPreference.high,
      );
      expect(
        AppSettings.fromJson(<String, Object?>{}).qualityPreference,
        AudioQualityPreference.high,
      );
      expect(
        AudioQualityPreference.fromName('unknown'),
        AudioQualityPreference.high,
      );
    });
  });

  group('可颂音乐官网地址', () {
    test('指向 https 官网根地址', () {
      final website = Uri.parse(kKesongWebsiteUrl);
      expect(website.scheme, 'https');
      expect(website.host, 'ydgg123.cv');
      expect(website.path, '/');
    });
  });

  group('开源主页仓库地址', () {
    test('GitHub 与 Gitee 都指向公开的 kesong 仓库', () {
      final github = Uri.parse(kKesongGitHubUrl);
      expect(github.scheme, 'https');
      expect(github.host, 'github.com');
      expect(github.pathSegments, <String>['YDGG123', 'kesong']);
      final gitee = Uri.parse(kKesongGiteeUrl);
      expect(gitee.scheme, 'https');
      expect(gitee.host, 'gitee.com');
      expect(gitee.pathSegments, <String>['DsgGyida', 'kesong']);
    });
  });

  group('搜索播放音质设置', () {
    test('默认跟随全局；copyWith 可设置、可清回 null 且不影响全局音质', () {
      const initial = AppSettings(
        qualityPreference: AudioQualityPreference.lossless,
      );
      expect(initial.searchAuditionQuality, isNull);

      final standard = initial.copyWith(
        searchAuditionQuality: AudioQualityPreference.standard,
      );
      expect(standard.searchAuditionQuality, AudioQualityPreference.standard);
      expect(standard.qualityPreference, AudioQualityPreference.lossless);

      final follow = standard.copyWith(searchAuditionQuality: null);
      expect(follow.searchAuditionQuality, isNull);
      expect(follow.qualityPreference, AudioQualityPreference.lossless);
    });

    test('宽松解析：旧数据缺失回退跟随全局，未知/错误类型也回退 null', () {
      expect(
        AppSettings.fromJson(<String, Object?>{}).searchAuditionQuality,
        isNull,
      );
      expect(
        AppSettings.fromJson(<String, Object?>{
          'searchAuditionQuality': 'standard',
        }).searchAuditionQuality,
        AudioQualityPreference.standard,
      );
      expect(
        AppSettings.fromJson(<String, Object?>{
          'searchAuditionQuality': 'ultra',
        }).searchAuditionQuality,
        isNull,
      );
      expect(
        AppSettings.fromJson(<String, Object?>{'searchAuditionQuality': 320})
            .searchAuditionQuality,
        isNull,
      );
    });

    test('持久化写入与读取回到原值；通知器可切换并清回跟随', () async {
      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(appSettingsProvider.notifier);
      notifier.setSearchAuditionQuality(AudioQualityPreference.lossless);
      expect(
        container.read(appSettingsProvider).searchAuditionQuality,
        AudioQualityPreference.lossless,
      );
      await Future<void>.delayed(Duration.zero);
      final loaded = await AppSettings.load(store);
      expect(loaded.searchAuditionQuality, AudioQualityPreference.lossless);

      notifier.setSearchAuditionQuality(null);
      await Future<void>.delayed(Duration.zero);
      expect((await AppSettings.load(store)).searchAuditionQuality, isNull);
      expect(
        container.read(appSettingsProvider).qualityPreference,
        AudioQualityPreference.high,
      );
    });
  });

  group('AppSettings 持久化', () {
    test('从存储里的 JSON 还原全部设置', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'dark',
        'themeStyle': 'jelly',
        'hapticsEnabled': false,
        'reduceMotion': true,
        'swipeSwitchEnabled': false,
        'lyricTextSize': 'large',
        'qualityPreference': 'high',
        'cacheLimitBytes': 8 * 1024 * 1024 * 1024,
        'accountPlaylistsExpanded': false,
      });

      final loaded = await AppSettings.load(store);
      expect(
        loaded,
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: KesongThemeStyle.jelly,
          hapticsEnabled: false,
          reduceMotion: true,
          swipeSwitchEnabled: false,
          lyricTextSize: LyricTextSize.large,
          qualityPreference: AudioQualityPreference.high,
          cacheLimitBytes: 8 * 1024 * 1024 * 1024,
          accountPlaylistsExpanded: false,
        ),
      );
    });

    test('迷你播放条收起偏好默认展开，可持久化并宽松解析', () async {
      expect(const AppSettings().miniPlayerCollapsed, isFalse);
      expect(
        AppSettings.fromJson(<String, Object?>{}).miniPlayerCollapsed,
        isFalse,
      );
      expect(
        AppSettings.fromJson(<String, Object?>{'miniPlayerCollapsed': 'yes'})
            .miniPlayerCollapsed,
        isFalse,
      );
      expect(
        AppSettings.fromJson(<String, Object?>{'miniPlayerCollapsed': true})
            .miniPlayerCollapsed,
        isTrue,
      );

      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      container.read(appSettingsProvider.notifier).setMiniPlayerCollapsed(true);
      expect(container.read(appSettingsProvider).miniPlayerCollapsed, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect((await AppSettings.load(store)).miniPlayerCollapsed, isTrue);

      container
          .read(appSettingsProvider.notifier)
          .setMiniPlayerCollapsed(false);
      await Future<void>.delayed(Duration.zero);
      expect((await AppSettings.load(store)).miniPlayerCollapsed, isFalse);
    });

    test('旧设置没有滑动切页开关时默认开启，类型不对也回退开启', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'light',
      });
      expect((await AppSettings.load(store)).swipeSwitchEnabled, isTrue);

      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'swipeSwitchEnabled': 'off',
      });
      expect((await AppSettings.load(store)).swipeSwitchEnabled, isTrue);
    });

    test('旧设置没有 themeStyle 或值未知时回退奶油烘焙', () async {
      final store = MemoryKeyValueStore();
      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'light',
        'themeStyle': 'neon',
      });
      final loaded = await AppSettings.load(store);
      expect(loaded.themeMode, ThemeMode.light);
      expect(loaded.themeStyle, KesongThemeStyle.cream);

      store.values[kAppSettingsKey] = jsonEncode(<String, Object?>{
        'themeMode': 'light',
      });
      expect(
        (await AppSettings.load(store)).themeStyle,
        KesongThemeStyle.cream,
      );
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
        'cacheLimitBytes': 12345,
        'accountPlaylistsExpanded': 'folded',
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
      notifier.setThemeStyle(KesongThemeStyle.jelly);
      notifier.setHapticsEnabled(false);
      notifier.setReduceMotion(true);
      notifier.setSwipeSwitchEnabled(false);
      notifier.setLyricTextSize(LyricTextSize.large);
      notifier.setQualityPreference(AudioQualityPreference.standard);
      await Future<void>.delayed(Duration.zero);

      final raw = store.values[kAppSettingsKey];
      expect(raw, isNotNull);
      expect(
        await AppSettings.load(store),
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: KesongThemeStyle.jelly,
          hapticsEnabled: false,
          reduceMotion: true,
          swipeSwitchEnabled: false,
          lyricTextSize: LyricTextSize.large,
          qualityPreference: AudioQualityPreference.standard,
        ),
      );
      // 同一个风格重复设置不重复写盘，切回奶油烘焙会落盘。
      notifier.setThemeStyle(KesongThemeStyle.jelly);
      notifier.setThemeStyle(KesongThemeStyle.cream);
      await Future<void>.delayed(Duration.zero);
      expect(
        (await AppSettings.load(store)).themeStyle,
        KesongThemeStyle.cream,
      );
    });

    test('自动缓存上限与账号歌单展开状态会落盘，非法容量回到默认 2GB', () async {
      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [keyValueStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container.dispose);
      final notifier = container.read(appSettingsProvider.notifier);

      notifier.setCacheLimitBytes(8 * 1024 * 1024 * 1024);
      notifier.setAccountPlaylistsExpanded(false);
      await Future<void>.delayed(Duration.zero);

      var loaded = await AppSettings.load(store);
      expect(loaded.cacheLimitBytes, 8 * 1024 * 1024 * 1024);
      expect(loaded.accountPlaylistsExpanded, isFalse);

      notifier.setCacheLimitBytes(12345);
      await Future<void>.delayed(Duration.zero);
      loaded = await AppSettings.load(store);
      expect(loaded.cacheLimitBytes, kDefaultCacheLimitBytes);
      expect(loaded.accountPlaylistsExpanded, isFalse);

      notifier.setAccountPlaylistsExpanded(true);
      await Future<void>.delayed(Duration.zero);
      expect((await AppSettings.load(store)).accountPlaylistsExpanded, isTrue);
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
          themeStyle: KesongThemeStyle.jelly,
        ),
      );
      expect(
        container.read(appSettingsProvider).themeStyle,
        KesongThemeStyle.jelly,
      );
      expect(container.read(appSettingsProvider).themeMode, ThemeMode.dark);

      notifier.setThemeStyle(KesongThemeStyle.cream);
      notifier.adoptLoaded(
        const AppSettings(
          themeMode: ThemeMode.dark,
          themeStyle: KesongThemeStyle.jelly,
        ),
      );
      expect(
        container.read(appSettingsProvider).themeStyle,
        KesongThemeStyle.cream,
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
