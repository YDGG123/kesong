import 'dart:async';
import 'dart:convert';

import '../models/plugin_error.dart';
import '../runtime/plugin_runtime.dart';
import 'lx_js_shim.dart';
import 'lx_script_meta.dart';

/// 在无网络的 QuickJS 沙箱里探测洛雪脚本：执行脚本并捕获 `inited` 事件。
class LxScriptProber {
  LxScriptProber({
    required this.runtimeFactory,
    required this.appVersion,
    required this.platform,
    required this.osVersion,
    required this.language,
  });

  final PluginRuntime Function() runtimeFactory;
  final String appVersion;
  final String platform;
  final String osVersion;
  final String language;

  Future<LxScriptProbeResult> probe(String code) async {
    if (code.trim().isEmpty) {
      throw lxError('invalid-package', '脚本内容不能为空');
    }
    final runtime = runtimeFactory();
    try {
      final environment = PluginRuntimeEnvironment(
        pluginId: 'lx-probe',
        pluginVersion: '0.0.0',
        code: buildLxProbeCode(code),
        filename: 'index.js',
        appVersion: appVersion,
        platform: platform,
        osVersion: osVersion,
        language: language,
        deviceId: 'lx-probe',
        storage: const <String, Object?>{},
        localeStrings: const <String, String>{},
      );
      final PluginActivation activation;
      try {
        activation = await runtime.activate(
          environment,
          onHostRequest: _handleProbeHostRequest,
          timeout: const Duration(seconds: 6),
        );
      } on PluginException catch (error) {
        final message = error.message;
        if (error.code == PluginErrorCodes.timeout) {
          throw lxError('lx-inited', '脚本初始化超时：没有发送初始化事件（inited）');
        }
        if (message.contains('没有发送') || message.contains('洛雪')) rethrow;
        throw lxError('script', '洛雪脚本执行失败：$message');
      }

      RegisteredSource? probeSource;
      for (final source in activation.sources) {
        if (source.id == 'lx-probe') probeSource = source;
      }
      final rawPayload = probeSource
          ?.capability('playback.audio@1')
          ?.constants['probe'];
      Object? decoded;
      if (rawPayload is String && rawPayload.isNotEmpty) {
        try {
          decoded = jsonDecode(rawPayload);
        } on FormatException {
          decoded = null;
        }
      }
      final inited = decoded is Map ? decoded['inited'] : null;
      if (inited is! Map) {
        throw lxError('lx-inited', '脚本没有发送初始化事件（inited），可能不是洛雪音源脚本或已损坏');
      }
      if (inited['status'] == false) {
        final message = inited['message'] is String
            ? (inited['message'] as String).trim()
            : '';
        throw lxError(
          'lx-inited',
          message.isNotEmpty ? '脚本初始化失败：$message' : '脚本初始化失败',
        );
      }
      final rawSources = inited['sources'];
      if (rawSources is! Map) {
        throw lxError('lx-inited', '脚本没有声明任何音源平台');
      }
      final allPlatformNames = <String>[];
      final platforms = <LxPlatformSource>[];
      rawSources.forEach((key, value) {
        final platformId = key.toString();
        if (value is! Map) return;
        final type = value['type'];
        if (type is String && type.trim().isNotEmpty && type != 'music') {
          return;
        }
        final actions = value['actions'];
        if (actions is List && !actions.contains('musicUrl')) return;
        final nameRaw = value['name'];
        final displayName = nameRaw is String && nameRaw.trim().isNotEmpty
            ? nameRaw.trim()
            : (kLxPlatformLabels[platformId] ?? platformId);
        allPlatformNames.add(displayName);
        if (!kLxSupportedPlatforms.contains(platformId)) return;
        final rawQualities = value['qualitys'] ?? value['qualities'];
        final qualities = <String>[];
        if (rawQualities is List) {
          for (final item in rawQualities) {
            if (item is String && item.trim().isNotEmpty) {
              qualities.add(item.trim());
            }
          }
        }
        if (qualities.isEmpty) {
          qualities.addAll(const <String>['128k', '320k']);
        }
        platforms.add(
          LxPlatformSource(
            platform: platformId,
            displayName: displayName,
            qualities: List<String>.unmodifiable(qualities),
          ),
        );
      });
      if (platforms.isEmpty) {
        final supported = kLxSupportedPlatforms
            .map((id) => kLxPlatformLabels[id] ?? id)
            .join(' / ');
        throw lxError(
          'lx-unsupported-platform',
          '该脚本没有声明可颂音乐支持的平台（$supported）',
        );
      }
      return LxScriptProbeResult(
        meta: parseLxScriptMeta(code),
        platforms: List<LxPlatformSource>.unmodifiable(platforms),
        allPlatformNames: List<String>.unmodifiable(allPlatformNames),
      );
    } finally {
      try {
        await runtime.dispose();
      } catch (_) {}
    }
  }

  Future<Object?> _handleProbeHostRequest(HostRequest request) async {
    if (request.name == 'timer.set') {
      final first = request.first;
      var ms = 0;
      if (first is Map && first['ms'] is num) {
        ms = (first['ms'] as num).round();
      }
      if (ms < 0) ms = 0;
      if (ms > 2600) ms = 2600;
      await Future<void>.delayed(Duration(milliseconds: ms));
      return null;
    }
    throw const PluginException(PluginErrorCodes.permissionDenied, '导入探测阶段不联网');
  }
}
