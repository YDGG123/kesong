import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';

import 'support/plugin_test_support.dart';

Matcher _throwsPlugin(String code) =>
    throwsA(isA<PluginException>().having((e) => e.code, 'code', code));

void main() {
  group('PluginManifest.parse 正常解析', () {
    test('示例清单 hello-music 全部字段解析正确', () {
      final manifest = PluginManifest.parse(
        sampleManifestMap(),
        appVersion: '1.1.0',
      );
      expect(manifest.id, 'hello-music');
      expect(manifest.name, 'iTunes 试听');
      expect(manifest.version, '1.0.0');
      expect(manifest.main, 'index.js');
      expect(manifest.hostRange, '>=1.0.3 <2.0.0');
      expect(manifest.permissions, <String>['net', 'storage']);
      expect(manifest.hosts, <String>['itunes.apple.com', '*.apple.com']);
      expect(manifest.locales, 'locales');
      expect(manifest.sources, hasLength(1));
      final source = manifest.sources.single;
      expect(source.id, 'hello-music');
      expect(source.name, 'iTunes 试听');
      expect(source.shortName, 'iTunes');
      expect(source.colorRgb, 0x0E7490);
      expect(source.requires, <String>[
        'search@1',
        'playback.audio@1',
        'lyrics@1',
      ]);
      expect(source.enableNotice, '示例插件，仅用于验证插件系统。');
      expect(manifest.allSourceIds, <String>['hello-music']);
      expect(manifest.hasPermission('net'), isTrue);
      expect(manifest.hasPermission('secrets'), isFalse);
      expect(source.toJson()['color'], '#0E7490');
    });

    test('可选字段可省略：无 host 范围、无 colors/locales/secrets', () {
      final map = sampleManifestMap(host: null, locales: null)
        ..remove('description')
        ..remove('homepage')
        ..remove('author');
      final manifest = PluginManifest.parse(map, appVersion: '9.9.9');
      expect(manifest.hostRange, isNull);
      expect(manifest.locales, isNull);
      expect(manifest.description, isNull);
      expect(manifest.secrets, isEmpty);
      expect(manifest.sources.single.colorRgb, isNotNull);
    });

    test('shortName 省略时取名称前 4 个字符；空 color 不报错', () {
      final map = sampleManifestMap(
        sources: [
          {
            'id': 'hello-music',
            'name': 'iTunes 试听',
            'requires': ['search@1'],
            'color': '',
          },
        ],
      );
      final manifest = PluginManifest.parse(map);
      expect(manifest.sources.single.shortName, 'iTun');
      expect(manifest.sources.single.colorRgb, isNull);
    });

    test('多个来源按声明顺序保留', () {
      final map = sampleManifestMap(
        sources: [
          {
            'id': 'hello-music',
            'name': '源一',
            'requires': ['search@1'],
          },
          {
            'id': 'hello-two',
            'name': '源二',
            'requires': ['playback.audio@1'],
          },
        ],
      );
      final manifest = PluginManifest.parse(map);
      expect(manifest.allSourceIds, <String>['hello-music', 'hello-two']);
    });

    test('hosts 白名单匹配：精确、*. 通配（含自身与子域）、*', () {
      final manifest = PluginManifest.parse(
        sampleManifestMap(
          hosts: ['itunes.apple.com', '*.apple.com', '*.mzstatic.com'],
        ),
      );
      expect(manifest.hostAllowed('itunes.apple.com'), isTrue);
      expect(manifest.hostAllowed('iTunes.Apple.com'), isTrue);
      expect(manifest.hostAllowed('apple.com'), isTrue);
      expect(manifest.hostAllowed('a.b.apple.com'), isTrue);
      expect(manifest.hostAllowed('evilapple.com'), isFalse);
      expect(manifest.hostAllowed('notitunes.apple.com.cn'), isFalse);
      expect(manifest.hostAllowed('mzstatic.com'), isTrue);
      expect(manifest.hostAllowed(''), isFalse);

      final wildcard = PluginManifest.parse(sampleManifestMap(hosts: ['*']));
      expect(wildcard.hostAllowed('any.example.com'), isTrue);
    });

    test('版本比较与 host 范围：比较函数语义正确', () {
      expect(comparePluginVersions('1.1.0', '1.1.0'), 0);
      expect(comparePluginVersions('1.2.0', '1.1.9'), greaterThan(0));
      expect(comparePluginVersions('1.0.9', '1.1.0'), lessThan(0));
      expect(comparePluginVersions('10.0.0', '9.9.9'), greaterThan(0));
      expect(comparePluginVersions('1.1', '1.1.0'), 0);
    });
  });

  group('PluginManifest.parse 校验失败', () {
    test('不是对象 / plugin 版本不对 → manifest-invalid', () {
      expect(
        () => PluginManifest.parse('oops'),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(sampleManifestMap()..['plugin'] = 2),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(sampleManifestMap()..remove('plugin')),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('id 不合法 / 名称过长 → manifest-invalid', () {
      for (final bad in ['Hello', '', '-abc', 'has space', 'a' * 33, '中文']) {
        expect(
          () => PluginManifest.parse(sampleManifestMap(id: bad)),
          _throwsPlugin('manifest-invalid'),
          reason: bad,
        );
      }
      expect(
        () => PluginManifest.parse(sampleManifestMap()..['name'] = '长' * 65),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('version 必须 x.y.z；main 必须是 .js 相对路径', () {
      expect(
        () => PluginManifest.parse(sampleManifestMap(version: '1.0')),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(sampleManifestMap(version: 'v1.0.0')),
        _throwsPlugin('manifest-invalid'),
      );
      for (final bad in [
        'index',
        'index.ts',
        '../index.js',
        '/index.js',
        'a\\b.js',
      ]) {
        final map = sampleManifestMap()..['main'] = bad;
        expect(
          () => PluginManifest.parse(map),
          _throwsPlugin('manifest-invalid'),
          reason: bad,
        );
      }
    });

    test('host 范围不满足当前 App 版本 → host-version', () {
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(host: '>=2.0.0'),
          appVersion: '1.1.0',
        ),
        _throwsPlugin('host-version'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(host: '>=1.1.0 <1.2.0'),
          appVersion: '1.2.0',
        ),
        _throwsPlugin('host-version'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(host: '随便写'),
          appVersion: '1.1.0',
        ),
        _throwsPlugin('host-version'),
      );
      // 边界：1.1.0 满足 >=1.1.0 <2.0.0
      expect(
        PluginManifest.parse(
          sampleManifestMap(host: '>=1.1.0 <2.0.0'),
          appVersion: '1.1.0',
        ).hostRange,
        '>=1.1.0 <2.0.0',
      );
    });

    test('https 链接校验与长度限制', () {
      expect(
        () => PluginManifest.parse(
          sampleManifestMap()..['homepage'] = 'http://example.com',
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap()..['description'] = '长' * 501,
        ),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('M-A 阶段配置下不支持 secrets / ui.web 权限 → unsupported-permission', () {
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            permissions: ['net', 'secrets'],
            hosts: ['a.com'],
            secrets: ['token'],
          ),
          hostCapabilities: kHostCapabilitiesMa,
          allowedPermissions: kAllowedPermissionsMa,
        ),
        _throwsPlugin('unsupported-permission'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(permissions: ['ui.web'], hosts: ['a.com']),
          hostCapabilities: kHostCapabilitiesMa,
          allowedPermissions: kAllowedPermissionsMa,
        ),
        _throwsPlugin('unsupported-permission'),
      );
      // 未知权限 → manifest-invalid
      expect(
        () => PluginManifest.parse(sampleManifestMap(permissions: ['root'])),
        _throwsPlugin('manifest-invalid'),
      );
      // 重复权限
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(permissions: ['net', 'net'], hosts: ['a.com']),
        ),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('net 权限必须声明 hosts；hosts 格式/数量/去重', () {
      expect(
        () => PluginManifest.parse(sampleManifestMap(hosts: [])),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        PluginManifest.parse(
          sampleManifestMap(permissions: ['storage'], hosts: []),
        ).permissions,
        ['storage'],
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(hosts: ['https://a.com', 'a.com/path']),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () =>
            PluginManifest.parse(sampleManifestMap(hosts: ['a.com', 'A.COM'])),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            hosts: [for (var i = 0; i < 65; i++) 'h$i.example.com'],
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('sources 校验：空/超出 8 个/重复 id/保留 id/冲突 id', () {
      expect(
        () => PluginManifest.parse(sampleManifestMap(sources: [])),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            sources: [
              for (var i = 0; i < 9; i++)
                {
                  'id': 'src-$i',
                  'name': '源$i',
                  'requires': ['search@1'],
                },
            ],
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            sources: [
              {
                'id': 'dup',
                'name': '一',
                'requires': ['search@1'],
              },
              {
                'id': 'dup',
                'name': '二',
                'requires': ['search@1'],
              },
            ],
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      for (final reserved in kReservedSourceIds) {
        expect(
          () => PluginManifest.parse(
            sampleManifestMap(
              sources: [
                {
                  'id': reserved,
                  'name': '抢注',
                  'requires': ['search@1'],
                },
              ],
            ),
          ),
          _throwsPlugin('reserved-source-id'),
          reason: reserved,
        );
      }
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            sources: [
              {
                'id': 'taken',
                'name': '被占',
                'requires': ['search@1'],
              },
            ],
          ),
          installedSourceIds: {'taken'},
        ),
        _throwsPlugin('source-conflict'),
      );
      // 其他来源 conflicts 只针对别的插件；不同插件声明同一 id 在 stage 时会被拦截
      expect(
        PluginManifest.parse(
          sampleManifestMap(
            sources: [
              {
                'id': 'mine',
                'name': '我的',
                'requires': ['search@1'],
              },
            ],
          ),
          installedSourceIds: {'other'},
        ).allSourceIds,
        ['mine'],
      );
    });

    test('来源字段校验：requires 空/未知能力/能力超出当前阶段/颜色/短名/提示长度', () {
      Map<String, dynamic> source(Map<String, dynamic> extra) =>
          sampleManifestMap(
            sources: [
              {
                'id': 'hello-music',
                'name': '测试源',
                'requires': ['search@1'],
                ...extra,
              },
            ],
          );
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(
            sources: [
              {'id': 'hello-music', 'name': '测试', 'requires': <String>[]},
            ],
          ),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(
          source({
            'requires': ['teleport@1'],
          }),
        ),
        _throwsPlugin('unsupported-capability'),
      );
      // M-A 阶段能力：auth@1 是已知能力但当前宿主不支持 → 给「需要更高版本」提示
      final mbauth = sampleManifestMap(
        sources: [
          {
            'id': 'hello-music',
            'name': '测试',
            'requires': ['auth@1'],
          },
        ],
      );
      expect(
        () => PluginManifest.parse(
          mbauth,
          hostCapabilities: kHostCapabilitiesMa,
          allowedPermissions: kAllowedPermissionsMa,
        ),
        throwsA(
          isA<PluginException>()
              .having((e) => e.code, 'code', 'unsupported-capability')
              .having((e) => e.message, 'message', contains('1.2.0')),
        ),
      );
      // M-B 宿主配置下 auth@1 可正常解析。
      final mbOk = PluginManifest.parse(mbauth);
      expect(mbOk.sources.single.requires, ['auth@1']);
      expect(
        () => PluginManifest.parse(source({'color': 'red'})),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(source({'color': '#12345'})),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(source({'shortName': '七个字的名字啊'})),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(source({'enableNotice': '长' * 201})),
        _throwsPlugin('manifest-invalid'),
      );
      expect(
        () => PluginManifest.parse(source({'name': '名' * 33})),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('M-B 支持 secrets / ui.web / auth@1；secrets 权限与槽位必须成对声明', () {
      final manifest = PluginManifest.parse(
        sampleManifestMap(
          permissions: ['net', 'storage', 'secrets', 'ui.web'],
          hosts: ['a.com'],
          secrets: ['token'],
          sources: [
            {
              'id': 'hello-music',
              'name': '测试',
              'requires': ['search@1', 'auth@1'],
            },
          ],
        ),
      );
      expect(manifest.permissions, containsAll(<String>['secrets', 'ui.web']));
      expect(manifest.secrets, ['token']);
      expect(manifest.sources.single.requires, contains('auth@1'));
      // secrets 权限但没有槽位 → 拒绝
      expect(
        () => PluginManifest.parse(
          sampleManifestMap(permissions: ['net', 'secrets'], hosts: ['a.com']),
        ),
        _throwsPlugin('manifest-invalid'),
      );
      // 声明槽位但没有 secrets 权限 → 拒绝
      expect(
        () =>
            PluginManifest.parse(sampleManifestMap()..['secrets'] = ['token']),
        _throwsPlugin('manifest-invalid'),
      );
    });

    test('secrets 槽位名校验', () {
      PluginManifest parseWith(List<String> slots) => PluginManifest.parse(
        sampleManifestMap(permissions: ['secrets'], secrets: slots),
      );
      expect(parseWith(['token']).secrets, ['token']);
      expect(() => parseWith(['Bad Slot']), _throwsPlugin('manifest-invalid'));
      expect(() => parseWith(['a', 'a']), _throwsPlugin('manifest-invalid'));
      expect(
        () => parseWith([for (var i = 0; i < 17; i++) 's$i']),
        _throwsPlugin('manifest-invalid'),
      );
    });
  });
}
