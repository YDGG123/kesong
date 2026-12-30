import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import '../../../core/app_info.dart';
import '../../../core/storage/key_value_store.dart';
import '../../audio_effects/audio_effect_plugin_data.dart';
import '../models/plugin_error.dart';
import '../models/plugin_manifest.dart';
import '../models/plugin_record.dart';
import '../models/plugin_signature.dart';
import 'plugin_package.dart';
import 'plugin_storage_fs.dart';

/// 已安装插件清单在 KV 里的键（M-A 新增）。
const String kPluginsRecordKey = 'kesong.plugins.v1';

/// 待确认安装的插件（已解包校验、放在 `.staging/<uuid>/`，尚未搬到正式目录）。
class StagedPlugin {
  const StagedPlugin({
    required this.manifest,
    required this.digest,
    required this.stagingDir,
    required this.fileCount,
    required this.totalBytes,
    this.replaces,
    this.signer,
  });

  final PluginManifest manifest;
  final String digest;
  final String stagingDir;
  final int fileCount;
  final int totalBytes;

  /// 同 id 已安装的旧记录（更新场景）；首次安装为 null。
  final InstalledPluginRecord? replaces;

  /// 验签通过后的签名者（TOFU 首次固定 / 沿用旧签名者）；未签名为 null。
  final PluginSignerInfo? signer;

  bool get isUpdate => replaces != null;
  bool get isSigned => signer != null;
  bool get isOfficialSigned => signer?.isOfficial ?? false;
}

/// 插件文件与清单仓库：负责安装/卸载/数据目录/摘要计算，不涉及运行与 UI。
class PluginRepository {
  PluginRepository({
    required this.store,
    required this.fs,
    this.appVersion = kAppVersion,
    this.hostCapabilities = kHostCapabilitiesAll,
    this.allowedPermissions = kAllowedPermissionsMab,
    this.officialKey = kOfficialPluginKey,
    this.random,
  });

  final KeyValueStore store;
  final PluginStorageFs fs;
  final String appVersion;
  final Set<String> hostCapabilities;
  final Set<String> allowedPermissions;
  final PluginOfficialKey officialKey;
  final Random? random;

  // ---------- 记录（KV） ----------

  Future<List<InstalledPluginRecord>> loadRecords() async {
    final raw = await store.getString(kPluginsRecordKey);
    if (raw == null || raw.trim().isEmpty) return <InstalledPluginRecord>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return <InstalledPluginRecord>[];
      return decoded
          .map(InstalledPluginRecord.fromJson)
          .whereType<InstalledPluginRecord>()
          .toList();
    } on FormatException {
      return <InstalledPluginRecord>[];
    }
  }

  Future<void> saveRecords(List<InstalledPluginRecord> records) async {
    final payload = jsonEncode(
      records.map((record) => record.toJson()).toList(growable: false),
    );
    await store.setString(kPluginsRecordKey, payload);
  }

  // ---------- 目录与文件 ----------

  Future<String> pluginDir(String id) async => '${await fs.pluginsRoot()}/$id';

  Future<String> stagingRoot() async => '${await fs.pluginsRoot()}/.staging';

  Future<String> dataDir(String id) async => '${await fs.dataRoot()}/$id';

  Future<Uint8List?> readBytes(String path) => fs.readBytes(path);

  Future<String> readCode(PluginManifest manifest, String dir) async {
    final main = manifest.main;
    if (main == null) {
      throw const PluginException(PluginErrorCodes.script, '音效数据插件没有入口脚本');
    }
    final bytes = await fs.readBytes('$dir/$main');
    if (bytes == null) {
      throw PluginException(PluginErrorCodes.script, '插件入口脚本不存在：$main');
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// 读取插件包内文件文本（如 `effects.data`）；文件不存在返回 null。
  Future<String?> readPluginTextFile(String dir, String relativePath) async {
    final bytes = await fs.readBytes('$dir/$relativePath');
    if (bytes == null) return null;
    return utf8.decode(bytes, allowMalformed: true);
  }

  /// 读取某目录的 plugin.json；损坏/不合法返回 null（不抛错，供管理页显示异常）。
  Future<PluginManifest?> tryReadManifest(String dir) async {
    try {
      final bytes = await fs.readBytes('$dir/plugin.json');
      if (bytes == null) return null;
      var text = utf8.decode(bytes, allowMalformed: true);
      if (text.startsWith('\uFEFF')) text = text.substring(1);
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      return PluginManifest.parse(
        decoded,
        appVersion: appVersion,
        hostCapabilities: hostCapabilities,
        allowedPermissions: allowedPermissions,
        installedSourceIds: const <String>{},
        allowReservedSourceIds: true,
      );
    } catch (_) {
      return null;
    }
  }

  /// 遍历目录计算内容摘要（与 [contentDigestFromFiles] 同一算法）。
  Future<String> computeDirDigest(String dir) async {
    final files = <String, Uint8List>{};
    await _collectFiles(dir, '', files);
    return contentDigestFromFiles(files);
  }

  Future<void> _collectFiles(
    String root,
    String relative,
    Map<String, Uint8List> out,
  ) async {
    final current = relative.isEmpty ? root : '$root/$relative';
    final names = await fs.listDir(current);
    for (final name in names) {
      final rel = relative.isEmpty ? name : '$relative/$name';
      final abs = '$root/$rel';
      final bytes = await fs.readBytes(abs);
      if (bytes != null) {
        out[rel] = bytes;
        continue;
      }
      // 不是文件 → 当作目录继续展开（readBytes 对目录返回 null）。
      await _collectFiles(root, rel, out);
    }
  }

  // ---------- 安装 ----------

  /// 第一步：解析、校验并解压到 `.staging/<uuid>/`。不合规抛 [PluginException]。
  Future<StagedPlugin> stagePackage(
    Uint8List packageBytes, {
    required List<InstalledPluginRecord> records,
    Set<String> otherSourceIds = const <String>{},
  }) async {
    final parsed = parsePluginPackage(packageBytes);
    if (parsed.manifestJson['kind'] == kLxScriptKind) {
      throw const PluginException('invalid-package', '洛雪兼容脚本请通过「导入洛雪音源」导入');
    }
    // 更新同一个插件时，它自己旧版本占用的来源 id 不算冲突（不能拦住升级）。
    final rawId = parsed.manifestJson['id'];
    final conflicts = rawId is String
        ? await sourceIdsOfOthers(records, exceptPluginId: rawId)
        : otherSourceIds;
    // 保留来源 id 是否允许，交由 M-C 验签结果决定（官方签名才放行）。
    final manifest = PluginManifest.parse(
      parsed.manifestJson,
      appVersion: appVersion,
      hostCapabilities: hostCapabilities,
      allowedPermissions: allowedPermissions,
      installedSourceIds: conflicts,
      allowReservedSourceIds: true,
    );
    final main = manifest.main;
    if (main != null && !parsed.files.containsKey(main)) {
      throw PluginException('invalid-package', '插件包缺少入口脚本：$main');
    }
    final effectsDataPath = manifest.effectsDataPath;
    if (effectsDataPath != null) {
      final dataBytes = parsed.files[effectsDataPath];
      if (dataBytes == null) {
        throw PluginException(
          'invalid-package',
          '插件包缺少音效数据文件：$effectsDataPath',
        );
      }
      if (dataBytes.length > kAudioEffectPluginDataMaxBytes) {
        throw const PluginException('invalid-package', '音效数据文件超过 256 KB 上限');
      }
    }
    final existing = records.where((r) => r.id == manifest.id).firstOrNull;
    if (existing != null) {
      final cmp = comparePluginVersions(manifest.version, existing.version);
      if (cmp < 0) {
        throw PluginException(
          'version-conflict',
          '已安装更新的版本 ${existing.version}，不能降级到 ${manifest.version}',
        );
      }
      if (cmp == 0) {
        throw PluginException(
          'version-conflict',
          '已安装相同版本 ${existing.version}，无需重复安装',
        );
      }
    }
    final digest = contentDigestFromFiles(parsed.files);
    final signer = await verifyPackageSignature(
      signatureBytes: parsed.files[kPluginSignatureFileName],
      contentDigest: digest,
      manifest: manifest,
      replaces: existing,
    );
    final stagingDir = '${await stagingRoot()}/${_newUuid()}';
    var total = 0;
    for (final entry in parsed.files.entries) {
      await fs.writeBytes('$stagingDir/${entry.key}', entry.value);
      total += entry.value.length;
    }
    return StagedPlugin(
      manifest: manifest,
      digest: digest,
      stagingDir: stagingDir,
      fileCount: parsed.files.length,
      totalBytes: total,
      replaces: existing,
      signer: signer,
    );
  }

  /// 洛雪兼容脚本：宿主已生成合成清单与入口脚本，直接写入 staging 等待确认。
  Future<StagedPlugin> stageLxFiles({
    required Map<String, Object?> manifestJson,
    required Map<String, Uint8List> files,
    required List<InstalledPluginRecord> records,
  }) async {
    final rawId = manifestJson['id'];
    final conflicts = rawId is String
        ? await sourceIdsOfOthers(records, exceptPluginId: rawId)
        : const <String>{};
    final manifest = PluginManifest.parse(
      manifestJson,
      appVersion: appVersion,
      hostCapabilities: hostCapabilities,
      allowedPermissions: allowedPermissions,
      installedSourceIds: conflicts,
      allowReservedSourceIds: false,
    );
    if (manifest.kind != kLxScriptKind) {
      throw const PluginException('invalid-package', '不是洛雪兼容脚本');
    }
    final main = manifest.main;
    if (main == null || !files.containsKey(main)) {
      throw PluginException('invalid-package', '插件包缺少入口脚本：${main ?? ''}');
    }
    final existing = records.where((r) => r.id == manifest.id).firstOrNull;
    if (existing != null) {
      final cmp = comparePluginVersions(manifest.version, existing.version);
      if (cmp < 0) {
        throw PluginException(
          'version-conflict',
          '已安装更新的版本 ${existing.version}，不能降级到 ${manifest.version}',
        );
      }
      if (cmp == 0) {
        throw PluginException(
          'version-conflict',
          '已安装相同版本 ${existing.version}，请重新导入更新的脚本',
        );
      }
    }
    final digest = contentDigestFromFiles(files);
    final stagingDir = '${await stagingRoot()}/${_newUuid()}';
    var total = 0;
    for (final entry in files.entries) {
      await fs.writeBytes('$stagingDir/${entry.key}', entry.value);
      total += entry.value.length;
    }
    return StagedPlugin(
      manifest: manifest,
      digest: digest,
      stagingDir: stagingDir,
      fileCount: files.length,
      totalBytes: total,
      replaces: existing,
    );
  }

  /// 对已解包/安装文件做签名校验（阶段校验与运行期校验共用同一套规则）：
  Future<PluginSignerInfo?> verifyPackageSignature({
    required Uint8List? signatureBytes,
    required String contentDigest,
    required PluginManifest manifest,
    InstalledPluginRecord? replaces,
    PluginOfficialKey? officialKeyOverride,
  }) async {
    final official = officialKeyOverride ?? officialKey;
    final reservedIds = <String>[
      for (final source in manifest.sources)
        if (kReservedSourceIds.contains(source.id)) source.id,
    ];
    final pinned = replaces?.signer;
    if (signatureBytes == null) {
      if (pinned != null) {
        throw const PluginException(
          PluginErrorCodes.signatureRequired,
          '已安装版本带签名校验，新版本必须继续提供有效签名',
        );
      }
      if (reservedIds.isNotEmpty) {
        throw PluginException(
          PluginErrorCodes.officialSignatureRequired,
          '来源 id「${reservedIds.first}」只允许由可颂音乐官方签名插件使用',
        );
      }
      return null;
    }
    final signature = PluginSignatureFile.parseBytes(signatureBytes);
    final isOfficialKey =
        signature.keyId == official.keyId &&
        signature.publicKeyBase64 == official.publicKeyBase64;
    if (signature.keyId == official.keyId && !isOfficialKey) {
      throw const PluginException(
        PluginErrorCodes.signatureKeyMismatch,
        '签名公钥与可颂音乐官方公钥不一致',
      );
    }
    await signature.verifyAgainstDigest(contentDigest);
    final signer = signature.signer;
    if (reservedIds.isNotEmpty && !isOfficialKey) {
      throw PluginException(
        PluginErrorCodes.officialSignatureRequired,
        '来源 id「${reservedIds.first}」只允许由可颂音乐官方签名插件使用',
      );
    }
    if (pinned != null && !pinned.sameKeyAs(signer)) {
      throw const PluginException(
        PluginErrorCodes.signatureKeyMismatch,
        '签名密钥与首次安装时固定的密钥不一致，无法覆盖更新',
      );
    }
    return signer;
  }

  /// 校验安装目录里的 `kesong.sig.json` 与记录/保留来源 id 是否仍匹配。
  Future<PluginSignerInfo?> verifyInstalledSignature({
    required String dir,
    required PluginManifest manifest,
    required String digest,
    required InstalledPluginRecord record,
  }) async {
    final usesReserved = manifest.sources.any(
      (source) => kReservedSourceIds.contains(source.id),
    );
    if (record.signer == null && !usesReserved) return null;
    final bytes = await fs.readBytes('$dir/$kPluginSignatureFileName');
    return verifyPackageSignature(
      signatureBytes: bytes,
      contentDigest: digest,
      manifest: manifest,
      replaces: record,
    );
  }

  Future<void> discardStaged(StagedPlugin staged) async {
    await fs.deleteRecursive(staged.stagingDir);
  }

  /// 第二步（用户确认后）：把 staging 搬到正式目录并写入记录（默认禁用）。
  Future<InstalledPluginRecord> commitInstall(
    StagedPlugin staged,
    List<InstalledPluginRecord> records, {
    required PluginApprovalSnapshot approved,
    required PluginOrigin origin,
    bool lxAllowHttp = false,
    int lxPriority = 0,
    int Function()? nowMs,
  }) async {
    final now = nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch;
    final target = await pluginDir(staged.manifest.id);
    await fs.deleteRecursive(target);
    await fs.rename(staged.stagingDir, target);
    final old = staged.replaces;
    final record = InstalledPluginRecord(
      id: staged.manifest.id,
      version: staged.manifest.version,
      enabled: false,
      digest: staged.digest,
      approvedDigest: staged.digest,
      approved: approved,
      origin: origin,
      installedAt: old?.installedAt ?? now,
      approvedAt: now,
      signer: staged.signer,
      lxAllowHttp: lxAllowHttp,
      lxPriority: lxPriority,
    );
    final next = records.where((r) => r.id != record.id).toList()..add(record);
    next.sort((a, b) => a.installedAt.compareTo(b.installedAt));
    await saveRecords(next);
    return record;
  }

  /// 卸载：删除插件目录、数据目录与记录。
  Future<List<InstalledPluginRecord>> uninstall(
    InstalledPluginRecord record,
    List<InstalledPluginRecord> records,
  ) async {
    await fs.deleteRecursive(await pluginDir(record.id));
    await fs.deleteRecursive(await dataDir(record.id));
    final next = records.where((r) => r.id != record.id).toList();
    await saveRecords(next);
    return next;
  }

  /// 清除数据（不卸载）：删 `kesong-plugin-data/<id>/`。
  Future<void> clearData(String id) async {
    await fs.deleteRecursive(await dataDir(id));
  }

  /// 清理上次崩溃遗留的 staging 临时目录。
  Future<void> cleanStaging() async {
    await fs.deleteRecursive(await stagingRoot());
  }

  // ---------- 插件数据目录 ----------

  Future<Map<String, Object?>> readStorage(String id) async {
    final text = await readDataText(id, 'storage.json');
    if (text == null || text.trim().isEmpty) return <String, Object?>{};
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return <String, Object?>{};
      final out = <String, Object?>{};
      decoded.forEach((key, value) => out[key.toString()] = value);
      return out;
    } on FormatException {
      return <String, Object?>{};
    }
  }

  Future<void> writeStorage(String id, Map<String, Object?> storage) async {
    await writeDataTextAtomically(id, 'storage.json', jsonEncode(storage));
  }

  Future<String?> readDataText(String id, String filename) async {
    final dir = await dataDir(id);
    final bytes = await fs.readBytes('$dir/$filename');
    if (bytes == null) return null;
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> writeDataTextAtomically(
    String id,
    String filename,
    String text,
  ) async {
    final dir = await dataDir(id);
    final tmp = '$dir/.$filename.tmp';
    await fs.writeBytes(tmp, utf8.encode(text));
    final target = '$dir/$filename';
    await fs.deleteRecursive(target);
    await fs.rename(tmp, target);
  }

  /// 每个插件在本机稳定的随机 id（首次写 `device-id`，之后复用）。
  Future<String> deviceId(String id) async {
    final existing = await readDataText(id, 'device-id');
    if (existing != null && existing.trim().length >= 16) {
      return existing.trim();
    }
    final generated = _newUuid().replaceAll('-', '');
    final dir = await dataDir(id);
    await fs.writeBytes('$dir/device-id', utf8.encode(generated));
    return generated;
  }

  /// 追加一条插件日志（`logs.json`，最多保留 100 条）。
  Future<void> appendLog(
    String id, {
    required String level,
    required String message,
    int Function()? nowMs,
  }) async {
    final list = await readLogs(id);
    list.add(<String, Object?>{
      'at': nowMs?.call() ?? DateTime.now().millisecondsSinceEpoch,
      'level': level,
      'message': message.length > 1024 ? message.substring(0, 1024) : message,
    });
    while (list.length > 100) {
      list.removeAt(0);
    }
    await writeDataTextAtomically(id, 'logs.json', jsonEncode(list));
  }

  /// 清空插件日志（删除 logs.json）。
  Future<void> clearLogs(String id) async {
    await writeDataTextAtomically(id, 'logs.json', '[]');
  }

  Future<List<Map<String, Object?>>> readLogs(String id) async {
    final text = await readDataText(id, 'logs.json');
    if (text == null || text.trim().isEmpty) return <Map<String, Object?>>[];
    try {
      final decoded = jsonDecode(text);
      if (decoded is! List) return <Map<String, Object?>>[];
      return decoded
          .whereType<Map>()
          .map(
            (item) => item.map((key, value) => MapEntry(key.toString(), value)),
          )
          .toList();
    } on FormatException {
      return <Map<String, Object?>>[];
    }
  }

  /// 记录里所有「其它插件」占用的来源 id（安装新插件时查冲突用）。
  Future<Set<String>> sourceIdsOfOthers(
    List<InstalledPluginRecord> records, {
    String? exceptPluginId,
  }) async {
    final out = <String>{};
    for (final record in records) {
      if (record.id == exceptPluginId) continue;
      final manifest = await tryReadManifest(await pluginDir(record.id));
      if (manifest != null) out.addAll(manifest.allSourceIds);
    }
    return out;
  }

  String _newUuid() {
    final source = random ?? Random.secure();
    final bytes = List<int>.generate(16, (_) => source.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

extension<T> on Iterable<T> {
  T? get firstOrNull {
    for (final item in this) {
      return item;
    }
    return null;
  }
}
