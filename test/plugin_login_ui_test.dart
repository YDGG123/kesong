import 'dart:convert';

import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kesong/app/theme/theme.dart';
import 'package:kesong/app/theme/tokens.dart';
import 'package:kesong/core/storage/key_value_store.dart';
import 'package:kesong/core/widgets/kesong_qr_code.dart';
import 'package:kesong/features/plugins/auth/plugin_account_manager.dart';
import 'package:kesong/features/plugins/auth/plugin_account_store.dart';
import 'package:kesong/features/plugins/auth/plugin_auth_models.dart';
import 'package:kesong/features/plugins/auth/plugin_web_session.dart';
import 'package:kesong/features/plugins/capabilities/plugin_secrets.dart';
import 'package:kesong/features/plugins/manager/plugin_manager.dart';
import 'package:kesong/features/plugins/manager/plugin_source_index.dart'
    show pluginClockProvider;
import 'package:kesong/features/plugins/manager/plugin_storage_fs.dart';
import 'package:kesong/features/plugins/models/plugin_error.dart';
import 'package:kesong/features/plugins/runtime/fake_plugin_runtime.dart';
import 'package:kesong/features/plugins/runtime/plugin_runtime.dart';
import 'package:kesong/features/plugins/ui/plugin_detail_page.dart';
import 'package:kesong/features/plugins/ui/plugin_login_sheet.dart';
import 'package:material_ui/material_ui.dart';

import 'support/plugin_test_support.dart' hide MemoryKeyValueStore;

const String _pluginId = 'auth-demo';
const String _sourceId = 'kugou-alt';
const int _nowMs = 1766200000000;

Map<String, dynamic> _authManifest({List<String>? requires}) {
  return sampleManifestMap(
    id: _pluginId,
    version: '1.0.0',
    permissions: const <String>['net', 'storage', 'secrets', 'ui.web'],
    secrets: const <String>['token'],
    hosts: const <String>['login.example.com', 'api.example.com'],
    sources: <Map<String, dynamic>>[
      <String, dynamic>{
        'id': _sourceId,
        'name': '酷狗账号',
        'shortName': '酷狗',
        'color': '#0EA5E9',
        'requires': requires ?? const <String>['auth@1'],
      },
    ],
  );
}

const Set<String> _allMethods = <String>{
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

PluginActivation _activation(Set<String> methods) {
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

Map<String, Object?> _session({
  String userId = '10086',
  String nickname = '哥哥',
  Object? credentials = const <String, Object?>{'token': 'secret-token'},
  int? expireAtMs,
  String? avatarUrl,
}) {
  return <String, Object?>{
    'userId': userId,
    'nickname': nickname,
    'vipType': 'vip1',
    'membershipLabel': '酷狗 VIP',
    'isMember': true,
    'avatarUrl': ?avatarUrl,
    'expireAtMs': ?expireAtMs,
    'credentials': ?credentials,
  };
}

class _FakeHost extends KesongPluginHost {
  _FakeHost() : super(channel: const MethodChannel('kesong.test/noop'));

  final List<String> openedUrls = <String>[];
  bool openUrlResult = true;

  @override
  Future<PickedPluginFile?> pickPluginFile() async => null;

  @override
  Future<bool> openUrl(String url) async {
    openedUrls.add(url);
    return openUrlResult;
  }
}

class _FakeWebSession implements PluginWebSessionOpener {
  _FakeWebSession(this.handler);

  Future<PluginWebSessionResult> Function(PluginWebSessionOptions options)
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
    Set<String> methods = _allMethods,
    required Future<Object?> Function(FakeRuntimeCall call) onInvoke,
    PluginWebSessionOpener? webSession,
    bool trackCalls = true,
    _FakeHost? host,
  }) {
    runtime = FakePluginRuntime(
      activation: _activation(methods),
      onInvoke: (call) {
        if (trackCalls) calls.add(call);
        return onInvoke(call);
      },
    );
    this.webSession =
        webSession ??
        _FakeWebSession(
          (_) async => const PluginWebSessionResult(
            url: 'https://login.example.com/done',
            cookies: <String, String>{'token': 'ok'},
          ),
        );
    this.host = host ?? _FakeHost();
    container = ProviderContainer(
      overrides: [
        keyValueStoreProvider.overrideWithValue(kv),
        pluginStorageFsProvider.overrideWithValue(fs),
        pluginHostProvider.overrideWithValue(this.host),
        pluginSecretsStoreProvider.overrideWithValue(secrets),
        pluginFileReaderProvider.overrideWithValue((path) async {
          return packTestPlugin(samplePluginFiles(manifest: _authManifest()));
        }),
        pluginDeviceInfoProvider.overrideWithValue(
          const PluginDeviceInfo(
            platform: 'android',
            osVersion: '15',
            language: 'zh-Hans',
            appVersion: '1.2.0',
          ),
        ),
        pluginRuntimeFactoryProvider.overrideWithValue(() => runtime),
        pluginWebSessionProvider.overrideWithValue(this.webSession),
        pluginClockProvider.overrideWithValue(() => _nowMs),
      ],
    );
  }

  final kv = MemoryKeyValueStore();
  final fs = MemoryPluginStorageFs();
  final secrets = MemoryPluginSecrets();
  final List<FakeRuntimeCall> calls = <FakeRuntimeCall>[];
  late final FakePluginRuntime runtime;
  late final PluginWebSessionOpener webSession;
  late final _FakeHost host;
  late final ProviderContainer container;

  PluginManagerNotifier get manager =>
      container.read(pluginManagerProvider.notifier);
  PluginAccountsNotifier get accounts =>
      container.read(pluginAccountManagerProvider.notifier);
  PluginAccountsState get accountState =>
      container.read(pluginAccountManagerProvider);

  Future<void> installAndEnable() async {
    await manager.bootstrap();
    final staged = await manager.stageFromBytes(
      packTestPlugin(samplePluginFiles(manifest: _authManifest())),
    );
    final record = await manager.installStaged(staged);
    await manager.enablePlugin(record.id);
  }

  void dispose() {
    container.dispose();
  }
}

ThemeData get _theme =>
    kesongThemeFor(KesongThemeStyle.cream, Brightness.light);

Future<void> _pumpTick(
  WidgetTester tester, [
  Duration d = Duration.zero,
]) async {
  await tester.pump(d);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 5));
}

Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey<String>('open-login')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 360));
  await _pumpTick(tester);
  await _pumpTick(tester);
}

Future<void> _waitFor(
  WidgetTester tester,
  Finder finder, {
  int tries = 40,
}) async {
  for (var i = 0; i < tries; i++) {
    await _pumpTick(tester, const Duration(milliseconds: 30));
    if (finder.evaluate().isNotEmpty) return;
  }
}

Future<void> _waitForGone(
  WidgetTester tester,
  Finder finder, {
  int tries = 30,
}) async {
  for (var i = 0; i < tries; i++) {
    await tester.pump(const Duration(milliseconds: 60));
    await tester.pump();
    if (finder.evaluate().isEmpty) return;
  }
}

class _LoginLauncher extends StatefulWidget {
  const _LoginLauncher({required this.sourceName});

  final String sourceName;

  @override
  State<_LoginLauncher> createState() => _LoginLauncherState();
}

class _LoginLauncherState extends State<_LoginLauncher> {
  String? _result;
  bool _returned = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextButton(
              key: const ValueKey<String>('open-login'),
              onPressed: () async {
                final record = await showPluginLoginSheet(
                  context,
                  pluginId: _pluginId,
                  sourceId: _sourceId,
                  sourceName: widget.sourceName,
                );
                if (!mounted) return;
                setState(() {
                  _returned = true;
                  _result = record == null
                      ? 'cancelled'
                      : '${record.userId}:${record.displayName}';
                });
              },
              child: const Text('登录'),
            ),
            Text(
              _returned ? 'result:$_result' : 'none',
              key: const ValueKey<String>('login-result'),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _wrap(ProviderContainer container, Widget home) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(theme: _theme, home: home),
  );
}

Map<String, Object?> _qrTicket({
  String qrId = 'qr-1',
  String message = '请使用酷狗 App 扫码',
  int expiresInMs = 180000,
  int pollIntervalMs = 3000,
}) {
  return <String, Object?>{
    'qrId': qrId,
    'qrText': 'kugou://login/$qrId',
    'message': message,
    'expiresInMs': expiresInMs,
    'pollIntervalMs': pollIntervalMs,
  };
}

Finder _qrCode() =>
    find.byKey(const ValueKey<String>('plugin-login-qr-rendered'));

String _qrData(WidgetTester tester) =>
    tester.widget<KesongQrCode>(_qrCode()).data;

Future<void> _waitForQrData(WidgetTester tester, String expected) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 20));
    final finder = _qrCode();
    if (finder.evaluate().isNotEmpty &&
        tester.widget<KesongQrCode>(finder).data == expected) {
      return;
    }
  }
  expect(_qrData(tester), expected);
}

void main() {
  group('PluginLoginSheet：二维码登录', () {
    testWidgets('扫码轮询 pending → scanned → confirmed：登录成功并保存凭证', (tester) async {
      var polls = 0;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          switch (call.method) {
            case 'getLoginMethods':
              return <Object?>[
                <String, Object?>{'id': 'qr', 'kind': 'qr', 'label': '扫码登录'},
                <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信登录'},
                <String, Object?>{'id': 'web', 'kind': 'web', 'label': '网页登录'},
              ];
            case 'createQrLogin':
              return _qrTicket();
            case 'pollQrLogin':
              polls++;
              if (polls == 1) {
                return <String, Object?>{
                  'status': 'pending',
                  'message': '等待扫码…',
                };
              }
              if (polls == 2) {
                return <String, Object?>{
                  'status': 'scanned',
                  'message': '已扫码，请在手机上确认',
                };
              }
              return <String, Object?>{
                'status': 'confirmed',
                'session': _session(expireAtMs: _nowMs + 3600000),
              };
            default:
              return null;
          }
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);

      await _openSheet(tester);
      await _waitFor(tester, _qrCode());
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsOneWidget,
      );
      // 三种方式 chip 均展示。
      expect(
        find.byKey(const ValueKey<String>('plugin-login-method-qr')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('plugin-login-method-sms')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('plugin-login-method-web')),
        findsOneWidget,
      );
      expect(_qrData(tester), 'kugou://login/qr-1');
      expect(find.text('kugou://login/qr-1'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-qr-copy')),
        findsOneWidget,
      );
      expect(find.text('请使用酷狗 App 扫码'), findsOneWidget);

      // 第 1 次轮询：pending，扫码方式说明仍然保留，不被状态文案顶掉。
      await _pumpTick(tester, const Duration(seconds: 3));
      await _pumpTick(tester);
      expect(find.text('等待扫码…'), findsOneWidget);
      expect(
        tester
            .widget<Text>(
              find.byKey(const ValueKey<String>('plugin-login-qr-instruction')),
            )
            .data,
        '请使用酷狗 App 扫码',
      );

      // 第 2 次轮询：scanned。
      await _pumpTick(tester, const Duration(seconds: 3));
      await _pumpTick(tester);
      expect(find.text('已扫码，请在手机上确认'), findsOneWidget);
      expect(find.text('请使用酷狗 App 扫码'), findsOneWidget);

      // 第 3 次轮询：confirmed → 自动保存并关闭弹层。
      await _pumpTick(tester, const Duration(seconds: 3));
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsNothing,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:10086:哥哥',
      );
      expect(h.accountState.accounts[_sourceId]?.displayName, '哥哥');
      expect(
        jsonDecode((await h.secrets.get('account.$_sourceId', 'credentials'))!),
        <String, Object?>{'token': 'secret-token'},
      );
      expect(
        h.kv.values[PluginAccountStore.key],
        isNot(contains('secret-token')),
      );
      // 成功路径不调用 cancelLogin。
      expect(h.calls.where((c) => c.method == 'cancelLogin'), isEmpty);
    });

    testWidgets('多个扫码方式：所选 methodId 传给 create/poll，切换后按新方式重新获取', (
      tester,
    ) async {
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          switch (call.method) {
            case 'getLoginMethods':
              return <Object?>[
                <String, Object?>{
                  'id': 'wechat',
                  'kind': 'qr',
                  'label': '微信扫码',
                },
                <String, Object?>{
                  'id': 'qq',
                  'kind': 'qr',
                  'label': '手机 QQ 扫码',
                },
              ];
            case 'createQrLogin':
              final method = call.args.isEmpty ? 'legacy' : call.args.first;
              return _qrTicket(
                qrId: 'qr-$method',
                message: '请用 $method 扫码',
                pollIntervalMs: 1000,
              );
            case 'pollQrLogin':
              return <String, Object?>{'status': 'pending'};
            default:
              return null;
          }
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: 'QQ 音乐')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());
      expect(_qrData(tester), 'kugou://login/qr-wechat');
      expect(
        h.calls.where((c) => c.method == 'createQrLogin').single.args,
        <Object?>['wechat'],
      );

      await _pumpTick(tester, const Duration(seconds: 1));
      await _pumpTick(tester);
      expect(
        h.calls.where((c) => c.method == 'pollQrLogin').last.args,
        <Object?>['qr-wechat', 'wechat'],
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-method-qq')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _waitForQrData(tester, 'kugou://login/qr-qq');
      expect(
        h.calls.where((c) => c.method == 'cancelLogin').single.args,
        isEmpty,
      );
      expect(
        h.calls.where((c) => c.method == 'createQrLogin').last.args,
        <Object?>['qq'],
      );

      await _pumpTick(tester, const Duration(seconds: 1));
      await _pumpTick(tester);
      expect(
        h.calls.where((c) => c.method == 'pollQrLogin').last.args,
        <Object?>['qr-qq', 'qq'],
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-cancel')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
    });

    testWidgets('轮询连续失败 15 次才停止并提示；14 次时仍在重试', (tester) async {
      var polls = 0;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'kugou_qr', 'kind': 'qr'},
            ];
          }
          if (call.method == 'createQrLogin') {
            return _qrTicket(expiresInMs: 600000, pollIntervalMs: 1000);
          }
          if (call.method == 'pollQrLogin') {
            polls++;
            throw const PluginException('network', '网络开小差了');
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());

      // 轮询间隔被夹到最小 1000ms。
      for (var i = 1; i <= 14; i++) {
        await _pumpTick(tester, const Duration(seconds: 1));
        await _pumpTick(tester);
        expect(polls, i);
        if (i == 1) {
          expect(find.text('网络波动，正在重试（1/15）'), findsOneWidget);
        }
      }
      expect(find.text('网络波动，正在重试（14/15）'), findsOneWidget);
      expect(_qrCode(), findsOneWidget);

      await _pumpTick(tester, const Duration(seconds: 1));
      await _pumpTick(tester);
      expect(polls, 15);
      expect(find.text('二维码状态刷新失败：网络开小差了'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-qr-refresh')),
        findsOneWidget,
      );

      // 关闭弹层，取消定时器并通知插件取消。
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-close')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsNothing,
      );
    });

    testWidgets('本地过期计时器到点自动刷新二维码', (tester) async {
      var created = 0;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'qr', 'kind': 'qr'},
            ];
          }
          if (call.method == 'createQrLogin') {
            created++;
            return _qrTicket(
              qrId: 'qr-$created',
              expiresInMs: 5000,
              pollIntervalMs: 10000,
            );
          }
          if (call.method == 'pollQrLogin') {
            return <String, Object?>{'status': 'pending'};
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());
      expect(created, 1);
      expect(_qrData(tester), 'kugou://login/qr-1');

      await _pumpTick(tester, const Duration(seconds: 5));
      await _pumpTick(tester);
      await _waitForQrData(tester, 'kugou://login/qr-2');
      expect(created, 2);
      expect(_qrData(tester), 'kugou://login/qr-2');

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-cancel')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:cancelled',
      );
      expect(h.calls.where((c) => c.method == 'cancelLogin'), hasLength(1));
    });

    testWidgets('poll 返回 expired 立即刷新；cancelled 显示文案并给重试入口', (tester) async {
      var created = 0;
      var pollCount = 0;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'qr', 'kind': 'qr'},
            ];
          }
          if (call.method == 'createQrLogin') {
            created++;
            return _qrTicket(
              qrId: 'qr-$created',
              expiresInMs: 600000,
              pollIntervalMs: 1000,
            );
          }
          if (call.method == 'pollQrLogin') {
            pollCount++;
            if (pollCount == 1) return <String, Object?>{'status': 'expired'};
            return <String, Object?>{
              'status': 'cancelled',
              'message': '手机端已取消登录',
            };
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());
      expect(created, 1);

      await _pumpTick(tester, const Duration(seconds: 1));
      await _pumpTick(tester);
      await _waitForQrData(tester, 'kugou://login/qr-2');
      expect(created, 2);
      expect(_qrData(tester), 'kugou://login/qr-2');

      await _pumpTick(tester, const Duration(seconds: 1));
      await _pumpTick(tester);
      expect(find.text('手机端已取消登录'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-qr-refresh')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-close')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
    });
  });

  group('PluginLoginSheet：短信与网页', () {
    testWidgets('短信：空校验、倒计时、插件报错后可重试并成功登录', (tester) async {
      var smsAttempts = 0;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信登录'},
            ];
          }
          if (call.method == 'sendSmsCode') {
            expect(call.args, <Object?>['13800138000']);
            return <String, Object?>{'retryAfterMs': 30000};
          }
          if (call.method == 'smsLogin') {
            smsAttempts++;
            if (call.args.last == '000000') {
              throw const PluginException('invalid-argument', '验证码不正确');
            }
            return _session(userId: '20001', nickname: '短信用户');
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-phone')),
      );
      // 方式只有一个时不显示 chip。
      expect(
        find.byKey(const ValueKey<String>('plugin-login-method-sms')),
        findsNothing,
      );

      // 空手机号点获取。
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      expect(find.text('请输入手机号'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        '138 0013 8000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('30s 后重发'), findsOneWidget);
      // 倒计时中不可再点。
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      expect(h.calls.where((c) => c.method == 'sendSmsCode'), hasLength(1));
      await _pumpTick(tester, const Duration(seconds: 1));
      expect(find.text('29s 后重发'), findsOneWidget);
      // 快进到倒计时结束。
      await _pumpTick(tester, const Duration(seconds: 29));
      await _pumpTick(tester);
      expect(find.text('获取验证码'), findsOneWidget);

      // 空验证码。
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      expect(find.text('请输入短信验证码'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-code')),
        '000000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('验证码不正确'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsOneWidget,
      );

      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-code')),
        '123456',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      expect(smsAttempts, 2);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:20001:短信用户',
      );
      expect(h.accountState.accounts[_sourceId]?.nickname, '短信用户');
    });

    testWidgets('短信：绑定多个账号时展示账号选择，点选后带 userid 重试登录', (tester) async {
      var smsAttempts = 0;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信登录'},
            ];
          }
          if (call.method == 'sendSmsCode') {
            return <String, Object?>{'retryAfterMs': 30000};
          }
          if (call.method == 'smsLogin') {
            smsAttempts++;
            if (call.args.length == 2) {
              return <String, Object?>{
                'selectionRequired': true,
                'accounts': <Object?>[
                  <String, Object?>{
                    'userId': '1001',
                    'nickname': '小可',
                    'level': 8,
                  },
                  <String, Object?>{'userId': '1002', 'nickname': '小颂'},
                ],
              };
            }
            expect(call.args[2], '1002');
            return _session(userId: '1002', nickname: '小颂');
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-phone')),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        '13800138000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-code')),
        '123456',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('这个手机号绑定了多个酷狗账号，请选择要登录的一个'), findsOneWidget);
      expect(find.text('小可'), findsOneWidget);
      expect(find.text('Lv 8 · UID：1001'), findsOneWidget);
      expect(find.text('小颂'), findsOneWidget);
      // 返回重新输入可退出账号选择。
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-back')),
      );
      await _pumpTick(tester);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-account-1002')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      expect(smsAttempts, 3);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:1002:小颂',
      );
    });

    testWidgets('短信：触发安全验证时在应用内弹出隔离页面，取消/失败/完成后可重试', (tester) async {
      var sendAttempts = 0;
      var captchaAttempts = 0;
      final host = _FakeHost();
      final webSession = _FakeWebSession((options) async {
        captchaAttempts++;
        if (captchaAttempts == 1) {
          throw const PluginException(PluginErrorCodes.unavailable, '无法打开登录网页');
        }
        if (captchaAttempts == 2) {
          throw const PluginException(PluginErrorCodes.cancelled, '已取消网页登录');
        }
        if (captchaAttempts == 3) {
          throw const PluginException(PluginErrorCodes.timeout, '网页登录超时');
        }
        return const PluginWebSessionResult(
          url: 'https://ssl.ptlogin2.qq.com/verify?uin=1&ticket=abc',
          cookies: <String, String>{},
        );
      });
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        host: host,
        webSession: webSession,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信登录'},
            ];
          }
          if (call.method == 'sendSmsCode') {
            sendAttempts++;
            if (sendAttempts == 1) {
              return <String, Object?>{
                'captchaUrl':
                    'https://ssl.ptlogin2.qq.com/verify?uin=1&ticket=abc',
              };
            }
            return <String, Object?>{'retryAfterMs': 30000};
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: 'QQ 音乐账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-phone')),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        '13800138000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);

      // 首次需要安全验证时自动弹出应用内验证弹层（不拉系统浏览器），本次模拟打不开。
      expect(webSession.requests, hasLength(1));
      expect(
        webSession.requests.last.url,
        'https://ssl.ptlogin2.qq.com/verify?uin=1&ticket=abc',
      );
      expect(webSession.requests.last.title, '安全验证');
      expect(webSession.requests.last.captchaMode, isTrue);
      expect(webSession.requests.last.userAgent, contains('Mobile Safari'));
      expect(webSession.requests.last.finishButton, isNull);
      expect(webSession.requests.last.timeoutMs, 300000);
      expect(webSession.requests.last.finishCookie, isNull);
      expect(webSession.requests.last.finishUrlPrefix, isNull);
      expect(host.openedUrls, isEmpty);
      expect(find.textContaining('无法打开安全验证页面'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-captcha-card')),
        findsOneWidget,
      );
      expect(find.textContaining('需要先完成QQ 音乐账号的安全验证'), findsOneWidget);
      expect(find.text('获取验证码'), findsOneWidget);
      expect(find.text('30s 后重发'), findsNothing);
      expect(sendAttempts, 1);

      // 用户主动关闭验证弹层：不算错误，提示可重新打开，也不自动重发。
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('plugin-login-captcha-open')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-captcha-open')),
      );
      await _pumpTick(tester);
      expect(webSession.requests, hasLength(2));
      expect(find.textContaining('已取消安全验证'), findsOneWidget);
      expect(find.text('重新打开安全验证'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-error')),
        findsNothing,
      );
      expect(sendAttempts, 1);
      expect(host.openedUrls, isEmpty);

      // 验证弹层超时：提示超时并允许重新打开。
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('plugin-login-captcha-open')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-captcha-open')),
      );
      await _pumpTick(tester);
      expect(webSession.requests, hasLength(3));
      expect(find.textContaining('安全验证超时'), findsOneWidget);
      expect(find.text('重新打开安全验证'), findsOneWidget);
      expect(sendAttempts, 1);

      // 验证完成自动关闭：无需用户手动点「已验证」，直接自动重发一次验证码并进入倒计时。
      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('plugin-login-captcha-open')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-captcha-open')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(webSession.requests, hasLength(4));
      expect(sendAttempts, 2);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-captcha-card')),
        findsNothing,
      );
      expect(find.text('30s 后重发'), findsOneWidget);
      expect(host.openedUrls, isEmpty);
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-cancel')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
    });

    testWidgets('短信：安全验证自动弹出，通过后自动关闭并自动重发验证码', (tester) async {
      var sendAttempts = 0;
      final host = _FakeHost();
      final webSession = _FakeWebSession((options) async {
        return const PluginWebSessionResult(
          url: 'https://ssl.ptlogin2.qq.com/verify?uin=1&ticket=abc',
          cookies: <String, String>{},
        );
      });
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        host: host,
        webSession: webSession,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信登录'},
            ];
          }
          if (call.method == 'sendSmsCode') {
            sendAttempts++;
            if (sendAttempts == 1) {
              return <String, Object?>{
                'captchaUrl':
                    'https://ssl.ptlogin2.qq.com/verify?uin=1&ticket=abc',
              };
            }
            return <String, Object?>{'retryAfterMs': 30000};
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: 'QQ 音乐账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-phone')),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        '13800138000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(webSession.requests, hasLength(1));
      expect(webSession.requests.single.captchaMode, isTrue);
      expect(webSession.requests.single.finishButton, isNull);
      expect(sendAttempts, 2);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-captcha-card')),
        findsNothing,
      );
      expect(find.text('30s 后重发'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-cancel')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
    });

    testWidgets('短信：最终登录要求安全验证时弹官方页，通过后自动重试登录', (tester) async {
      var sendAttempts = 0;
      var smsAttempts = 0;
      final host = _FakeHost();
      final webSession = _FakeWebSession((options) async {
        return const PluginWebSessionResult(
          url: 'https://music.163.com/security?scope=login&token=xyz',
          cookies: <String, String>{},
        );
      });
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        host: host,
        webSession: webSession,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信登录'},
            ];
          }
          if (call.method == 'sendSmsCode') {
            sendAttempts++;
            return <String, Object?>{'retryAfterMs': 30000};
          }
          if (call.method == 'smsLogin') {
            smsAttempts++;
            if (smsAttempts == 1) {
              return <String, Object?>{
                'captchaUrl':
                    'https://music.163.com/security?scope=login&token=xyz',
              };
            }
            return _session(userId: '30001', nickname: '风控用户');
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '网易云音乐')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-phone')),
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        '13800138000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-code')),
        '123456',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);

      expect(webSession.requests, hasLength(1));
      expect(
        webSession.requests.single.url,
        'https://music.163.com/security?scope=login&token=xyz',
      );
      expect(webSession.requests.single.title, '安全验证');
      expect(webSession.requests.single.captchaMode, isTrue);
      expect(host.openedUrls, isEmpty);
      expect(sendAttempts, 1, reason: '登录阶段的安全验证不应重发短信');
      expect(smsAttempts, 2, reason: '安全验证通过后应自动重试一次登录');
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:30001:风控用户',
      );
    });

    testWidgets('短信：风控 8821 时先提示，用户点按钮后才打开官方网页兜底', (tester) async {
      final webSession = _FakeWebSession((options) async {
        return const PluginWebSessionResult(
          url: 'https://music.163.com/',
          cookies: <String, String>{'MUSIC_U': 'mu-web'},
        );
      });
      final host = _FakeHost();
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        host: host,
        webSession: webSession,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '手机号验证码'},
            ];
          }
          if (call.method == 'sendSmsCode') {
            return <String, Object?>{'retryAfterMs': 30000};
          }
          if (call.method == 'smsLogin') {
            return <String, Object?>{
              'webLoginRequired': true,
              'message': '网易云要求行为验证，请在官方网页完成登录。',
            };
          }
          if (call.method == 'webLogin') {
            final result = await h.runtime.callHost(
              'ui.openWebSession',
              <Object?>[
                <String, Object?>{
                  'url': 'https://music.163.com/login',
                  'title': '登录网易云音乐',
                  'finish': <String, Object?>{'cookie': 'MUSIC_U'},
                },
              ],
            ) as Map;
            final cookies = result['cookies']! as Map;
            return _session(
              userId: '40001',
              nickname: '网页兜底',
              credentials: <String, Object?>{'MUSIC_U': cookies['MUSIC_U']},
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '网易云音乐')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-phone')),
      );
      expect(find.text('网页登录'), findsNothing, reason: '网页登录不能作为独立 tab 出现');
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        '13800138000',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-send-code')),
      );
      await _pumpTick(tester);
      await tester.enterText(
        find.byKey(const ValueKey<String>('plugin-login-code')),
        '123456',
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-sms-submit')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('网易云要求行为验证，请在官方网页完成登录。'), findsOneWidget);
      expect(webSession.requests, isEmpty, reason: '命中风控后只提示，不能自动打开网页登录');
      expect(
        find.byKey(const ValueKey<String>('plugin-login-web-fallback')),
        findsOneWidget,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-fallback')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(webSession.requests, hasLength(1));
      expect(webSession.requests.single.url, 'https://music.163.com/login');
      expect(webSession.requests.single.title, '登录网易云音乐');
      expect(webSession.requests.single.finishCookie, 'MUSIC_U');
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:40001:网页兜底',
      );
    });

    testWidgets('网易云手机号登录：不再展示原生短信表单，点击后打开移动版官方登录页', (tester) async {
      final webSession = _FakeWebSession((options) async {
        return const PluginWebSessionResult(
          url: 'https://music.163.com/m/login',
          cookies: <String, String>{'MUSIC_U': 'mu-mobile'},
        );
      });
      final host = _FakeHost();
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        host: host,
        webSession: webSession,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'qr', 'kind': 'qr', 'label': '扫码登录'},
              <String, Object?>{'id': 'web', 'kind': 'web', 'label': '手机号登录'},
            ];
          }
          if (call.method == 'createQrLogin') return _qrTicket();
          if (call.method == 'pollQrLogin') {
            return <String, Object?>{'status': 'pending'};
          }
          if (call.method == 'webLogin') {
            final result = await h.runtime.callHost(
              'ui.openWebSession',
              <Object?>[
                <String, Object?>{
                  'url': 'https://music.163.com/m/login',
                  'title': '登录网易云音乐',
                  'userAgent':
                      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
                      'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
                      'Mobile/15E148 Safari/604.1',
                  'finish': <String, Object?>{'cookie': 'MUSIC_U'},
                },
              ],
            ) as Map;
            final cookies = result['cookies']! as Map;
            return _session(
              userId: '40002',
              nickname: '手机号网页用户',
              credentials: <String, Object?>{'MUSIC_U': cookies['MUSIC_U']},
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '网易云音乐')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-method-web')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);

      expect(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        findsNothing,
        reason: '直接短信验证码会被网易云风控，不再提供原生输入框',
      );
      expect(find.text('手机号登录'), findsOneWidget);
      expect(webSession.requests, isEmpty, reason: '必须由用户点击后才打开官方登录页');

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(webSession.requests, hasLength(1));
      expect(webSession.requests.single.url, 'https://music.163.com/m/login');
      expect(webSession.requests.single.title, '登录网易云音乐');
      expect(webSession.requests.single.userAgent, contains('iPhone'));
      expect(webSession.requests.single.userAgent, contains('Mobile'));
      expect(webSession.requests.single.finishCookie, 'MUSIC_U');
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:40002:手机号网页用户',
      );
    });

    testWidgets('切换登录方式：停掉二维码轮询并触发一次取消钩子', (tester) async {
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'qr', 'kind': 'qr', 'label': '扫码'},
              <String, Object?>{'id': 'sms', 'kind': 'sms', 'label': '短信'},
            ];
          }
          if (call.method == 'createQrLogin') return _qrTicket();
          if (call.method == 'pollQrLogin') {
            return <String, Object?>{'status': 'pending'};
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-method-sms')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-phone')),
        findsOneWidget,
      );
      expect(h.calls.where((c) => c.method == 'cancelLogin'), hasLength(1));
      // 原二维码轮询定时器已被取消：快进不再触发 poll。
      final pollsBefore = h.calls
          .where((c) => c.method == 'pollQrLogin')
          .length;
      await _pumpTick(tester, const Duration(seconds: 10));
      expect(
        h.calls.where((c) => c.method == 'pollQrLogin').length,
        pollsBefore,
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-cancel')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
      expect(h.calls.where((c) => c.method == 'cancelLogin'), hasLength(2));
    });

    testWidgets('网页登录：走 openWebSession 门禁，失败可重试，成功后关闭并保存', (tester) async {
      final opener = _FakeWebSession((options) async {
        return const PluginWebSessionResult(
          url: 'https://login.example.com/done?token=abc',
          cookies: <String, String>{'token': 'abc'},
        );
      });
      var failFirst = true;
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        webSession: opener,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'web', 'kind': 'web', 'label': '网页登录'},
            ];
          }
          if (call.method == 'webLogin') {
            if (failFirst) {
              failFirst = false;
              // 模拟插件未完成先抛错：先验证错误展示。
              throw const PluginException('network', '登录页打不开');
            }
            final result = await h.runtime.callHost(
              'ui.openWebSession',
              <Object?>[
                <String, Object?>{
                  'url': 'https://login.example.com/auth',
                  'title': '酷狗登录',
                  'finish': <String, Object?>{
                    'cookie': 'token',
                    'urlPrefix': 'https://login.example.com/done',
                    'button': '完成',
                  },
                },
              ],
            ) as Map;
            final cookies = result['cookies']! as Map;
            return _session(
              userId: '30001',
              nickname: '网页用户',
              credentials: <String, Object?>{'cookie': cookies['token']},
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('登录页打不开'), findsOneWidget);
      expect(h.manager.isLoginFlowActive(_pluginId), isFalse);

      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsNothing,
      );
      expect(opener.requests, hasLength(1));
      expect(opener.requests.single.url, 'https://login.example.com/auth');
      expect(opener.requests.single.title, '酷狗登录');
      expect(opener.requests.single.finishCookie, 'token');
      expect(opener.requests.single.finishButton, '完成');
      expect(h.manager.isLoginFlowActive(_pluginId), isFalse);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:30001:网页用户',
      );
      expect(
        jsonDecode((await h.secrets.get('account.$_sourceId', 'credentials'))!),
        <String, Object?>{'cookie': 'abc'},
      );
    });

    testWidgets('网页登录取消：显示可读文案，重试可成功', (tester) async {
      final opener = _FakeWebSession((options) async {
        throw const PluginException('cancelled', '已取消网页登录');
      });
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        webSession: opener,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'web', 'kind': 'web'},
            ];
          }
          if (call.method == 'webLogin') {
            final result = await h.runtime.callHost(
              'ui.openWebSession',
              <Object?>[
                <String, Object?>{'url': 'https://login.example.com/auth'},
              ],
            ) as Map;
            final cookies = result['cookies']! as Map;
            return _session(
              userId: '30002',
              nickname: '重试用户',
              credentials: <String, Object?>{'token': cookies['token']},
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('已取消网页登录'), findsOneWidget);

      opener.handler = (_) async => const PluginWebSessionResult(
        url: 'https://login.example.com/done',
        cookies: <String, String>{'token': 'new'},
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:30002:重试用户',
      );
      expect(opener.requests, hasLength(2));
    });
  });

  group('PluginLoginSheet：取消、关闭与错误态', () {
    testWidgets('系统返回键关闭弹层会触发取消钩子并清理定时器', (tester) async {
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'qr', 'kind': 'qr'},
            ];
          }
          if (call.method == 'createQrLogin') return _qrTicket();
          if (call.method == 'pollQrLogin') {
            return <String, Object?>{'status': 'pending'};
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(tester, _qrCode());
      await tester.binding.handlePopRoute();
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsNothing,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey<String>('login-result')))
            .data,
        'result:cancelled',
      );
      expect(h.calls.where((c) => c.method == 'cancelLogin'), hasLength(1));
    });

    testWidgets('读取登录方式失败后重试成功；空列表回退推断已实现方法', (tester) async {
      var failFirst = true;
      var methods = <Object?>[
        <String, Object?>{'id': 'web', 'kind': 'web', 'label': '网页登录'},
      ];
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            if (failFirst) {
              failFirst = false;
              throw const PluginException('script', '插件脚本抛异常了');
            }
            return methods;
          }
          if (call.method == 'createQrLogin') return _qrTicket();
          if (call.method == 'pollQrLogin') {
            return <String, Object?>{'status': 'pending'};
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await tester.pumpWidget(
        _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
      );
      await _pumpTick(tester);
      await _openSheet(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-retry')),
      );
      expect(find.text('插件脚本抛异常了'), findsOneWidget);

      // 重试后返回空列表 → 回退按已实现方法推断（该插件声明了全部方法，首个推断为二维码）。
      methods = <Object?>[];
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-retry')),
      );
      await _waitFor(tester, _qrCode());
      expect(_qrCode(), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-close')),
      );
      await _waitForGone(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
      );
    });
  });

  testWidgets('插件未实现任何登录方法时提示没有可用登录方式', (tester) async {
    final h = _Harness(
      methods: const <String>{'cancelLogin'},
      onInvoke: (call) async => null,
    );
    addTearDown(h.dispose);
    await h.installAndEnable();
    await tester.pumpWidget(
      _wrap(h.container, const _LoginLauncher(sourceName: '酷狗账号')),
    );
    await _pumpTick(tester);
    await _openSheet(tester);
    await _waitFor(tester, find.text('该插件没有可用的登录方式'));
    expect(find.text('该插件没有可用的登录方式'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('plugin-login-retry')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey<String>('plugin-login-close')));
    await _waitForGone(
      tester,
      find.byKey(const ValueKey<String>('plugin-login-sheet')),
    );
  });

  group('PluginDetailPage：账号区', () {
    Future<void> pumpDetail(WidgetTester tester, _Harness h) async {
      await tester.pumpWidget(
        _wrap(h.container, const PluginDetailPage(pluginId: _pluginId)),
      );
      await _waitFor(tester, find.text('账号与登录'));
      await _waitForGone(tester, find.text('正在读取账号状态…'));
      await _pumpTick(tester);
    }

    testWidgets('未登录时显示入口；登录成功后账号区更新并提示', (tester) async {
      final opener = _FakeWebSession(
        (_) async => const PluginWebSessionResult(
          url: 'https://login.example.com/done',
          cookies: <String, String>{'token': 'ok'},
        ),
      );
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        webSession: opener,
        onInvoke: (call) async {
          if (call.method == 'getLoginMethods') {
            return <Object?>[
              <String, Object?>{'id': 'web', 'kind': 'web', 'label': '网页登录'},
            ];
          }
          if (call.method == 'webLogin') {
            final result = await h.runtime.callHost(
              'ui.openWebSession',
              <Object?>[
                <String, Object?>{'url': 'https://login.example.com/auth'},
              ],
            ) as Map;
            final cookies = result['cookies']! as Map;
            return _session(
              userId: '30001',
              nickname: '网页用户',
              credentials: <String, Object?>{'token': cookies['token']},
              expireAtMs: _nowMs + 3600000,
            );
          }
          return null;
        },
      );
      addTearDown(h.dispose);
      await h.installAndEnable();
      await pumpDetail(tester, h);
      expect(find.text('尚未登录。登录后可使用「酷狗账号」提供的账号能力。'), findsOneWidget);
      final loginButton = find.byKey(
        const ValueKey<String>('plugin-account-login-$_sourceId'),
      );
      await tester.ensureVisible(loginButton);
      await tester.pump();

      await tester.tap(loginButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      await _waitFor(
        tester,
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-login-web-start')),
      );
      await _pumpTick(tester);
      await _pumpTick(tester);
      await tester.pump(const Duration(milliseconds: 360));
      await _pumpTick(tester);
      await _waitFor(tester, find.text('网页用户'));
      expect(find.text('网页用户'), findsOneWidget);
      expect(find.text('已登录'), findsOneWidget);
      expect(find.textContaining('有效期至'), findsOneWidget);
      expect(find.text('已登录「网页用户」'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-account-refresh-$_sourceId')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('plugin-account-logout-$_sourceId')),
        findsOneWidget,
      );
    });

    testWidgets('过期账号显示提示；续期成功后更新，续期失效返回登录入口', (tester) async {
      var refreshResult = 'refreshed';
      late final _Harness h;
      h = _Harness(
        methods: _allMethods,
        onInvoke: (call) async {
          if (call.method == 'refreshSession') {
            if (refreshResult == 'error') {
              throw const PluginException('network', '网络开小差了');
            }
            if (refreshResult == 'invalid') return null;
            expect(call.args.single, <String, Object?>{'token': 'old'});
            return _session(
              userId: '10086',
              nickname: '续期后的哥哥',
              credentials: null,
              expireAtMs: _nowMs + 7200000,
            );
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
          nickname: '哥哥',
          vipType: 'vip1',
          membershipLabel: '酷狗 VIP',
          isMember: true,
          expireAtMs: _nowMs - 1000,
          credentials: <String, Object?>{'token': 'old'},
        ),
      );
      await h.installAndEnable();
      await pumpDetail(tester, h);

      expect(find.text('已过期'), findsOneWidget);
      expect(find.textContaining('登录已过期'), findsOneWidget);
      final refreshButton = find.byKey(
        const ValueKey<String>('plugin-account-refresh-$_sourceId'),
      );
      await tester.ensureVisible(refreshButton);
      await tester.pump();

      // 续期报错：保留账号，显示错误。
      refreshResult = 'error';
      await tester.tap(refreshButton);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('续期失败：网络开小差了'), findsOneWidget);
      expect(find.text('网络开小差了'), findsOneWidget);
      expect(find.text('已过期'), findsOneWidget);

      // 续期成功：昵称与有效期更新。
      refreshResult = 'refreshed';
      await tester.tap(refreshButton);
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('续期后的哥哥'), findsOneWidget);
      expect(find.text('已登录'), findsOneWidget);
      expect(find.textContaining('有效期至'), findsOneWidget);
      expect(find.text('登录状态已更新'), findsOneWidget);
      expect(
        await h.secrets.get('account.$_sourceId', 'credentials'),
        jsonEncode(<String, Object?>{'token': 'old'}),
      );

      // 续期返回 null：账号失效，回到登录入口。
      refreshResult = 'invalid';
      await tester.tap(refreshButton);
      await _pumpTick(tester);
      await _pumpTick(tester);
      await _pumpTick(tester);
      expect(find.text('登录已失效，请重新登录'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-account-login-$_sourceId')),
        findsOneWidget,
      );
      expect(await h.secrets.get('account.$_sourceId', 'credentials'), isNull);
    });

    testWidgets('退出登录：先确认，取消不退出，确认后清本地并回到未登录', (tester) async {
      late final _Harness h;
      h = _Harness(methods: _allMethods, onInvoke: (call) async => null);
      addTearDown(h.dispose);
      await h.accounts.bootstrap();
      await h.accounts.saveSession(
        _sourceId,
        const PluginAuthSession(
          userId: '10086',
          nickname: '哥哥',
          expireAtMs: _nowMs + 3600000,
          credentials: <String, Object?>{'token': 'bye'},
        ),
      );
      await h.installAndEnable();
      await pumpDetail(tester, h);
      final logoutButton = find.byKey(
        const ValueKey<String>('plugin-account-logout-$_sourceId'),
      );
      await tester.ensureVisible(logoutButton);
      await tester.pump();

      await tester.tap(logoutButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('退出登录？'), findsOneWidget);
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-logout-cancel')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(find.text('哥哥'), findsOneWidget);
      expect(h.calls.where((c) => c.method == 'logout'), isEmpty);

      await tester.tap(logoutButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.tap(
        find.byKey(const ValueKey<String>('plugin-logout-confirm')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await _pumpTick(tester);
      expect(find.text('已退出登录'), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('plugin-account-login-$_sourceId')),
        findsOneWidget,
      );
      expect(
        h.calls.where((c) => c.method == 'logout').single.args.single,
        <String, Object?>{'token': 'bye'},
      );
      expect(await h.secrets.get('account.$_sourceId', 'credentials'), isNull);
      expect(await h.kv.getString(PluginAccountStore.key), isNull);
    });

    testWidgets('插件未运行时禁用登录入口并给出说明', (tester) async {
      late final _Harness h;
      h = _Harness(methods: _allMethods, onInvoke: (call) async => null);
      addTearDown(h.dispose);
      await h.installAndEnable();
      await h.manager.disablePlugin(_pluginId);
      await pumpDetail(tester, h);
      final loginButton = find.byKey(
        const ValueKey<String>('plugin-account-login-$_sourceId'),
      );
      await tester.ensureVisible(loginButton);
      await tester.pump();
      expect(find.text('插件未运行，启用后才能登录。'), findsOneWidget);
      await tester.tap(loginButton);
      await tester.pump(const Duration(milliseconds: 360));
      expect(
        find.byKey(const ValueKey<String>('plugin-login-sheet')),
        findsNothing,
      );
    });
  });
}
