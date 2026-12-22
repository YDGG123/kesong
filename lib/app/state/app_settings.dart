import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/storage/key_value_store.dart';
import '../../features/player/models/quality_preference.dart';
import '../theme/tokens.dart';

const String kAppSettingsKey = 'kesong.settings.v1';

/// 播放页歌词字号档位（不影响系统其他文字，系统字体缩放仍会叠加生效）。
enum LyricTextSize {
  compact('较小', 0.9),
  standard('标准', 1.0),
  large('较大', 1.15);

  const LyricTextSize(this.label, this.scale);

  final String label;
  final double scale;

  static LyricTextSize fromName(Object? name) {
    for (final value in LyricTextSize.values) {
      if (value.name == name) return value;
    }
    return LyricTextSize.standard;
  }
}

/// 外观与体验开关。
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.themeStyle = KesongThemeStyle.cream,
    this.hapticsEnabled = true,
    this.reduceMotion = false,
    this.lyricTextSize = LyricTextSize.standard,
    this.qualityPreference = AudioQualityPreference.lossless,
  });

  final ThemeMode themeMode;
  final KesongThemeStyle themeStyle;
  final bool hapticsEnabled;
  final bool reduceMotion;
  final LyricTextSize lyricTextSize;
  final AudioQualityPreference qualityPreference;

  AppSettings copyWith({
    ThemeMode? themeMode,
    KesongThemeStyle? themeStyle,
    bool? hapticsEnabled,
    bool? reduceMotion,
    LyricTextSize? lyricTextSize,
    AudioQualityPreference? qualityPreference,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      themeStyle: themeStyle ?? this.themeStyle,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      lyricTextSize: lyricTextSize ?? this.lyricTextSize,
      qualityPreference: qualityPreference ?? this.qualityPreference,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'themeMode': themeMode.name,
    'themeStyle': themeStyle.name,
    'hapticsEnabled': hapticsEnabled,
    'reduceMotion': reduceMotion,
    'lyricTextSize': lyricTextSize.name,
    'qualityPreference': qualityPreference.name,
  };

  /// 宽松解析：字段缺失、类型不对或主题名未知都回退默认值，不因为脏数据崩溃。
  factory AppSettings.fromJson(Object? json) {
    if (json is! Map) return const AppSettings();
    final themeName = json['themeMode'];
    ThemeMode? themeMode;
    for (final mode in ThemeMode.values) {
      if (mode.name == themeName) {
        themeMode = mode;
        break;
      }
    }
    final haptics = json['hapticsEnabled'];
    final reduceMotion = json['reduceMotion'];
    return AppSettings(
      themeMode: themeMode ?? ThemeMode.system,
      themeStyle: KesongThemeStyle.fromName(json['themeStyle']),
      hapticsEnabled: haptics is bool ? haptics : true,
      reduceMotion: reduceMotion is bool ? reduceMotion : false,
      lyricTextSize: LyricTextSize.fromName(json['lyricTextSize']),
      qualityPreference: AudioQualityPreference.fromName(
        json['qualityPreference'],
      ),
    );
  }

  static Future<AppSettings> load(
    KeyValueStore store, {
    String key = kAppSettingsKey,
  }) async {
    try {
      final raw = await store.getString(key);
      if (raw == null || raw.trim().isEmpty) return const AppSettings();
      return AppSettings.fromJson(jsonDecode(raw));
    } on Object {
      return const AppSettings();
    }
  }

  Future<void> save(KeyValueStore store, {String key = kAppSettingsKey}) {
    return store.setString(key, jsonEncode(toJson()));
  }

  @override
  bool operator ==(Object other) {
    return other is AppSettings &&
        other.themeMode == themeMode &&
        other.themeStyle == themeStyle &&
        other.hapticsEnabled == hapticsEnabled &&
        other.reduceMotion == reduceMotion &&
        other.lyricTextSize == lyricTextSize &&
        other.qualityPreference == qualityPreference;
  }

  @override
  int get hashCode => Object.hash(
    themeMode,
    themeStyle,
    hapticsEnabled,
    reduceMotion,
    lyricTextSize,
    qualityPreference,
  );
}

/// 启动时在 runApp 之前从本地读出的设置，避免首帧主题闪烁。
final initialAppSettingsProvider = Provider<AppSettings>(
  (ref) => const AppSettings(),
);

/// 后台仍未完成的启动读取。
final initialAppSettingsLoadProvider = Provider<Future<AppSettings>?>(
  (ref) => null,
);

final appSettingsProvider = NotifierProvider<AppSettingsNotifier, AppSettings>(
  AppSettingsNotifier.new,
);

class AppSettingsNotifier extends Notifier<AppSettings> {
  bool _userChanged = false;

  @override
  AppSettings build() => ref.read(initialAppSettingsProvider);

  void _persist() {
    final store = ref.read(keyValueStoreProvider);
    unawaited(state.save(store));
  }

  /// 首帧之后迟到的本地设置：用户已经手动改过任何设置就不覆盖。
  void adoptLoaded(AppSettings loaded) {
    if (_userChanged || loaded == state) return;
    state = loaded;
  }

  void setThemeMode(ThemeMode mode) {
    if (state.themeMode == mode) return;
    _userChanged = true;
    state = state.copyWith(themeMode: mode);
    _persist();
  }

  void setThemeStyle(KesongThemeStyle style) {
    if (state.themeStyle == style) return;
    _userChanged = true;
    state = state.copyWith(themeStyle: style);
    _persist();
  }

  void setHapticsEnabled(bool enabled) {
    if (state.hapticsEnabled == enabled) return;
    _userChanged = true;
    state = state.copyWith(hapticsEnabled: enabled);
    _persist();
  }

  void setReduceMotion(bool enabled) {
    if (state.reduceMotion == enabled) return;
    _userChanged = true;
    state = state.copyWith(reduceMotion: enabled);
    _persist();
  }

  void setLyricTextSize(LyricTextSize size) {
    if (state.lyricTextSize == size) return;
    _userChanged = true;
    state = state.copyWith(lyricTextSize: size);
    _persist();
  }

  void setQualityPreference(AudioQualityPreference preference) {
    if (state.qualityPreference == preference) return;
    _userChanged = true;
    state = state.copyWith(qualityPreference: preference);
    _persist();
  }
}
