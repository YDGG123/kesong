import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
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
}
