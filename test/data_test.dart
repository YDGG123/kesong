import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/player/data/device_identity.dart';
import 'package:kesong/features/player/data/kugou_client.dart';
import 'package:kesong/features/player/data/moe_http.dart';
import 'package:kesong/features/player/data/prefs.dart';
import 'package:kesong/features/player/models/track.dart';

class _ThrowingStore implements KeyValueStore {
  @override
  Future<String?> getString(String key) async => throw StateError('disk down');

  @override
  Future<void> setString(String key, String value) async =>
      throw StateError('disk down');

  @override
  Future<void> remove(String key) async => throw StateError('disk down');
}

void main() {
  group('设备身份', () {
    test('首次生成 24 位 dfid 与 32 位 mid，只包含大写字母和数字', () async {
      final store = MemoryKeyValueStore();
      final id = await loadOrCreateDeviceIdentity(store, random: Random(1));
      expect(id.dfid.length, 24);
      expect(id.mid.length, 32);
      expect(RegExp(r'^[A-Z0-9]+$').hasMatch(id.dfid), isTrue);
      expect(RegExp(r'^[A-Z0-9]+$').hasMatch(id.mid), isTrue);
      expect(store.values.containsKey(kDeviceStorageKey), isTrue);
    });

    test('再次读取保持稳定，不会每次都换设备号', () async {
      final store = MemoryKeyValueStore();
      final first = await loadOrCreateDeviceIdentity(store, random: Random(2));
      final second = await loadOrCreateDeviceIdentity(
        store,
        random: Random(99),
      );
      expect(second.dfid, first.dfid);
      expect(second.mid, first.mid);
    });

    test('存储内容损坏时重新生成并覆盖', () async {
      final store = MemoryKeyValueStore();
      await store.setString(kDeviceStorageKey, '{broken');
      final id = await loadOrCreateDeviceIdentity(store, random: Random(3));
      expect(id.dfid.length, 24);
      final saved =
          jsonDecode(store.values[kDeviceStorageKey]!) as Map<String, dynamic>;
      expect(saved['dfid'], id.dfid);
    });

    test('缺少字段的旧数据视为无效', () async {
      final store = MemoryKeyValueStore();
      await store.setString(
        kDeviceStorageKey,
        jsonEncode(<String, String>{'dfid': 'ABC'}),
      );
      final id = await loadOrCreateDeviceIdentity(store, random: Random(4));
      expect(id.mid.length, 32);
    });

    test('存储完全不可用时仍能生成本次会话可用的身份', () async {
      final id = await loadOrCreateDeviceIdentity(
        _ThrowingStore(),
        random: Random(5),
      );
      expect(id.dfid.length, 24);
      expect(id.mid.length, 32);
    });
  });

  group('曲目模型', () {
    test('JSON 往返保留全部字段', () {
      const track = Track(
        id: 'kugou:abc',
        source: MusicSource.kugou,
        title: '稻香',
        artist: '周杰伦',
        ref: 'abc',
        album: '魔杰座',
        cover: 'https://example.test/cover.jpg',
        duration: 223.5,
        quality: 'flac',
        vip: true,
        cloudAudioId: 332453,
      );
      final restored = Track.fromJson(jsonDecode(jsonEncode(track.toJson())));
      expect(restored, track);
      expect(restored!.source, MusicSource.kugou);
      expect(restored.duration, 223.5);
      expect(restored.cloudAudioId, 332453);
      expect(restored.vip, isTrue);
    });

    test('缺字段或字段类型不对的 JSON 返回 null', () {
      expect(Track.fromJson(null), isNull);
      expect(Track.fromJson(<String, Object?>{'id': 'a'}), isNull);
      expect(
        Track.fromJson(<String, Object?>{'id': 1, 'ref': 'x', 'title': 't'}),
        isNull,
      );
      expect(
        Track.fromJson(<String, Object?>{
          'id': 'kugou:x',
          'ref': 'x',
          'title': '无名',
          'source': 'unknown',
          'artist': null,
        })?.artist,
        '未知歌手',
      );
    });

    test('copyWith 只改指定字段', () {
      const track = Track(
        id: 'kugou:abc',
        source: MusicSource.kugou,
        title: '稻香',
        artist: '周杰伦',
        ref: 'abc',
      );
      final changed = track.copyWith(title: '新标题', vip: true);
      expect(changed.title, '新标题');
      expect(changed.vip, isTrue);
      expect(changed.artist, '周杰伦');
      expect(changed.ref, 'abc');
    });
  });

  group('网络客户端', () {
    late HttpServer server;
    late int hits;
    late String seenUserAgent;
    late String seenCustom;

    setUp(() async {
      hits = 0;
      seenUserAgent = '';
      seenCustom = '';
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        hits++;
        seenUserAgent = request.headers.value('user-agent') ?? '';
        seenCustom = request.headers.value('x-moe') ?? '';
        final path = request.uri.path;
        if (path == '/ok') {
          request.response.write('{"hello":"世界"}');
          await request.response.close();
        } else if (path == '/flaky') {
          if (hits == 1) {
            request.response.statusCode = HttpStatus.serviceUnavailable;
            request.response.write('busy');
          } else {
            request.response.write('recovered');
          }
          await request.response.close();
        } else if (path == '/missing') {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
        } else if (path == '/bad-json') {
          request.response.write('not json');
          await request.response.close();
        } else {
          request.response.statusCode = HttpStatus.internalServerError;
          await request.response.close();
        }
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    Uri url(String path) => Uri.parse('http://127.0.0.1:${server.port}$path');

    test('GET 成功返回 UTF-8 文本并透传自定义头', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      final text = await client.getString(
        url('/ok'),
        headers: const <String, String>{
          'User-Agent': 'MoeAgent/1.0',
          'X-Moe': 'yes',
        },
      );
      expect(text, '{"hello":"世界"}');
      expect(seenUserAgent, 'MoeAgent/1.0');
      expect(seenCustom, 'yes');
    });

    test('默认 UA 使用移动端标识；getJson 解析 JSON', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      final json = await client.getJson(
        url('/ok'),
        headers: const <String, String>{},
      );
      expect(json, <String, dynamic>{'hello': '世界'});
      expect(seenUserAgent, contains('iPhone'));
    });

    test('5xx 自动重试一次后恢复', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      final text = await client.getString(url('/flaky'));
      expect(text, 'recovered');
      expect(hits, 2);
    });

    test('持续 5xx 重试耗尽后抛出带状态码异常', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      await expectLater(
        client.getString(url('/always-500'), retries: 1),
        throwsA(
          isA<MoeHttpException>()
              .having((error) => error.statusCode, 'statusCode', 500)
              .having(
                (error) => error.message,
                'message',
                contains('HTTP 500'),
              ),
        ),
      );
      expect(hits, 2);
    });

    test('404 不重试，直接抛错', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      await expectLater(
        client.getString(url('/missing')),
        throwsA(
          isA<MoeHttpException>().having(
            (error) => error.statusCode,
            'statusCode',
            404,
          ),
        ),
      );
      expect(hits, 1);
    });

    test('throwOnHttpError=false 时非 200 也返回正文', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      expect(
        await client.getString(url('/missing'), throwOnHttpError: false),
        '',
      );
    });

    test('返回非 JSON 时给出中文异常', () async {
      final client = MoeHttpClient();
      addTearDown(client.close);
      await expectLater(
        client.getJson(url('/bad-json')),
        throwsA(
          isA<MoeHttpException>().having(
            (error) => error.message,
            'message',
            '返回内容不是有效的 JSON',
          ),
        ),
      );
    });

    test('连接被拒绝时给出网络连接失败，并可按重试次数重试', () async {
      final port = server.port;
      await server.close(force: true);
      final client = MoeHttpClient();
      addTearDown(client.close);
      await expectLater(
        client.getString(
          Uri.parse('http://127.0.0.1:$port/nothing'),
          timeout: const Duration(milliseconds: 800),
        ),
        throwsA(isA<MoeHttpException>()),
      );
    });
  });

  group('酷狗签名', () {
    test('按 key 升序拼接并加盐做 md5', () {
      final expected = md5
          .convert(
            utf8.encode('${KugouClient.salt}a=1b=hello${KugouClient.salt}'),
          )
          .toString();
      expect(
        KugouClient.sign(<String, Object>{'b': 'hello', 'a': 1}),
        expected,
      );
    });

    test('参数顺序不影响签名结果', () {
      final first = KugouClient.sign(<String, Object>{
        'keyword': '稻香',
        'page': 1,
        'pagesize': 20,
      });
      final second = KugouClient.sign(<String, Object>{
        'pagesize': 20,
        'keyword': '稻香',
        'page': 1,
      });
      expect(first, second);
    });
  });
}
