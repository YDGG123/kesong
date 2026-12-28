import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/kesong_buttons.dart';
import '../../../core/widgets/kesong_image_cache.dart';
import '../../../core/widgets/kesong_image_headers.dart';
import '../../../core/widgets/kesong_network_image.dart';
import '../../../core/widgets/kesong_pill_chip.dart';
import '../../../core/widgets/kesong_pressable.dart';
import '../../../core/widgets/kesong_qr_code.dart';
import '../../../core/widgets/kesong_skeleton.dart';
import '../auth/plugin_account_manager.dart';
import '../auth/plugin_account_store.dart';
import '../auth/plugin_auth_models.dart';
import '../auth/plugin_web_session.dart';
import '../models/plugin_error.dart';
import 'plugin_widgets.dart';
import '../../player/widgets/player_sheets.dart';

/// 安全验证页按手机浏览器 UA 打开：WKWebView / Android WebView 的默认 UA
/// 容易被网易云等风控页判成内置浏览器而直接返回 403。
String get _captchaUserAgent {
  if (Platform.isIOS) {
    return 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) '
        'AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 '
        'Mobile/15E148 Safari/604.1';
  }
  return 'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
}

/// 弹出通用登录弹层（`auth@1`）；登录成功返回新账号资料，取消/关闭返回 null。
Future<PluginAccountRecord?> showPluginLoginSheet(
  BuildContext context, {
  required String pluginId,
  required String sourceId,
  required String sourceName,
}) {
  return showKesongSheet<PluginAccountRecord>(
    context: context,
    barrierDismissible: false,
    useRootNavigator: false,
    builder: (_) => PluginLoginSheet(
      pluginId: pluginId,
      sourceId: sourceId,
      sourceName: sourceName,
    ),
  );
}

/// 通用登录弹层（§12 / P3-3）：
/// 方式切换（扫码 / 短信 / 网页）、二维码轮询（15 次容错、过期自动刷新）、
/// 短信倒计时、网页登录流程门禁与取消钩子。
class PluginLoginSheet extends ConsumerStatefulWidget {
  const PluginLoginSheet({
    super.key,
    required this.pluginId,
    required this.sourceId,
    required this.sourceName,
  });

  final String pluginId;
  final String sourceId;
  final String sourceName;

  @override
  ConsumerState<PluginLoginSheet> createState() => _PluginLoginSheetState();
}

class _PluginLoginSheetState extends ConsumerState<PluginLoginSheet> {
  static const int _maxQrConsecutiveErrors = 15;

  late final PluginAccountsNotifier _accounts = ref.read(
    pluginAccountManagerProvider.notifier,
  );

  bool _loadingMethods = true;
  String? _methodsError;
  List<PluginLoginMethod> _methods = const <PluginLoginMethod>[];
  String? _selectedId;
  String? _error;

  bool _succeeded = false;
  bool _closing = false;
  bool _cancelNotified = false;

  // 二维码
  PluginQrLoginTicket? _qrTicket;
  bool _qrLoading = false;
  String? _qrStatus;
  int _qrConsecutiveErrors = 0;
  bool _qrPolling = false;
  int _qrGeneration = 0;
  Timer? _qrPollTimer;
  Timer? _qrExpireTimer;

  // 短信
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  bool _smsSending = false;
  bool _smsLoggingIn = false;
  int _smsCooldownSeconds = 0;
  Timer? _smsTimer;
  String? _smsCaptchaUrl;
  bool _smsCaptchaOpened = false;
  bool _smsCaptchaCancelled = false;
  bool _smsCaptchaOpening = false;
  bool _smsCaptchaForLogin = false;
  bool _smsWebFallbackRequired = false;
  List<PluginSmsAccountOption> _smsAccounts = const <PluginSmsAccountOption>[];
  String? _smsPickingUserId;

  // 网页
  bool _webLoggingIn = false;

  PluginLoginMethod? get _selected {
    for (final method in _methods) {
      if (method.id == _selectedId) return method;
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadMethods());
  }

  @override
  void dispose() {
    _cancelQrTimers();
    _smsTimer?.cancel();
    _smsTimer = null;
    _phoneController.dispose();
    _codeController.dispose();
    if (!_succeeded) _notifyCancel();
    super.dispose();
  }

  void _notifyCancel() {
    if (_cancelNotified) return;
    _cancelNotified = true;
    try {
      unawaited(
        _accounts
            .cancelLogin(widget.pluginId, widget.sourceId)
            .catchError((_) {}),
      );
    } catch (_) {
      // 页面树已销毁（例如容器随页面释放）时不再通知取消。
    }
  }

  Future<void> _loadMethods() async {
    setState(() {
      _loadingMethods = true;
      _methodsError = null;
      _error = null;
    });
    try {
      final methods = await _accounts.loginMethods(
        widget.pluginId,
        widget.sourceId,
      );
      if (!mounted) return;
      if (methods.isEmpty) {
        setState(() {
          _loadingMethods = false;
          _methods = const <PluginLoginMethod>[];
          _methodsError = '该插件没有可用的登录方式';
        });
        return;
      }
      setState(() {
        _loadingMethods = false;
        _methods = methods;
        _selectedId = methods.first.id;
        _error = null;
      });
      await _onMethodSelected(methods.first);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingMethods = false;
        _methodsError = pluginErrorText(error);
      });
    }
  }

  Future<void> _onMethodSelected(PluginLoginMethod method) async {
    if (!mounted) return;
    final hadQr = _qrTicket != null;
    _cancelQrTimers();
    _smsTimer?.cancel();
    _smsTimer = null;
    _smsCooldownSeconds = 0;
    if (hadQr) {
      _notifyCancel();
      _cancelNotified = false;
    }
    setState(() {
      _selectedId = method.id;
      _error = null;
      _qrTicket = null;
      _qrStatus = null;
      _qrLoading = false;
      _qrConsecutiveErrors = 0;
      _webLoggingIn = false;
      _smsLoggingIn = false;
      _smsSending = false;
      _smsCaptchaUrl = null;
      _smsCaptchaOpened = false;
      _smsCaptchaCancelled = false;
      _smsCaptchaForLogin = false;
      _smsAccounts = const <PluginSmsAccountOption>[];
      _smsPickingUserId = null;
    });
    switch (method.kind) {
      case 'qr':
        await _startQr();
        break;
      case 'sms':
      case 'web':
        break;
    }
  }

  // ---------- 二维码 ----------

  void _cancelQrTimers() {
    _qrGeneration++;
    _qrPollTimer?.cancel();
    _qrPollTimer = null;
    _qrExpireTimer?.cancel();
    _qrExpireTimer = null;
    _qrPolling = false;
  }

  Future<void> _startQr({bool refresh = false}) async {
    final generation = ++_qrGeneration;
    final method = _selected;
    final methodId = method?.kind == 'qr' ? method!.id : null;
    _qrPollTimer?.cancel();
    _qrPollTimer = null;
    _qrExpireTimer?.cancel();
    _qrExpireTimer = null;
    setState(() {
      _qrLoading = true;
      _qrTicket = null;
      _error = null;
      _qrConsecutiveErrors = 0;
      _qrStatus = refresh ? '二维码已过期，正在刷新…' : '正在获取二维码…';
    });
    try {
      final ticket = await _accounts.createQrLogin(
        widget.pluginId,
        widget.sourceId,
        methodId: methodId,
      );
      if (!mounted || generation != _qrGeneration || _selected?.kind != 'qr') {
        return;
      }
      setState(() {
        _qrLoading = false;
        _qrTicket = ticket;
        _qrStatus = '等待扫码…';
      });
      _scheduleQrTimers(generation, ticket, methodId);
    } catch (error) {
      if (!mounted || generation != _qrGeneration) return;
      setState(() {
        _qrLoading = false;
        _qrTicket = null;
        _qrStatus = null;
        _error = pluginErrorText(error);
      });
    }
  }

  void _scheduleQrTimers(
    int generation,
    PluginQrLoginTicket ticket,
    String? methodId,
  ) {
    _qrExpireTimer?.cancel();
    _qrExpireTimer = Timer(Duration(milliseconds: ticket.expiresInMs), () {
      if (!mounted ||
          generation != _qrGeneration ||
          _selected?.kind != 'qr' ||
          _succeeded) {
        return;
      }
      unawaited(_startQr(refresh: true));
    });

    _qrPollTimer?.cancel();
    _qrPollTimer = Timer.periodic(
      Duration(milliseconds: ticket.pollIntervalMs),
      (_) => unawaited(_pollQr(generation, ticket, methodId)),
    );
  }

  Future<void> _pollQr(
    int generation,
    PluginQrLoginTicket ticket,
    String? methodId,
  ) async {
    if (_qrPolling || !mounted || generation != _qrGeneration || _succeeded) {
      return;
    }
    _qrPolling = true;
    try {
      final result = await _accounts.pollQrLogin(
        widget.pluginId,
        widget.sourceId,
        ticket.qrId,
        methodId: methodId,
      );
      if (!mounted || generation != _qrGeneration || _succeeded) return;
      _qrConsecutiveErrors = 0;
      switch (result.status) {
        case 'confirmed':
          _finishSuccess();
          return;
        case 'expired':
          _qrPollTimer?.cancel();
          _qrPollTimer = null;
          _qrExpireTimer?.cancel();
          _qrExpireTimer = null;
          unawaited(_startQr(refresh: true));
          return;
        case 'cancelled':
          _qrPollTimer?.cancel();
          _qrPollTimer = null;
          _qrExpireTimer?.cancel();
          _qrExpireTimer = null;
          setState(() {
            _qrTicket = null;
            _qrStatus = null;
            _error = result.message ?? '登录已取消';
          });
          return;
        default:
          setState(() {
            _qrStatus =
                result.message ??
                (result.status == 'scanned' ? '已扫码，请在手机上确认登录' : '等待扫码…');
          });
      }
    } on PluginException catch (error) {
      if (!mounted || generation != _qrGeneration || _succeeded) return;
      _qrConsecutiveErrors++;
      if (_qrConsecutiveErrors >= _maxQrConsecutiveErrors) {
        _qrPollTimer?.cancel();
        _qrPollTimer = null;
        _qrExpireTimer?.cancel();
        _qrExpireTimer = null;
        setState(() {
          _qrTicket = null;
          _qrStatus = null;
          _error = '二维码状态刷新失败：${error.message}';
        });
      } else {
        setState(() {
          _qrStatus = '网络波动，正在重试（$_qrConsecutiveErrors/15）';
        });
      }
    } catch (error) {
      if (!mounted || generation != _qrGeneration || _succeeded) return;
      _qrConsecutiveErrors++;
      if (_qrConsecutiveErrors >= _maxQrConsecutiveErrors) {
        _qrPollTimer?.cancel();
        _qrPollTimer = null;
        _qrExpireTimer?.cancel();
        _qrExpireTimer = null;
        setState(() {
          _qrTicket = null;
          _qrStatus = null;
          _error = '二维码状态刷新失败：${pluginErrorText(error)}';
        });
      }
    } finally {
      _qrPolling = false;
    }
  }

  // ---------- 短信 ----------

  Future<void> _sendSmsCode({bool allowAutoCaptcha = true}) async {
    if (_smsSending || _smsCooldownSeconds > 0) return;
    final phone = _phoneController.text.trim();
    if (phone.isEmpty) {
      setState(() => _error = '请输入手机号');
      return;
    }
    setState(() {
      _smsSending = true;
      _smsAccounts = const <PluginSmsAccountOption>[];
      _smsPickingUserId = null;
      _smsWebFallbackRequired = false;
      _error = null;
    });
    try {
      final result = await _accounts.sendSmsCode(
        widget.pluginId,
        widget.sourceId,
        phone,
      );
      if (!mounted) return;
      final captchaUrl = result.captchaUrl;
      if (captchaUrl != null) {
        setState(() {
          _smsSending = false;
          _smsCooldownSeconds = 0;
          _smsCaptchaUrl = captchaUrl;
          _smsCaptchaOpened = false;
          _smsCaptchaCancelled = false;
          _smsCaptchaForLogin = false;
          _error = null;
        });
        if (allowAutoCaptcha) {
          unawaited(_openSmsCaptcha(autoRetry: true));
        }
        return;
      }
      final seconds = (result.retryAfterMs / 1000).ceil().clamp(1, 300);
      setState(() {
        _smsSending = false;
        _smsCooldownSeconds = seconds;
        _smsCaptchaUrl = null;
        _smsCaptchaOpened = false;
        _smsCaptchaCancelled = false;
        _smsCaptchaForLogin = false;
        _smsWebFallbackRequired = false;
      });
      _smsTimer?.cancel();
      _smsTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (_smsCooldownSeconds <= 1) {
          timer.cancel();
          _smsTimer = null;
          setState(() => _smsCooldownSeconds = 0);
        } else {
          setState(() => _smsCooldownSeconds--);
        }
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _smsSending = false;
        _error = pluginErrorText(error);
      });
    }
  }

  Future<void> _openSmsCaptcha({
    bool autoRetry = true,
    bool retryLogin = false,
  }) async {
    final url = _smsCaptchaUrl;
    if (url == null || _smsCaptchaOpening) return;
    setState(() {
      _smsCaptchaOpening = true;
      _smsCaptchaCancelled = false;
      _error = null;
    });
    try {
      await ref
          .read(pluginWebSessionProvider)
          .open(
            PluginWebSessionOptions(
              url: url,
              title: '安全验证',
              userAgent: _captchaUserAgent,
              captchaMode: true,
              timeoutMs: 300000,
            ),
          );
      if (!mounted) return;
      setState(() {
        _smsCaptchaOpening = false;
        _smsCaptchaOpened = true;
        _smsCaptchaCancelled = false;
      });
      // 验证弹层自动关闭后直接继续原流程：发短信前的验证重发验证码，登录前的验证重试登录。
      if (retryLogin) {
        await _submitSms(allowAutoCaptcha: false);
      } else if (autoRetry) {
        await _sendSmsCode(allowAutoCaptcha: false);
      }
    } on PluginException catch (error) {
      if (!mounted) return;
      if (error.code == PluginErrorCodes.cancelled) {
        setState(() {
          _smsCaptchaOpening = false;
          _smsCaptchaOpened = false;
          _smsCaptchaCancelled = true;
        });
        return;
      }
      setState(() {
        _smsCaptchaOpening = false;
        _smsCaptchaOpened = false;
        _smsCaptchaCancelled = error.code == PluginErrorCodes.timeout;
        final message = error.message;
        _error = error.code == PluginErrorCodes.timeout
            ? '安全验证超时，请重新打开官方页面完成验证'
            : message.contains('安全验证页面打不开')
            ? message
            : '无法打开安全验证页面，请稍后重试或改用扫码登录';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _smsCaptchaOpening = false;
        _error = '无法打开安全验证页面，请稍后重试或改用扫码登录';
      });
    }
  }

  Future<void> _submitSms({
    String? selectedUserId,
    bool allowAutoCaptcha = true,
  }) async {
    if (_smsLoggingIn) return;
    final phone = _phoneController.text.trim();
    final code = _codeController.text.trim();
    if (phone.isEmpty) {
      setState(() => _error = '请输入手机号');
      return;
    }
    if (code.isEmpty) {
      setState(() => _error = '请输入短信验证码');
      return;
    }
    final picking = selectedUserId != null && selectedUserId.isNotEmpty;
    setState(() {
      _smsLoggingIn = true;
      _smsPickingUserId = picking ? selectedUserId : null;
      _error = null;
    });
    try {
      await _accounts.smsLogin(
        widget.pluginId,
        widget.sourceId,
        phone: phone,
        code: code,
        selectedUserId: selectedUserId,
      );
      if (!mounted) return;
      _finishSuccess();
    } on PluginSmsAccountSelectionRequired catch (selection) {
      if (!mounted) return;
      setState(() {
        _smsLoggingIn = false;
        _smsPickingUserId = null;
        _smsAccounts = selection.accounts;
        _error = null;
      });
    } on PluginSmsCaptchaRequired catch (captcha) {
      if (!mounted) return;
      setState(() {
        _smsLoggingIn = false;
        _smsPickingUserId = null;
        _smsCaptchaUrl = captcha.captchaUrl;
        _smsCaptchaForLogin = true;
        _smsCaptchaOpened = false;
        _smsCaptchaCancelled = false;
        _error = null;
      });
      if (allowAutoCaptcha) {
        unawaited(_openSmsCaptcha(autoRetry: false, retryLogin: true));
      }
    } on PluginSmsWebLoginRequired catch (fallback) {
      if (!mounted) return;
      setState(() {
        _smsLoggingIn = false;
        _smsPickingUserId = null;
        _smsCaptchaUrl = null;
        _smsWebFallbackRequired = true;
        _error = fallback.message;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _smsLoggingIn = false;
        _smsPickingUserId = null;
        _error = pluginErrorText(error);
      });
    }
  }

  // ---------- 网页 ----------

  Future<void> _startWeb() async {
    if (_webLoggingIn) return;
    setState(() {
      _webLoggingIn = true;
      _error = null;
    });
    try {
      await _accounts.webLogin(widget.pluginId, widget.sourceId);
      if (!mounted) return;
      _finishSuccess();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _webLoggingIn = false;
        _error = pluginErrorText(error);
      });
    }
  }

  // ---------- 结束 ----------

  void _finishSuccess() {
    if (_succeeded) return;
    _succeeded = true;
    _cancelQrTimers();
    _smsTimer?.cancel();
    _smsTimer = null;
    final record = ref
        .read(pluginAccountManagerProvider)
        .accounts[widget.sourceId];
    if (mounted) Navigator.of(context).pop(record);
  }

  void _close() {
    if (_closing) return;
    _closing = true;
    _succeeded = true; // 手动关闭由这里发取消钩子，dispose 不重复发。
    _cancelQrTimers();
    _smsTimer?.cancel();
    _smsTimer = null;
    _notifyCancel();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = KesongColors.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: media.size.height * 0.88),
        child: Container(
          key: const ValueKey<String>('plugin-login-sheet'),
          decoration: BoxDecoration(
            color: colors.surfaceSolid,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(KesongRadius.xxl),
            ),
            border: Border.all(
              color: colors.isJelly ? colors.glassLine : colors.lineSoft,
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: colors.shadowCard,
                blurRadius: 30,
                offset: const Offset(0, -8),
              ),
            ],
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const SizedBox(height: 10),
                Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.line,
                    borderRadius: BorderRadius.circular(KesongRadius.pill),
                  ),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      KesongGutter.page,
                      KesongSpace.xs,
                      KesongGutter.page,
                      KesongSpace.sm,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _buildHeader(theme, colors),
                        const SizedBox(height: KesongSpace.sm),
                        if (_loadingMethods)
                          _buildLoading(theme, colors)
                        else if (_methodsError != null)
                          _buildMethodsError(theme, colors)
                        else ...<Widget>[
                          _buildMethodChips(theme, colors),
                          const SizedBox(height: KesongSpace.md),
                          _buildMethodBody(theme, colors),
                        ],
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    KesongGutter.page,
                    0,
                    KesongGutter.page,
                    KesongSpace.sm,
                  ),
                  child: SizedBox(
                    width: double.infinity,
                    child: KesongGhostButton(
                      key: const ValueKey<String>('plugin-login-cancel'),
                      label: '取消',
                      onTap: _close,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, KesongColors colors) {
    return Row(
      children: <Widget>[
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: colors.accentSoft,
            borderRadius: BorderRadius.circular(KesongRadius.md),
          ),
          child: Icon(
            Icons.account_circle_rounded,
            size: 22,
            color: colors.accentInk,
          ),
        ),
        const SizedBox(width: KesongSpace.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '登录${widget.sourceName}',
                style: theme.textTheme.titleMedium,
              ),
              const SizedBox(height: 2),
              Text(
                '登录状态由插件提供，登录凭证只保存在本机安全存储',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
              ),
            ],
          ),
        ),
        IconButton(
          key: const ValueKey<String>('plugin-login-close'),
          tooltip: '关闭登录',
          onPressed: _close,
          constraints: const BoxConstraints(
            minWidth: KesongTouch.minTarget,
            minHeight: KesongTouch.minTarget,
          ),
          icon: Icon(Icons.close_rounded, color: colors.muted),
        ),
      ],
    );
  }

  Widget _buildLoading(ThemeData theme, KesongColors colors) {
    return Semantics(
      label: '正在读取登录方式',
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SizedBox(height: KesongSpace.xs),
          const Row(
            children: <Widget>[
              Expanded(child: KesongSkeleton(height: 38, radius: 19)),
              SizedBox(width: KesongSpace.xs),
              Expanded(child: KesongSkeleton(height: 38, radius: 19)),
            ],
          ),
          const SizedBox(height: KesongSpace.md),
          const KesongSkeleton(height: 170, radius: KesongRadius.lg),
          const SizedBox(height: KesongSpace.sm),
          const KesongSkeleton(height: 14, width: 180),
          const SizedBox(height: KesongSpace.sm),
          Text(
            '正在读取登录方式…',
            style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
          ),
        ],
      ),
    );
  }

  Widget _buildMethodsError(ThemeData theme, KesongColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: KesongSpace.sm),
        _buildErrorBox(theme, colors, _methodsError!),
        const SizedBox(height: KesongSpace.md),
        KesongPrimaryButton(
          key: const ValueKey<String>('plugin-login-retry'),
          label: '重试',
          icon: Icons.refresh_rounded,
          onTap: _loadMethods,
        ),
      ],
    );
  }

  Widget _buildMethodChips(ThemeData theme, KesongColors colors) {
    if (_methods.length <= 1) return const SizedBox.shrink();
    return Wrap(
      spacing: KesongSpace.xs,
      runSpacing: KesongSpace.xs,
      children: <Widget>[
        for (final method in _methods)
          KesongPillChip(
            key: ValueKey<String>('plugin-login-method-${method.id}'),
            label: method.label,
            icon: switch (method.kind) {
              'sms' => Icons.sms_rounded,
              'web' => Icons.language_rounded,
              _ => Icons.qr_code_2_rounded,
            },
            selected: method.id == _selectedId,
            onTap: () {
              if (method.id == _selectedId) return;
              unawaited(_onMethodSelected(method));
            },
          ),
      ],
    );
  }

  Widget _buildMethodBody(ThemeData theme, KesongColors colors) {
    final method = _selected;
    if (method == null) return const SizedBox.shrink();
    return switch (method.kind) {
      'qr' => _buildQrBody(theme, colors),
      'sms' => _buildSmsBody(theme, colors),
      'web' => _buildWebBody(theme, colors),
      _ => const SizedBox.shrink(),
    };
  }

  Widget _buildErrorBox(ThemeData theme, KesongColors colors, String message) {
    return Container(
      key: const ValueKey<String>('plugin-login-error'),
      padding: const EdgeInsets.all(KesongSpace.sm),
      decoration: BoxDecoration(
        color: colors.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.danger.withValues(alpha: 0.24)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, size: 19, color: colors.danger),
          const SizedBox(width: KesongSpace.xs),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.ink,
                fontWeight: FontWeight.w600,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQrBody(ThemeData theme, KesongColors colors) {
    final ticket = _qrTicket;
    if (_qrLoading && ticket == null) {
      return Semantics(
        label: '正在获取二维码',
        liveRegion: true,
        child: Column(
          children: <Widget>[
            const KesongSkeleton(height: 200, radius: KesongRadius.lg),
            const SizedBox(height: KesongSpace.sm),
            Text(
              _qrStatus ?? '正在获取二维码…',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
            ),
          ],
        ),
      );
    }
    if (ticket == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_error != null) ...<Widget>[
            _buildErrorBox(theme, colors, _error!),
            const SizedBox(height: KesongSpace.md),
          ],
          KesongPrimaryButton(
            key: const ValueKey<String>('plugin-login-qr-refresh'),
            label: '重新获取二维码',
            icon: Icons.refresh_rounded,
            onTap: () => unawaited(_startQr()),
          ),
        ],
      );
    }
    final qrBox = Container(
      width: 200,
      height: 200,
      padding: const EdgeInsets.all(KesongSpace.sm),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(KesongRadius.lg),
        border: Border.all(color: colors.lineSoft),
      ),
      child: _buildQrVisual(ticket, theme, colors),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Center(child: qrBox),
        const SizedBox(height: KesongSpace.sm),
        Text(
          _qrStatus ?? '等待扫码…',
          key: const ValueKey<String>('plugin-login-qr-status'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w600,
            height: 1.4,
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        Text(
          ticket.message?.trim().isNotEmpty == true
              ? ticket.message!.trim()
              : '请使用「${widget.sourceName}」App 扫码登录',
          key: const ValueKey<String>('plugin-login-qr-instruction'),
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.ink,
            fontWeight: FontWeight.w600,
            height: 1.45,
          ),
        ),
        const SizedBox(height: KesongSpace.xs),
        Text(
          '二维码有时效，过期会自动刷新；扫码后请在手机上确认。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.muted,
            height: 1.45,
          ),
        ),
        if (ticket.qrText != null && ticket.qrText!.isNotEmpty) ...<Widget>[
          const SizedBox(height: KesongSpace.xs),
          Center(
            child: TextButton(
              key: const ValueKey<String>('plugin-login-qr-copy'),
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: ticket.qrText!));
              },
              style: TextButton.styleFrom(
                minimumSize: const Size(
                  KesongTouch.minTarget,
                  KesongTouch.minTarget,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('复制二维码链接'),
            ),
          ),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _buildErrorBox(theme, colors, _error!),
          const SizedBox(height: KesongSpace.sm),
          KesongPrimaryButton(
            key: const ValueKey<String>('plugin-login-qr-refresh'),
            label: '重新获取二维码',
            icon: Icons.refresh_rounded,
            onTap: () => unawaited(_startQr()),
          ),
        ],
      ],
    );
  }

  Widget _buildQrVisual(
    PluginQrLoginTicket ticket,
    ThemeData theme,
    KesongColors colors,
  ) {
    Widget fallback() {
      final text = ticket.qrText;
      if (text == null || text.isEmpty) {
        return Center(
          child: Icon(Icons.qr_code_2_rounded, size: 68, color: colors.muted),
        );
      }
      // 插件只返回二维码内容时，由宿主真正绘制成可扫描的二维码；
      // 不能再把原始 URL 当正文展示，否则用户扫到的只是文字。
      return Center(
        child: KesongQrCode(
          key: const ValueKey<String>('plugin-login-qr-rendered'),
          data: text,
          size: 168,
          semanticLabel: '登录二维码',
        ),
      );
    }

    if (ticket.imageBytes != null) {
      return Image.memory(
        ticket.imageBytes!,
        key: const ValueKey<String>('plugin-login-qr-image'),
        cacheWidth: 200,
        cacheHeight: 200,
        useLogicalCacheSize: true,
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback(),
      );
    }
    if (ticket.imageUrl != null) {
      return Image(
        image: kesongSizedImageProvider(
          KesongNetworkImageProvider(
            ticket.imageUrl!,
            headers: kesongImageHeaders(ticket.imageUrl!),
          ),
          width: 200,
          height: 200,
        ),
        key: const ValueKey<String>('plugin-login-qr-image'),
        fit: BoxFit.contain,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback(),
      );
    }
    return fallback();
  }

  InputDecoration _inputDecoration(
    ThemeData theme,
    KesongColors colors, {
    required String hint,
    required IconData icon,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
      prefixIcon: Icon(icon, size: 19, color: colors.muted),
      filled: true,
      fillColor: colors.surfaceSoft,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: KesongSpace.sm,
        vertical: 12,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        borderSide: BorderSide(color: colors.lineSoft),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        borderSide: BorderSide(color: colors.lineSoft),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(KesongRadius.pill),
        borderSide: BorderSide(color: colors.accentInk),
      ),
    );
  }

  Widget _buildSmsCaptchaCard(ThemeData theme, KesongColors colors) {
    final opened = _smsCaptchaOpened;
    return Container(
      key: const ValueKey<String>('plugin-login-captcha-card'),
      padding: const EdgeInsets.all(KesongSpace.sm),
      decoration: BoxDecoration(
        color: colors.accentSoft,
        borderRadius: BorderRadius.circular(KesongRadius.md),
        border: Border.all(color: colors.accentInk.withValues(alpha: 0.24)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(
                Icons.verified_user_rounded,
                size: 19,
                color: colors.accentInk,
              ),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Text(
                  opened
                      ? _smsCaptchaForLogin
                            ? '已完成${widget.sourceName}的安全验证，请重新点「登录」继续。'
                            : '已完成${widget.sourceName}的安全验证，请重新点「获取验证码」继续。'
                      : _smsCaptchaCancelled
                      ? '已取消安全验证，可重新打开官方页面完成验证。'
                      : _smsCaptchaForLogin
                      ? '需要先完成${widget.sourceName}的安全验证，验证通过后继续登录。'
                      : '需要先完成${widget.sourceName}的安全验证，验证通过后重新获取验证码。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.ink,
                    fontWeight: FontWeight.w600,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: KesongSpace.sm),
          KesongGhostButton(
            key: const ValueKey<String>('plugin-login-captcha-open'),
            label: _smsCaptchaOpening
                ? '正在打开安全验证…'
                : opened || _smsCaptchaCancelled
                ? '重新打开安全验证'
                : '去安全验证',
            onTap: _smsCaptchaOpening
                ? null
                : () => unawaited(
                    _openSmsCaptcha(
                      autoRetry: !_smsCaptchaForLogin,
                      retryLogin: _smsCaptchaForLogin,
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildSmsAccountPicker(ThemeData theme, KesongColors colors) {
    final loggingIn = _smsLoggingIn;
    return Column(
      key: const ValueKey<String>('plugin-login-sms-accounts'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.manage_accounts_rounded,
              size: 20,
              color: colors.accentInk,
            ),
            const SizedBox(width: KesongSpace.xs),
            Expanded(
              child: Text(
                '这个手机号绑定了多个${widget.sourceName}，请选择要登录的一个',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.inkSoft,
                  height: 1.45,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: KesongSpace.sm),
        for (final option in _smsAccounts)
          Padding(
            padding: const EdgeInsets.only(bottom: KesongSpace.xs),
            child: KesongPressable(
              key: ValueKey<String>(
                'plugin-login-sms-account-${option.userId}',
              ),
              onTap: loggingIn
                  ? null
                  : () => unawaited(_submitSms(selectedUserId: option.userId)),
              child: Container(
                padding: const EdgeInsets.all(KesongSpace.sm),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(KesongRadius.md),
                  border: Border.all(
                    color: _smsPickingUserId == option.userId
                        ? colors.accentInk
                        : colors.lineSoft,
                  ),
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 42,
                      height: 42,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: colors.accentSoft,
                        shape: BoxShape.circle,
                      ),
                      child: option.avatarUrl == null
                          ? Icon(Icons.person_rounded, color: colors.accentInk)
                          : Image(
                              image: kesongSizedImageProvider(
                                KesongNetworkImageProvider(
                                  option.avatarUrl!,
                                  headers: kesongImageHeaders(
                                    option.avatarUrl!,
                                  ),
                                ),
                                width: 42,
                                height: 42,
                              ),
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Icon(
                                Icons.person_rounded,
                                color: colors.accentInk,
                              ),
                            ),
                    ),
                    const SizedBox(width: KesongSpace.sm),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            option.nickname,
                            style: theme.textTheme.titleSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${option.level != null ? 'Lv ${option.level} · ' : ''}UID：${option.userId}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.muted,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: KesongSpace.xs),
                    if (_smsPickingUserId == option.userId)
                      SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: colors.accentInk,
                        ),
                      )
                    else
                      Icon(
                        Icons.arrow_forward_rounded,
                        color: colors.inkSoft,
                        size: 18,
                      ),
                  ],
                ),
              ),
            ),
          ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: KesongSpace.xs),
          _buildErrorBox(theme, colors, _error!),
        ],
        const SizedBox(height: KesongSpace.sm),
        KesongGhostButton(
          key: const ValueKey<String>('plugin-login-sms-back'),
          label: loggingIn ? '正在登录…' : '返回重新输入',
          expand: true,
          onTap: loggingIn
              ? null
              : () => setState(() {
                  _smsAccounts = const <PluginSmsAccountOption>[];
                  _smsPickingUserId = null;
                  _error = null;
                }),
        ),
      ],
    );
  }

  Widget _buildSmsBody(ThemeData theme, KesongColors colors) {
    if (_smsAccounts.isNotEmpty) {
      return _buildSmsAccountPicker(theme, colors);
    }
    final sendLabel = _smsSending
        ? '发送中…'
        : _smsCooldownSeconds > 0
        ? '${_smsCooldownSeconds}s 后重发'
        : '获取验证码';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          key: const ValueKey<String>('plugin-login-phone'),
          controller: _phoneController,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          enabled: !_smsLoggingIn,
          decoration: _inputDecoration(
            theme,
            colors,
            hint: '手机号',
            icon: Icons.phone_iphone_rounded,
          ),
        ),
        const SizedBox(height: KesongSpace.sm),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Expanded(
              child: TextField(
                key: const ValueKey<String>('plugin-login-code'),
                controller: _codeController,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                enabled: !_smsLoggingIn,
                onSubmitted: (_) => unawaited(_submitSms()),
                decoration: _inputDecoration(
                  theme,
                  colors,
                  hint: '短信验证码',
                  icon: Icons.password_rounded,
                ),
              ),
            ),
            const SizedBox(width: KesongSpace.xs),
            KesongGhostButton(
              key: const ValueKey<String>('plugin-login-send-code'),
              label: sendLabel,
              onTap: (_smsSending || _smsLoggingIn || _smsCooldownSeconds > 0)
                  ? null
                  : () => unawaited(_sendSmsCode()),
            ),
          ],
        ),
        const SizedBox(height: KesongSpace.sm),
        Text(
          '验证码会发送到你的手机，请留意短信。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.muted,
            height: 1.45,
          ),
        ),
        if (_smsCaptchaUrl != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _buildSmsCaptchaCard(theme, colors),
        ],
        if (_error != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _buildErrorBox(theme, colors, _error!),
        ],
        if (_smsWebFallbackRequired) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          KesongGhostButton(
            key: const ValueKey<String>('plugin-login-web-fallback'),
            label: _webLoggingIn ? '正在打开官方网页…' : '使用官方网页完成登录',
            onTap: _webLoggingIn ? null : () => unawaited(_startWeb()),
          ),
        ],
        const SizedBox(height: KesongSpace.md),
        KesongPrimaryButton(
          key: const ValueKey<String>('plugin-login-sms-submit'),
          label: _smsLoggingIn ? '正在登录…' : '登录',
          icon: Icons.login_rounded,
          onTap: _smsLoggingIn ? null : () => unawaited(_submitSms()),
        ),
      ],
    );
  }

  Widget _buildWebBody(ThemeData theme, KesongColors colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.all(KesongSpace.md),
          decoration: BoxDecoration(
            color: colors.surfaceSoft,
            borderRadius: BorderRadius.circular(KesongRadius.lg),
            border: Border.all(color: colors.lineSoft),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Icon(Icons.language_rounded, size: 20, color: colors.accentInk),
              const SizedBox(width: KesongSpace.xs),
              Expanded(
                child: Text(
                  '将打开官方登录页，按页面提示完成登录；验证码由官方发送，成功后自动返回。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.inkSoft,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...<Widget>[
          const SizedBox(height: KesongSpace.sm),
          _buildErrorBox(theme, colors, _error!),
        ],
        const SizedBox(height: KesongSpace.md),
        KesongPrimaryButton(
          key: const ValueKey<String>('plugin-login-web-start'),
          label: _webLoggingIn ? '正在打开官方登录页…' : '打开官方登录页',
          icon: Icons.open_in_browser_rounded,
          onTap: _webLoggingIn ? null : () => unawaited(_startWeb()),
        ),
      ],
    );
  }
}
