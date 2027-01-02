import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/storage/key_value_store.dart';
import '../../features/library/models/cache_limit.dart';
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
    this.swipeSwitchEnabled = true,
    this.bottomNavLocalMusic = false,
    this.miniPlayerCollapsed = false,
    this.lyricTextSize = LyricTextSize.standard,
    this.localOnlineLyricFallback = true,
    this.localOnlineCoverFallback = true,
    this.qualityPreference = AudioQualityPreference.high,
    this.searchAuditionQuality,
    this.cacheLimitBytes = kDefaultCacheLimitBytes,
    this.accountPlaylistsExpanded = true,
    this.downloadWifiOnly = false,
    this.audioEffectsEnabled = false,
    this.audioEffectPresetId = 'flat',
    this.audioEffectWidth = 1.0,
    this.audioEffectLimiter = true,
  });

  final ThemeMode themeMode;
  final KesongThemeStyle themeStyle;
  final bool hapticsEnabled;
  final bool reduceMotion;

  /// 是否允许在底栏页面之间左右滑动切换。
  final bool swipeSwitchEnabled;

  /// 底栏是否显示「本地音乐」第三项（发现 / 本地 / 我的）；默认关闭。
  final bool bottomNavLocalMusic;

  /// 迷你播放条是否收起为右下角唱片；手动操作后跨页面与冷启动保持。
  final bool miniPlayerCollapsed;
  final LyricTextSize lyricTextSize;

  /// 本地音乐没有内嵌歌词/同名 lrc 时，是否按歌名歌手匹配在线歌词。
  final bool localOnlineLyricFallback;

  /// 本地音乐没有内嵌/同目录封面时，是否按歌名歌手匹配在线封面。
  final bool localOnlineCoverFallback;
  final AudioQualityPreference qualityPreference;

  /// 搜索页单独设置的播放音质；null 表示跟随全局 [qualityPreference]。
  final AudioQualityPreference? searchAuditionQuality;

  /// 自动缓存上限（字节），只限制边听边缓存的自动缓存。
  final int cacheLimitBytes;

  /// 「我的」页账号歌单分区是否展开。
  final bool accountPlaylistsExpanded;

  /// 批量离线下载是否只在 Wi-Fi（含有线网络）下进行。
  final bool downloadWifiOnly;

  /// 音效主开关（平滑旁路；关闭时完全透传）。
  final bool audioEffectsEnabled;

  /// 当前选中的音效预设 id（内置或自定义）。
  final String audioEffectPresetId;

  /// 当前声场宽度（0..1.5，1 为原样），与音效草稿保持同步。
  final double audioEffectWidth;

  /// 峰值限幅开关，与音效草稿保持同步。
  final bool audioEffectLimiter;

  static const Object _unsetSearchAudition = Object();

  AppSettings copyWith({
    ThemeMode? themeMode,
    KesongThemeStyle? themeStyle,
    bool? hapticsEnabled,
    bool? reduceMotion,
    bool? swipeSwitchEnabled,
    bool? bottomNavLocalMusic,
    bool? miniPlayerCollapsed,
    LyricTextSize? lyricTextSize,
    bool? localOnlineLyricFallback,
    bool? localOnlineCoverFallback,
    AudioQualityPreference? qualityPreference,
    Object? searchAuditionQuality = _unsetSearchAudition,
    int? cacheLimitBytes,
    bool? accountPlaylistsExpanded,
    bool? downloadWifiOnly,
    bool? audioEffectsEnabled,
    String? audioEffectPresetId,
    double? audioEffectWidth,
    bool? audioEffectLimiter,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      themeStyle: themeStyle ?? this.themeStyle,
      hapticsEnabled: hapticsEnabled ?? this.hapticsEnabled,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      swipeSwitchEnabled: swipeSwitchEnabled ?? this.swipeSwitchEnabled,
      bottomNavLocalMusic: bottomNavLocalMusic ?? this.bottomNavLocalMusic,
      miniPlayerCollapsed: miniPlayerCollapsed ?? this.miniPlayerCollapsed,
      lyricTextSize: lyricTextSize ?? this.lyricTextSize,
      localOnlineLyricFallback:
          localOnlineLyricFallback ?? this.localOnlineLyricFallback,
      localOnlineCoverFallback:
          localOnlineCoverFallback ?? this.localOnlineCoverFallback,
      qualityPreference: qualityPreference ?? this.qualityPreference,
      searchAuditionQuality:
          identical(searchAuditionQuality, _unsetSearchAudition)
          ? this.searchAuditionQuality
          : searchAuditionQuality as AudioQualityPreference?,
      cacheLimitBytes: cacheLimitBytes ?? this.cacheLimitBytes,
      accountPlaylistsExpanded:
          accountPlaylistsExpanded ?? this.accountPlaylistsExpanded,
      downloadWifiOnly: downloadWifiOnly ?? this.downloadWifiOnly,
      audioEffectsEnabled: audioEffectsEnabled ?? this.audioEffectsEnabled,
      audioEffectPresetId: audioEffectPresetId ?? this.audioEffectPresetId,
      audioEffectWidth: audioEffectWidth ?? this.audioEffectWidth,
      audioEffectLimiter: audioEffectLimiter ?? this.audioEffectLimiter,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'themeMode': themeMode.name,
    'themeStyle': themeStyle.name,
    'hapticsEnabled': hapticsEnabled,
    'reduceMotion': reduceMotion,
    'swipeSwitchEnabled': swipeSwitchEnabled,
    'bottomNavLocalMusic': bottomNavLocalMusic,
    'miniPlayerCollapsed': miniPlayerCollapsed,
    'lyricTextSize': lyricTextSize.name,
    'localOnlineLyricFallback': localOnlineLyricFallback,
    'localOnlineCoverFallback': localOnlineCoverFallback,
    'qualityPreference': qualityPreference.name,
    'searchAuditionQuality': searchAuditionQuality?.name,
    'cacheLimitBytes': cacheLimitBytes,
    'accountPlaylistsExpanded': accountPlaylistsExpanded,
    'downloadWifiOnly': downloadWifiOnly,
    'audioEffectsEnabled': audioEffectsEnabled,
    'audioEffectPresetId': audioEffectPresetId,
    'audioEffectWidth': audioEffectWidth,
    'audioEffectLimiter': audioEffectLimiter,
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
    final swipeSwitch = json['swipeSwitchEnabled'];
    final bottomNavLocal = json['bottomNavLocalMusic'];
    final miniCollapsed = json['miniPlayerCollapsed'];
    final localOnlineLyric = json['localOnlineLyricFallback'];
    final localOnlineCover = json['localOnlineCoverFallback'];
    final playlistsExpanded = json['accountPlaylistsExpanded'];
    final downloadWifiOnly = json['downloadWifiOnly'];
    final effectsEnabled = json['audioEffectsEnabled'];
    final effectPreset = json['audioEffectPresetId'];
    final effectWidth = json['audioEffectWidth'];
    final effectLimiter = json['audioEffectLimiter'];
    final searchAudition = AudioQualityPreference.tryFromName(
      json['searchAuditionQuality'],
    );
    return AppSettings(
      themeMode: themeMode ?? ThemeMode.system,
      themeStyle: KesongThemeStyle.fromName(json['themeStyle']),
      hapticsEnabled: haptics is bool ? haptics : true,
      reduceMotion: reduceMotion is bool ? reduceMotion : false,
      swipeSwitchEnabled: swipeSwitch is bool ? swipeSwitch : true,
      bottomNavLocalMusic: bottomNavLocal is bool ? bottomNavLocal : false,
      miniPlayerCollapsed: miniCollapsed is bool ? miniCollapsed : false,
      lyricTextSize: LyricTextSize.fromName(json['lyricTextSize']),
      localOnlineLyricFallback: localOnlineLyric is bool
          ? localOnlineLyric
          : true,
      localOnlineCoverFallback: localOnlineCover is bool
          ? localOnlineCover
          : true,
      qualityPreference: AudioQualityPreference.fromName(
        json['qualityPreference'],
      ),
      searchAuditionQuality: searchAudition,
      cacheLimitBytes: normalizeCacheLimitBytes(json['cacheLimitBytes']),
      accountPlaylistsExpanded: playlistsExpanded is bool
          ? playlistsExpanded
          : true,
      downloadWifiOnly: downloadWifiOnly is bool ? downloadWifiOnly : false,
      audioEffectsEnabled: effectsEnabled is bool ? effectsEnabled : false,
      audioEffectPresetId:
          effectPreset is String && effectPreset.trim().isNotEmpty
          ? effectPreset
          : 'flat',
      audioEffectWidth: effectWidth is num && effectWidth.isFinite
          ? effectWidth.toDouble().clamp(0.0, 1.5).toDouble()
          : 1.0,
      audioEffectLimiter: effectLimiter is bool ? effectLimiter : true,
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
        other.swipeSwitchEnabled == swipeSwitchEnabled &&
        other.bottomNavLocalMusic == bottomNavLocalMusic &&
        other.miniPlayerCollapsed == miniPlayerCollapsed &&
        other.lyricTextSize == lyricTextSize &&
        other.localOnlineLyricFallback == localOnlineLyricFallback &&
        other.localOnlineCoverFallback == localOnlineCoverFallback &&
        other.qualityPreference == qualityPreference &&
        other.searchAuditionQuality == searchAuditionQuality &&
        other.cacheLimitBytes == cacheLimitBytes &&
        other.accountPlaylistsExpanded == accountPlaylistsExpanded &&
        other.downloadWifiOnly == downloadWifiOnly &&
        other.audioEffectsEnabled == audioEffectsEnabled &&
        other.audioEffectPresetId == audioEffectPresetId &&
        other.audioEffectWidth == audioEffectWidth &&
        other.audioEffectLimiter == audioEffectLimiter;
  }

  @override
  int get hashCode => Object.hash(
    themeMode,
    themeStyle,
    hapticsEnabled,
    reduceMotion,
    swipeSwitchEnabled,
    bottomNavLocalMusic,
    miniPlayerCollapsed,
    lyricTextSize,
    localOnlineLyricFallback,
    localOnlineCoverFallback,
    qualityPreference,
    searchAuditionQuality,
    cacheLimitBytes,
    accountPlaylistsExpanded,
    downloadWifiOnly,
    audioEffectsEnabled,
    audioEffectPresetId,
    audioEffectWidth,
    audioEffectLimiter,
  );
}

/// 启动时在 runApp 之前从本地读出的设置，避免首帧主题闪烁。
final initialAppSettingsProvider = Provider<AppSettings>(
  (ref) => const AppSettings(),
);

/// 后台仍未完成的启动读取。首帧预读超时时，等它返回后再补挂本地设置；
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

  void setSwipeSwitchEnabled(bool enabled) {
    if (state.swipeSwitchEnabled == enabled) return;
    _userChanged = true;
    state = state.copyWith(swipeSwitchEnabled: enabled);
    _persist();
  }

  void setBottomNavLocalMusic(bool enabled) {
    if (state.bottomNavLocalMusic == enabled) return;
    _userChanged = true;
    state = state.copyWith(bottomNavLocalMusic: enabled);
    _persist();
  }

  void setMiniPlayerCollapsed(bool collapsed) {
    if (state.miniPlayerCollapsed == collapsed) return;
    _userChanged = true;
    state = state.copyWith(miniPlayerCollapsed: collapsed);
    _persist();
  }

  void setLyricTextSize(LyricTextSize size) {
    if (state.lyricTextSize == size) return;
    _userChanged = true;
    state = state.copyWith(lyricTextSize: size);
    _persist();
  }

  void setLocalOnlineLyricFallback(bool enabled) {
    if (state.localOnlineLyricFallback == enabled) return;
    _userChanged = true;
    state = state.copyWith(localOnlineLyricFallback: enabled);
    _persist();
  }

  void setLocalOnlineCoverFallback(bool enabled) {
    if (state.localOnlineCoverFallback == enabled) return;
    _userChanged = true;
    state = state.copyWith(localOnlineCoverFallback: enabled);
    _persist();
  }

  void setQualityPreference(AudioQualityPreference preference) {
    if (state.qualityPreference == preference) return;
    _userChanged = true;
    state = state.copyWith(qualityPreference: preference);
    _persist();
  }

  /// 搜索页单独设置的播放音质；传 null 恢复跟随全局设置。
  void setSearchAuditionQuality(AudioQualityPreference? preference) {
    if (state.searchAuditionQuality == preference) return;
    _userChanged = true;
    state = state.copyWith(searchAuditionQuality: preference);
    _persist();
  }

  void setCacheLimitBytes(int bytes) {
    final normalized = normalizeCacheLimitBytes(bytes);
    if (state.cacheLimitBytes == normalized) return;
    _userChanged = true;
    state = state.copyWith(cacheLimitBytes: normalized);
    _persist();
  }

  void setAccountPlaylistsExpanded(bool expanded) {
    if (state.accountPlaylistsExpanded == expanded) return;
    _userChanged = true;
    state = state.copyWith(accountPlaylistsExpanded: expanded);
    _persist();
  }

  void setDownloadWifiOnly(bool enabled) {
    if (state.downloadWifiOnly == enabled) return;
    _userChanged = true;
    state = state.copyWith(downloadWifiOnly: enabled);
    _persist();
  }

  /// 音效控制器同步主开关 / 预设 / 宽度 / 限幅，合并成一次写盘。
  void syncAudioEffectSettings({
    bool? enabled,
    String? presetId,
    double? width,
    bool? limiter,
  }) {
    final next = state.copyWith(
      audioEffectsEnabled: enabled,
      audioEffectPresetId: presetId,
      audioEffectWidth: width,
      audioEffectLimiter: limiter,
    );
    if (next == state) return;
    _userChanged = true;
    state = next;
    _persist();
  }
}
