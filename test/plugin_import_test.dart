import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/manager/plugin_storage_fs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('kesong.test/plugin_import_host');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('takePendingPluginImports 解析原生暂存的分享/打开插件，并跳过坏条目', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method != 'takePendingPluginImports') return null;
      return <Object?>[
        <String, Object?>{
          'path': '/cache/plugin-import/a.mplugin',
          'name': 'hello-music.mplugin',
          'size': 2797,
        },
        <String, Object?>{'name': '缺少路径.mplugin'},
        <String, Object?>{'path': '/cache/plugin-import/b.mplugin'},
        'not-a-map',
      ];
    });

    final host = KesongPluginHost(channel: channel);
    final items = await host.takePendingImports();
    expect(items, hasLength(2));
    expect(items[0].path, '/cache/plugin-import/a.mplugin');
    expect(items[0].name, 'hello-music.mplugin');
    expect(items[0].size, 2797);
    expect(items[1].path, '/cache/plugin-import/b.mplugin');
    expect(items[1].name, 'b.mplugin');
    expect(items[1].size, 0);
  });

  test('takePendingPluginImports 原生返回 null 时为空列表', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    final host = KesongPluginHost(channel: channel);
    expect(await host.takePendingImports(), isEmpty);
  });

  test('takePendingPluginImports 原生通道缺失或报错时安全返回空列表', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'io', message: '读取失败');
    });
    final host = KesongPluginHost(channel: channel);
    expect(await host.takePendingImports(), isEmpty);

    messenger.setMockMethodCallHandler(channel, null);
    final missing = KesongPluginHost(channel: channel);
    expect(await missing.takePendingImports(), isEmpty);
  });

  test('原生 pluginImportPending 事件触发 importNotifications 通知', () async {
    final host = KesongPluginHost(channel: channel);
    final received = Completer<void>();
    final sub = host.importNotifications.listen((_) {
      if (!received.isCompleted) received.complete();
    });
    addTearDown(sub.cancel);

    await messenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('pluginImportPending'),
      ),
      (_) {},
    );
    await received.future.timeout(const Duration(seconds: 2));
    expect(received.isCompleted, isTrue);
  });
}
