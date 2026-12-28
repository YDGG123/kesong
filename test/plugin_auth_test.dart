import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/core/storage/key_value_store.dart'
    show keyValueStoreProvider;
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/auth/plugin_auth_models.dart';
import 'package:kesong/features/plugins/auth/plugin_web_session.dart';
import 'package:kesong/features/plugins/capabilities/host_bridge.dart';
import 'package:kesong/features/plugins/capabilities/plugin_http_transport.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart'
    show pluginClockProvider;
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/models/plugin_manifest.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';

import 'support/plugin_test_support.dart';

const String _pluginId = 'auth-demo';
const String _sourceId = 'kugou-alt';

Map<String, dynamic> _authManifest({
  List<String> permissions = const <String>[
    'net',
    'storage',
    'secrets',
    'ui.web',
  ],
  List<String> secrets = const <String>['token'],
}) {
  return sampleManifestMap(
    id: _pluginId,
    permissions: permissions,
    secrets: secrets,
    hosts: const <String>['login.example.com', 'api.example.com'],
    sources: <Map<String, dynamic>>[
      <String, dynamic>{
        'id': _sourceId,
        'name': '酷狗账号',
        'shortName': '酷狗',
        'color': '#0EA5E9',
        'requires': <String>['auth@1'],
      },
    ],
  );
}

PluginActivation _authActivation(Set<String> methods) {
  return PluginActivation(
    sources: <RegisteredSource>[
      RegisteredSource(
        id: _sourceId,
        capabilities: <String, RegisteredCapability>{
          'auth@1': RegisteredCapability(methods: methods, constants: const {}),
        },
      ),
    ],
  );
}

const Set<String> _allAuthMethods = <String>{
  'getLoginMethods',
  'createQrLogin',
  'pollQrLogin',
  'sendSmsCode',
  'smsLogin',
  'webLogin',
  'restoreSession',
  'refreshSession',
  'logout',
  'cancelLogin',
};

class _FakeWebSession implements PluginWebSessionOpener {
  _FakeWebSession(this.handler);

  final Future<PluginWebSessionResult> Function(PluginWebSessionOptions options)
  handler;
  final List<PluginWebSessionOptions> requests = <PluginWebSessionOptions>[];

  @override
  Future<PluginWebSessionResult> open(PluginWebSessionOptions options) {
    requests.add(options);
    return handler(options);
  }
}

class _Harness {
  _Harness({
    PluginActivation? activation,
    Future<Object?> Function(FakeRuntimeCall call)? onInvoke,
    _FakeWebSession Function()? webSession,
    int Function()? clock,
    List<FakePluginRuntime>? runtimes,
    MemoryKeyValueStore? sharedKv,
    MemoryPluginStorageFs? sharedFs,
  }) : kv = sharedKv ?? MemoryKeyValueStore(),
       fs = sharedFs ?? MemoryPluginStorageFs(),
       secrets = MemoryPluginSecrets() {
    if (runtimes != null) runtimeQueue.addAll(runtimes);
    final ws = webSession?.call();
    if (ws != null) webSessionFake = ws;
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(fs),
        pluginSecretsStoreProvider.overrideWithValue(secrets),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.2.0',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(() {
          final next = runtimeQueue.isEmpty
              ? FakePluginRuntime(
                  activation: activation ?? _authActivation(_allAuthMethods),
                  onInvoke: onInvoke,
                )
              : runtimeQueue.removeAt(0);
          createdRuntimes.add(next);
          return next;
        }),
        pluginHttpTransportProvider.overrideWithValue(_UnusedTransport()),
        pluginWebSessionProvider.overrideWithValue(
          ws ??
              _FakeWebSession(
                (_) async => const PluginWebSessionResult(
                  url: 'https://login.example.com/done',
                  cookies: <String, String>{},
                ),
              ),
        ),
        pluginClockProvider.overrideWithValue(clock ?? () => 1766200000000),
      ],
    );
    subscriber = container.listen(pluginManagerProvider, (_, _) {});
  }

  final MemoryKeyValueStore kv;
  final MemoryPluginStorageFs fs;
  final MemoryPluginSecrets secrets;
  final List<FakePluginRuntime> runtimeQueue = <FakePluginRuntime>[];
  final List<FakePluginRuntime> createdRuntimes = <FakePluginRuntime>[];
  _FakeWebSession? webSessionFake;
  late final ProviderContainer container;
  late final ProviderSubscription<PluginManagerState> subscriber;

  PluginManagerNotifier get manager =>
      container.read(pluginManagerProvider.notifier);

  PluginAccountsNotifier get accounts =>
      container.read(pluginAccountManagerProvider.notifier);

  PluginAccountsState get accountState =>
      container.read(pluginAccountManagerProvider);

  Future<void> installAndEnable() async {
    final staged = await manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _authManifest())),
    );
    await manager.installStaged(staged);
    await manager.enablePlugin(_pluginId);
  }

  FakePluginRuntime get runtime => createdRuntimes.last;

  void dispose() {
    subscriber.close();
    container.dispose();
  }
}

class _UnusedTransport implements PluginHttpTransport {
  @override
  Future<PluginHttpResponseData> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Uint8List? body,
    required Duration timeout,
    required int maxBytes,
  }) {
    throw StateError('测试不应发起真实网络请求：$method $url');
  }
}

Matcher _throwsPlugin(String code) =>
    throwsA(isA<PluginException>().having((e) => e.code, 'code', code));

Map<String, Object?> _session({
  String userId = '10086',
  String nickname = '哥哥',
  Object? credentials = const <String, Object?>{'token': 'secret-token'},
  int? expireAtMs,
}) {
  return <String, Object?>{
    'userId': userId,
    'nickname': nickname,
    'avatarUrl': 'https://img.example.com/a.png',
    'vipType': 'vip1',
    'membershipLabel': '酷狗 VIP',
    'isMember': true,
    'expireAtMs': ?expireAtMs,
    'credentials': ?credentials,
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  group('auth 模型解析', () {
    test('会话解析字段并保留 credentials 原样对象', () {
      final session = PluginAuthSession.parse(_session());
      expect(session.userId, '10086');
      expect(session.nickname, '哥哥');
      expect(session.isMember, isTrue);
      expect(session.credentials, <String, Object?>{'token': 'secret-token'});
    });

    test('会话缺少 userId 或非对象时拒绝', () {
      expect(
        () => PluginAuthSession.parse('x'),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => PluginAuthSession.parse(<String, Object?>{'nickname': 'x'}),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('二维码票据要求 qrId 和可展示内容并夹取轮询间隔', () {
      final ticket = PluginQrLoginTicket.parse(<String, Object?>{
        'qrId': 'abc',
        'qrText': 'kugou://login?x=1',
        'pollIntervalMs': 50,
        'expiresInMs': 999999999,
      });
      expect(ticket.qrId, 'abc');
      expect(ticket.imageUrl, isNull);
      expect(ticket.qrText, 'kugou://login?x=1');
      expect(ticket.pollIntervalMs, 1000);
      expect(ticket.expiresInMs, 600000);
      expect(
        () => PluginQrLoginTicket.parse(<String, Object?>{'qrId': 'abc'}),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () => PluginQrLoginTicket.parse(<String, Object?>{'qrText': 'x'}),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('二维码轮询结果校验状态并在 confirmed 时解析会话', () {
      final pending = PluginQrPollResult.parse(<String, Object?>{
        'status': 'pending',
        'message': '请扫码',
      });
      expect(pending.status, 'pending');
      expect(pending.session, isNull);

      final confirmed = PluginQrPollResult.parse(<String, Object?>{
        'status': 'confirmed',
        'session': _session(),
      });
      expect(confirmed.session?.userId, '10086');

      expect(
        () => PluginQrPollResult.parse(<String, Object?>{'status': 'weird'}),
        _throwsPlugin('invalid-argument'),
      );
      expect(
        () =>
            PluginQrPollResult.parse(<String, Object?>{'status': 'confirmed'}),
        _throwsPlugin('invalid-argument'),
      );
    });
  });

  group('账号管理器：登录与凭证隔离', () {
    test('二维码：create → pending → confirmed，资料写 KV、凭证只写 secrets、不写日志', () async {
      var polls = 0;
      final h = _Harness(
        onInvoke: (call) async {
          switch (call.method) {
            case 'getLoginMethods':
              return <Object?>[
                <String, Object?>{
                  'id': 'kugou_qr',
                  'kind': 'qr',
                  'label': '扫码登录',
                },
                <String, Object?>{
                  'id': 'kugou_sms',
                  'kind': 'sms',
                  'label': '短信登录',
                },
                <String, Object?>{
                  'id': 'kugou_web',
                  'kind': 'web',
                  'label': '网页登录',
                },
              ];
            case 'createQrLogin':
              return <String, Object?>{
                'qrId': 'qr-1',
                'imageUrl': 'https://img.example.com/qr.png',
                'message': '打开酷狗扫一扫',
              };
            case 'pollQrLogin':
              expect(call.args, <Object?>['qr-1']);
              polls++;
              if (polls == 1) {
                return <String, Object?>{'status': 'scanned', 'message': '已扫描'};
              }
              return <String, Object?>{
                'status': 'confirmed',
                'session': _session(expireAtMs: 1766200600000),
              };
            default:
              return null;
          }
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();

      final methods = await h.accounts.loginMethods(_pluginId, _sourceId);
      expect(methods.map((m) => m.kind), <String>['qr', 'sms', 'web']);
      expect(methods.first.id, 'kugou_qr');
      expect(methods.first.label, '扫码登录');

      final ticket = await h.accounts.createQrLogin(_pluginId, _sourceId);
      expect(ticket.qrId, 'qr-1');
      expect(ticket.imageUrl, 'https://img.example.com/qr.png');

      final first = await h.accounts.pollQrLogin(_pluginId, _sourceId, 'qr-1');
      expect(first.status, 'scanned');
      expect(h.accountState.accounts, isEmpty);

      final second = await h.accounts.pollQrLogin(_pluginId, _sourceId, 'qr-1');
      expect(second.status, 'confirmed');
      final record = h.accountState.accounts[_sourceId]!;
      expect(record.userId, '10086');
      expect(record.displayName, '哥哥');
      expect(record.vipType, 'vip1');
      expect(record.isMember, isTrue);
      expect(record.expireAtMs, 1766200600000);

      // 资料在 KV，但 KV 里绝不能出现凭证。
      final rawAccounts = h.kv.values[PluginAccountStore.key]!;
      expect(rawAccounts, contains('10086'));
      expect(rawAccounts, isNot(contains('secret-token')));
      // 凭证存 account.<sourceId>/credentials。
      final encoded = await h.secrets.get('account.$_sourceId', 'credentials');
      expect(encoded, isNotNull);
      expect(jsonDecode(encoded!), <String, Object?>{'token': 'secret-token'});
    });

    test(
      '二维码登录：所选登录方式 methodId 传给 createQrLogin / pollQrLogin，未选时不追加参数',
      () async {
        final calls = <FakeRuntimeCall>[];
        final h = _Harness(
          activation: _authActivation(<String>{
            'createQrLogin',
            'pollQrLogin',
            'getLoginMethods',
          }),
          onInvoke: (call) async {
            calls.add(call);
            switch (call.method) {
              case 'createQrLogin':
                return <String, Object?>{
                  'qrId':
                      'qr-${call.args.isEmpty ? "default" : call.args.first}',
                  'imageUrl': 'https://img.example.com/qr.png',
                };
              case 'pollQrLogin':
                return <String, Object?>{'status': 'pending'};
              default:
                return null;
            }
          },
        );
        addTearDown(h.dispose);
        await h.installAndEnable();

        final ticket = await h.accounts.createQrLogin(
          _pluginId,
          _sourceId,
          methodId: 'qq',
        );
        expect(ticket.qrId, 'qr-qq');
        expect(
          calls.where((c) => c.method == 'createQrLogin').single.args,
          <Object?>['qq'],
        );

        await h.accounts.pollQrLogin(
          _pluginId,
          _sourceId,
          'qr-qq',
          methodId: 'qq',
        );
        expect(
          calls.where((c) => c.method == 'pollQrLogin').single.args,
          <Object?>['qr-qq', 'qq'],
        );

        final legacy = await h.accounts.createQrLogin(_pluginId, _sourceId);
        expect(legacy.qrId, 'qr-default');
        expect(
          calls.where((c) => c.method == 'createQrLogin').last.args,
          isEmpty,
        );
        await h.accounts.pollQrLogin(_pluginId, _sourceId, 'qr-default');
        expect(
          calls.where((c) => c.method == 'pollQrLogin').last.args,
          <Object?>['qr-default'],
        );
      },
    );

    test('登录方式缺省时按已实现方法推断', () async {
      final h = _Harness(
        activation: _authActivation(<String>{
          'createQrLogin',
          'pollQrLogin',
          'webLogin',
        }),
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      final methods = await h.accounts.loginMethods(_pluginId, _sourceId);
      expect(methods.map((m) => m.id), <String>['qr', 'web']);
    });

    test('getLoginMethods 中不完整/不支持的方式会被过滤', () async {
      final h = _Harness(
        activation: _authActivation(<String>{'webLogin', 'getLoginMethods'}),
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'qr', 'kind': 'qr'},
              <String, Object?>{'id': 'weird'},
              <String, Object?>{'id': 'web', 'label': '浏览器登录'},
              <String, Object?>{'id': 'web', 'label': '重复'},
            ];
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      final methods = await h.accounts.loginMethods(_pluginId, _sourceId);
      expect(methods, hasLength(1));
      expect(methods.single.kind, 'web');
      expect(methods.single.label, '浏览器登录');
    });

    test('短信：校验手机号/验证码、倒计时取值与登录保存', () async {
      final calls = <FakeRuntimeCall>[];
      final h = _Harness(
        onInvoke: (call) async {
          calls.add(call);
          if (call.method == 'sendSmsCode') {
            return <String, Object?>{'retryAfterMs': 30000};
          }
          if (call.method == 'smsLogin') {
            expect(call.args, <Object?>['13800138000', '123456']);
            return _session(userId: '20001', nickname: '短信用户');
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();

      await expectLater(
        h.accounts.sendSmsCode(_pluginId, _sourceId, '   '),
        _throwsPlugin('invalid-argument'),
      );
      final retry = await h.accounts.sendSmsCode(
        _pluginId,
        _sourceId,
        ' 138 0013 8000 ',
      );
      expect(retry.retryAfterMs, 30000);
      expect(retry.captchaUrl, isNull);
      expect(calls.first.args, <Object?>['13800138000']);

      await expectLater(
        h.accounts.smsLogin(
          _pluginId,
          _sourceId,
          phone: '13800138000',
          code: ' ',
        ),
        _throwsPlugin('invalid-argument'),
      );
      final record = await h.accounts.smsLogin(
        _pluginId,
        _sourceId,
        phone: '13800138000',
        code: ' 123456 ',
      );
      expect(record.userId, '20001');
      expect(h.accountState.accounts[_sourceId]?.displayName, '短信用户');
    });

    test('短信：多账号选择结果抛出选项并支持带账号重试', () async {
      final calls = <FakeRuntimeCall>[];
      final h = _Harness(
        onInvoke: (call) async {
          calls.add(call);
          if (call.method != 'smsLogin') return null;
          if (call.args.length == 2) {
            return <String, Object?>{
              'selectionRequired': true,
              'accounts': <Object?>[
                <String, Object?>{
                  'userId': '1001',
                  'nickname': '小可',
                  'avatarUrl': 'https://img.example.com/a.png',
                  'level': 8,
                },
                <String, Object?>{'userId': 1002, 'nickname': '  '},
              ],
            };
          }
          return _session(userId: '1002', nickname: '小颂');
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      try {
        await h.accounts.smsLogin(
          _pluginId,
          _sourceId,
          phone: '13800138000',
          code: '123456',
        );
        fail('应抛出账号选择异常');
      } on PluginSmsAccountSelectionRequired catch (selection) {
        expect(selection.accounts, hasLength(2));
        expect(selection.accounts[0].userId, '1001');
        expect(selection.accounts[0].nickname, '小可');
        expect(
          selection.accounts[0].avatarUrl,
          'https://img.example.com/a.png',
        );
        expect(selection.accounts[0].level, 8);
        expect(selection.accounts[1].userId, '1002');
        expect(selection.accounts[1].nickname, '未命名用户');
      }
      final record = await h.accounts.smsLogin(
        _pluginId,
        _sourceId,
        phone: '13800138000',
        code: '123456',
        selectedUserId: ' 1002 ',
      );
      expect(record.userId, '1002');
      expect(calls[0].args, <Object?>['13800138000', '123456']);
      expect(calls[1].args, <Object?>['13800138000', '123456', '1002']);
    });

    test('短信：登录阶段返回安全验证地址时抛出可信地址异常', () async {
      var raw = <String, Object?>{
        'captchaUrl': 'https://music.163.com/security?scope=login&token=xyz',
      };
      final h = _Harness(
        onInvoke: (call) async => call.method == 'smsLogin' ? raw : null,
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      try {
        await h.accounts.smsLogin(
          _pluginId,
          _sourceId,
          phone: '13800138000',
          code: '123456',
        );
        fail('应抛出安全验证异常');
      } on PluginSmsCaptchaRequired catch (captcha) {
        expect(
          captcha.captchaUrl,
          'https://music.163.com/security?scope=login&token=xyz',
        );
      }
      raw = <String, Object?>{
        'captchaUrl': 'https://evil.example.com/security?scope=login',
      };
      await expectLater(
        h.accounts.smsLogin(
          _pluginId,
          _sourceId,
          phone: '13800138000',
          code: '123456',
        ),
        _throwsPlugin('invalid-argument'),
      );
      raw = <String, Object?>{'captchaUrl': 123};
      await expectLater(
        h.accounts.smsLogin(
          _pluginId,
          _sourceId,
          phone: '13800138000',
          code: '123456',
        ),
        _throwsPlugin('invalid-argument'),
      );
    });

    test('短信倒计时缺省 60 秒，异常值也被夹取', () async {
      var raw = <String, Object?>{};
      final h = _Harness(
        onInvoke: (call) async => call.method == 'sendSmsCode' ? raw : null,
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      expect(
        (await h.accounts.sendSmsCode(
          _pluginId,
          _sourceId,
          '13800138000',
        )).retryAfterMs,
        60000,
      );
      raw = <String, Object?>{'retryAfterMs': 5};
      expect(
        (await h.accounts.sendSmsCode(
          _pluginId,
          _sourceId,
          '13800138000',
        )).retryAfterMs,
        1000,
      );
      raw = <String, Object?>{'retryAfterMs': 9999999};
      expect(
        (await h.accounts.sendSmsCode(
          _pluginId,
          _sourceId,
          '13800138000',
        )).retryAfterMs,
        300000,
      );
    });

    test('短信：安全验证地址仅允许腾讯、网易云官方 HTTPS 页面', () async {
      var raw = <String, Object?>{
        'captchaUrl':
            'https://ssl.ptlogin2.qq.com/verify?uin=1&ticket=abc&sig=xyz',
      };
      final h = _Harness(
        onInvoke: (call) async => call.method == 'sendSmsCode' ? raw : null,
      );
      addTearDown(h.dispose);
      await h.installAndEnable();

      final result = await h.accounts.sendSmsCode(
        _pluginId,
        _sourceId,
        '13800138000',
      );
      expect(result.captchaUrl, contains('ssl.ptlogin2.qq.com/verify'));
      expect(result.retryAfterMs, 60000);

      raw = <String, Object?>{
        'captchaUrl': 'https://captcha.tencent.com/challenge?token=1',
        'retryAfterMs': 45000,
      };
      final tencent = await h.accounts.sendSmsCode(
        _pluginId,
        _sourceId,
        '13800138000',
      );
      expect(
        tencent.captchaUrl,
        'https://captcha.tencent.com/challenge?token=1',
      );
      expect(tencent.retryAfterMs, 45000);

      raw = <String, Object?>{
        'captchaUrl': 'https://music.163.com/security?token=2',
      };
      final netease = await h.accounts.sendSmsCode(
        _pluginId,
        _sourceId,
        '13800138000',
      );
      expect(netease.captchaUrl, 'https://music.163.com/security?token=2');

      raw = <String, Object?>{'captchaUrl': 'https://dun.163.com/token?x=1'};
      final yidun = await h.accounts.sendSmsCode(
        _pluginId,
        _sourceId,
        '13800138000',
      );
      expect(yidun.captchaUrl, 'https://dun.163.com/token?x=1');

      for (final bad in <Object?>[
        'http://ssl.ptlogin2.qq.com/verify',
        'https://evil.com/verify',
        'https://qq.com.evil.com/verify',
        'https://163.com.evil.com/verify',
        'https://ptlogin2.qq.com@evil.com/verify',
        'https://ssl.ptlogin2.qq.com:8443/verify',
        '   ',
        '',
        123,
      ]) {
        raw = <String, Object?>{'captchaUrl': bad};
        await expectLater(
          h.accounts.sendSmsCode(_pluginId, _sourceId, '13800138000'),
          _throwsPlugin('invalid-argument'),
        );
      }
      raw = <String, Object?>{'captchaUrl': null};
      expect(
        (await h.accounts.sendSmsCode(
          _pluginId,
          _sourceId,
          '13800138000',
        )).captchaUrl,
        isNull,
      );
    });
  });

  group('host.ui.openWebSession 与网页登录', () {
    test('webLogin 期间允许 openWebSession，结束后门禁关闭', () async {
      late FakePluginRuntime runtime;
      final opener = _FakeWebSession((options) async {
        expect(options.url, 'https://login.example.com/auth');
        expect(options.title, '酷狗登录');
        expect(options.finishCookie, 'token');
        expect(options.finishUrlPrefix, 'https://login.example.com/done');
        expect(options.finishButton, '完成');
        expect(options.timeoutMs, 600000);
        return const PluginWebSessionResult(
          url: 'https://login.example.com/done?token=abc',
          cookies: <String, String>{'token': 'abc'},
        );
      });
      late List<Object?> opened;
      final h = _Harness(
        webSession: () => opener,
        onInvoke: (call) async {
          if (call.method == 'webLogin') {
            opened = <Object?>[
              await runtime.callHost('ui.openWebSession', <Object?>[
                <String, Object?>{
                  'url': 'https://login.example.com/auth',
                  'title': '酷狗登录',
                  'finish': <String, Object?>{
                    'cookie': 'token',
                    'urlPrefix': 'https://login.example.com/done',
                    'button': '完成',
                  },
                },
              ]),
            ];
            return _session(
              userId: '30001',
              credentials: <String, Object?>{'cookie': 'abc'},
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      runtime = h.runtime;

      // 不在登录流程中：拒绝。
      await expectLater(
        runtime.callHost('ui.openWebSession', <Object?>[
          <String, Object?>{'url': 'https://login.example.com/auth'},
        ]),
        _throwsPlugin('permission-denied'),
      );

      final record = await h.accounts.webLogin(_pluginId, _sourceId);
      expect(record.userId, '30001');
      final webCall = runtime.calls.firstWhere(
        (call) => call.method == 'webLogin',
      );
      expect(
        webCall.timeout,
        greaterThanOrEqualTo(const Duration(minutes: 15)),
      );
      expect(opener.requests, hasLength(1));
      final result = opened.single! as Map<String, Object?>;
      expect(result['url'], contains('token=abc'));
      expect((result['cookies']! as Map)['token'], 'abc');
      expect(
        opener.requests.single.finishUrlPrefix,
        'https://login.example.com/done',
      );
      expect(
        await h.secrets.get('account.$_sourceId', 'credentials'),
        jsonEncode(<String, Object?>{'cookie': 'abc'}),
      );
      expect(h.manager.isLoginFlowActive(_pluginId), isFalse);

      await expectLater(
        runtime.callHost('ui.openWebSession', <Object?>[
          <String, Object?>{'url': 'https://login.example.com/auth'},
        ]),
        _throwsPlugin('permission-denied'),
      );
      // webLogin 完成后 flow 已结束，再调一次仍被拒绝。
      await expectLater(
        runtime.callHost('ui.openWebSession', <Object?>[
          <String, Object?>{'url': 'https://login.example.com/auth'},
        ]),
        _throwsPlugin('permission-denied'),
      );
    });

    test('webLogin 插件未实现时不进入流程；失败后门禁关闭', () async {
      final h = _Harness(
        activation: _authActivation(<String>{'createQrLogin'}),
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await expectLater(
        h.accounts.webLogin(_pluginId, _sourceId),
        _throwsPlugin('unsupported'),
      );
      expect(h.manager.isLoginFlowActive(_pluginId), isFalse);
    });
  });

  group('恢复、单飞续期、退出与清理', () {
    test('restore 携带 secrets 凭证，返回会话保留原凭证（插件不回传 credentials）', () async {
      final h = _Harness(
        onInvoke: (call) async {
          if (call.method == 'restoreSession') {
            expect(call.args.single, <String, Object?>{'token': 'old-token'});
            return _session(
              userId: '10086',
              nickname: '恢复昵称',
              credentials: null,
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.secrets.set(
        'account.$_sourceId',
        'credentials',
        jsonEncode(<String, Object?>{'token': 'old-token'}),
      );
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(userId: '10086', nickname: '旧昵称'),
      );
      await h.secrets.set(
        'account.$_sourceId',
        'credentials',
        jsonEncode(<String, Object?>{'token': 'old-token'}),
      );
      await h.installAndEnable();
      final restored = await h.accounts.restore(_sourceId);
      expect(restored?.nickname, '恢复昵称');
      expect(
        await h.secrets.get('account.$_sourceId', 'credentials'),
        jsonEncode(<String, Object?>{'token': 'old-token'}),
      );
    });

    test('restore 返回 null 会移除本地账号与凭证', () async {
      final h = _Harness(onInvoke: (call) async => null);
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.secrets.set(
        'account.$_sourceId',
        'credentials',
        jsonEncode(<String, Object?>{'token': 'x'}),
      );
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(userId: '10086'),
      );
      await h.secrets.set(
        'account.$_sourceId',
        'credentials',
        jsonEncode(<String, Object?>{'token': 'x'}),
      );
      await h.installAndEnable();
      expect(await h.accounts.restore(_sourceId), isNull);
      expect(h.accountState.accounts, isEmpty);
      expect(await h.secrets.get('account.$_sourceId', 'credentials'), isNull);
      expect(await h.kv.getString(PluginAccountStore.key), isNull);
    });

    test('并发 refresh 只调用一次插件（单飞），失败保留账号并记录错误', () async {
      final completer = Completer<Object?>();
      var refreshCalls = 0;
      final h = _Harness(
        onInvoke: (call) async {
          if (call.method == 'refreshSession') {
            refreshCalls++;
            return completer.future;
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(
          userId: '10086',
          credentials: <String, Object?>{'token': 'r1'},
        ),
      );
      await h.installAndEnable();

      final a = h.accounts.refresh(_sourceId);
      final b = h.accounts.refresh(_sourceId);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(refreshCalls, 1);
      expect(h.accountState.refreshing, contains(_sourceId));
      completer.complete(
        _session(
          userId: '10086',
          nickname: '续期昵称',
          credentials: null,
          expireAtMs: 1766209999000,
        ),
      );
      final results = await Future.wait(<Future<PluginAccountRecord?>>[a, b]);
      expect(identical(results[0], results[1]), isTrue);
      expect(results[0]?.nickname, '续期昵称');
      expect(h.accountState.accounts[_sourceId]?.expireAtMs, 1766209999000);
      expect(h.accountState.refreshing, isEmpty);
      expect(
        await h.secrets.get('account.$_sourceId', 'credentials'),
        jsonEncode(<String, Object?>{'token': 'r1'}),
      );
      expect(refreshCalls, 1);

      // 失败：保留账号、记录错误、清掉 refreshing 标记。
      final h2 = _Harness(
        onInvoke: (call) async {
          if (call.method == 'refreshSession') {
            throw const PluginException('network', '网络开小差了');
          }
          return null;
        },
      );
      addTearDown(h2.dispose);
      await h2.accounts.bootstrap();
      await h2.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(
          userId: '10086',
          credentials: <String, Object?>{'token': 'r1'},
        ),
      );
      await h2.installAndEnable();
      await expectLater(
        h2.accounts.refresh(_sourceId),
        _throwsPlugin('network'),
      );
      expect(h2.accountState.accounts[_sourceId]?.userId, '10086');
      expect(h2.accountState.errors[_sourceId], '网络开小差了');
      expect(h2.accountState.refreshing, isEmpty);
    });

    test('refresh 缺省回退 restoreSession；两者都缺省时原样返回账号', () async {
      final h = _Harness(
        activation: _authActivation(<String>{'restoreSession'}),
        onInvoke: (call) async => call.method == 'restoreSession'
            ? _session(userId: '10086', nickname: 'restored')
            : null,
      );
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(userId: '10086'),
      );
      await h.installAndEnable();
      expect((await h.accounts.refresh(_sourceId))?.nickname, 'restored');

      final h2 = _Harness(activation: _authActivation(<String>{'webLogin'}));
      addTearDown(h2.dispose);
      await h2.accounts.bootstrap();
      await h2.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(userId: '10086', nickname: 'no-refresh'),
      );
      await h2.installAndEnable();
      expect((await h2.accounts.refresh(_sourceId))?.nickname, 'no-refresh');
    });

    test('logout 先通知插件再清本地；插件抛错也照样清本地', () async {
      final logoutArgs = <Object?>[];
      final h = _Harness(
        onInvoke: (call) async {
          if (call.method == 'logout') {
            logoutArgs.add(call.args.single);
            throw const PluginException('network', '网络错误');
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(
          userId: '10086',
          credentials: <String, Object?>{'token': 'bye'},
        ),
      );
      await h.installAndEnable();
      await h.accounts.logout(_sourceId);
      expect(logoutArgs, <Object?>[
        <String, Object?>{'token': 'bye'},
      ]);
      expect(h.accountState.accounts, isEmpty);
      expect(await h.secrets.get('account.$_sourceId', 'credentials'), isNull);
      expect(await h.kv.getString(PluginAccountStore.key), isNull);
    });

    test('卸载插件会清掉账号 KV 与 account.<sourceId> secrets', () async {
      final h = _Harness();
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(
          userId: '10086',
          credentials: <String, Object?>{'token': 'secret'},
        ),
      );
      await h.installAndEnable();
      expect(h.accountState.accounts, hasLength(1));
      await h.manager.uninstallPlugin(_pluginId);
      expect(await h.kv.getString(PluginAccountStore.key), isNull);
      expect(await h.secrets.get('account.$_sourceId', 'credentials'), isNull);
      expect(h.accountState.accounts, isEmpty);
    });

    test('已保存账号重启后从 KV 恢复，pluginIdForSource 能找到未运行的插件', () async {
      final kv = MemoryKeyValueStore();
      final fs = MemoryPluginStorageFs();
      final h1 = _Harness(sharedKv: kv, sharedFs: fs);
      addTearDown(h1.dispose);
      await h1.accounts.bootstrap();
      await h1.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(userId: '10086', nickname: '哥哥'),
      );
      await h1.installAndEnable();

      // 同一个 KV + 插件目录重新开一个容器：启动时账号与插件元数据都可读出。
      final h2 = _Harness(sharedKv: kv, sharedFs: fs);
      addTearDown(h2.dispose);
      await h2.manager.bootstrap();
      await h2.accounts.bootstrap();
      expect(h2.accountState.accounts[_sourceId]?.nickname, '哥哥');
      expect(h2.accounts.pluginIdForSource(_sourceId), _pluginId);
    });
  });

  group('HostBridge.ui.openWebSession 校验', () {
    HostBridge bridge({
      List<String> permissions = const <String>['ui.web'],
      Future<PluginWebSessionResult> Function(PluginWebSessionOptions)? opener,
      bool Function()? isLoginFlowActive,
    }) {
      return HostBridge(
        manifest: PluginManifest.parse(
          sampleManifestMap(
            permissions: permissions,
            hosts: permissions.contains('net') ? null : const <String>[],
            sources: <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'bridge-src',
                'name': '桥接测试',
                'requires': <String>['search@1'],
              },
            ],
          ),
        ),
        appVersion: '1.2.0',
        platform: 'android',
        osVersion: '15',
        language: 'zh-Hans',
        deviceId: 'd1',
        transport: _UnusedTransport(),
        onStorageWrite: (_, _, _) {},
        onCookiesChanged: (_) {},
        onLog: (_, _) {},
        onToast: (_) {},
        openWebSession: opener,
        isLoginFlowActive: isLoginFlowActive ?? () => true,
      );
    }

    Future<Object?> call(HostBridge b, List<Object?> args) {
      return b.handle(
        HostRequest(id: 1, name: 'ui.openWebSession', args: args),
      );
    }

    test('缺 ui.web 权限拒绝', () async {
      final b = bridge(permissions: const <String>['net']);
      await expectLater(
        call(b, <Object?>[
          <String, Object?>{'url': 'https://login.example.com'},
        ]),
        _throwsPlugin('permission-denied'),
      );
    });

    test('登录流程未激活拒绝', () async {
      final b = bridge(isLoginFlowActive: () => false);
      await expectLater(
        call(b, <Object?>[
          <String, Object?>{'url': 'https://login.example.com'},
        ]),
        _throwsPlugin('permission-denied'),
      );
    });

    test('URL/标题/finish 参数校验与 URL 白名单、userAgent/超时透传', () async {
      PluginWebSessionOptions? seen;
      final b = bridge(
        opener: (options) async {
          seen = options;
          return const PluginWebSessionResult(
            url: 'https://login.example.com/done',
            cookies: <String, String>{'sid': '1'},
          );
        },
      );
      for (final url in <Object?>[
        'http://login.example.com',
        'javascript:alert(1)',
        'https://user:pass@login.example.com',
        'https://login.example.com/#frag',
        123,
      ]) {
        await expectLater(
          call(b, <Object?>[
            <String, Object?>{'url': url},
          ]),
          _throwsPlugin('invalid-argument'),
        );
      }
      await expectLater(
        call(b, <Object?>[
          <String, Object?>{
            'url': 'https://login.example.com',
            'title': 'a' * 81,
          },
        ]),
        _throwsPlugin('invalid-argument'),
      );
      await expectLater(
        call(b, <Object?>[
          <String, Object?>{
            'url': 'https://login.example.com',
            'finish': <String, Object?>{'urlPrefix': 'http://x.com'},
          },
        ]),
        _throwsPlugin('invalid-argument'),
      );
      await expectLater(
        call(b, <Object?>[
          <String, Object?>{
            'url': 'https://login.example.com',
            'timeoutMs': 'soon',
          },
        ]),
        _throwsPlugin('invalid-argument'),
      );
      await expectLater(
        call(b, <Object?>[
          <String, Object?>{
            'url': 'https://login.example.com',
            'finish': <String, Object?>{'button': '很长的按钮' * 10},
          },
        ]),
        _throwsPlugin('invalid-argument'),
      );

      final result = await call(b, <Object?>[
        <String, Object?>{
          'url': 'https://login.example.com/auth',
          'title': ' 登录 ',
          'userAgent': 'Custom UA',
          'timeoutMs': 99999999,
          'finish': <String, Object?>{'cookie': 'sid', 'button': '完成'},
        },
      ]);
      expect(result, <String, Object?>{
        'url': 'https://login.example.com/done',
        'cookies': <String, Object?>{'sid': '1'},
      });
      expect(seen!.url, 'https://login.example.com/auth');
      expect(seen!.title, '登录');
      expect(seen!.userAgent, 'Custom UA');
      expect(seen!.finishCookie, 'sid');
      expect(seen!.finishButton, '完成');
      expect(seen!.timeoutMs, 900000);
    });

    test('native opener 映射错误码 cancelled/timeout/unavailable', () async {
      final b = bridge(
        opener: (options) async {
          if (options.finishCookie == 'cancel') {
            throw const PluginException('cancelled', '用户取消');
          }
          if (options.finishCookie == 'timeout') {
            throw const PluginException('timeout', '超时');
          }
          if (options.finishCookie == 'native') {
            throw const PluginException('unavailable', '设备不支持');
          }
          return const PluginWebSessionResult(
            url: 'https://login.example.com',
            cookies: <String, String>{},
          );
        },
      );
      for (final pair in <(String, String)>[
        ('cancel', 'cancelled'),
        ('timeout', 'timeout'),
        ('native', 'unavailable'),
      ]) {
        await expectLater(
          call(b, <Object?>[
            <String, Object?>{
              'url': 'https://login.example.com',
              'finish': <String, Object?>{'cookie': pair.$1},
            },
          ]),
          _throwsPlugin(pair.$2),
        );
      }
      final noOpener = bridge();
      await expectLater(
        call(noOpener, <Object?>[
          <String, Object?>{'url': 'https://login.example.com'},
        ]),
        _throwsPlugin('unavailable'),
      );
    });

    test('PluginWebSessionOptions 序列化 captcha 模式与普通模式', () {
      final captcha = const PluginWebSessionOptions(
        url: 'https://ssl.ptlogin2.qq.com/verify?uin=1',
        title: '安全验证',
        captchaMode: true,
      ).toNativeMap();
      expect(captcha['mode'], 'captcha');
      expect((captcha['finish'] as Map).containsKey('button'), isFalse);

      final login = const PluginWebSessionOptions(
        url: 'https://login.example.com',
        title: '登录',
        finishButton: '完成',
      ).toNativeMap();
      expect(login['mode'], 'login');
      expect((login['finish'] as Map)['button'], '完成');
    });

    test('NativePluginWebSessionOpener 解析原生结果与错误映射', () async {
      final fake = _FakePlatformChannel();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            fake.channel,
            (call) async => fake.handler(call),
          );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(fake.channel, null);
      });
      final opener = NativePluginWebSessionOpener(channel: fake.channel);
      final result = await opener.open(
        const PluginWebSessionOptions(
          url: 'https://login.example.com',
          title: '登录',
        ),
      );
      expect(result.url, 'https://login.example.com/ok');
      expect(result.cookies, <String, String>{'sid': 'abc'});

      fake.handler = (call) =>
          throw PlatformException(code: 'cancelled', message: '已取消');
      await expectLater(
        opener.open(
          const PluginWebSessionOptions(
            url: 'https://login.example.com',
            title: '登录',
          ),
        ),
        _throwsPlugin('cancelled'),
      );
      fake.handler = (call) => throw PlatformException(code: 'timeout');
      await expectLater(
        opener.open(
          const PluginWebSessionOptions(
            url: 'https://login.example.com',
            title: '登录',
          ),
        ),
        _throwsPlugin('timeout'),
      );
      fake.handler = (call) => throw PlatformException(code: 'boom');
      await expectLater(
        opener.open(
          const PluginWebSessionOptions(
            url: 'https://login.example.com',
            title: '登录',
          ),
        ),
        _throwsPlugin('unavailable'),
      );
    });
  });
}

class _FakePlatformChannel {
  Future<Object?> Function(MethodCall call) handler = (call) async {
    if (call.method == 'open') {
      final args = call.arguments as Map;
      return <String, Object?>{
        'url': 'https://login.example.com/ok',
        'cookies': <String, Object?>{'sid': 'abc', 'bad': 1},
        'echo': args['url'],
      };
    }
    return null;
  };

  late final MethodChannel channel = MethodChannel('test/web_session');
}
