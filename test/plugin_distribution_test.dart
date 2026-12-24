import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/artifacts/artifact_downloader.dart';
import 'package:kesong/core/storage/key_value_store.dart'
    show keyValueStoreProvider;
import 'package:kesong/features/plugins/manager/plugin_channel_config.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart';
import 'package:kesong/features/plugins/manager/plugin_sources.dart';
import 'package:kesong/features/plugins/manager/plugin_update.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/models/plugin_record.dart';
import 'package:kesong/features/update/update_config.dart';

import 'support/plugin_test_support.dart';

Map<String, dynamic> _entry({
  String id = 'hello-music',
  String version = '1.0.1',
  String url = 'https://example.com/hello-music-1.0.1.mplugin',
  String? sha256,
  List<String>? mirrors,
  Map<String, dynamic> extra = const <String, dynamic>{},
}) {
  return <String, dynamic>{
    'id': id,
    'version': version,
    'url': url,
    'sha256': sha256 ?? 'a' * 64,
    'mirrors': ?mirrors,
    ...extra,
  };
}

class _FakeDownloader extends ArtifactDownloader {
  _FakeDownloader(this.onFetch);

  final Future<String> Function(Uri uri) onFetch;
  int fetchCalls = 0;

  @override
  Future<String> fetchText(
    Uri uri, {
    Duration timeout = const Duration(seconds: 12),
    int maxBytes = 2 * 1024 * 1024,
    bool Function(Uri uri)? allowUri,
  }) {
    fetchCalls += 1;
    return onFetch(uri);
  }
}

void main() {
  group('插件源 JSON 解析', () {
    test('解析名称、插件、强制镜像与小写 sha256', () {
      final index = parsePluginSourceIndex(
        jsonEncode(<String, dynamic>{
          'schema': 1,
          'name': '社区源',
          'plugins': <Map<String, dynamic>>[
            _entry(
              sha256: 'A' * 64,
              mirrors: <String>[
                'https://mirror1.example.com/hello.mplugin',
                'https://mirror2.example.com/hello.mplugin',
              ],
              extra: <String, dynamic>{
                'name': 'Hello Music',
                'author': 'Kesong',
                'description': '示例',
              },
            ),
          ],
        }),
        sourceUrl: 'https://example.com/index.json',
      );
      expect(index.name, '社区源');
      final entry = index.entryFor('hello-music')!;
      expect(entry.version, '1.0.1');
      expect(entry.sha256, 'a' * 64);
      expect(entry.downloadUrls, <String>[
        'https://example.com/hello-music-1.0.1.mplugin',
        'https://mirror1.example.com/hello.mplugin',
        'https://mirror2.example.com/hello.mplugin',
      ]);
      expect(entry.name, 'Hello Music');
      expect(entry.author, 'Kesong');
    });

    test('同一 id 多个版本时保留最高版本；同版本重复报错', () {
      final index = parsePluginSourceIndex(
        jsonEncode(<String, dynamic>{
          'plugins': <Map<String, dynamic>>[
            _entry(version: '1.0.0'),
            _entry(version: '1.2.0'),
            _entry(version: '1.1.9'),
          ],
        }),
        sourceUrl: 'https://example.com/index.json',
      );
      expect(index.entryFor('hello-music')!.version, '1.2.0');

      expect(
        () => parsePluginSourceIndex(
          jsonEncode(<String, dynamic>{
            'plugins': <Map<String, dynamic>>[
              _entry(version: '1.0.0', url: 'https://a.example.com/a.zip'),
              _entry(version: '1.0.0', url: 'https://b.example.com/a.zip'),
            ],
          }),
          sourceUrl: 'https://example.com/index.json',
        ),
        throwsA(isA<PluginSourceException>()),
      );
    });

    test('拒绝非 HTTPS、非法 sha256、非法版本与未知 schema', () {
      void expectInvalid(Map<String, dynamic> body) {
        expect(
          () => parsePluginSourceIndex(
            jsonEncode(body),
            sourceUrl: 'https://example.com/index.json',
          ),
          throwsA(isA<PluginSourceException>()),
        );
      }

      expectInvalid(<String, dynamic>{
        'plugins': <Map<String, dynamic>>[
          _entry(url: 'http://example.com/a.mplugin'),
        ],
      });
      expectInvalid(<String, dynamic>{
        'plugins': <Map<String, dynamic>>[_entry(sha256: 'xyz')],
      });
      expectInvalid(<String, dynamic>{
        'plugins': <Map<String, dynamic>>[_entry(version: '1.0')],
      });
      expectInvalid(<String, dynamic>{'schema': 2, 'plugins': <Object>[]});
      expectInvalid(<String, dynamic>{'plugins': 'bad'});
      expectInvalid(<String, dynamic>{
        'plugins': <Map<String, dynamic>>[
          _entry(
            mirrors: List<String>.generate(
              6,
              (i) => 'https://m$i.example.com/a.mplugin',
            ),
          ),
        ],
      });
    });
  });

  group('插件源配置持久化', () {
    test('添加、去重、移除并写回 KV', () async {
      final kv = MemoryKeyValueStore();
      final store = PluginSourceStore(store: kv, nowMs: () => 1000);
      var list = await store.add('https://example.com/index.json', name: '社区源');
      expect(list.single.url, 'https://example.com/index.json');
      expect(list.single.name, '社区源');
      expect(list.single.addedAt, 1000);
      expect(kv.values[kPluginSourcesKey], contains('index.json'));

      await expectLater(
        store.add('https://example.com/index.json'),
        throwsA(isA<PluginSourceException>()),
      );
      await expectLater(
        store.add('http://example.com/index.json'),
        throwsA(isA<PluginSourceException>()),
      );
      list = await store.remove('https://example.com/index.json');
      expect(list, isEmpty);
    });

    test('刷新元信息写入名称、时间与错误', () async {
      final kv = MemoryKeyValueStore();
      final store = PluginSourceStore(store: kv, nowMs: () => 10);
      await store.add('https://example.com/index.json');
      var list = await store.markFetch(
        'https://example.com/index.json',
        sourceName: '社区源',
        fetchedAt: 20,
        error: null,
      );
      expect(list.single.name, '社区源');
      expect(list.single.lastFetchedAt, 20);
      expect(list.single.lastError, isNull);
      list = await store.markFetch(
        'https://example.com/index.json',
        fetchedAt: 30,
        error: '网络连接失败',
      );
      expect(list.single.lastFetchedAt, 30);
      expect(list.single.lastError, '网络连接失败');
    });
  });

  group('updateURL 检查', () {
    test('解析更新信息并拒绝非 HTTPS 或错误 sha256', () {
      final info = parsePluginUpdateInfo(<String, dynamic>{
        'version': '1.2.0',
        'url': 'https://example.com/a.mplugin',
        'sha256': 'B' * 64,
        'mirrors': <String>['https://mirror.example.com/a.mplugin'],
      });
      expect(info.version, '1.2.0');
      expect(info.sha256, 'b' * 64);
      expect(info.downloadUrls.length, 2);

      for (final bad in <Map<String, dynamic>>[
        <String, dynamic>{
          'version': '1.2.0',
          'url': 'http://x/a',
          'sha256': 'a' * 64,
        },
        <String, dynamic>{
          'version': '1.2',
          'url': 'https://x/a',
          'sha256': 'a' * 64,
        },
        <String, dynamic>{
          'version': '1.2.0',
          'url': 'https://x/a',
          'sha256': 'bad',
        },
      ]) {
        expect(
          () => parsePluginUpdateInfo(bad),
          throwsA(isA<PluginUpdateException>()),
        );
      }
    });

    test('每小时最多请求一次：首次请求、限频命中缓存、到点再请求', () async {
      final kv = MemoryKeyValueStore();
      var now = 1000000;
      final body = jsonEncode(<String, dynamic>{
        'version': '1.2.0',
        'url': 'https://example.com/hello-1.2.0.mplugin',
        'sha256': 'c' * 64,
      });
      final downloader = _FakeDownloader((_) async => body);
      final checker = PluginUpdateChecker(
        store: kv,
        downloader: downloader,
        nowMs: () => now,
      );

      final first = await checker.check(
        pluginId: 'hello-music',
        updateUrl: 'https://example.com/update.json',
        currentVersion: '1.0.0',
      );
      expect(first.throttled, isFalse);
      expect(first.hasUpdate, isTrue);
      expect(first.latest!.version, '1.2.0');
      expect(downloader.fetchCalls, 1);
      expect(kv.values[kPluginUpdateChecksKey], contains('1.2.0'));

      now += 30 * 60 * 1000;
      final second = await checker.check(
        pluginId: 'hello-music',
        updateUrl: 'https://example.com/update.json',
        currentVersion: '1.0.0',
      );
      expect(second.throttled, isTrue);
      expect(second.hasUpdate, isTrue);
      expect(second.nextAllowedAt, 1000000 + 3600000);
      expect(downloader.fetchCalls, 1);

      now += 31 * 60 * 1000;
      final third = await checker.check(
        pluginId: 'hello-music',
        updateUrl: 'https://example.com/update.json',
        currentVersion: '1.0.0',
      );
      expect(third.throttled, isFalse);
      expect(downloader.fetchCalls, 2);
    });

    test('检查失败记录原因并同样受限频保护，下一小时可重试', () async {
      final kv = MemoryKeyValueStore();
      var now = 5000000;
      var fail = true;
      final downloader = _FakeDownloader((_) async {
        if (fail) throw const ArtifactDownloadException('网络连接失败');
        return jsonEncode(<String, dynamic>{
          'version': '1.0.0',
          'url': 'https://example.com/a.mplugin',
          'sha256': 'd' * 64,
        });
      });
      final checker = PluginUpdateChecker(
        store: kv,
        downloader: downloader,
        nowMs: () => now,
      );
      final failed = await checker.check(
        pluginId: 'hello-music',
        updateUrl: 'https://example.com/update.json',
        currentVersion: '1.0.0',
      );
      expect(failed.error, contains('网络连接失败'));
      expect(failed.hasUpdate, isFalse);

      now += 10 * 60 * 1000;
      final cached = await checker.check(
        pluginId: 'hello-music',
        updateUrl: 'https://example.com/update.json',
        currentVersion: '1.0.0',
      );
      expect(cached.throttled, isTrue);
      expect(cached.error, contains('网络连接失败'));
      expect(downloader.fetchCalls, 1);

      fail = false;
      now += 60 * 60 * 1000;
      final ok = await checker.check(
        pluginId: 'hello-music',
        updateUrl: 'https://example.com/update.json',
        currentVersion: '1.0.0',
      );
      expect(ok.error, isNull);
      expect(ok.hasUpdate, isFalse);
      expect(downloader.fetchCalls, 2);
    });
  });

  group('更新权限扩大判定', () {
    PluginManifest parse(Map<String, dynamic> raw) =>
        PluginManifest.parse(raw, appVersion: '1.2.0');

    test('权限、域名、槽位、能力均未新增 → 简化确认', () {
      final old = parse(sampleManifestMap(version: '1.0.0'));
      final next = parse(sampleManifestMap(version: '1.0.1'));
      final change = PluginApprovalChange.assess(
        approved: PluginApprovalSnapshot.fromManifest(old),
        next: next,
        fromVersion: '1.0.0',
      );
      expect(change.requiresFullConfirm, isFalse);
      expect(change.addedPermissions, isEmpty);
      expect(change.fromVersion, '1.0.0');
      expect(change.toVersion, '1.0.1');
    });

    test('新增权限 → 完整确认', () {
      final old = parse(sampleManifestMap(version: '1.0.0'));
      final next = parse(
        sampleManifestMap(
          version: '1.1.0',
          permissions: <String>['net', 'storage', 'secrets'],
          secrets: <String>['token'],
        ),
      );
      final change = PluginApprovalChange.assess(
        approved: PluginApprovalSnapshot.fromManifest(old),
        next: next,
        fromVersion: '1.0.0',
      );
      expect(change.requiresFullConfirm, isTrue);
      expect(change.addedPermissions, <String>['secrets']);
      expect(change.addedSecrets, <String>['token']);
    });

    test('新增域名 → 完整确认', () {
      final base = sampleManifestMap(version: '1.0.0');
      final old = parse(base);
      final nextRaw = sampleManifestMap(
        version: '1.0.1',
        hosts: <String>['itunes.apple.com', '*.apple.com', 'api.example.com'],
      );
      final next = parse(nextRaw);
      final change = PluginApprovalChange.assess(
        approved: PluginApprovalSnapshot.fromManifest(old),
        next: next,
        fromVersion: '1.0.0',
      );
      expect(change.requiresFullConfirm, isTrue);
      expect(change.addedHosts, <String>['api.example.com']);
    });

    test('新增来源或新增能力 → 完整确认（新增来源即使能力相同也确认）', () {
      final old = parse(sampleManifestMap(version: '1.0.0'));
      final nextRaw = sampleManifestMap(version: '1.0.1');
      final sources = nextRaw['sources']! as List;
      final clone = Map<String, dynamic>.from(sources.first as Map);
      clone['id'] = 'hello-music-two';
      clone['name'] = '第二来源';
      clone['shortName'] = '二号';
      sources.add(clone);
      final next = parse(nextRaw);
      final change = PluginApprovalChange.assess(
        approved: PluginApprovalSnapshot.fromManifest(old),
        next: next,
        fromVersion: '1.0.0',
      );
      expect(change.requiresFullConfirm, isTrue);
      expect(change.addedSourceIds, <String>['hello-music-two']);
      expect(change.addedRequires, isNotEmpty);
      expect(
        change.addedRequires.every(
          (item) => item.startsWith('hello-music-two:'),
        ),
        isTrue,
      );
    });

    test('旧记录没有 sourceIds 时从 requires 还原，不误判为新增来源', () {
      final raw = sampleManifestMap(version: '1.0.0');
      final snapshot = PluginApprovalSnapshot.fromManifest(parse(raw));
      final legacy = Map<String, dynamic>.from(snapshot.toJson())
        ..remove('sourceIds');
      final restored = PluginApprovalSnapshot.fromJson(legacy);
      expect(restored.sourceIds, snapshot.sourceIds);
      final next = parse(sampleManifestMap(version: '1.0.1'));
      final change = PluginApprovalChange.assess(
        approved: restored,
        next: next,
        fromVersion: '1.0.0',
      );
      expect(change.addedSourceIds, isEmpty);
      expect(change.requiresFullConfirm, isFalse);
    });
  });

  group('插件包下载与 sha256 校验', () {
    late HttpServer server;
    late Directory tmp;
    late Uint8List packageBytes;
    late String packageSha;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ks_plugin_dist_test_');
      packageBytes = packTestPlugin(samplePluginFiles());
      packageSha = sha256.convert(packageBytes).toString();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final response = request.response;
        switch (request.uri.path) {
          case '/good':
            response.contentLength = packageBytes.length;
            response.add(packageBytes);
          case '/bad':
            final bad = utf8.encode('tampered');
            response.contentLength = bad.length;
            response.add(bad);
          case '/missing':
            response.statusCode = 404;
          default:
            response.statusCode = 404;
        }
        await response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    String url(String path) => 'http://127.0.0.1:${server.port}$path';

    test('来源 sha256 正确时下载成功', () async {
      final dl = PluginPackageDownloader(downloader: ArtifactDownloader());
      final progress = <int>[];
      final result = await dl.downloadVerified(
        pluginId: 'hello-music',
        urls: <String>[url('/good')],
        expectedSha256: packageSha,
        onProgress: (received, _) => progress.add(received),
        isCancelled: () => false,
        allowHttp: true,
      );
      expect(result.sha256Hex, packageSha);
      expect(await result.file.readAsBytes(), packageBytes);
      expect(progress.last, packageBytes.length);
      await result.file.delete();
    });

    test('sha256 不一致抛 digest-mismatch 且不保留文件', () async {
      final dl = PluginPackageDownloader(downloader: ArtifactDownloader());
      await expectLater(
        dl.downloadVerified(
          pluginId: 'hello-music',
          urls: <String>[url('/bad')],
          expectedSha256: packageSha,
          onProgress: (_, _) {},
          isCancelled: () => false,
          allowHttp: true,
        ),
        throwsA(
          isA<PluginException>().having(
            (PluginException e) => e.code,
            'code',
            PluginErrorCodes.digestMismatch,
          ),
        ),
      );
    });

    test('主地址失败或摘要不符时按 mirrors 顺序回退', () async {
      final dl = PluginPackageDownloader(downloader: ArtifactDownloader());
      final result = await dl.downloadVerified(
        pluginId: 'hello-music',
        urls: <String>[url('/missing'), url('/bad'), url('/good')],
        expectedSha256: packageSha,
        onProgress: (_, _) {},
        isCancelled: () => false,
        allowHttp: true,
      );
      expect(result.sha256Hex, packageSha);
      await result.file.delete();
    });

    test('全部地址摘要不符时报 digest-mismatch', () async {
      final dl = PluginPackageDownloader(downloader: ArtifactDownloader());
      await expectLater(
        dl.downloadVerified(
          pluginId: 'hello-music',
          urls: <String>[url('/bad'), url('/bad')],
          expectedSha256: packageSha,
          onProgress: (_, _) {},
          isCancelled: () => false,
          allowHttp: true,
        ),
        throwsA(
          isA<PluginException>().having(
            (PluginException e) => e.code,
            'code',
            PluginErrorCodes.digestMismatch,
          ),
        ),
      );
    });

    test('网址安装默认禁止 HTTP；调试允许 HTTP', () async {
      final dl = PluginPackageDownloader(downloader: ArtifactDownloader());
      await expectLater(
        dl.downloadFromUrl(
          url('/good'),
          onProgress: (_, _) {},
          isCancelled: () => false,
        ),
        throwsA(isA<PluginException>()),
      );
      final result = await dl.downloadFromUrl(
        url('/good'),
        onProgress: (_, _) {},
        isCancelled: () => false,
        allowHttp: true,
      );
      expect(await result.file.readAsBytes(), packageBytes);
      await result.file.delete();
    });
  });

  group('插件源管理 notifier', () {
    late MemoryKeyValueStore kv;
    late int now;
    late Map<String, String> responses;
    late Set<String> failing;
    late _FakeDownloader downloader;
    late ProviderContainer container;

    const sourceUrl = 'https://plugins.example.com/index.json';
    const secondUrl = 'https://backup.example.com/index.json';

    String sourceJson({
      String name = '社区源',
      String version = '1.0.1',
      String sha = 'a',
    }) {
      return jsonEncode(<String, dynamic>{
        'schema': 1,
        'name': name,
        'plugins': <Map<String, dynamic>>[
          _entry(version: version, sha256: sha * 64),
        ],
      });
    }

    setUp(() {
      kv = MemoryKeyValueStore();
      now = 1000000;
      responses = <String, String>{sourceUrl: sourceJson()};
      failing = <String>{};
      downloader = _FakeDownloader((uri) async {
        final key = uri.toString();
        if (failing.contains(key)) {
          throw const ArtifactDownloadException('网络不可用');
        }
        final body = responses[key];
        if (body == null) throw const ArtifactDownloadException('404');
        return body;
      });
      container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          pluginClockProvider.overrideWithValue(() => now),
          pluginArtifactDownloaderProvider.overrideWithValue(downloader),
          defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        ],
      );
      container.listen(pluginSourcesProvider, (_, _) {});
    });

    tearDown(() => container.dispose());

    test('添加源立即刷新、内容写入缓存；重复与非法地址抛错且不重复请求', () async {
      final notifier = container.read(pluginSourcesProvider.notifier);
      await notifier.bootstrap();
      expect(container.read(pluginSourcesProvider).bootstrapped, isTrue);
      expect(container.read(pluginSourcesProvider).sources, isEmpty);

      final error = await notifier.addSource(sourceUrl);
      expect(error, isNull);
      expect(downloader.fetchCalls, 1);
      final state = container.read(pluginSourcesProvider);
      expect(state.sources, hasLength(1));
      expect(state.sources.single.url, sourceUrl);
      expect(state.sources.single.name, '社区源');
      expect(state.sources.single.lastFetchedAt, now);
      expect(
        state.indexFor(sourceUrl)?.plugins['hello-music']?.version,
        '1.0.1',
      );
      expect(kv.values[kPluginSourcesKey], contains(sourceUrl));
      expect(kv.values[kPluginSourceIndexesKey], contains('1.0.1'));

      await expectLater(
        notifier.addSource(sourceUrl),
        throwsA(isA<PluginSourceException>()),
      );
      await expectLater(
        notifier.addSource('http://plugins.example.com/index.json'),
        throwsA(isA<PluginSourceException>()),
      );
      await expectLater(
        notifier.addSource('not-a-url'),
        throwsA(isA<PluginSourceException>()),
      );
      expect(downloader.fetchCalls, 1);
    });

    test('autoRefresh 30 分钟内不重复请求，超过阈值才刷新', () async {
      final notifier = container.read(pluginSourcesProvider.notifier);
      await notifier.addSource(sourceUrl);
      expect(downloader.fetchCalls, 1);

      now += 29 * 60 * 1000;
      await notifier.autoRefresh();
      expect(downloader.fetchCalls, 1);

      now += 2 * 60 * 1000;
      await notifier.autoRefresh();
      expect(downloader.fetchCalls, 2);
      expect(
        container.read(pluginSourcesProvider).sources.single.lastFetchedAt,
        now,
      );
    });

    test('刷新失败返回错误文案、保留旧索引并记录 lastError，恢复后清除错误', () async {
      final notifier = container.read(pluginSourcesProvider.notifier);
      await notifier.addSource(sourceUrl);

      failing.add(sourceUrl);
      final error = await notifier.refresh(sourceUrl);
      expect(error, '网络不可用');
      var state = container.read(pluginSourcesProvider);
      expect(state.indexFor(sourceUrl), isNotNull);
      expect(state.sources.single.lastError, '网络不可用');
      expect(state.sources.single.lastFetchedAt, now);
      expect(state.refreshing, isEmpty);

      failing.remove(sourceUrl);
      responses[sourceUrl] = sourceJson(version: '1.0.2', sha: 'b');
      expect(await notifier.refresh(sourceUrl), isNull);
      state = container.read(pluginSourcesProvider);
      expect(
        state.indexFor(sourceUrl)?.plugins['hello-music']?.version,
        '1.0.2',
      );
      expect(state.sources.single.lastError, isNull);
    });

    test('新实例从 KV 恢复源与缓存索引，移除源同时清缓存', () async {
      final notifier = container.read(pluginSourcesProvider.notifier);
      await notifier.addSource(sourceUrl);
      container.dispose();

      final restored = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          pluginClockProvider.overrideWithValue(() => now),
          pluginArtifactDownloaderProvider.overrideWithValue(downloader),
          defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        ],
      );
      addTearDown(restored.dispose);
      restored.listen(pluginSourcesProvider, (_, _) {});
      final restoredNotifier = restored.read(pluginSourcesProvider.notifier);
      await restoredNotifier.bootstrap();
      expect(restored.read(pluginSourcesProvider).sources, hasLength(1));
      expect(
        restored.read(pluginSourcesProvider).indexFor(sourceUrl),
        isNotNull,
      );

      await restoredNotifier.removeSource(sourceUrl);
      expect(restored.read(pluginSourcesProvider).sources, isEmpty);
      expect(restored.read(pluginSourcesProvider).indexes, isEmpty);
      expect(kv.values[kPluginSourceIndexesKey], isNot(contains('1.0.1')));

      // 重新创建容器，确认缓存不会复活已移除的源。
      final third = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(kv),
          pluginClockProvider.overrideWithValue(() => now),
          pluginArtifactDownloaderProvider.overrideWithValue(downloader),
          defaultOfficialPluginSourceUrlProvider.overrideWithValue(null),
        ],
      );
      addTearDown(third.dispose);
      third.listen(pluginSourcesProvider, (_, _) {});
      await third.read(pluginSourcesProvider.notifier).bootstrap();
      expect(third.read(pluginSourcesProvider).sources, isEmpty);
      expect(third.read(pluginSourcesProvider).indexes, isEmpty);
    });

    test('availableUpdates 只汇总高于已安装版本的同 id 条目，取最高版本', () {
      final manifestV1 = PluginManifest.parse(
        sampleManifestMap(version: '1.0.0'),
      );
      final record = InstalledPluginRecord(
        id: 'hello-music',
        version: '1.0.0',
        enabled: true,
        digest: 'a' * 64,
        approvedDigest: 'a' * 64,
        approved: PluginApprovalSnapshot.fromManifest(manifestV1),
        origin: const PluginOrigin.file(),
        installedAt: 1,
        approvedAt: 1,
      );
      final entry = PluginEntryState(
        record: record,
        manifest: manifestV1,
        status: PluginStatus.running,
      );
      final indexA = parsePluginSourceIndex(
        sourceJson(version: '1.0.1', sha: 'b'),
        sourceUrl: sourceUrl,
      );
      final indexB = parsePluginSourceIndex(
        jsonEncode(<String, dynamic>{
          'schema': 1,
          'name': '备用源',
          'plugins': <Map<String, dynamic>>[
            _entry(version: '1.1.0', sha256: 'c' * 64),
            _entry(id: 'other', version: '9.0.0', sha256: 'd' * 64),
          ],
        }),
        sourceUrl: secondUrl,
      );
      // 同版本 1.0.0 不应提示更新。
      final indexSame = parsePluginSourceIndex(
        sourceJson(version: '1.0.0', sha: 'e'),
        sourceUrl: 'https://same.example.com/index.json',
      );
      final state = PluginSourcesState(
        bootstrapped: true,
        sources: const <PluginSourceConfig>[
          PluginSourceConfig(url: sourceUrl, name: '社区源', addedAt: 1),
          PluginSourceConfig(url: secondUrl, name: '备用源', addedAt: 1),
          PluginSourceConfig(
            url: 'https://same.example.com/index.json',
            addedAt: 1,
          ),
        ],
        indexes: <String, PluginSourceIndex>{
          sourceUrl: indexA,
          secondUrl: indexB,
          'https://same.example.com/index.json': indexSame,
        },
      );
      final updates = state.availableUpdates(<PluginEntryState>[entry]);
      expect(updates, hasLength(1));
      expect(updates.single.entry.version, '1.1.0');
      expect(updates.single.config.url, secondUrl);
      expect(updates.single.pluginName, 'iTunes 试听');
      expect(updates.single.installedVersion, '1.0.0');

      // 无已安装插件时不提示。
      expect(state.availableUpdates(const <PluginEntryState>[]), isEmpty);
    });
  });
  group('默认官方插件源', () {
    test('首次 bootstrap 自动写入当前渠道官方源，且不可移除', () async {
      const official = 'https://example.com/kesong-plugins-dev/index-dev.json';
      final store = MemoryKeyValueStore();
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          defaultOfficialPluginSourceUrlProvider.overrideWithValue(official),
        ],
      );
      addTearDown(container.dispose);
      container.listen(pluginSourcesProvider, (_, _) {});
      final notifier = container.read(pluginSourcesProvider.notifier);
      await notifier.bootstrap();
      final state = container.read(pluginSourcesProvider);
      expect(state.sources, hasLength(1));
      expect(state.sources.single.url, official);
      expect(state.sources.single.name, kDefaultOfficialPluginSourceName);
      expect(store.values[kPluginSourcesKey], contains(official));

      await notifier.removeSource(official);
      expect(
        container.read(pluginSourcesProvider).sources.single.url,
        official,
        reason: '默认官方源不能被移除',
      );
      await expectLater(
        notifier.addSource(official),
        throwsA(isA<PluginSourceException>()),
      );
    });

    test('已有同地址官方源时不重复写入', () async {
      const official = 'https://example.com/kesong-plugins-dev/index-dev.json';
      final store = MemoryKeyValueStore();
      final repository = PluginSourceStore(store: store);
      await repository.add(official, name: '用户手动添加的官方源');
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          defaultOfficialPluginSourceUrlProvider.overrideWithValue(official),
        ],
      );
      addTearDown(container.dispose);
      container.listen(pluginSourcesProvider, (_, _) {});
      await container.read(pluginSourcesProvider.notifier).bootstrap();
      final sources = container.read(pluginSourcesProvider).sources;
      expect(sources, hasLength(1));
      expect(sources.single.name, '用户手动添加的官方源');
    });

    test('渠道切换只清理另一渠道内置官方源，不误伤自定义地址', () {
      expect(
        isStaleOfficialPluginSource(
          kDevPluginSourceIndexUrl,
          kReleasePluginSourceIndexUrl,
        ),
        isTrue,
      );
      expect(
        isStaleOfficialPluginSource(
          kReleasePluginSourceIndexUrl,
          kDevPluginSourceIndexUrl,
        ),
        isTrue,
      );
      expect(
        isStaleOfficialPluginSource(
          kReleasePluginSourceIndexUrl,
          kReleasePluginSourceIndexUrl,
        ),
        isFalse,
      );
      expect(
        isStaleOfficialPluginSource(
          kDevPluginSourceIndexUrl,
          kDevPluginSourceIndexUrl,
        ),
        isFalse,
      );
      const custom = 'https://example.com/kesong-plugins-dev/index-dev.json';
      expect(
        isStaleOfficialPluginSource(custom, kReleasePluginSourceIndexUrl),
        isFalse,
      );
      final otherCurrent = kIsDevUpdateChannel
          ? kReleasePluginSourceIndexUrl
          : kDevPluginSourceIndexUrl;
      expect(
        isStaleOfficialPluginSourceForCurrentChannel(otherCurrent),
        isTrue,
      );
      expect(
        isStaleOfficialPluginSourceForCurrentChannel(
          kDefaultOfficialPluginSourceUrl,
        ),
        isFalse,
      );
    });

    test('覆盖安装切换渠道后清掉旧渠道官方源与缓存索引，保留自定义源并补当前官方源', () async {
      const custom = 'https://example.com/custom/index.json';
      const lookalike = 'https://example.com/kesong-plugins-dev/index-dev.json';
      final currentOfficial = kDefaultOfficialPluginSourceUrl;
      final otherOfficial = kIsDevUpdateChannel
          ? kReleasePluginSourceIndexUrl
          : kDevPluginSourceIndexUrl;
      final store = MemoryKeyValueStore();
      final repository = PluginSourceStore(store: store, nowMs: () => 1);
      await repository.add(otherOfficial, name: '可颂官方插件（旧渠道）');
      await repository.add(custom, name: '自定义源');
      await repository.add(lookalike, name: '自定义相似地址');
      final cachedIndex = jsonEncode(<String, Object?>{
        'schema': 1,
        'name': '测试源',
        'plugins': <Map<String, Object?>>[
          <String, Object?>{
            'id': 'hello-music',
            'version': '1.0.1',
            'url': 'https://example.com/hello-music-1.0.1.mplugin',
            'sha256': 'a' * 64,
          },
        ],
      });
      await store.setString(
        kPluginSourceIndexesKey,
        jsonEncode(<String, String>{
          otherOfficial: cachedIndex,
          custom: cachedIndex,
          lookalike: cachedIndex,
        }),
      );
      final container = ProviderContainer(
        overrides: [
          keyValueStoreProvider.overrideWithValue(store),
          defaultOfficialPluginSourceUrlProvider.overrideWithValue(
            currentOfficial,
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(pluginSourcesProvider, (_, _) {});
      final notifier = container.read(pluginSourcesProvider.notifier);
      await notifier.bootstrap();
      final state = container.read(pluginSourcesProvider);
      expect(state.sources.map((source) => source.url).toList(), <String>[
        custom,
        lookalike,
        currentOfficial,
      ]);
      expect(state.sources.last.name, kDefaultOfficialPluginSourceName);
      expect(state.indexFor(otherOfficial), isNull);
      expect(state.indexFor(custom), isNotNull);
      expect(state.indexFor(lookalike), isNotNull);
      expect(store.values[kPluginSourcesKey], isNot(contains(otherOfficial)));
      expect(
        store.values[kPluginSourceIndexesKey],
        isNot(contains(otherOfficial)),
      );
      expect(store.values[kPluginSourcesKey], contains(custom));
      expect(store.values[kPluginSourcesKey], contains(lookalike));

      await expectLater(
        notifier.addSource(otherOfficial),
        throwsA(
          isA<PluginSourceException>().having(
            (error) => error.message,
            'message',
            contains('其他通道'),
          ),
        ),
      );
    });

    test('旧渠道官方源残留在状态里也不会参与插件更新候选', () {
      final manifestV1 = PluginManifest.parse(
        sampleManifestMap(version: '1.0.0'),
      );
      final record = InstalledPluginRecord(
        id: 'hello-music',
        version: '1.0.0',
        enabled: true,
        digest: 'a' * 64,
        approvedDigest: 'a' * 64,
        approved: PluginApprovalSnapshot.fromManifest(manifestV1),
        origin: const PluginOrigin.file(),
        installedAt: 1,
        approvedAt: 1,
      );
      final entry = PluginEntryState(
        record: record,
        manifest: manifestV1,
        status: PluginStatus.running,
      );
      final staleOfficial = kIsDevUpdateChannel
          ? kReleasePluginSourceIndexUrl
          : kDevPluginSourceIndexUrl;
      const custom = 'https://example.com/custom/index.json';
      String indexJson(String version, String sha) =>
          jsonEncode(<String, Object?>{
            'schema': 1,
            'name': '插件源',
            'plugins': <Map<String, Object?>>[
              _entry(version: version, sha256: sha * 64),
            ],
          });
      final staleIndex = parsePluginSourceIndex(
        indexJson('9.9.9', 'b'),
        sourceUrl: staleOfficial,
      );
      final customIndex = parsePluginSourceIndex(
        indexJson('1.1.0', 'c'),
        sourceUrl: custom,
      );
      final state = PluginSourcesState(
        bootstrapped: true,
        sources: <PluginSourceConfig>[
          PluginSourceConfig(url: staleOfficial, addedAt: 1),
          const PluginSourceConfig(url: custom, addedAt: 1),
        ],
        indexes: <String, PluginSourceIndex>{
          staleOfficial: staleIndex,
          custom: customIndex,
        },
      );

      final updates = state.availableUpdates(<PluginEntryState>[entry]);
      expect(updates, hasLength(1));
      expect(updates.single.config.url, custom);
      expect(updates.single.entry.version, '1.1.0');
    });
  });
}
