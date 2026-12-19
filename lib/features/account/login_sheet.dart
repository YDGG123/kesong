import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens.dart';
import '../../core/widgets/moe_buttons.dart';
import '../../core/widgets/moe_logo_mark.dart';
import '../../core/widgets/moe_mascot.dart';
import '../../core/widgets/moe_pressable.dart';
import 'account_controller.dart';
import 'data/account_http.dart';
import 'data/secure_session_store.dart';
import 'data/kugou_account_api.dart';
import 'models/account_models.dart';

Future<bool> showLoginSheet(BuildContext context) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const LoginSheet(),
  );
  return result ?? false;
}

class LoginSheet extends ConsumerStatefulWidget {
  const LoginSheet({super.key});

  @override
  ConsumerState<LoginSheet> createState() => _LoginSheetState();
}

class _LoginSheetState extends ConsumerState<LoginSheet> {
  bool _qrMode = true;
  QrTicket? _ticket;
  QrStatus? _qrStatus;
  String? _qrError;
  bool _qrLoading = false;
  Timer? _pollTimer;
  bool _pollBusy = false;

  final TextEditingController _mobile = TextEditingController();
  final TextEditingController _code = TextEditingController();
  int _countdown = 0;
  Timer? _countdownTimer;
  bool _sending = false;
  bool _submitting = false;
  String? _smsError;
  List<SmsAccount> _accounts = const <SmsAccount>[];

  KugouAccountApi get _api => ref.read(kugouAccountApiProvider);

  @override
  void initState() {
    super.initState();
    _loadQr();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _countdownTimer?.cancel();
    _mobile.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _loadQr() async {
    _pollTimer?.cancel();
    setState(() {
      _qrLoading = true;
      _qrError = null;
      _qrStatus = null;
      _ticket = null;
    });
    try {
      final ticket = await _api.createQr();
      if (!mounted) return;
      setState(() {
        _ticket = ticket;
        _qrStatus = QrStatus.waiting;
        _qrLoading = false;
      });
      _pollTimer = Timer.periodic(const Duration(milliseconds: 2200), (_) {
        unawaited(_checkQr());
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _qrLoading = false;
        _qrError = '$error';
      });
    }
  }

  Future<void> _checkQr() async {
    if (_pollBusy || _ticket == null) return;
    _pollBusy = true;
    try {
      final result = await _api.pollQr(_ticket!.key);
      if (!mounted) return;
      if (result.status == QrStatus.ok && result.token.isNotEmpty) {
        _pollTimer?.cancel();
        await _finishLogin(
          token: result.token,
          userid: result.userid,
          nickname: result.nickname,
          avatar: result.avatar,
        );
        return;
      }
      setState(() => _qrStatus = result.status);
      if (result.status == QrStatus.expired) _pollTimer?.cancel();
    } catch (_) {
      // 网络抖动就下一轮再问，不打断扫码。
    } finally {
      _pollBusy = false;
    }
  }

  Future<void> _finishLogin({
    required String token,
    required String userid,
    String nickname = '',
    String avatar = '',
  }) async {
    try {
      await ref
          .read(accountControllerProvider.notifier)
          .acceptLogin(
            token: token,
            userid: userid,
            nickname: nickname,
            avatar: avatar,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _smsError = '登录落地失败：$error');
    }
  }

  bool get _mobileReady => RegExp(r'^1\d{10}$').hasMatch(_mobile.text.trim());
  bool get _codeReady => _code.text.trim().length >= 4;

  // 只在「能不能点按钮」真的变化时才重建：避免每敲一个字符整页重刷导致界面跳动。
  bool _mobileReadyShown = false;
  bool _codeReadyShown = false;

  void _onMobileChanged(String _) {
    final ready = _mobileReady;
    if (ready != _mobileReadyShown) {
      setState(() => _mobileReadyShown = ready);
    }
  }

  void _onCodeChanged(String _) {
    final ready = _codeReady;
    if (ready != _codeReadyShown) {
      setState(() => _codeReadyShown = ready);
    }
  }

  Future<void> _sendCode({bool afterRisk = false}) async {
    if (!_mobileReady || _sending || _countdown > 0) return;
    setState(() {
      _sending = true;
      _smsError = null;
    });
    try {
      await _api.sendSmsCode(_mobile.text.trim());
      _startCountdown();
    } on RiskVerificationRequired catch (risk) {
      if (!afterRisk) {
        if (!mounted) return;
        setState(() {
          _sending = false;
        });
        final passed = await showRiskVerifySheet(
          context,
          eventId: risk.eventId,
          api: _api,
          bridge: ref.read(accountNativeBridgeProvider),
        );
        if (!mounted) return;
        if (passed) {
          await _sendCode(afterRisk: true);
        } else {
          setState(() => _smsError = '需要先完成安全验证才能发送验证码');
        }
        return;
      }
      setState(() => _smsError = '安全验证未通过，请重新发送验证码');
    } catch (error) {
      if (mounted) setState(() => _smsError = '$error');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _startCountdown() {
    _countdownTimer?.cancel();
    setState(() => _countdown = 60);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_countdown <= 1) {
        timer.cancel();
        setState(() => _countdown = 0);
      } else {
        setState(() => _countdown -= 1);
      }
    });
  }

  Future<void> _submitSms({String? selectedUserId}) async {
    if (!_mobileReady || _code.text.trim().length < 4 || _submitting) return;
    setState(() {
      _submitting = true;
      _smsError = null;
    });
    try {
      final result = await _api.loginBySms(
        _mobile.text.trim(),
        _code.text.trim(),
        selectedUserId: selectedUserId,
      );
      await _finishLogin(
        token: result.token,
        userid: result.userid,
        nickname: result.nickname,
        avatar: result.avatar,
      );
    } on AccountSelectionRequired catch (selection) {
      if (!mounted) return;
      setState(() => _accounts = selection.accounts);
    } catch (error) {
      if (mounted) setState(() => _smsError = '$error');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.86;

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        constraints: BoxConstraints(maxHeight: maxHeight),
        decoration: BoxDecoration(
          color: colors.bg,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(MoeRadius.xl),
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 30,
              offset: const Offset(0, -8),
            ),
          ],
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              MoeSpace.lg,
              MoeSpace.md,
              MoeSpace.lg,
              MoeSpace.lg,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.line,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                const SizedBox(height: MoeSpace.md),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text('登录酷狗', style: theme.textTheme.headlineSmall),
                          const SizedBox(height: 2),
                          Text(
                            '按酷狗概念版登录，同步歌单、每日推荐、私人 FM 与会员权益',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const MoeMascot(pose: MoeMascotPose.heart, size: 78),
                    IconButton(
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(context).pop(false),
                      icon: Icon(Icons.close_rounded, color: colors.inkSoft),
                    ),
                  ],
                ),
                const SizedBox(height: MoeSpace.md),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _ModeTab(
                        label: '扫码登录',
                        icon: Icons.qr_code_2_rounded,
                        selected: _qrMode,
                        onTap: () => setState(() => _qrMode = true),
                      ),
                    ),
                    const SizedBox(width: MoeSpace.xs),
                    Expanded(
                      child: _ModeTab(
                        label: '手机号登录',
                        icon: Icons.sms_outlined,
                        selected: !_qrMode,
                        onTap: () => setState(() => _qrMode = false),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: MoeSpace.lg),
                AnimatedSize(
                  duration: MoeMotion.normal,
                  curve: MoeMotion.standard,
                  alignment: Alignment.bottomCenter,
                  child: AnimatedSwitcher(
                    duration: MoeMotion.normal,
                    child: _qrMode
                        ? _buildQrPane(colors, theme)
                        : _buildSmsPane(colors, theme),
                  ),
                ),
                const SizedBox(height: MoeSpace.md),
                const SizedBox(height: MoeSpace.sm),
                Text(
                  '登录信息只保存在系统钥匙串；可颂按酷狗概念版身份登录，不保存密码。',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.muted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQrPane(MoeColors colors, ThemeData theme) {
    final hint = switch (_qrStatus) {
      QrStatus.waiting => '打开酷狗概念版 App，扫一下这个码',
      QrStatus.scanned => '已扫码，在手机上点一下确认',
      QrStatus.expired => '二维码过期了，点下面刷新',
      QrStatus.ok => '登录成功',
      null => _qrLoading ? '正在生成二维码…' : (_qrError ?? '二维码生成失败'),
    };
    final failed = _qrError != null;
    final image = _ticket?.image ?? '';
    Uint8List? bytes;
    if (image.isNotEmpty) {
      try {
        final payload = image.contains(',') ? image.split(',').last : image;
        bytes = base64Decode(payload);
      } catch (_) {
        bytes = null;
      }
    }
    return Column(
      key: const ValueKey<String>('qr'),
      children: <Widget>[
        Container(
          width: 220,
          height: 220,
          padding: const EdgeInsets.all(MoeSpace.sm),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(MoeRadius.lg),
            border: Border.all(color: colors.line),
          ),
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: <Widget>[
              // 二维码卡片左上角贴一枚可颂图标。
              const Positioned(
                left: -10,
                top: -10,
                child: MoeLogoMark(size: 34),
              ),
              if (bytes != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(MoeRadius.sm),
                  child: Image.memory(
                    bytes,
                    width: 196,
                    height: 196,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
                  ),
                )
              else if (_qrLoading)
                const SizedBox(
                  width: 28,
                  height: 28,
                  child: CircularProgressIndicator(strokeWidth: 2.6),
                )
              else
                Icon(
                  Icons.qr_code_scanner_rounded,
                  size: 52,
                  color: colors.muted,
                ),
              if (_qrStatus == QrStatus.scanned)
                Container(
                  width: 196,
                  height: 196,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.surfaceAt(0.86),
                    borderRadius: BorderRadius.circular(MoeRadius.sm),
                  ),
                  child: Text(
                    '已扫码',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.accentInk,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: MoeSpace.md),
        Text(
          hint,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: failed || _qrStatus == QrStatus.expired
                ? colors.danger
                : colors.inkSoft,
          ),
        ),
        if (_qrError != null || _qrStatus == QrStatus.expired) ...<Widget>[
          const SizedBox(height: MoeSpace.sm),
          MoeGhostButton(
            label: '刷新二维码',
            icon: Icons.refresh_rounded,
            onTap: _loadQr,
          ),
        ],
        const SizedBox(height: MoeSpace.xs),
        Text(
          '扫码登录最稳，不碰密码也不拼验证码；请用酷狗概念版 App 扫码，登录的是概念版身份。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }

  Widget _buildSmsPane(MoeColors colors, ThemeData theme) {
    if (_accounts.isNotEmpty) {
      return Column(
        key: const ValueKey<String>('accounts'),
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '这个手机号绑定了多个酷狗账号，请选择要登录的一个',
            style: theme.textTheme.bodyMedium?.copyWith(color: colors.inkSoft),
          ),
          const SizedBox(height: MoeSpace.sm),
          for (final item in _accounts)
            Padding(
              padding: const EdgeInsets.only(bottom: MoeSpace.xs),
              child: MoePressable(
                onTap: _submitting
                    ? null
                    : () => _submitSms(selectedUserId: item.userid),
                child: Container(
                  padding: const EdgeInsets.all(MoeSpace.sm),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(MoeRadius.md),
                    border: Border.all(color: colors.line),
                  ),
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: colors.accentSoft,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.person_rounded,
                          color: colors.accentInk,
                        ),
                      ),
                      const SizedBox(width: MoeSpace.sm),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              item.nickname,
                              style: theme.textTheme.titleSmall,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${item.grade != null ? 'Lv ${item.grade} · ' : ''}UID：${item.userid}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.muted,
                              ),
                            ),
                          ],
                        ),
                      ),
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
          if (_smsError != null) ...<Widget>[
            const SizedBox(height: MoeSpace.xs),
            Text(
              _smsError!,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
            ),
          ],
          const SizedBox(height: MoeSpace.sm),
          MoeGhostButton(
            label: '返回重新输入',
            expand: true,
            onTap: _submitting
                ? null
                : () => setState(() {
                    _accounts = const <SmsAccount>[];
                    _smsError = null;
                  }),
          ),
        ],
      );
    }
    return Column(
      key: const ValueKey<String>('sms'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _FieldLabel(text: '手机号', colors: colors, theme: theme),
        const SizedBox(height: 6),
        _SheetTextField(
          controller: _mobile,
          hint: '11 位手机号',
          keyboardType: TextInputType.phone,
          maxLength: 11,
          onChanged: _onMobileChanged,
        ),
        const SizedBox(height: MoeSpace.md),
        _FieldLabel(text: '短信验证码', colors: colors, theme: theme),
        const SizedBox(height: 6),
        Row(
          children: <Widget>[
            Expanded(
              child: _SheetTextField(
                controller: _code,
                hint: '短信验证码',
                keyboardType: TextInputType.number,
                maxLength: 6,
                onChanged: _onCodeChanged,
              ),
            ),
            const SizedBox(width: MoeSpace.xs),
            MoeGhostButton(
              label: _countdown > 0
                  ? '${_countdown}s'
                  : _sending
                  ? '发送中'
                  : '发验证码',
              onTap: _mobileReady && _countdown == 0 && !_sending
                  ? _sendCode
                  : null,
            ),
          ],
        ),
        if (_smsError != null) ...<Widget>[
          const SizedBox(height: MoeSpace.xs),
          Text(
            _smsError!,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
          ),
        ],
        const SizedBox(height: MoeSpace.md),
        MoePrimaryButton(
          label: _submitting ? '登录中…' : '登录',
          onTap: _mobileReady && _codeReady && !_submitting ? _submitSms : null,
        ),
        const SizedBox(height: MoeSpace.xs),
        Text(
          '验证码由酷狗官方接口发送；触发人机验证时会在应用内打开腾讯验证码，由你本人完成。',
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.muted),
        ),
      ],
    );
  }
}

class _ModeTab extends StatelessWidget {
  const _ModeTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    return MoePressable(
      onTap: onTap,
      scale: 0.97,
      child: AnimatedContainer(
        duration: MoeMotion.normal,
        height: MoeTouch.comfortable,
        decoration: BoxDecoration(
          color: selected ? colors.accentSoft : colors.surface,
          borderRadius: BorderRadius.circular(MoeRadius.pill),
          border: Border.all(
            color: selected
                ? colors.accent.withValues(alpha: 0.4)
                : colors.line,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            Icon(
              icon,
              size: 18,
              color: selected ? colors.accentInk : colors.inkSoft,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: theme.textTheme.labelLarge?.copyWith(
                color: selected ? colors.accentInk : colors.inkSoft,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel({
    required this.text,
    required this.colors,
    required this.theme,
  });

  final String text;
  final MoeColors colors;
  final ThemeData theme;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: theme.textTheme.labelMedium?.copyWith(
        color: colors.inkSoft,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _SheetTextField extends StatelessWidget {
  const _SheetTextField({
    required this.controller,
    required this.hint,
    required this.keyboardType,
    required this.maxLength,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String hint;
  final TextInputType keyboardType;
  final int maxLength;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      maxLength: maxLength,
      onChanged: onChanged,
      autocorrect: false,
      enableSuggestions: false,
      scrollPadding: const EdgeInsets.only(bottom: 28),
      style: theme.textTheme.bodyLarge,
      decoration: InputDecoration(
        counterText: '',
        hintText: hint,
        hintStyle: theme.textTheme.bodyMedium?.copyWith(color: colors.muted),
        filled: true,
        fillColor: colors.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: MoeSpace.md,
          vertical: 13,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MoeRadius.md),
          borderSide: BorderSide(color: colors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(MoeRadius.md),
          borderSide: BorderSide(color: colors.accent, width: 1.5),
        ),
      ),
    );
  }
}

/// 安全验证：type 23 走腾讯人机验证（原生 WebView），type 32 输入短信验证码。
Future<bool> showRiskVerifySheet(
  BuildContext context, {
  required String eventId,
  required KugouAccountApi api,
  required AccountNativeBridge bridge,
}) async {
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (_) =>
        _RiskVerifySheet(eventId: eventId, api: api, bridge: bridge),
  );
  return result ?? false;
}

class _RiskVerifySheet extends StatefulWidget {
  const _RiskVerifySheet({
    required this.eventId,
    required this.api,
    required this.bridge,
  });

  final String eventId;
  final KugouAccountApi api;
  final AccountNativeBridge bridge;

  @override
  State<_RiskVerifySheet> createState() => _RiskVerifySheetState();
}

class _RiskVerifySheetState extends State<_RiskVerifySheet> {
  bool _infoLoading = true;
  bool _submitting = false;
  bool _codeReadyShown = false;
  RiskVerifyInfo? _info;
  String? _error;
  final TextEditingController _smsCode = TextEditingController();

  void _onRiskCodeChanged(String _) {
    final ready = _smsCode.text.trim().isNotEmpty;
    if (ready != _codeReadyShown) {
      setState(() => _codeReadyShown = ready);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  @override
  void dispose() {
    _smsCode.dispose();
    super.dispose();
  }

  Future<void> _loadInfo() async {
    setState(() {
      _infoLoading = true;
      _error = null;
    });
    try {
      final info = await widget.api.fetchRiskVerifyInfo(widget.eventId);
      if (!mounted) return;
      setState(() {
        _info = info;
        _infoLoading = false;
      });
      if (info.type == 23 && info.txAppId.isNotEmpty) {
        await _runCaptcha(info);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _infoLoading = false;
        _error = '$error';
      });
    }
  }

  Future<void> _runCaptcha(RiskVerifyInfo info) async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final result = await widget.bridge.riskVerify(info.txAppId);
      if (result == null) {
        throw const AccountHttpException('已取消人机验证');
      }
      final verifyCode =
          'KGCodeTX|${jsonEncode(<String, String>{'ticket': result['ticket'] ?? '', 'randstr': result['randstr'] ?? '', 'txappid': info.txAppId})}';
      await widget.api.submitRiskVerification(
        widget.eventId,
        info.type,
        verifyCode,
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _submitSmsCode() async {
    final code = _smsCode.text.trim();
    final info = _info;
    if (code.isEmpty || _submitting || info == null) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await widget.api.submitRiskVerification(widget.eventId, info.type, code);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MoeColors.of(context);
    final theme = Theme.of(context);
    final info = _info;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        decoration: BoxDecoration(
          color: colors.bg,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(MoeRadius.xl),
          ),
        ),
        padding: const EdgeInsets.fromLTRB(
          MoeSpace.lg,
          MoeSpace.lg,
          MoeSpace.lg,
          MoeSpace.lg,
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text('安全验证', style: theme.textTheme.titleLarge),
              const SizedBox(height: MoeSpace.xs),
              if (_infoLoading || (_submitting && info?.type == 23))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: MoeSpace.lg),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                      const SizedBox(width: MoeSpace.sm),
                      Text(
                        info?.type == 23 ? '正在打开腾讯人机验证…' : '正在获取验证信息…',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                )
              else if (info == null)
                Text(
                  _error ?? '没拿到验证信息',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.danger,
                  ),
                )
              else if (info.type == 32) ...<Widget>[
                Text(
                  '请输入服务端发送的安全验证码',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
                const SizedBox(height: MoeSpace.sm),
                _SheetTextField(
                  controller: _smsCode,
                  hint: '请输入验证码',
                  keyboardType: TextInputType.number,
                  maxLength: 8,
                  onChanged: _onRiskCodeChanged,
                ),
                const SizedBox(height: MoeSpace.md),
                MoePrimaryButton(
                  label: _submitting ? '提交中…' : '提交验证码',
                  onTap: _smsCode.text.trim().isNotEmpty && !_submitting
                      ? _submitSmsCode
                      : null,
                ),
              ] else ...<Widget>[
                Text(
                  '酷狗要求先完成腾讯人机验证，验证由你本人操作，可颂不会自动绕过。',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.inkSoft,
                  ),
                ),
                const SizedBox(height: MoeSpace.md),
                MoePrimaryButton(
                  label: _submitting ? '验证中…' : '开始人机验证',
                  onTap: _submitting ? null : () => _runCaptcha(info),
                ),
              ],
              if (_error != null && info != null) ...<Widget>[
                const SizedBox(height: MoeSpace.sm),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.danger,
                  ),
                ),
              ],
              const SizedBox(height: MoeSpace.sm),
              MoeGhostButton(
                label: '取消',
                expand: true,
                onTap: _submitting
                    ? null
                    : () => Navigator.of(context).pop(false),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
