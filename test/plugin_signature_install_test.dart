import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/manager/plugin_repository.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_record.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

import 'support/plugin_test_support.dart';

Matcher _throwsPlugin(String code) =>
    throwsA(isA<PluginException>().having((e) => e.code, 'code', code));

class _RepoHarness {
  _RepoHarness._(this.repo, this.kv, this.fs, this.officialKey);

  final PluginRepository repo;
  final MemoryKeyValueStore kv;
  final MemoryPluginStorageFs fs;
  final PluginOfficialKey officialKey;

  static Future<_RepoHarness> create({
    required String officialKeyId,
    required List<int> officialSeed,
    bool useBuiltInOfficial = false,
  }) async {
    final kv = MemoryKeyValueStore();
    final fs = MemoryPluginStorageFs();
    final official = useBuiltInOfficial
        ? kOfficialPluginKey
        : PluginOfficialKey(
            keyId: officialKeyId,
            publicKeyBase64: await testPublicKeyBase64(officialSeed),
          );
    final repo = PluginRepository(
      store: kv,
      fs: fs,
      appVersion: '1.2.0',
      officialKey: official,
    );
    return _RepoHarness._(repo, kv, fs, official);
  }

  Future<InstalledPluginRecord> install(
    Map<String, String> files, {
    int? now,
  }) async {
    final records = await repo.loadRecords();
    final staged = await repo.stagePackage(
      packTestPlugin(files),
      records: records,
    );
    final approved = PluginApprovalSnapshot.fromManifest(staged.manifest);
    final record = await repo.commitInstall(
      staged,
      records,
      approved: approved,
      origin: const PluginOrigin.file(),
      nowMs: () => now ?? 1700000000000,
    );
    return record;
  }
}

void main() {
  late _RepoHarness h;
  setUp(() async {
    h = await _RepoHarness.create(
      officialKeyId: 'test-official',
      officialSeed: kTestSigningSeed,
    );
  });

  test('未签名第三方插件可安装，记录 signer 为空且运行期验签返回 null', () async {
    final record = await h.install(samplePluginFiles());
    expect(record.signer, isNull);
    final dir = await h.repo.pluginDir(record.id);
    final verify = await h.repo.verifyInstalledSignature(
      dir: dir,
      manifest: PluginManifest.parse(sampleManifestMap()),
      digest: record.digest,
      record: record,
    );
    expect(verify, isNull);
  });

  test('带测试签名的第三方插件安装后固定 signer，commit 持久化', () async {
    final files = await signTestPluginFiles(
      samplePluginFiles(),
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    final record = await h.install(files);
    expect(record.signer?.keyId, 'third-party-v1');
    expect(record.isSigned, isTrue);
    expect(record.isOfficialSigned, isFalse);
    final reloaded = (await h.repo.loadRecords()).single;
    expect(reloaded.signer?.keyId, 'third-party-v1');
    expect(
      reloaded.signer?.publicKeyBase64,
      await testPublicKeyBase64(kTestSigningSeed),
    );
    final dir = await h.repo.pluginDir(record.id);
    final verified = await h.repo.verifyInstalledSignature(
      dir: dir,
      manifest: PluginManifest.parse(sampleManifestMap()),
      digest: await h.repo.computeDirDigest(dir),
      record: reloaded,
    );
    expect(verified?.keyId, 'third-party-v1');
  });

  test('同密钥签名更新保留 signer；不同密钥或丢失签名均拒绝', () async {
    final v1 = await signTestPluginFiles(
      samplePluginFiles(),
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    await h.install(v1);
    final v2 = await signTestPluginFiles(
      samplePluginFiles(manifest: sampleManifestMap(version: '1.0.1')),
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    final record = await h.install(v2, now: 1700000001000);
    expect(record.version, '1.0.1');
    expect(record.signer?.keyId, 'third-party-v1');

    final records = await h.repo.loadRecords();
    final v3OtherKey = await signTestPluginFiles(
      samplePluginFiles(manifest: sampleManifestMap(version: '1.0.2')),
      seed: kOtherSigningSeed,
      keyId: 'third-party-v2',
    );
    await expectLater(
      h.repo.stagePackage(packTestPlugin(v3OtherKey), records: records),
      _throwsPlugin(PluginErrorCodes.signatureKeyMismatch),
    );
    final v3Unsigned = samplePluginFiles(
      manifest: sampleManifestMap(version: '1.0.2'),
    );
    await expectLater(
      h.repo.stagePackage(packTestPlugin(v3Unsigned), records: records),
      _throwsPlugin(PluginErrorCodes.signatureRequired),
    );
  });

  test('未签名旧版首次升级到签名版时 TOFU 固定新密钥', () async {
    await h.install(samplePluginFiles());
    final signed = await signTestPluginFiles(
      samplePluginFiles(manifest: sampleManifestMap(version: '1.0.1')),
      seed: kOtherSigningSeed,
      keyId: 'third-party-new',
    );
    final record = await h.install(signed, now: 1700000002000);
    expect(record.signer?.keyId, 'third-party-new');
  });

  test('签名摘要不匹配或签名字节损坏在暂存阶段被拒绝', () async {
    final signed = await signTestPluginFiles(
      samplePluginFiles(),
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    final tamperedContent = Map<String, String>.from(signed)
      ..['index.js'] = '${signed['index.js']} // tampered';
    await expectLater(
      h.repo.stagePackage(packTestPlugin(tamperedContent), records: const []),
      _throwsPlugin(PluginErrorCodes.signatureDigestMismatch),
    );

    final json =
        jsonDecode(signed[kPluginSignatureFileName]!) as Map<String, dynamic>;
    final signature = base64Decode(json['signature'] as String)..[0] ^= 0xff;
    json['signature'] = base64Encode(signature);
    final tamperedSig = Map<String, String>.from(signed)
      ..[kPluginSignatureFileName] = jsonEncode(json);
    await expectLater(
      h.repo.stagePackage(packTestPlugin(tamperedSig), records: const []),
      _throwsPlugin(PluginErrorCodes.signatureInvalid),
    );
  });

  test('保留来源 id：未签名、第三方签名均拒绝，官方公钥签名才放行', () async {
    final manifest = sampleManifestMap(
      id: 'official-kugou',
      permissions: ['net'],
      hosts: ['api.example.com'],
      sources: [
        {
          'id': 'kugou',
          'name': '酷狗音乐',
          'requires': ['search@1'],
        },
      ],
    );
    await expectLater(
      h.repo.stagePackage(
        packTestPlugin(samplePluginFiles(manifest: manifest)),
        records: const [],
      ),
      _throwsPlugin(PluginErrorCodes.officialSignatureRequired),
    );

    final thirdParty = await signTestPluginFiles(
      samplePluginFiles(manifest: manifest),
      seed: kOtherSigningSeed,
      keyId: 'third-party',
    );
    await expectLater(
      h.repo.stagePackage(packTestPlugin(thirdParty), records: const []),
      _throwsPlugin(PluginErrorCodes.officialSignatureRequired),
    );

    final officialSigned = await signTestPluginFiles(
      samplePluginFiles(manifest: manifest),
      seed: kTestSigningSeed,
      keyId: 'test-official',
    );
    final staged = await h.repo.stagePackage(
      packTestPlugin(officialSigned),
      records: const [],
    );
    expect(staged.signer?.keyId, 'test-official');
    expect(staged.signer?.isOfficialFor(h.officialKey), isTrue);
    final record = await h.repo.commitInstall(
      staged,
      const [],
      approved: PluginApprovalSnapshot.fromManifest(staged.manifest),
      origin: const PluginOrigin.file(),
    );
    expect(record.signer?.isOfficialFor(h.officialKey), isTrue);
  });

  test('官方 keyId 配非内置公钥被识别为 key mismatch', () async {
    final hOfficial = await _RepoHarness.create(
      officialKeyId: kOfficialPluginKeyId,
      officialSeed: kTestSigningSeed,
    );
    final spoof = await signTestPluginFiles(
      samplePluginFiles(),
      seed: kOtherSigningSeed,
      keyId: kOfficialPluginKeyId,
    );
    await expectLater(
      hOfficial.repo.stagePackage(packTestPlugin(spoof), records: const []),
      _throwsPlugin(PluginErrorCodes.signatureKeyMismatch),
    );

    final builtIn = await _RepoHarness.create(
      officialKeyId: kOfficialPluginKeyId,
      officialSeed: kTestSigningSeed,
      useBuiltInOfficial: true,
    );
    await expectLater(
      builtIn.repo.stagePackage(packTestPlugin(spoof), records: const []),
      _throwsPlugin(PluginErrorCodes.signatureKeyMismatch),
    );
  });

  test('运行期校验拦截签名文件被篡改、缺失或摘要被改', () async {
    final files = await signTestPluginFiles(
      samplePluginFiles(),
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    final record = await h.install(files);
    final dir = await h.repo.pluginDir(record.id);
    final manifest = PluginManifest.parse(sampleManifestMap());
    final sigPath = '$dir/$kPluginSignatureFileName';
    final originalSig = h.fs.files[sigPath]!;

    h.fs.files[sigPath] = Uint8List.fromList(utf8.encode('{broken'));
    await expectLater(
      h.repo.verifyInstalledSignature(
        dir: dir,
        manifest: manifest,
        digest: record.digest,
        record: record,
      ),
      _throwsPlugin(PluginErrorCodes.signatureInvalid),
    );

    h.fs.files.remove(sigPath);
    await expectLater(
      h.repo.verifyInstalledSignature(
        dir: dir,
        manifest: manifest,
        digest: record.digest,
        record: record,
      ),
      _throwsPlugin(PluginErrorCodes.signatureRequired),
    );

    final json = jsonDecode(utf8.decode(originalSig)) as Map<String, dynamic>;
    json['signedDigest'] = '0' * 64;
    h.fs.files[sigPath] = Uint8List.fromList(utf8.encode(jsonEncode(json)));
    await expectLater(
      h.repo.verifyInstalledSignature(
        dir: dir,
        manifest: manifest,
        digest: record.digest,
        record: record,
      ),
      _throwsPlugin(PluginErrorCodes.signatureDigestMismatch),
    );

    h.fs.files[sigPath] = originalSig;
    final verified = await h.repo.verifyInstalledSignature(
      dir: dir,
      manifest: manifest,
      digest: record.digest,
      record: record,
    );
    expect(verified?.keyId, 'third-party-v1');
  });

  test('未签名插件目录里多出的签名文件不授予信任，也不影响运行', () async {
    final record = await h.install(samplePluginFiles());
    final dir = await h.repo.pluginDir(record.id);
    final signed = await signTestPluginFiles(
      samplePluginFiles(),
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    await h.fs.writeBytes(
      '$dir/$kPluginSignatureFileName',
      utf8.encode(signed[kPluginSignatureFileName]!),
    );
    final verified = await h.repo.verifyInstalledSignature(
      dir: dir,
      manifest: PluginManifest.parse(sampleManifestMap()),
      digest: record.digest,
      record: record,
    );
    expect(verified, isNull);
  });

  test('插件包签名文件不参与内容摘要，纯签名变化不改变 contentDigest', () async {
    final unsigned = samplePluginFiles();
    final signed = await signTestPluginFiles(
      unsigned,
      seed: kTestSigningSeed,
      keyId: 'third-party-v1',
    );
    Uint8List toBytes(Map<String, String> files) =>
        Uint8List.fromList(packTestPlugin(files));
    final parsedUnsigned = parsePluginPackage(toBytes(unsigned));
    final parsedSigned = parsePluginPackage(toBytes(signed));
    expect(
      contentDigestFromFiles(parsedSigned.files),
      contentDigestFromFiles(parsedUnsigned.files),
    );
  });
}
