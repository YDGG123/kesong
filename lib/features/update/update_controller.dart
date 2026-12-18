import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_info.dart';
import 'update_bridge.dart';
import 'update_config.dart';
import 'update_manifest.dart';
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
  return Directory('${Directory.systemTemp.path}/moe_updates');
});

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateState>(UpdateController.new);

class UpdateController extends Notifier<UpdateState> {
  bool _cancelDownload = false;
  DateTime _lastProgressAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastEmittedBytes = -1;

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

  /// 检查远端清单；下载中或已有可用安装包时不覆盖当前状态。
  Future<void> check() async {
    final phase = state.phase;
    if (phase == UpdatePhase.checking || phase == UpdatePhase.downloading) {
      return;
    }
    final manifestUris = ref.read(updateManifestUrisProvider);
    if (manifestUris.isEmpty) {
      state = UpdateState(
        phase: UpdatePhase.unconfigured,
        current: state.current,
        error: '更新服务还没配置，等托管地址定下来就能用',
      );
      return;
    }
    final previousCurrent = state.current;
    state = UpdateState(phase: UpdatePhase.checking, current: previousCurrent);
    try {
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
      if (!newer) {
        state = UpdateState(
          phase: UpdatePhase.upToDate,
          current: current,
          manifest: manifest,
          total: artifact?.size,
        );
        return;
      }
      if (artifact == null) {
        state = UpdateState(
          phase: UpdatePhase.error,
          current: current,
          manifest: manifest,
          error:
              '新版本暂时没有${platform == UpdatePlatform.ios ? ' iOS ' : ' Android '}安装包',
        );
        return;
      }
      state = UpdateState(
        phase: UpdatePhase.available,
        current: current,
        manifest: manifest,
        artifact: artifact,
        total: artifact.size,
      );
    } catch (error) {
      state = UpdateState(
        phase: UpdatePhase.error,
        current: previousCurrent,
        error: _messageOf(error),
      );
    }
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
      await _install();
    } on UpdateCancelled {
      await _deleteQuietly(target);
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
