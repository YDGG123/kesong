import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/core/storage/legacy_keys.dart';
import 'package:kesong/features/player/data/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.yd.kesong.music/prefs');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('原生通道可用时读写删走原生，不落到内存兜底', () async {
    final native = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          switch (call.method) {
            case 'get':
              return native[args['key']];
            case 'set':
              native[args['key'] as String] = args['value'] as String;
              return true;
            case 'remove':
              native.remove(args['key']);
              return true;
          }
          return null;
        });

    final store = NativeKeyValueStore();
    await store.setString('a', '1');
    expect(native['a'], '1');
    expect(await store.getString('a'), '1');
    await store.remove('a');
    expect(native.containsKey('a'), isFalse);
    expect(await store.getString('a'), isNull);
  });

  test('原生通道缺失时自动回落到内存，之后保持可用', () async {
    final store = NativeKeyValueStore();
    await store.setString('k', 'v1');
    expect(await store.getString('k'), 'v1');
    await store.setString('k', 'v2');
    expect(await store.getString('k'), 'v2');
    await store.remove('k');
    expect(await store.getString('k'), isNull);
  });

  test('原生通道抛平台异常时也回落，不影响本次会话', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(code: 'boom', message: 'native failure');
        });
    final store = NativeKeyValueStore();
    await store.setString('k', 'v');
    expect(await store.getString('k'), 'v');
    await store.remove('k');
    expect(await store.getString('k'), isNull);
  });

  test('旧键自动迁移：读到旧键后搬到新键并删掉旧键（内存实现）', () async {
    final store = MemoryKeyValueStore();
    store.values['moe.settings.v1'] = '{"themeStyle":"jelly"}';
    expect(
      await store.getString('kesong.settings.v1'),
      '{"themeStyle":"jelly"}',
    );
    expect(store.values['kesong.settings.v1'], '{"themeStyle":"jelly"}');
    expect(store.values.containsKey('moe.settings.v1'), isFalse);
  });

  test('旧键自动迁移：原生通道同样生效，新键已有值时不覆盖', () async {
    final native = <String, String>{
      'moe.player.session.v1': 'legacy-session',
      'mo.cloud.liked.v1': 'legacy-liked',
      'kesong.cloud.liked.v1': 'new-liked',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final args = (call.arguments as Map).cast<String, Object?>();
          switch (call.method) {
            case 'get':
              return native[args['key']];
            case 'set':
              native[args['key'] as String] = args['value'] as String;
              return true;
            case 'remove':
              native.remove(args['key']);
              return true;
          }
          return null;
        });

    final store = NativeKeyValueStore();
    expect(await store.getString('kesong.player.session.v1'), 'legacy-session');
    expect(native['kesong.player.session.v1'], 'legacy-session');
    expect(native.containsKey('moe.player.session.v1'), isFalse);
    expect(await store.getString('kesong.cloud.liked.v1'), 'new-liked');
    expect(native['mo.cloud.liked.v1'], 'legacy-liked');
  });

  test('删除新键时一并清掉对应旧键', () async {
    final store = MemoryKeyValueStore();
    store.values['mo.dislike.v1'] = '[]';
    await store.remove('kesong.dislike.v1');
    expect(store.values, isEmpty);
  });

  test('旧键映射表完整且一一对应', () {
    expect(kLegacyKeyByNewKey.length, 20);
    expect(kLegacyKeyByNewKey.values.toSet().length, 20);
    for (final key in kLegacyKeyByNewKey.keys) {
      expect(key.startsWith('kesong.'), isTrue);
    }
    expect(kLegacyKeyByNewKey['kesong.settings.v1'], 'moe.settings.v1');
    expect(kLegacyKeyByNewKey['kesong.dislike.v1'], 'mo.dislike.v1');
  });
}
