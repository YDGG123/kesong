import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import '../../core/diagnostics/kesong_log.dart';
import '../../core/storage/key_value_store.dart';
import '../../core/widgets/kesong_mascot.dart';
import 'update_bridge.dart';
import 'update_config.dart';
import 'update_manifest.dart';
import 'update_meta.dart';
import 'update_network.dart';

enum UpdatePhase {
  idle,
  unconfigured,
  checking,
  upToDate,
  available,
  downloading,
  downloaded,
  error,
}

@immutable
class UpdateState {
  const UpdateState({
    this.phase = UpdatePhase.idle,
    this.current,
    this.manifest,
    this.artifact,
    this.error,
    this.received = 0,
    this.total,
    this.filePath,
    this.fileName,
    this.installBusy = false,
    this.installError,
    this.needsInstallPermission = false,
    this.dismissedVersionKey,
  });

  final UpdatePhase phase;
  final AppVersion? current;
  final UpdateManifest? manifest;
  final UpdateArtifact? artifact;
  final String? error;
  final int received;
  final int? total;
  final String? filePath;
  final String? fileName;
  final bool installBusy;
  final String? installError;
  final bool needsInstallPermission;

  /// 用户已忽略的版本标识（版本名+构建号）；同版本不再显示轻提示。
  final String? dismissedVersionKey;

  /// 当前可提示的新版本号；已忽略或不在可更新状态时为 null。
  String? get noticeVersion {
    final manifest = this.manifest;
    if (phase != UpdatePhase.available || manifest == null) return null;
    if (updateManifestKey(manifest) == dismissedVersionKey) return null;
    return manifest.version;
  }

  bool get hasUpdateNotice => noticeVersion != null;

  bool get isDownloading => phase == UpdatePhase.downloading;

  bool get isBusy => phase == UpdatePhase.checking || installBusy;

  double? get progress {
    final total = this.total;
    if (total == null || total <= 0) return null;
    final value = received / total;
    if (value < 0) return 0;
    if (value > 1) return 1;
    return value;
  }

  UpdateState copyWith({
    UpdatePhase? phase,
    AppVersion? current,
    Object? manifest = _unset,
    Object? artifact = _unset,
    Object? error = _unset,
    int? received,
    Object? total = _unset,
    Object? filePath = _unset,
    Object? fileName = _unset,
    bool? installBusy,
    Object? installError = _unset,
    bool? needsInstallPermission,
    Object? dismissedVersionKey = _unset,
  }) {
    return UpdateState(
      phase: phase ?? this.phase,
      current: current ?? this.current,
      manifest: identical(manifest, _unset)
          ? this.manifest
          : manifest as UpdateManifest?,
      artifact: identical(artifact, _unset)
          ? this.artifact
          : artifact as UpdateArtifact?,
      error: identical(error, _unset) ? this.error : error as String?,
      received: received ?? this.received,
      total: identical(total, _unset) ? this.total : total as int?,
      filePath: identical(filePath, _unset)
          ? this.filePath
          : filePath as String?,
      fileName: identical(fileName, _unset)
          ? this.fileName
          : fileName as String?,
      installBusy: installBusy ?? this.installBusy,
      installError: identical(installError, _unset)
          ? this.installError
          : installError as String?,
      needsInstallPermission:
          needsInstallPermission ?? this.needsInstallPermission,
      dismissedVersionKey: identical(dismissedVersionKey, _unset)
          ? this.dismissedVersionKey
          : dismissedVersionKey as String?,
    );
  }
}

const Object _unset = Object();

final updateBridgeProvider = Provider<UpdateBridge>(
  (ref) => MethodChannelUpdateBridge(),
);

final updateNetworkProvider = Provider<UpdateNetwork>(
  (ref) => HttpUpdateNetwork(),
);

final updatePlatformProvider = Provider<UpdatePlatform>(
  (ref) => UpdatePlatform.current,
);

/// 更新清单地址列表：第一个是主清单，后面是回退清单。
final updateManifestUrisProvider = Provider<List<Uri>>((ref) {
  return parseUpdateManifestUris(kUpdateManifestUrlsRaw);
});

final updateCurrentVersionProvider = Provider<AppVersion>((ref) {
  return const AppVersion(version: kAppVersion, build: kAppBuild);
});

final appVersionProvider = FutureProvider<AppVersion>((ref) async {
  try {
    return await ref.read(updateBridgeProvider).currentVersion();
  } catch (_) {
    return ref.read(updateCurrentVersionProvider);
  }
});

final updateDownloadDirProvider = Provider<Directory>((ref) {
  return Directory('${Directory.systemTemp.path}/kesong_updates');
});

/// 自动检查间隔：正式通道 12 小时一次；开发通道 30 分钟一次，方便开发者及时收到新构建。
const Duration kReleaseAutoUpdateInterval = Duration(hours: 12);
const Duration kDevAutoUpdateInterval = Duration(minutes: 30);

/// 冷启动后等待首页稳定再自动检查，避免和首帧渲染抢资源。
const Duration kUpdateAutoCheckLaunchDelay = Duration(milliseconds: 1500);

final updateAutoCheckIntervalProvider = Provider<Duration>((ref) {
  return kIsDevUpdateChannel
      ? kDevAutoUpdateInterval
      : kReleaseAutoUpdateInterval;
});

final updateAutoCheckDelayProvider = Provider<Duration>((ref) {
  return kUpdateAutoCheckLaunchDelay;
});

final updateClockProvider = Provider<DateTime Function()>(
  (ref) => DateTime.now,
);

/// 自动检查默认在真机/模拟器开启；Widget 测试默认关闭，避免启动时的网络与计时器
/// 干扰其它用例，自动检查相关用例显式覆盖为 true。
final updateAutoCheckEnabledProvider = Provider<bool>((ref) {
  return !KesongMascotMotion.isTestBinding;
});

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

class UpdateController extends Notifier<UpdateState> {
  bool _cancelDownload = false;
  DateTime _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastEmittedBytes = -1;
  UpdateMeta _meta = const UpdateMeta();
  Future<void>? _metaLoading;
  bool _silentInFlight = false;

  @override
  UpdateState build() => const UpdateState();

  Future<AppVersion> _resolveCurrentVersion() async {
    try {
      return await ref.read(updateBridgeProvider).currentVersion();
    } catch (_) {
      return ref.read(updateCurrentVersionProvider);
    }
  }

  static String _messageOf(Object error) {
    if (error is UpdateException) return error.message;
    return '操作失败，请稍后重试';
  }

  static bool _canAutoCheck(UpdateState state) {
    if (state.installBusy) return false;
    switch (state.phase) {
      case UpdatePhase.checking:
      case UpdatePhase.downloading:
      case UpdatePhase.downloaded:
      case UpdatePhase.available:
        return false;
      case UpdatePhase.idle:
      case UpdatePhase.unconfigured:
      case UpdatePhase.upToDate:
      case UpdatePhase.error:
        return true;
    }
  }

  Future<void> _ensureMetaLoaded() {
    final pending = _metaLoading;
    if (pending != null) return pending;
    final future = _loadMeta();
    _metaLoading = future;
    return future;
  }

  Future<void> _loadMeta() async {
    UpdateMeta meta = const UpdateMeta();
    try {
      final raw = await ref
          .read(keyValueStoreProvider)
          .getString(kUpdateMetaKey);
      meta = UpdateMeta.decode(raw);
    } catch (_) {
      // 本地元信息读不到时按首次检查处理。
    }
    if (!ref.mounted) return;
    _meta = meta;
    if (state.dismissedVersionKey != meta.dismissedVersion) {
      state = state.copyWith(dismissedVersionKey: meta.dismissedVersion);
    }
  }

  Future<void> _writeMeta() async {
    if (!ref.mounted) return;
    try {
      await ref
          .read(keyValueStoreProvider)
          .setString(kUpdateMetaKey, _meta.encode());
    } catch (_) {
      // 元信息落盘失败不影响本次会话的更新提示。
    }
  }

  /// 拉取主清单并依次回退，随后解析当前版本、ABI 与是否可更新。
  Future<_ResolvedUpdate> _resolveUpdate(List<Uri> manifestUris) async {
    final network = ref.read(updateNetworkProvider);
    UpdateManifest? manifest;
    Object? lastError;
    for (final uri in manifestUris) {
      try {
        final text = await network.fetchText(uri);
        manifest = UpdateManifest.parse(text);
        break;
      } catch (error) {
        // 主清单连不上或内容不对时，继续试后面的回退清单。
        lastError = error;
      }
    }
    if (manifest == null) {
      throw lastError ?? const UpdateException('检查更新失败，请稍后重试');
    }
    final current = await _resolveCurrentVersion();
    final platform = ref.read(updatePlatformProvider);
    String? abi;
    if (platform == UpdatePlatform.android) {
      try {
        abi = await ref.read(updateBridgeProvider).currentAbi();
      } catch (_) {
        abi = null;
      }
    }
    final artifact = manifest.artifactFor(platform, abi: abi);
    final newer = isRemoteVersionNewer(
      remoteVersion: manifest.version,
      remoteBuild: manifest.build,
      current: current,
    );
    return _ResolvedUpdate(
      manifest: manifest,
      current: current,
      artifact: artifact,
      newer: newer,
    );
  }

  /// 检查远端清单；下载中或已有可用安装包时不覆盖当前状态。
  Future<void> check() async {
    final phase = state.phase;
    if (phase == UpdatePhase.checking || phase == UpdatePhase.downloading) {
      return;
    }
    final manifestUris = ref.read(updateManifestUrisProvider);
    if (manifestUris.isEmpty) {
      await _ensureMetaLoaded();
      if (!ref.mounted) return;
      state = UpdateState(
        phase: UpdatePhase.unconfigured,
        current: state.current,
        error: '更新服务还没配置，等托管地址定下来就能用',
        dismissedVersionKey: _meta.dismissedVersion,
      );
      return;
    }
    await _ensureMetaLoaded();
    if (!ref.mounted) return;
    final previousCurrent = state.current;
    final log = KesongLog.instance;
    log.info(
      'update',
      'update.check.start',
      message: '手动检查更新',
      fields: <String, Object?>{'manifests': manifestUris.length},
    );
    state = UpdateState(
      phase: UpdatePhase.checking,
      current: previousCurrent,
      dismissedVersionKey: _meta.dismissedVersion,
    );
    try {
      final resolved = await _resolveUpdate(manifestUris);
      if (!ref.mounted) return;
      final manifest = resolved.manifest;
      final artifact = resolved.artifact;
      final checkedAt = ref.read(updateClockProvider)();
      if (!resolved.newer) {
        _meta = _meta.copyWith(lastCheckedAt: checkedAt, notifiedVersion: null);
        state = UpdateState(
          phase: UpdatePhase.upToDate,
          current: resolved.current,
          manifest: manifest,
          total: artifact?.size,
          dismissedVersionKey: _meta.dismissedVersion,
        );
        await _writeMeta();
        log.info(
          'update',
          'update.check.up_to_date',
          message: '当前已是最新版本',
          fields: <String, Object?>{'current': resolved.current.version},
        );
        return;
      }
      if (artifact == null) {
        final missingMessage =
            '新版本暂时没有${ref.read(updatePlatformProvider) == UpdatePlatform.ios ? ' iOS ' : ' Android '}安装包';
        log.warn(
          'update',
          'update.check.no_artifact',
          message: missingMessage,
          fields: <String, Object?>{'latest': manifest.version},
        );
        state = UpdateState(
          phase: UpdatePhase.error,
          current: resolved.current,
          manifest: manifest,
          error: missingMessage,
          dismissedVersionKey: _meta.dismissedVersion,
        );
        return;
      }
      _meta = _meta.copyWith(
        lastCheckedAt: checkedAt,
        notifiedVersion: updateManifestKey(manifest),
      );
      state = UpdateState(
        phase: UpdatePhase.available,
        current: resolved.current,
        manifest: manifest,
        artifact: artifact,
        total: artifact.size,
        dismissedVersionKey: _meta.dismissedVersion,
      );
      log.info(
        'update',
        'update.check.available',
        message: '发现新版本 ${manifest.version}',
        fields: <String, Object?>{
          'current': resolved.current.version,
          'latest': manifest.version,
          'size': artifact.size,
        },
      );
      await _writeMeta();
    } catch (error) {
      if (!ref.mounted) return;
      final message = _messageOf(error);
      log.warn(
        'update',
        'update.check.failed',
        message: message,
        fields: <String, Object?>{'errorType': error.runtimeType.toString()},
      );
      state = UpdateState(
        phase: UpdatePhase.error,
        current: previousCurrent,
        error: message,
        dismissedVersionKey: _meta.dismissedVersion,
      );
    }
  }

  /// 自动检查：不改变 `checking/error` 等手动检查状态，不覆盖下载/已下载状态，
  /// 失败完全静默。冷启动时若有上次未处理的更新提醒会忽略节流补查一次，
  /// 保证重启后常驻提醒不会因为 12 小时节流而消失。
  Future<void> autoCheckIfDue({bool coldStart = false}) async {
    if (!ref.read(updateAutoCheckEnabledProvider)) return;
    if (_silentInFlight || !_canAutoCheck(state)) return;
    final manifestUris = ref.read(updateManifestUrisProvider);
    if (manifestUris.isEmpty) return;
    await _ensureMetaLoaded();
    if (!ref.mounted || _silentInFlight || !_canAutoCheck(state)) return;
    final now = ref.read(updateClockProvider)();
    final last = _meta.lastCheckedAt;
    final interval = ref.read(updateAutoCheckIntervalProvider);
    final elapsedEnough = last == null || now.difference(last) >= interval;
    final due = elapsedEnough || (coldStart && _meta.hasPendingNotice);
    if (!due) return;
    _silentInFlight = true;
    try {
      final resolved = await _resolveUpdate(manifestUris);
      if (!ref.mounted || !_canAutoCheck(state)) return;
      final manifest = resolved.manifest;
      final artifact = resolved.artifact;
      final checkedAt = ref.read(updateClockProvider)();
      if (!resolved.newer) {
        _meta = _meta.copyWith(lastCheckedAt: checkedAt, notifiedVersion: null);
        state = UpdateState(
          phase: UpdatePhase.upToDate,
          current: resolved.current,
          manifest: manifest,
          total: artifact?.size,
          dismissedVersionKey: _meta.dismissedVersion,
        );
        await _writeMeta();
        return;
      }
      if (artifact == null) {
        _meta = _meta.copyWith(lastCheckedAt: checkedAt);
        await _writeMeta();
        return;
      }
      _meta = _meta.copyWith(
        lastCheckedAt: checkedAt,
        notifiedVersion: updateManifestKey(manifest),
      );
      state = UpdateState(
        phase: UpdatePhase.available,
        current: resolved.current,
        manifest: manifest,
        artifact: artifact,
        total: artifact.size,
        dismissedVersionKey: _meta.dismissedVersion,
      );
      await _writeMeta();
    } catch (_) {
      if (!ref.mounted) return;
      // 自动检查失败保持原状态（不写 error），只记录尝试时间用于节流。
      _meta = _meta.copyWith(lastCheckedAt: ref.read(updateClockProvider)());
      await _writeMeta();
    } finally {
      _silentInFlight = false;
    }
  }

  /// 关闭更新条：忽略当前这个版本（含构建号），之后不再提示；
  /// 手动「检查更新」仍会照常展示，更高版本也会重新提示。
  Future<void> dismissNotice() async {
    await _ensureMetaLoaded();
    if (!ref.mounted) return;
    final manifest = state.manifest;
    if (state.phase != UpdatePhase.available || manifest == null) return;
    final key = updateManifestKey(manifest);
    if (_meta.dismissedVersion == key && state.dismissedVersionKey == key) {
      return;
    }
    _meta = _meta.copyWith(dismissedVersion: key);
    state = state.copyWith(dismissedVersionKey: key);
    await _writeMeta();
  }

  /// 从可更新状态开始下载安装包；已下载时直接重新执行安装动作。
  Future<void> startUpdate() async {
    final current = state;
    if (current.phase == UpdatePhase.downloading || current.installBusy) return;
    if (current.phase == UpdatePhase.downloaded) {
      final path = current.filePath;
      if (path == null || !await File(path).exists()) {
        state = current.copyWith(
          phase: UpdatePhase.available,
          filePath: null,
          fileName: null,
          error: '安装包已失效，请重新下载',
        );
        return;
      }
      await _install();
      return;
    }
    if (current.phase == UpdatePhase.available && current.artifact != null) {
      await _download();
    }
  }

  void cancelDownload() {
    if (state.phase == UpdatePhase.downloading) _cancelDownload = true;
  }

  Future<void> openInstallPermissionSettings() async {
    if (state.installBusy) return;
    state = state.copyWith(installBusy: true, installError: null);
    try {
      await ref.read(updateBridgeProvider).openInstallPermissionSettings();
      state = state.copyWith(installBusy: false);
    } catch (error) {
      state = state.copyWith(
        installBusy: false,
        installError: _messageOf(error),
      );
    }
  }

  Future<void> _download() async {
    final current = state;
    final artifact = current.artifact;
    final manifest = current.manifest;
    if (artifact == null || manifest == null) return;
    _cancelDownload = false;
    _lastEmittedBytes = -1;
    _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
    final platform = ref.read(updatePlatformProvider);
    final fileName = updateArtifactFileName(
      artifact: artifact,
      platform: platform,
      version: manifest.version,
    );
    final directory = ref.read(updateDownloadDirProvider);
    final target = File('${directory.path}${Platform.pathSeparator}$fileName');
    state = current.copyWith(
      phase: UpdatePhase.downloading,
      received: 0,
      total: artifact.size,
      error: null,
      filePath: null,
      fileName: null,
      installError: null,
      needsInstallPermission: false,
    );
    final log = KesongLog.instance;
    log.info(
      'update',
      'update.download.start',
      message: '开始下载 ${manifest.version}',
      fields: <String, Object?>{
        'version': manifest.version,
        'size': artifact.size,
        'sources': artifact.downloadUris.length,
      },
    );
    try {
      final network = ref.read(updateNetworkProvider);
      Object? lastError;
      int? actualSize;
      // 先试主地址，失败（网络错误、HTTP 非 200、大小或校验不对）再按顺序试镜像。
      for (final uri in artifact.downloadUris) {
        if (_cancelDownload) throw const UpdateCancelled();
        try {
          await network.download(
            uri,
            target,
            expectedTotal: artifact.size,
            isCancelled: () => _cancelDownload,
            onProgress: (received, total) {
              final now = DateTime.now();
              final isFirst = received == 0;
              final isLast = total != null && total > 0 && received >= total;
              final enoughBytes = received - _lastEmittedBytes >= 256 * 1024;
              final enoughTime =
                  now.difference(_lastProgressAt).inMilliseconds >= 120;
              if (!isFirst && !isLast && !enoughBytes && !enoughTime) return;
              _lastEmittedBytes = received;
              _lastProgressAt = now;
              if (state.phase != UpdatePhase.downloading) return;
              state = state.copyWith(received: received, total: total);
            },
          );
          if (_cancelDownload) throw const UpdateCancelled();
          final size = await target.length();
          if (artifact.size != null && size != artifact.size) {
            throw const UpdateException('安装包大小不对，请重新下载');
          }
          final expectedSha = artifact.sha256;
          if (expectedSha != null) {
            final digest = await sha256.bind(target.openRead()).first;
            if (digest.toString().toLowerCase() != expectedSha.toLowerCase()) {
              throw const UpdateException('安装包校验失败，请重新下载');
            }
          }
          actualSize = size;
          break;
        } on UpdateCancelled {
          rethrow;
        } catch (error) {
          lastError = error;
          log.warn(
            'update',
            'update.download.source_failed',
            message: _messageOf(error),
            fields: <String, Object?>{
              'host': uri.host,
              'errorType': error.runtimeType.toString(),
            },
          );
          await _deleteQuietly(target);
        }
      }
      if (actualSize == null) {
        throw lastError ?? const UpdateException('下载失败，请稍后重试');
      }
      state = state.copyWith(
        phase: UpdatePhase.downloaded,
        received: actualSize,
        total: artifact.size ?? actualSize,
        filePath: target.path,
        fileName: fileName,
        error: null,
        installError: null,
        needsInstallPermission: false,
      );
      log.info(
        'update',
        'update.download.done',
        message: '安装包下载完成',
        fields: <String, Object?>{
          'version': manifest.version,
          'bytes': actualSize,
        },
      );
      await _install();
    } on UpdateCancelled {
      await _deleteQuietly(target);
      log.info('update', 'update.download.cancelled', message: '已取消下载');
      state = state.copyWith(
        phase: UpdatePhase.available,
        received: 0,
        total: artifact.size,
        filePath: null,
        fileName: null,
        error: null,
        installError: null,
        needsInstallPermission: false,
      );
    } catch (error) {
      await _deleteQuietly(target);
      log.warn(
        'update',
        'update.download.failed',
        message: _messageOf(error),
        fields: <String, Object?>{'version': manifest.version},
      );
      state = state.copyWith(
        phase: UpdatePhase.available,
        received: 0,
        total: artifact.size,
        filePath: null,
        fileName: null,
        error: _messageOf(error),
        installError: null,
        needsInstallPermission: false,
      );
    }
  }

  Future<void> _install() async {
    final path = state.filePath;
    if (path == null || state.installBusy) return;
    final platform = ref.read(updatePlatformProvider);
    state = state.copyWith(
      installBusy: true,
      installError: null,
      needsInstallPermission: false,
    );
    try {
      final bridge = ref.read(updateBridgeProvider);
      if (platform == UpdatePlatform.ios) {
        await bridge.shareFile(path, name: state.fileName);
      } else {
        await bridge.installApk(path);
      }
      state = state.copyWith(
        installBusy: false,
        installError: null,
        needsInstallPermission: false,
      );
    } on UpdatePermissionException catch (error) {
      state = state.copyWith(
        installBusy: false,
        installError: error.message,
        needsInstallPermission: true,
      );
    } catch (error) {
      state = state.copyWith(
        installBusy: false,
        installError: _messageOf(error),
      );
    }
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 临时安装包删不掉不影响重试。
    }
  }
}

class _ResolvedUpdate {
  const _ResolvedUpdate({
    required this.manifest,
    required this.current,
    required this.artifact,
    required this.newer,
  });

  final UpdateManifest manifest;
  final AppVersion current;
  final UpdateArtifact? artifact;
  final bool newer;
}
