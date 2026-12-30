import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, Platform;

import 'package:crypto/crypto.dart';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/app_info.dart';
import '../../audio_effects/audio_effect_plugin_data.dart';
import '../../player/data/community_resolvers.dart';
import '../../player/data/source_models.dart';
import '../../player/data/source_registry.dart';
import '../../player/models/source_descriptor.dart';
import '../../player/models/track.dart';
import '../../player/player_controller.dart';
import '../auth/plugin_account_manager.dart';
import '../auth/plugin_account_store.dart';
import '../auth/plugin_risk_verify.dart';
import '../auth/plugin_web_session.dart';
import '../capabilities/host_bridge.dart';
import '../capabilities/plugin_cookies.dart';
import '../capabilities/plugin_http_transport.dart';
import '../capabilities/plugin_secrets.dart';
import '../capabilities/plugin_source_adapter.dart';
import '../lx/lx_js_shim.dart';
import '../lx/lx_network_guard.dart';
import '../lx/lx_script_meta.dart';
import '../lx/lx_script_probe.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import '../models/plugin_record.dart';
import '../models/plugin_signature.dart';
import '../runtime/plugin_runtime.dart';
import '../runtime/quickjs_plugin_runtime.dart';
import 'plugin_package.dart';
import 'plugin_repository.dart';
import 'plugin_storage_fs.dart';
import '../../../core/diagnostics/kesong_log.dart';

/// 设备信息快照（注入 host.device）。
@immutable
class PluginDeviceInfo {
  const PluginDeviceInfo({
    required this.platform,
    required this.osVersion,
    required this.language,
    required this.appVersion,
  });

  final String platform;
  final String osVersion;
  final String language;
  final String appVersion;
}

PluginDeviceInfo _defaultDeviceInfo() {
  final platform = defaultTargetPlatform == TargetPlatform.iOS
      ? 'ios'
      : 'android';
  String osVersion = '';
  try {
    osVersion = Platform.operatingSystemVersion;
  } catch (_) {
    osVersion = '';
  }
  return PluginDeviceInfo(
    platform: platform,
    osVersion: osVersion,
    language: 'zh-Hans',
    appVersion: kAppVersion,
  );
}

final pluginDeviceInfoProvider = Provider<PluginDeviceInfo>((ref) {
  return _defaultDeviceInfo();
});

final pluginHostProvider = Provider<KesongPluginHost>((ref) {
  return KesongPluginHost();
});

final pluginStorageFsProvider = Provider<PluginStorageFs>((ref) {
  return IoPluginStorageFs(host: ref.watch(pluginHostProvider));
});

final pluginHttpTransportProvider = Provider<PluginHttpTransport>((ref) {
  return IoPluginHttpTransport();
});

/// 读取待安装的插件包文件（测试可覆盖，避免触发真实磁盘 IO）。
typedef PluginFileReader = Future<Uint8List> Function(String path);

Future<Uint8List> _readPluginPackageFile(String path) async {
  final file = File(path);
  final size = await file.length();
  if (size > PluginPackageLimits.maxPackageBytes) {
    throw const PluginException('too-large', '插件包超过 32 MB 上限，无法安装');
  }
  return file.readAsBytes();
}

final pluginFileReaderProvider = Provider<PluginFileReader>((ref) {
  return _readPluginPackageFile;
});

/// 内置官方插件签名公钥（测试可覆盖为临时密钥对）。
final pluginOfficialKeyProvider = Provider<PluginOfficialKey>((ref) {
  return kOfficialPluginKey;
});

final pluginRepositoryProvider = Provider<PluginRepository>((ref) {
  return PluginRepository(
    store: ref.watch(keyValueStoreProvider),
    fs: ref.watch(pluginStorageFsProvider),
    appVersion: ref.watch(pluginDeviceInfoProvider).appVersion,
    officialKey: ref.watch(pluginOfficialKeyProvider),
  );
});

/// 运行时工厂：生产用 Plan B 原生 QuickJS；测试覆盖为 FakePluginRuntime。
final pluginRuntimeFactoryProvider = Provider<PluginRuntime Function()>((ref) {
  return QuickJsPluginRuntime.new;
});

/// 洛雪兼容网络通道的公网地址守卫（测试可覆盖解析器）。
final pluginLxNetworkGuardProvider = Provider<LxNetworkGuard>((ref) {
  return LxNetworkGuard();
});

/// `host.ui.toast` 的出口；默认不做事，App 层可覆盖为 SnackBar。
final pluginToastSinkProvider =
    Provider<void Function(String pluginName, String text)>((ref) {
      return (_, _) {};
    });

enum PluginStatus { disabled, starting, running, error }

@immutable
class PluginEntryState {
  const PluginEntryState({
    required this.record,
    required this.manifest,
    required this.status,
    this.error,
    this.digestMismatch = false,
  });

  final InstalledPluginRecord record;
  final PluginManifest? manifest;
  final PluginStatus status;

  /// 当前错误提示（error 状态或详情页展示）。
  final String? error;
  final bool digestMismatch;

  String get id => record.id;
  String get name => manifest?.name ?? record.id;
}

/// 洛雪脚本自身的 plugin.log 通常按「音质 × 后端」逐条刷屏，且最终失败摘要已经由
bool shouldMirrorPluginLogToKesongLog({
  required bool isLxScript,
  required String level,
}) => !isLxScript;

@immutable
class PluginManagerState {
  const PluginManagerState({
    this.bootstrapped = false,
    this.entries = const <PluginEntryState>[],
    this.effectsData = const <String, AudioEffectPluginData>{},
  });

  final bool bootstrapped;
  final List<PluginEntryState> entries;

  /// 已启用音效数据插件提供的只读音效数据（key 为插件 id）。
  final Map<String, AudioEffectPluginData> effectsData;

  PluginEntryState? entry(String id) {
    for (final entry in entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  int get runningCount =>
      entries.where((entry) => entry.status == PluginStatus.running).length;
}

final pluginManagerProvider =
    NotifierProvider<PluginManagerNotifier, PluginManagerState>(
      PluginManagerNotifier.new,
    );

/// 插件生命周期管理器：启动/停用/重载/安装/卸载，并把运行中的源写入宿主的
class PluginManagerNotifier extends Notifier<PluginManagerState> {
  final Map<String, PluginEntryState> _entries = <String, PluginEntryState>{};
  final Map<String, _RunningPlugin> _running = <String, _RunningPlugin>{};
  final Map<String, AudioEffectPluginData> _effectsData =
      <String, AudioEffectPluginData>{};
  bool _bootstrapped = false;

  PluginRepository get _repo => ref.read(pluginRepositoryProvider);

  /// 当前全部插件条目（供能力网关等只读查询）。
  List<PluginEntryState> get entries => state.entries;

  @override
  PluginManagerState build() {
    ref.onDispose(() {
      for (final plugin in _running.values.toList()) {
        plugin.disposeDetached();
      }
      _running.clear();
      _effectsData.clear();
    });
    return const PluginManagerState();
  }

  void _emit({bool? bootstrapped}) {
    final list = _entries.values.toList()
      ..sort((a, b) => a.record.installedAt.compareTo(b.record.installedAt));
    state = PluginManagerState(
      bootstrapped: bootstrapped ?? state.bootstrapped,
      entries: List<PluginEntryState>.unmodifiable(list),
      effectsData: Map<String, AudioEffectPluginData>.unmodifiable(
        _effectsData,
      ),
    );
  }

  List<InstalledPluginRecord> _records() =>
      _entries.values.map((entry) => entry.record).toList(growable: false);

  Future<void> _saveRecord(InstalledPluginRecord record) async {
    final list = _records().where((r) => r.id != record.id).toList()
      ..add(record);
    list.sort((a, b) => a.installedAt.compareTo(b.installedAt));
    await _repo.saveRecords(list);
  }

  // ---------- 启动 ----------

  /// App 首帧之后调用：加载记录、校对摘要、按启用顺序串行启动。不阻塞启动流程。
  Future<void> bootstrap() async {
    if (_bootstrapped) return;
    _bootstrapped = true;
    try {
      final repo = _repo;
      await repo.cleanStaging();
      var records = await repo.loadRecords();
      // 已下架的内置官方插件：升级后一次性清掉旧的 bundled 安装及数据。
      for (final record in List<InstalledPluginRecord>.of(records)) {
        if (record.origin.type == 'bundled' &&
            kRetiredBundledPluginIds.contains(record.id)) {
          records = await repo.uninstall(record, records);
        }
      }
      var mutated = false;
      final nextRecords = <InstalledPluginRecord>[];
      final toStart = <String>[];
      for (final record in records) {
        final dir = await repo.pluginDir(record.id);
        final rawManifest = await repo.tryReadManifest(dir);
        final manifest = rawManifest == null
            ? null
            : normalizeLxScriptManifest(rawManifest);
        if (manifest == null) {
          final updated = record.copyWith(
            enabled: false,
            starting: false,
            lastError: '插件文件不完整或已损坏',
          );
          _entries[record.id] = PluginEntryState(
            record: updated,
            manifest: null,
            status: PluginStatus.error,
            error: '插件文件不完整或已损坏',
            digestMismatch: true,
          );
          nextRecords.add(updated);
          mutated = true;
          continue;
        }
        var digest = record.digest;
        try {
          digest = await repo.computeDirDigest(dir);
        } catch (_) {
          digest = record.digest;
        }
        final mismatch = digest != record.approvedDigest;
        if (record.starting) {
          final updated = record.copyWith(
            starting: false,
            digest: digest,
            lastError: '上次启动失败，已暂停',
          );
          _entries[record.id] = PluginEntryState(
            record: updated,
            manifest: manifest,
            status: PluginStatus.error,
            error: '上次启动失败，已暂停',
            digestMismatch: mismatch,
          );
          nextRecords.add(updated);
          mutated = true;
          continue;
        }
        if (mismatch) {
          final updated = record.copyWith(
            enabled: false,
            starting: false,
            digest: digest,
            lastError: '文件已变化，需重新确认',
          );
          _entries[record.id] = PluginEntryState(
            record: updated,
            manifest: manifest,
            status: PluginStatus.error,
            error: '文件已变化，需重新确认',
            digestMismatch: true,
          );
          nextRecords.add(updated);
          mutated = true;
          continue;
        }
        try {
          await repo.verifyInstalledSignature(
            dir: dir,
            manifest: manifest,
            digest: digest,
            record: record,
          );
        } on PluginException catch (error) {
          final message = '签名校验失败：${error.message}';
          final updated = record.copyWith(
            enabled: false,
            starting: false,
            digest: digest,
            lastError: message,
          );
          _entries[record.id] = PluginEntryState(
            record: updated,
            manifest: manifest,
            status: PluginStatus.error,
            error: message,
          );
          nextRecords.add(updated);
          mutated = true;
          continue;
        }
        var updated = record;
        if (record.digest != digest) {
          updated = record.copyWith(digest: digest);
          mutated = true;
        }
        _entries[record.id] = PluginEntryState(
          record: updated,
          manifest: manifest,
          status: PluginStatus.disabled,
        );
        nextRecords.add(updated);
        if (updated.enabled) toStart.add(updated.id);
      }
      if (mutated) {
        await repo.saveRecords(nextRecords);
      }
      for (final id in toStart) {
        final entry = _entries[id];
        if (entry == null || entry.manifest == null) continue;
        await _start(entry.record, entry.manifest!);
      }
      // 等启用插件全部启动完后再标记就绪：发现页/推荐入口把 bootstrapped 当作
      // 启动恢复完成，提前置 true 会在插件还没运行时先闪回默认「私人 FM」卡片。
      _emit(bootstrapped: true);
    } catch (_) {
      _emit(bootstrapped: true);
    }
  }

  final Set<String> _loginFlows = <String>{};

  /// 打开一次登录流程门禁（允许该插件在此期间调用 `host.ui.openWebSession`）。
  void beginLoginFlow(String pluginId) {
    _loginFlows.add(pluginId);
  }

  void endLoginFlow(String pluginId) {
    _loginFlows.remove(pluginId);
  }

  bool isLoginFlowActive(String pluginId) => _loginFlows.contains(pluginId);

  /// 查询某来源注册的能力（未运行的插件或未注册的来源返回 null）。
  RegisteredCapability? sourceCapability(
    String pluginId,
    String sourceId,
    String capability,
  ) {
    final running = _running[pluginId];
    if (running == null) return null;
    return running.registrations[sourceId]?.capability(capability);
  }

  /// 调用某来源的某个能力方法（先校验来源/能力/方法都已注册）。
  Future<Object?> invokeSourceCapability({
    required String pluginId,
    required String sourceId,
    required String capability,
    required String method,
    List<Object?> args = const <Object?>[],
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final running = _running[pluginId];
    if (running == null) {
      throw const PluginException(PluginErrorCodes.pluginStopped, '插件未运行');
    }
    final registration = running.registrations[sourceId];
    if (registration == null) {
      throw const PluginException(
        PluginErrorCodes.invalidArgument,
        '来源未注册或不存在',
      );
    }
    final cap = registration.capabilities[capability];
    if (cap == null || !cap.hasMethod(method)) {
      throw PluginException(
        PluginErrorCodes.unsupported,
        '来源未实现 $capability.$method',
      );
    }
    return running.runtime.invoke(
      sourceId: sourceId,
      capability: capability,
      method: method,
      args: args,
      timeout: timeout,
    );
  }

  /// 纯音效数据插件：不启动 QuickJS，只读加载并校验 `effects.data`。
  Future<void> _startPureEffectsDataPlugin(
    InstalledPluginRecord current,
    PluginManifest manifest,
    PluginRepository repo,
    String dir,
  ) async {
    final id = current.id;
    try {
      final dataPath = manifest.effectsDataPath;
      if (dataPath == null) {
        throw const PluginException(
          'effects-data-invalid',
          '插件未声明 effects.data',
        );
      }
      final raw = await repo.readPluginTextFile(dir, dataPath);
      if (raw == null) {
        throw PluginException('effects-data-missing', '音效数据文件不存在：$dataPath');
      }
      final parsed = parseAudioEffectPluginData(
        raw,
        pluginId: id,
        pluginName: manifest.name,
        pluginVersion: manifest.version,
      );
      if (!parsed.isValid) {
        throw PluginException('effects-data-invalid', parsed.error ?? '音效数据无效');
      }
      final data = parsed.data!;
      _effectsData[id] = data;
      final done = current.copyWith(starting: false, lastError: null);
      _entries[id] = PluginEntryState(
        record: done,
        manifest: manifest,
        status: PluginStatus.running,
      );
      KesongLog.instance.info(
        'plugin',
        'plugin.start.ok',
        message: '${manifest.name} 已加载音效数据',
        fields: <String, Object?>{
          'pluginId': id,
          'pluginName': manifest.name,
          'version': manifest.version,
          'kind': 'effects-data',
          'presets': data.presetCount,
          'corrections': data.corrections.length,
        },
      );
      await _saveRecord(done);
      _emit();
    } catch (error) {
      _effectsData.remove(id);
      final message = error is PluginException
          ? error.message
          : '音效数据加载失败：$error';
      final updated = current.copyWith(
        enabled: false,
        starting: false,
        lastError: message,
      );
      _entries[id] = PluginEntryState(
        record: updated,
        manifest: manifest,
        status: PluginStatus.error,
        error: message,
      );
      KesongLog.instance.error(
        'plugin',
        'plugin.start.failed',
        message: message,
        fields: <String, Object?>{
          'pluginId': id,
          'pluginName': manifest.name,
          'version': manifest.version,
          'kind': 'effects-data',
        },
      );
      await _saveRecord(updated);
      _emit();
    }
  }

  Future<void> _start(
    InstalledPluginRecord record,
    PluginManifest manifest,
  ) async {
    final normalizedManifest = normalizeLxScriptManifest(manifest);
    final id = record.id;
    final repo = _repo;
    final existing = _running.remove(id);
    if (existing != null) {
      await existing.dispose();
      _syncRegistries();
    }
    var current = record;
    _effectsData.remove(id);
    try {
      final dir = await repo.pluginDir(id);
      final digest = await repo.computeDirDigest(dir);
      if (digest != current.approvedDigest) {
        final updated = current.copyWith(
          enabled: false,
          starting: false,
          digest: digest,
          lastError: '文件已变化，需重新确认',
        );
        _entries[id] = PluginEntryState(
          record: updated,
          manifest: normalizedManifest,
          status: PluginStatus.error,
          error: '文件已变化，需重新确认',
          digestMismatch: true,
        );
        await _saveRecord(updated);
        _emit();
        return;
      }
      current = current.copyWith(
        digest: digest,
        starting: true,
        lastError: null,
      );
      _entries[id] = PluginEntryState(
        record: current,
        manifest: normalizedManifest,
        status: PluginStatus.starting,
        error: null,
      );
      await _saveRecord(current);
      _emit();

      if (normalizedManifest.isPureEffectsDataPlugin) {
        await _startPureEffectsDataPlugin(
          current,
          normalizedManifest,
          repo,
          dir,
        );
        return;
      }

      final device = ref.read(pluginDeviceInfoProvider);
      final jar = PluginCookieJar(
        initial: PluginCookieJar.decode(
          await repo.readDataText(id, 'cookies.json'),
        ),
      );
      final storage = await repo.readStorage(id);
      final deviceId = await repo.deviceId(id);
      final strings = await _loadLocaleStrings(normalizedManifest, dir);
      final runtime = ref.read(pluginRuntimeFactoryProvider)();

      late final _RunningPlugin running;
      final bridge = HostBridge(
        manifest: normalizedManifest,
        appVersion: device.appVersion,
        platform: device.platform,
        osVersion: device.osVersion,
        language: device.language,
        deviceId: deviceId,
        transport: ref.read(pluginHttpTransportProvider),
        cookies: jar,
        onStorageWrite: (key, value, removed) =>
            running.onStorageWrite(key, value, removed),
        onCookiesChanged: (updatedJar) {
          unawaited(
            repo
                .writeDataTextAtomically(
                  id,
                  'cookies.json',
                  updatedJar.encode(),
                )
                .catchError((_) {}),
          );
        },
        onLog: (level, message) {
          unawaited(
            repo
                .appendLog(id, level: level, message: message)
                .catchError((_) {}),
          );
          if (!shouldMirrorPluginLogToKesongLog(
            isLxScript: normalizedManifest.isLxScript,
            level: level,
          )) {
            return;
          }
          final logLevel = switch (level.toLowerCase()) {
            'debug' => KesongLogLevel.debug,
            'warn' || 'warning' => KesongLogLevel.warn,
            'error' => KesongLogLevel.error,
            _ => KesongLogLevel.info,
          };
          KesongLog.instance.log(
            logLevel,
            'plugin',
            'plugin.log',
            message: message,
            fields: <String, Object?>{
              'pluginId': id,
              'pluginName': normalizedManifest.name,
            },
          );
        },
        onToast: (text) {
          try {
            ref.read(pluginToastSinkProvider)(normalizedManifest.name, text);
          } catch (_) {}
        },
        secrets: ref.read(pluginSecretsStoreProvider),
        openWebSession: (options) =>
            ref.read(pluginWebSessionProvider).open(options),
        riskVerify: (txAppId) => ref.read(pluginRiskVerifyProvider)(txAppId),
        isLoginFlowActive: () => _loginFlows.contains(id),
        lxAllowHttp: normalizedManifest.isLxScript
            ? current.lxAllowHttp
            : false,
        lxNetworkGuard: ref.read(pluginLxNetworkGuardProvider),
      );

      final guarded = _GuardedRuntime(
        runtime,
        onConsecutiveTimeout: () => unawaited(_handleFatalTimeout(id)),
      );
      running = _RunningPlugin(
        id: id,
        manifest: normalizedManifest,
        runtime: guarded,
        repo: repo,
        storageMirror: Map<String, Object?>.of(storage),
        lxPriority: current.lxPriority,
        onDispose: bridge.dispose,
      );

      late final List<String> playbackQualities;
      try {
        final storedCode = await repo.readCode(normalizedManifest, dir);
        // 洛雪脚本入口是导入时按当时候选规则生成的；升级后按当前配置重建，
        // 避免旧安装继续逐个尝试 flac24bit/hires/master 等重复别名。
        final code = normalizedManifest.isLxScript
            ? (rebuildLxRuntimeCodeForCurrentHost(storedCode, pluginId: id) ??
                  storedCode)
            : storedCode;
        final environment = PluginRuntimeEnvironment(
          pluginId: id,
          pluginVersion: normalizedManifest.version,
          code: code,
          filename: normalizedManifest.main ?? '',
          appVersion: device.appVersion,
          platform: device.platform,
          osVersion: device.osVersion,
          language: device.language,
          deviceId: deviceId,
          storage: storage,
          localeStrings: strings,
        );
        final activation = await guarded.activate(
          environment,
          onHostRequest: bridge.handle,
          timeout: const Duration(seconds: 5),
        );
        _validateActivation(normalizedManifest, activation);
        _registerSources(running, activation);
        playbackQualities = _collectPlaybackQualities(activation);
      } catch (error) {
        await guarded.dispose();
        bridge.dispose();
        final message = error is PluginException
            ? error.message
            : '插件启动失败：$error';
        final updated = current.copyWith(starting: false, lastError: message);
        _entries[id] = PluginEntryState(
          record: updated,
          manifest: normalizedManifest,
          status: PluginStatus.error,
          error: message,
        );
        KesongLog.instance.error(
          'plugin',
          'plugin.start.failed',
          message: message,
          fields: <String, Object?>{
            'pluginId': id,
            'pluginName': normalizedManifest.name,
            'version': normalizedManifest.version,
            'kind': normalizedManifest.kind,
          },
        );
        await _saveRecord(updated);
        _emit();
        return;
      }

      _running[id] = running;
      final done = current.copyWith(
        starting: false,
        lastError: null,
        qualities: playbackQualities,
      );
      _entries[id] = PluginEntryState(
        record: done,
        manifest: normalizedManifest,
        status: PluginStatus.running,
      );
      KesongLog.instance.info(
        'plugin',
        'plugin.start.ok',
        message: '${normalizedManifest.name} 已启动',
        fields: <String, Object?>{
          'pluginId': id,
          'pluginName': normalizedManifest.name,
          'version': normalizedManifest.version,
          'kind': normalizedManifest.kind,
          'qualities': playbackQualities,
          'lxPriority': current.lxPriority,
        },
      );
      await _saveRecord(done);
      _emit();
      _syncRegistries();
    } catch (error) {
      // 目录读取等意外错误
      final message = error is PluginException
          ? error.message
          : '插件启动失败：$error';
      final updated = current.copyWith(starting: false, lastError: message);
      _entries[id] = PluginEntryState(
        record: updated,
        manifest: normalizedManifest,
        status: PluginStatus.error,
        error: message,
      );
      KesongLog.instance.error(
        'plugin',
        'plugin.start.failed',
        message: message,
        fields: <String, Object?>{
          'pluginId': id,
          'pluginName': normalizedManifest.name,
          'version': normalizedManifest.version,
        },
      );
      try {
        await _saveRecord(updated);
      } catch (_) {}
      _emit();
    }
  }

  Future<Map<String, String>> _loadLocaleStrings(
    PluginManifest manifest,
    String dir,
  ) async {
    final localesDir = manifest.locales;
    if (localesDir == null || localesDir.isEmpty) {
      return const <String, String>{};
    }
    final language = ref.read(pluginDeviceInfoProvider).language;
    final candidates = <String>{
      language,
      language.split('-').first,
      'zh-Hans',
      'en',
    };
    for (final candidate in candidates) {
      final bytes = await _repo.readBytes('$dir/$localesDir/$candidate.json');
      if (bytes == null) continue;
      try {
        final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
        if (decoded is Map) {
          final out = <String, String>{};
          decoded.forEach((key, value) {
            if (value is String) out[key.toString()] = value;
          });
          if (out.isNotEmpty) return out;
        }
      } catch (_) {
        continue;
      }
    }
    return const <String, String>{};
  }

  /// 从本次激活注册的 `playback.audio@1` 常量里收集音质声明。
  List<String> _collectPlaybackQualities(PluginActivation activation) {
    final raw = <String>[];
    for (final source in activation.sources) {
      final playback = source.capability('playback.audio@1');
      final qualities = playback?.stringListConstant('qualities');
      if (qualities != null) raw.addAll(qualities);
    }
    return normalizePlaybackQualities(raw);
  }

  void _validateActivation(
    PluginManifest manifest,
    PluginActivation activation,
  ) {
    final declared = <String, PluginSourceDecl>{
      for (final source in manifest.sources) source.id: source,
    };
    if (activation.sources.isEmpty) {
      throw const PluginException(PluginErrorCodes.script, '插件没有向宿主注册任何来源');
    }
    final seen = <String>{};
    for (final registered in activation.sources) {
      if (!seen.add(registered.id)) {
        throw PluginException(
          PluginErrorCodes.script,
          '来源重复注册：${registered.id}',
        );
      }
      final decl = declared[registered.id];
      if (decl == null) {
        throw PluginException(
          PluginErrorCodes.script,
          '注册了清单未声明的来源：${registered.id}',
        );
      }
      final registeredKnown = registered.capabilities.keys
          .where(kKnownHostCapabilities.contains)
          .toSet();
      final required = decl.requires.toSet();
      if (registeredKnown.isEmpty) {
        throw PluginException(
          PluginErrorCodes.script,
          '来源「${decl.name}」没有注册任何可用能力',
        );
      }
      final missing = required.difference(registeredKnown);
      final extra = registeredKnown.difference(required);
      if (missing.isNotEmpty || extra.isNotEmpty) {
        final parts = <String>[
          if (missing.isNotEmpty) '缺少 ${missing.join('、')}',
          if (extra.isNotEmpty) '多出 ${extra.join('、')}',
        ];
        throw PluginException(
          PluginErrorCodes.script,
          '来源「${decl.name}」注册的能力与清单 requires 不一致（${parts.join('；')}）',
        );
      }
    }
    final missingSources = declared.keys.toSet().difference(seen);
    if (missingSources.isNotEmpty) {
      throw PluginException(
        PluginErrorCodes.script,
        '清单声明的来源没有注册：${missingSources.join('、')}',
      );
    }
  }

  void _registerSources(_RunningPlugin running, PluginActivation activation) {
    final manifest = running.manifest;
    final declared = <String, PluginSourceDecl>{
      for (final source in manifest.sources) source.id: source,
    };
    final usedIds = <String>{
      ..._running.values.expand((plugin) => plugin.sourceIds),
    };
    for (final registered in activation.sources) {
      final decl = declared[registered.id]!;
      if (usedIds.contains(decl.id)) {
        throw PluginException(
          PluginErrorCodes.script,
          '来源 id「${decl.id}」已被其他插件占用',
        );
      }
      void onReject(String reason) {
        try {
          ref.read(pluginLogSinkProvider)(running.id, 'warn', reason);
        } catch (_) {}
      }

      final playback = registered.capability('playback.audio@1');
      final isForeign =
          playback != null &&
          playback.hasMethod('getAudioSource') &&
          playback.boolConstant('foreignSongs') == true;
      running.registeredSourceIds.add(decl.id);
      running.registrations[decl.id] = registered;
      if (isForeign) {
        running.resolvers.add(
          PluginCommunityResolver(
            pluginId: running.id,
            pluginName: manifest.name,
            manifest: manifest,
            declaration: decl,
            registration: registered,
            runtime: running.runtime,
            priority: running.lxPriority,
          ),
        );
      } else {
        final hasSearch =
            registered.capability('search@1')?.hasMethod('searchSongs') == true;
        final hasPlay =
            playback != null && playback.hasMethod('getAudioSource');
        final hasAuth =
            registered.capability('auth@1')?.methods.isNotEmpty == true;
        if (!hasSearch && !hasPlay && !hasAuth) {
          throw PluginException(
            PluginErrorCodes.script,
            '来源「${decl.name}」既不能搜索、播放，也没有提供登录能力，无法接入',
          );
        }
        if (!hasSearch && !hasPlay) {
          // 纯账号来源（只有 auth@1）：只登记身份与能力，不接入搜索/播放源。
          continue;
        }
        final client = PluginSourceClient(
          pluginId: running.id,
          pluginName: manifest.name,
          manifest: manifest,
          declaration: decl,
          registration: registered,
          runtime: running.runtime,
          onReject: onReject,
          onWarn: (message) {
            try {
              ref.read(pluginLogSinkProvider)(running.id, 'warn', message);
            } catch (_) {}
          },
        );
        running.clients[client.source] = client;
        running.descriptors.add(
          SourceDescriptor(
            id: decl.id,
            name: decl.name,
            shortName: decl.shortName,
            color: decl.colorRgb != null
                ? Color(0xFF000000 | decl.colorRgb!)
                : KesongSourceColors.of(decl.id),
            capabilities: decl.requires.toSet(),
            origin: SourceOrigin.plugin(running.id),
            order: kReservedSourceOrder[decl.id] ?? 100,
            icon: Icons.extension_rounded,
          ),
        );
      }
    }
  }

  void _syncRegistries() {
    final descriptors = <SourceDescriptor>[];
    final clients = <MusicSource, MusicSourceClient>{};
    final resolvers = <CommunityResolver>[];
    for (final plugin in _running.values) {
      descriptors.addAll(plugin.descriptors);
      clients.addAll(plugin.clients);
      resolvers.addAll(plugin.resolvers);
    }
    ref.read(pluginSourceDescriptorsProvider.notifier).setAll(descriptors);
    ref.read(pluginSourceClientsProvider.notifier).setAll(clients);
    ref.read(pluginCommunityResolversProvider.notifier).setAll(resolvers);
  }

  /// 连续 2 次超时：熔断，停止运行并标错误，不自动重启。
  Future<void> _handleFatalTimeout(String id) async {
    final plugin = _running.remove(id);
    final entry = _entries[id];
    if (entry == null) return;
    final message = '多次超时，已暂停';
    KesongLog.instance.error(
      'plugin',
      'plugin.timeout.paused',
      message: '${entry.name} $message',
      fields: <String, Object?>{'pluginId': id, 'pluginName': entry.name},
    );
    final updated = entry.record.copyWith(starting: false, lastError: message);
    _entries[id] = PluginEntryState(
      record: updated,
      manifest: entry.manifest,
      status: PluginStatus.error,
      error: message,
    );
    if (plugin != null) await plugin.dispose();
    await _saveRecord(updated);
    _emit();
    _syncRegistries();
  }

  // ---------- 用户操作 ----------

  Future<void> enablePlugin(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    final repo = _repo;
    final dir = await repo.pluginDir(id);
    final stored = entry.manifest ?? await repo.tryReadManifest(dir);
    final manifest = stored == null ? null : normalizeLxScriptManifest(stored);
    if (manifest == null) {
      final updated = entry.record.copyWith(
        enabled: false,
        starting: false,
        lastError: '插件文件不完整或已损坏',
      );
      _entries[id] = PluginEntryState(
        record: updated,
        manifest: null,
        status: PluginStatus.error,
        error: '插件文件不完整或已损坏',
        digestMismatch: true,
      );
      await _saveRecord(updated);
      _emit();
      return;
    }
    final digest = await repo.computeDirDigest(dir);
    if (digest != entry.record.approvedDigest) {
      final updated = entry.record.copyWith(
        enabled: false,
        starting: false,
        digest: digest,
        lastError: '文件已变化，需重新确认',
      );
      _entries[id] = PluginEntryState(
        record: updated,
        manifest: manifest,
        status: PluginStatus.error,
        error: '文件已变化，需重新确认',
        digestMismatch: true,
      );
      await _saveRecord(updated);
      _emit();
      return;
    }
    try {
      await repo.verifyInstalledSignature(
        dir: dir,
        manifest: manifest,
        digest: digest,
        record: entry.record,
      );
    } on PluginException catch (error) {
      final message = '签名校验失败：${error.message}';
      final updated = entry.record.copyWith(
        enabled: false,
        starting: false,
        digest: digest,
        lastError: message,
      );
      _entries[id] = PluginEntryState(
        record: updated,
        manifest: manifest,
        status: PluginStatus.error,
        error: message,
      );
      await _saveRecord(updated);
      _emit();
      return;
    }
    final record = entry.record.copyWith(
      enabled: true,
      digest: digest,
      lastError: null,
    );
    _entries[id] = PluginEntryState(
      record: record,
      manifest: manifest,
      status: PluginStatus.disabled,
    );
    await _saveRecord(record);
    _emit();
    await _start(record, manifest);
  }

  Future<void> disablePlugin(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    final plugin = _running.remove(id);
    if (plugin != null) {
      await plugin.dispose();
    }
    _effectsData.remove(id);
    final updated = entry.record.copyWith(
      enabled: false,
      starting: false,
      lastError: null,
    );
    _entries[id] = PluginEntryState(
      record: updated,
      manifest: entry.manifest,
      status: PluginStatus.disabled,
    );
    await _saveRecord(updated);
    _emit();
    _syncRegistries();
  }

  /// 详情页「重新加载」：对停止中的错误态也重新执行摘要校对与启动。
  Future<void> reloadPlugin(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    await enablePlugin(id);
  }

  /// 文件变化后「重新确认」：把当前目录内容重新绑定为已批准版本（不自动启用）。
  Future<void> reapprovePlugin(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    final repo = _repo;
    final dir = await repo.pluginDir(id);
    final manifest = await repo.tryReadManifest(dir);
    if (manifest == null) return;
    final digest = await repo.computeDirDigest(dir);
    PluginSignerInfo? signer;
    try {
      signer = await repo.verifyInstalledSignature(
        dir: dir,
        manifest: manifest,
        digest: digest,
        record: entry.record,
      );
    } on PluginException catch (error) {
      final message = '签名校验失败：${error.message}';
      final updated = entry.record.copyWith(
        enabled: false,
        starting: false,
        digest: digest,
        lastError: message,
      );
      _entries[id] = PluginEntryState(
        record: updated,
        manifest: manifest,
        status: PluginStatus.error,
        error: message,
      );
      await _saveRecord(updated);
      _emit();
      return;
    }
    final plugin = _running.remove(id);
    if (plugin != null) await plugin.dispose();
    _effectsData.remove(id);
    final updated = entry.record.copyWith(
      enabled: false,
      starting: false,
      digest: digest,
      approvedDigest: digest,
      approved: PluginApprovalSnapshot.fromManifest(manifest),
      approvedAt: DateTime.now().millisecondsSinceEpoch,
      lastError: null,
      signer: signer,
    );
    _entries[id] = PluginEntryState(
      record: updated,
      manifest: manifest,
      status: PluginStatus.disabled,
    );
    await _saveRecord(updated);
    _emit();
    _syncRegistries();
  }

  Future<void> uninstallPlugin(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    final plugin = _running.remove(id);
    if (plugin != null) await plugin.dispose();
    _effectsData.remove(id);
    await _clearPluginSecrets(entry);
    await _repo.uninstall(entry.record, _records());
    _entries.remove(id);
    _emit();
    _syncRegistries();
  }

  Future<void> clearPluginData(String id) async {
    final entry = _entries[id];
    if (entry == null) return;
    final wasEnabled = entry.record.enabled;
    final plugin = _running.remove(id);
    if (plugin != null) await plugin.dispose();
    _effectsData.remove(id);
    _syncRegistries();
    await _clearPluginSecrets(entry);
    await _repo.clearData(id);
    if (wasEnabled) {
      final current = _entries[id];
      if (current != null && current.manifest != null) {
        await _start(current.record, current.manifest!);
      }
    }
  }

  Future<void> _clearPluginSecrets(PluginEntryState entry) async {
    final store = ref.read(pluginSecretsStoreProvider);
    final sourceIds = entry.manifest?.allSourceIds.toSet() ?? <String>{};
    var accountsChanged = false;
    try {
      await store.clearNamespace('plugin.${entry.id}');
      for (final sourceId in sourceIds) {
        await store.clearNamespace('account.$sourceId');
      }
    } catch (_) {
      // 原生通道不可用时尽力而为；不阻塞卸载/清数据。
    }
    try {
      final accountStore = PluginAccountStore(ref.read(keyValueStoreProvider));
      await accountStore.removeSources(sourceIds);
      accountsChanged = sourceIds.isNotEmpty;
    } catch (_) {
      // KV 清理失败不影响卸载/清数据主流程。
    }
    if (accountsChanged) {
      try {
        ref.invalidate(pluginAccountManagerProvider);
      } catch (_) {}
    }
  }

  // ---------- 安装 ----------

  Future<StagedPlugin> stageFromBytes(Uint8List bytes) async {
    final repo = _repo;
    final records = _records();
    final otherIds = await repo.sourceIdsOfOthers(records);
    return repo.stagePackage(bytes, records: records, otherSourceIds: otherIds);
  }

  Future<StagedPlugin> stageFromFile(
    String path, {
    String? expectedPackageSha256,
  }) async {
    final bytes = await ref.read(pluginFileReaderProvider)(path);
    if (expectedPackageSha256 != null &&
        expectedPackageSha256.trim().isNotEmpty) {
      final actual = sha256.convert(bytes).toString();
      if (actual != expectedPackageSha256.trim().toLowerCase()) {
        throw const PluginException(
          PluginErrorCodes.digestMismatch,
          '插件包校验失败：SHA-256 与来源不一致',
        );
      }
    }
    return stageFromBytes(bytes);
  }

  Future<void> discardStaged(StagedPlugin staged) =>
      _repo.discardStaged(staged);

  Future<InstalledPluginRecord> installStaged(
    StagedPlugin staged, {
    PluginOrigin origin = const PluginOrigin.file(),
  }) async {
    final repo = _repo;
    final record = await repo.commitInstall(
      staged,
      _records(),
      approved: PluginApprovalSnapshot.fromManifest(staged.manifest),
      origin: origin,
      lxAllowHttp: staged.manifest.isLxScript
          ? (staged.replaces?.lxAllowHttp ?? true)
          : false,
      lxPriority: staged.manifest.isLxScript
          ? (staged.replaces?.lxPriority ?? 0)
          : 0,
    );
    final dir = await repo.pluginDir(record.id);
    final manifest = await repo.tryReadManifest(dir) ?? staged.manifest;
    _entries[record.id] = PluginEntryState(
      record: record,
      manifest: manifest,
      status: PluginStatus.disabled,
    );
    _emit();
    return record;
  }

  // ---------- 洛雪兼容脚本 ----------

  /// 在无网络沙箱里探测洛雪脚本，返回脚本头信息与可用平台。
  Future<LxScriptProbeResult> probeLxScript(String code) {
    final device = ref.read(pluginDeviceInfoProvider);
    final prober = LxScriptProber(
      runtimeFactory: ref.read(pluginRuntimeFactoryProvider),
      appVersion: device.appVersion,
      platform: device.platform,
      osVersion: device.osVersion,
      language: device.language,
    );
    return prober.probe(code);
  }

  /// 把洛雪脚本包装成可安装的合成插件并写入 staging。
  Future<StagedPlugin> stageLxScript({
    required String code,
    required String name,
    LxScriptProbeResult? probeResult,
  }) async {
    final displayName = name.trim();
    if (displayName.isEmpty) {
      throw const PluginException('invalid-package', '请填写脚本名称');
    }
    if (displayName.runes.length > 64) {
      throw const PluginException('invalid-package', '脚本名称不能超过 64 个字符');
    }
    final probe = probeResult ?? await probeLxScript(code);
    final pluginId = lxPluginIdForName(displayName);
    InstalledPluginRecord? existing;
    for (final entry in _entries.values) {
      if (entry.record.id == pluginId) {
        existing = entry.record;
        break;
      }
    }
    var version = probe.meta.version ?? '1.0.0';
    if (existing != null &&
        comparePluginVersions(version, existing.version) <= 0) {
      version = _bumpPatch(existing.version);
    }
    final manifestJson = buildLxManifestJson(
      name: displayName,
      pluginId: pluginId,
      version: version,
      author: probe.meta.author,
      description: probe.meta.description,
      platforms: probe.platforms,
    );
    final runtimeCode = buildLxRuntimeCode(
      scriptCode: code,
      configSources: buildLxRuntimeConfigSources(
        pluginId: pluginId,
        platforms: probe.platforms,
      ),
    );
    final files = <String, Uint8List>{
      'plugin.json': Uint8List.fromList(
        utf8.encode(const JsonEncoder.withIndent('  ').convert(manifestJson)),
      ),
      'index.js': Uint8List.fromList(utf8.encode(runtimeCode)),
    };
    return _repo.stageLxFiles(
      manifestJson: manifestJson,
      files: files,
      records: _records(),
    );
  }

  /// 一步完成：探测 → 落盘 → 安装 → 启用。失败时清理 staging。
  Future<InstalledPluginRecord> importLxScript({
    required String code,
    required String name,
    LxScriptProbeResult? probeResult,
    PluginOrigin origin = const PluginOrigin.file(),
  }) async {
    final staged = await stageLxScript(
      code: code,
      name: name,
      probeResult: probeResult,
    );
    var committed = false;
    try {
      final record = await installStaged(staged, origin: origin);
      committed = true;
      await enablePlugin(record.id);
      return _entries[record.id]?.record ?? record;
    } finally {
      if (!committed) {
        try {
          await _repo.discardStaged(staged);
        } catch (_) {}
      }
    }
  }

  /// 设置洛雪脚本的取流优先级（1 优先 / 0 普通 / -1 后置），启用中即时生效。
  Future<void> setLxPriority(String id, int priority) async {
    final entry = _entries[id];
    if (entry == null || !(entry.manifest?.isLxScript ?? false)) return;
    final normalized = normalizeLxPriority(priority);
    if (entry.record.lxPriority == normalized) return;
    final updated = entry.record.copyWith(lxPriority: normalized);
    _entries[id] = PluginEntryState(
      record: updated,
      manifest: entry.manifest,
      status: entry.status,
      error: entry.error,
      digestMismatch: entry.digestMismatch,
    );
    await _saveRecord(updated);
    _emit();
    final running = _running[id];
    if (running != null) {
      running.lxPriority = normalized;
      for (final resolver in running.resolvers) {
        if (resolver is PluginCommunityResolver) resolver.priority = normalized;
      }
      _syncRegistries();
    }
  }

  /// 切换某个洛雪脚本是否允许 HTTP 明文请求 / 播放地址；启用中会即时重载。
  Future<void> setLxAllowHttp(String id, bool allow) async {
    final entry = _entries[id];
    if (entry == null || !(entry.manifest?.isLxScript ?? false)) return;
    if (entry.record.lxAllowHttp == allow) return;
    final updated = entry.record.copyWith(lxAllowHttp: allow);
    _entries[id] = PluginEntryState(
      record: updated,
      manifest: entry.manifest,
      status: entry.status,
      error: entry.error,
      digestMismatch: entry.digestMismatch,
    );
    await _saveRecord(updated);
    _emit();
    if (updated.enabled && entry.manifest != null) {
      await _start(updated, entry.manifest!);
    }
  }

  String _bumpPatch(String version) {
    final parts = version.split('.');
    final major = parts.isNotEmpty ? int.tryParse(parts[0]) ?? 1 : 1;
    final minor = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    final patch = parts.length > 2 ? int.tryParse(parts[2]) ?? 0 : 0;
    return '$major.$minor.${patch + 1}';
  }

  Future<List<Map<String, Object?>>> logsFor(String id) => _repo.readLogs(id);

  Future<void> clearPluginLogs(String id) => _repo.clearLogs(id);
}

/// 给 `_registerSources` 用的日志出口（默认写插件 logs.json；测试可覆盖）。
final pluginLogSinkProvider =
    Provider<void Function(String pluginId, String level, String message)>((
      ref,
    ) {
      return (pluginId, level, message) {
        final repo = ref.read(pluginRepositoryProvider);
        unawaited(repo.appendLog(pluginId, level: level, message: message));
        final logLevel = switch (level.toLowerCase()) {
          'debug' => KesongLogLevel.debug,
          'warn' || 'warning' => KesongLogLevel.warn,
          'error' => KesongLogLevel.error,
          _ => KesongLogLevel.info,
        };
        KesongLog.instance.log(
          logLevel,
          'plugin',
          'plugin.log',
          message: message,
          fields: <String, Object?>{'pluginId': pluginId},
        );
      };
    });

/// 一次调用超时计数与熔断（连续 2 次超时触发 [onConsecutiveTimeout]）。
class _GuardedRuntime implements PluginRuntime {
  _GuardedRuntime(this._inner, {required this.onConsecutiveTimeout});

  final PluginRuntime _inner;
  final void Function() onConsecutiveTimeout;
  int _consecutiveTimeouts = 0;
  bool _stopped = false;

  @override
  Future<PluginActivation> activate(
    PluginRuntimeEnvironment environment, {
    required PluginHostRequestHandler onHostRequest,
    Duration timeout = const Duration(seconds: 5),
  }) {
    if (_stopped) {
      throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
    }
    return _inner.activate(
      environment,
      onHostRequest: onHostRequest,
      timeout: timeout,
    );
  }

  @override
  Future<Object?> invoke({
    required String sourceId,
    required String capability,
    required String method,
    required List<Object?> args,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (_stopped) {
      throw const PluginException(PluginErrorCodes.pluginStopped, '插件已停止');
    }
    try {
      final result = await _inner.invoke(
        sourceId: sourceId,
        capability: capability,
        method: method,
        args: args,
        timeout: timeout,
      );
      _consecutiveTimeouts = 0;
      return result;
    } on PluginException catch (error) {
      if (error.code == PluginErrorCodes.timeout) {
        _consecutiveTimeouts++;
        if (_consecutiveTimeouts >= 2) {
          onConsecutiveTimeout();
        }
      } else {
        _consecutiveTimeouts = 0;
      }
      rethrow;
    }
  }

  @override
  Future<void> dispose({Duration timeout = const Duration(seconds: 3)}) async {
    if (_stopped) return;
    _stopped = true;
    await _inner.dispose(timeout: timeout);
  }
}

/// 一个正在运行的插件：runtime、适配器与存储防抖。
class _RunningPlugin {
  _RunningPlugin({
    required this.id,
    required this.manifest,
    required this.runtime,
    required this.repo,
    required this.storageMirror,
    this.lxPriority = 0,
    this.onDispose,
  });

  final String id;
  final PluginManifest manifest;
  final _GuardedRuntime runtime;
  final PluginRepository repo;
  int lxPriority;
  final void Function()? onDispose;
  final Set<String> registeredSourceIds = <String>{};
  final Map<String, RegisteredSource> registrations =
      <String, RegisteredSource>{};
  final List<SourceDescriptor> descriptors = <SourceDescriptor>[];
  final Map<MusicSource, MusicSourceClient> clients =
      <MusicSource, MusicSourceClient>{};
  final List<CommunityResolver> resolvers = <CommunityResolver>[];
  late final Map<String, Object?> storageMirror;

  Timer? _storageTimer;
  bool _storageDirty = false;

  Set<String> get sourceIds => registeredSourceIds;

  void onStorageWrite(String key, Object? value, bool removed) {
    if (removed) {
      storageMirror.remove(key);
    } else {
      storageMirror[key] = value;
    }
    _storageDirty = true;
    _storageTimer?.cancel();
    _storageTimer = Timer(const Duration(milliseconds: 500), () {
      unawaited(_flushStorage());
    });
  }

  Future<void> _flushStorage() async {
    if (!_storageDirty) return;
    _storageDirty = false;
    try {
      await repo.writeStorage(id, storageMirror);
    } catch (_) {
      // 落盘失败下次再试
    }
  }

  Future<void> dispose() async {
    _storageTimer?.cancel();
    onDispose?.call();
    await _flushStorage();
    await runtime.dispose();
  }

  /// 容器销毁时的同步清理路径（尽力而为）。
  void disposeDetached() {
    _storageTimer?.cancel();
    onDispose?.call();
    unawaited(runtime.dispose());
  }
}
