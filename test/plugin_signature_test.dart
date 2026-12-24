import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/manager/plugin_package.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_record.dart';
import 'package:kesong/features/plugins/models/plugin_signature.dart';

import 'support/plugin_test_support.dart';

Matcher _throwsPlugin(String code) {
  return throwsA(isA<PluginException>().having((e) => e.code, 'code', code));
}

Map<String, Uint8List> _bytes(Map<String, String> files) => {
  for (final entry in files.entries)
    entry.key: Uint8List.fromList(utf8.encode(entry.value)),
};

PluginSignatureFile _parse(Map<String, String> files) {
  return PluginSignatureFile.parseBytes(
    Uint8List.fromList(utf8.encode(files[kPluginSignatureFileName]!)),
  );
}

void main() {
  group('PluginSignatureFile 解析与验签', () {
    test('合法 Ed25519 签名解析并通过内容摘要校验', () async {
      final files = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'test-plugin-key',
      );
      final digest = contentDigestFromFiles(_bytes(files));
      final sig = _parse(files);
      expect(sig.algorithm, 'ed25519');
      expect(sig.keyId, 'test-plugin-key');
      expect(sig.signedDigest, digest);
      expect(
        sig.signer.publicKeyBase64,
        await testPublicKeyBase64(kTestSigningSeed),
      );
      expect(sig.signer.isOfficial, isFalse);
      await sig.verifyAgainstDigest(digest);
    });

    test('官方公钥常量可校验官方 keyId 匹配，但不会把测试密钥误判为官方', () async {
      final tempFiles = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: kOfficialPluginKeyId,
      );
      final sig = _parse(tempFiles);
      // keyId 相同但公钥不是内置官方公钥。
      expect(sig.signer.isOfficial, isFalse);
      final official = PluginOfficialKey(
        keyId: sig.keyId,
        publicKeyBase64: sig.publicKeyBase64,
      );
      expect(sig.signer.isOfficialFor(official), isTrue);
    });

    test('摘要被篡改返回 signature-digest-mismatch', () async {
      final files = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'test-key',
      );
      final sig = _parse(files);
      await expectLater(
        sig.verifyAgainstDigest('0' * 64),
        _throwsPlugin(PluginErrorCodes.signatureDigestMismatch),
      );
    });

    test('内容被改动后旧签名无法通过内容摘要校验', () async {
      final files = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'test-key',
      );
      final sig = _parse(files);
      final tampered = Map<String, String>.from(files)
        ..['index.js'] = '${files['index.js']} // tampered';
      final digest = contentDigestFromFiles(_bytes(tampered));
      await expectLater(
        sig.verifyAgainstDigest(digest),
        _throwsPlugin(PluginErrorCodes.signatureDigestMismatch),
      );
    });

    test('签名字节被篡改返回 signature-invalid', () async {
      final files = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'test-key',
      );
      final json =
          jsonDecode(files[kPluginSignatureFileName]!) as Map<String, dynamic>;
      final signatureBytes = base64Decode(json['signature'] as String);
      signatureBytes[0] ^= 0xff;
      json['signature'] = base64Encode(signatureBytes);
      final tampered = PluginSignatureFile.parseBytes(
        Uint8List.fromList(utf8.encode(jsonEncode(json))),
      );
      final digest = contentDigestFromFiles(_bytes(files));
      await expectLater(
        tampered.verifyAgainstDigest(digest),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
    });

    test('替换公钥但不换签名返回 signature-invalid', () async {
      final files = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'test-key',
      );
      final json =
          jsonDecode(files[kPluginSignatureFileName]!) as Map<String, dynamic>;
      json['publicKey'] = await testPublicKeyBase64(kOtherSigningSeed);
      final tampered = PluginSignatureFile.parseBytes(
        Uint8List.fromList(utf8.encode(jsonEncode(json))),
      );
      final digest = contentDigestFromFiles(_bytes(files));
      await expectLater(
        tampered.verifyAgainstDigest(digest),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
    });

    test('signedDigest 大写十六进制按小写归一化', () async {
      final files = await signTestPluginFiles(
        samplePluginFiles(),
        seed: kTestSigningSeed,
        keyId: 'test-key',
      );
      final json =
          jsonDecode(files[kPluginSignatureFileName]!) as Map<String, dynamic>;
      json['signedDigest'] = (json['signedDigest'] as String).toUpperCase();
      final parsed = PluginSignatureFile.parseBytes(
        Uint8List.fromList(utf8.encode(jsonEncode(json))),
      );
      final digest = contentDigestFromFiles(_bytes(files));
      expect(parsed.signedDigest, digest);
      await parsed.verifyAgainstDigest(digest);
    });

    test('算法不支持返回 signature-invalid', () {
      final raw = <String, dynamic>{
        'algorithm': 'rsa',
        'keyId': 'test-key',
        'publicKey': base64Encode(List<int>.filled(32, 1)),
        'signedDigest': 'a' * 64,
        'signature': base64Encode(List<int>.filled(64, 2)),
      };
      expect(
        () => PluginSignatureFile.parseBytes(
          Uint8List.fromList(utf8.encode(jsonEncode(raw))),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
    });

    test('JSON 损坏、顶层非对象、缺字段、keyId 非法、Base64 长度错误均拒绝', () {
      final valid = <String, dynamic>{
        'algorithm': 'ed25519',
        'keyId': 'test-key',
        'publicKey': base64Encode(List<int>.filled(32, 1)),
        'signedDigest': 'a' * 64,
        'signature': base64Encode(List<int>.filled(64, 2)),
      };
      Uint8List enc(Object value) =>
          Uint8List.fromList(utf8.encode(jsonEncode(value)));

      expect(
        () => PluginSignatureFile.parseBytes(
          Uint8List.fromList(utf8.encode('{not json')),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      expect(
        () => PluginSignatureFile.parseBytes(
          Uint8List.fromList(utf8.encode('[]')),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      for (final field in [
        'algorithm',
        'keyId',
        'publicKey',
        'signedDigest',
        'signature',
      ]) {
        final copy = Map<String, dynamic>.from(valid)..remove(field);
        expect(
          () => PluginSignatureFile.parseBytes(enc(copy)),
          _throwsPlugin(PluginErrorCodes.signatureInvalid),
          reason: 'missing $field',
        );
      }
      expect(
        () => PluginSignatureFile.parseBytes(
          enc({...valid, 'keyId': 'bad key with spaces'}),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      expect(
        () => PluginSignatureFile.parseBytes(
          enc({...valid, 'publicKey': base64Encode(List<int>.filled(31, 1))}),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      expect(
        () => PluginSignatureFile.parseBytes(
          enc({...valid, 'signature': base64Encode(List<int>.filled(63, 2))}),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      expect(
        () => PluginSignatureFile.parseBytes(
          enc({...valid, 'signedDigest': 'xyz'}),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      expect(
        () => PluginSignatureFile.parseBytes(
          enc({...valid, 'signature': 'not base64 !!!'}),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
      expect(
        () => PluginSignatureFile.parseBytes(
          Uint8List(kPluginSignatureMaxBytes + 1),
        ),
        _throwsPlugin(PluginErrorCodes.signatureInvalid),
      );
    });
  });

  group('插件记录签名者持久化', () {
    test('signer 写入 JSON 并可还原；旧记录无 signer 兼容', () {
      final signer = PluginSignerInfo(
        keyId: 'test-key',
        publicKeyBase64: base64Encode(List<int>.filled(32, 7)),
      );
      final record = InstalledPluginRecord(
        id: 'hello-music',
        version: '1.0.0',
        digest: 'a' * 64,
        approvedDigest: 'a' * 64,
        enabled: true,
        approved: const PluginApprovalSnapshot(
          permissions: <String>[],
          hosts: <String>[],
          secrets: <String>[],
          requires: <String>[],
        ),
        origin: const PluginOrigin.file(),
        installedAt: 1,
        approvedAt: 1,
        signer: signer,
      );
      final json = jsonDecode(jsonEncode(record.toJson()));
      final restored = InstalledPluginRecord.fromJson(
        Map<String, dynamic>.from(json as Map),
      )!;
      expect(restored.signer?.keyId, 'test-key');
      expect(restored.signer?.publicKeyBase64, signer.publicKeyBase64);
      expect(restored.isSigned, isTrue);
      expect(restored.isOfficialSigned, isFalse);

      final legacy = record.toJson()..remove('signer');
      final legacyRestored = InstalledPluginRecord.fromJson(
        Map<String, dynamic>.from(legacy),
      )!;
      expect(legacyRestored.signer, isNull);
      expect(legacyRestored.isSigned, isFalse);
    });

    test('qualities 清洗排序写入 JSON 并可还原，旧记录缺省为空', () {
      final record = InstalledPluginRecord(
        id: 'hello-music',
        version: '1.0.0',
        digest: 'a' * 64,
        approvedDigest: 'a' * 64,
        enabled: true,
        approved: const PluginApprovalSnapshot(
          permissions: <String>[],
          hosts: <String>[],
          secrets: <String>[],
          requires: <String>[],
        ),
        origin: const PluginOrigin.file(),
        installedAt: 1,
        approvedAt: 1,
        qualities: normalizePlaybackQualities(const <String>[
          'lossless',
          'unknown',
          'standard',
          'high',
        ]),
      );
      expect(record.qualities, <String>['standard', 'high', 'lossless']);
      final restored = InstalledPluginRecord.fromJson(
        jsonDecode(jsonEncode(record.toJson())),
      )!;
      expect(restored.qualities, record.qualities);

      final legacy = record.toJson()..remove('qualities');
      final legacyRestored = InstalledPluginRecord.fromJson(legacy)!;
      expect(legacyRestored.qualities, isEmpty);
      expect(record.copyWith(enabled: false).qualities, record.qualities);
    });

    test('copyWith 可将 signer 设为 null 或保持不变', () {
      final signer = PluginSignerInfo(
        keyId: kOfficialPluginKeyId,
        publicKeyBase64: kOfficialPluginPublicKey,
      );
      final record = InstalledPluginRecord(
        id: 'hello-music',
        version: '1.0.0',
        digest: 'a' * 64,
        approvedDigest: 'a' * 64,
        enabled: true,
        approved: const PluginApprovalSnapshot(
          permissions: <String>[],
          hosts: <String>[],
          secrets: <String>[],
          requires: <String>[],
        ),
        origin: const PluginOrigin.file(),
        installedAt: 1,
        approvedAt: 1,
        signer: signer,
      );
      expect(
        record.copyWith(enabled: false).signer?.keyId,
        kOfficialPluginKeyId,
      );
      expect(record.copyWith(signer: null).signer, isNull);
      expect(record.isOfficialSigned, isTrue);
    });
  });

  test('测试种子的公私钥可重复推导', () async {
    final first = await testPublicKeyBase64(kTestSigningSeed);
    final second = await testPublicKeyBase64(kTestSigningSeed);
    expect(first, second);
    expect(base64Decode(first), hasLength(32));
    expect(
      () => Ed25519().newKeyPairFromSeed(List<int>.filled(31, 0)),
      throwsA(anything),
    );
  });
}
