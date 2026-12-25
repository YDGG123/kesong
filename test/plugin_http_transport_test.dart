import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';

void main() {
  group('插件传输层 SocketException 分类', () {
    test('连接超时按文案识别为「连接服务器超时」', () {
      final e = classifyPluginSocketException(
        const SocketException('Connection timed out, address = 1.2.3.4'),
      );
      expect(e, isA<PluginException>());
      expect(e.code, PluginErrorCodes.network);
      expect(e.message, '连接服务器超时，请稍后重试');
    });

    test('macOS/iOS errno 60 与 Linux errno 110 均识别为连接超时', () {
      final macErr = classifyPluginSocketException(
        const SocketException(
          'Connection failed',
          osError: OSError('Operation timed out', 60),
        ),
      );
      final linuxErr = classifyPluginSocketException(
        const SocketException(
          'Connection failed',
          osError: OSError('Connection timed out', 110),
        ),
      );
      expect(macErr.message, '连接服务器超时，请稍后重试');
      expect(linuxErr.message, '连接服务器超时，请稍后重试');
    });

    test('连接被拒绝等非超时 SocketException 归为连接中断而非断网', () {
      final refused = classifyPluginSocketException(
        const SocketException(
          'Connection refused',
          osError: OSError('Connection refused', 61),
        ),
      );
      expect(refused.code, PluginErrorCodes.network);
      expect(refused.message, '网络连接中断，请稍后重试');
      expect(refused.message, isNot(contains('检查网络')));
    });

    test('响应超时仍走请求超时文案，与连接超时区分开', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final pending = Completer<void>();
      addTearDown(() {
        if (!pending.isCompleted) pending.complete();
      });
      server.listen((HttpRequest req) async {
        await pending.future;
        try {
          req.response.statusCode = HttpStatus.ok;
          await req.response.close();
        } catch (_) {
          // 客户端超时断开后关闭响应可能抛错，忽略。
        }
      });

      final transport = IoPluginHttpTransport();
      addTearDown(transport.close);
      await expectLater(
        transport.send(
          method: 'GET',
          url: Uri.parse('http://127.0.0.1:${server.port}/slow'),
          headers: const <String, String>{},
          timeout: const Duration(milliseconds: 120),
          maxBytes: 1024 * 1024,
        ),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            '请求超时，请检查网络后重试',
          ),
        ),
      );
      if (!pending.isCompleted) pending.complete();
    });
  });
}
