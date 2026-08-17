import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/theme_providers.dart';
import '../domain/register_state.dart';
import 'register_controller.dart';
import 'account_ui.dart';

/// 注册页（R-130）：两步表单。
///
/// 第一步：邮箱 / 手机号 / 密码 / 内测码 + [发送验证码]。
/// 第二步：6 位验证码 + [注册]，注册成功展示账号资料与登录态提示。
///
/// 提交中按钮禁用并显示 loading；message 由 SnackBar 一次性消费后清空。
class RegisterPage extends ConsumerStatefulWidget {
  const RegisterPage({super.key});

  @override
  ConsumerState<RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends ConsumerState<RegisterPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _phoneCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  final TextEditingController _betaCtrl = TextEditingController();
  final TextEditingController _codeCtrl = TextEditingController();

  bool _obscurePassword = true;

  /// 是否已进入第二步（验证码输入）。
  bool _stepTwo = false;

  /// 重发验证码倒计时（秒）。>0 时禁用 [发送验证码]。
  int _resendCountdown = 0;
  Timer? _resendTimer;

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    _betaCtrl.dispose();
    _codeCtrl.dispose();
    super.dispose();
  }

  /// 校验邮箱。
  String? _validateEmail(String? v) {
    final value = (v ?? '').trim();
    final regex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
    if (value.isEmpty) return '请输入邮箱';
    if (!regex.hasMatch(value)) return '邮箱格式不正确';
    return null;
  }

  /// 校验手机号（11 位、1 开头）。
  String? _validatePhone(String? v) {
    final value = (v ?? '').trim();
    if (value.isEmpty) return '请输入手机号';
    if (!RegExp(r'^1\d{10}$').hasMatch(value)) {
      return '手机号需为 11 位且以 1 开头';
    }
    return null;
  }

  /// 校验密码（8-20 位含字母与数字）。
  String? _validatePassword(String? v) {
    final value = v ?? '';
    if (value.isEmpty) return '请输入密码';
    if (value.length < 8 || value.length > 20) {
      return '密码长度需 8-20 位';
    }
    final hasLetter = RegExp(r'[A-Za-z]').hasMatch(value);
    final hasDigit = RegExp(r'\d').hasMatch(value);
    if (!hasLetter || !hasDigit) return '密码需同时包含字母与数字';
    return null;
  }

  /// 校验内测码（非空）。
  String? _validateBeta(String? v) {
    final value = (v ?? '').trim();
    if (value.isEmpty) return '请输入内测码';
    return null;
  }

  /// 校验验证码（6 位数字）。
  String? _validateCode(String? v) {
    final value = (v ?? '').trim();
    if (value.isEmpty) return '请输入验证码';
    if (!RegExp(r'^\d{6}$').hasMatch(value)) return '验证码为 6 位数字';
    return null;
  }

  /// 启动 60 秒倒计时（发送验证码成功后）。
  void _startResendCountdown() {
    _resendTimer?.cancel();
    setState(() => _resendCountdown = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() {
        _resendCountdown -= 1;
        if (_resendCountdown <= 0) {
          _resendCountdown = 0;
          timer.cancel();
        }
      });
    });
  }

  /// 点击「发送验证码」。
  Future<void> _onSendCode() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    await ref
        .read(registerControllerProvider.notifier)
        .sendCode(
          RegisterForm(
            email: _emailCtrl.text.trim(),
            phone: _phoneCtrl.text.trim(),
            password: _passwordCtrl.text,
            betaCode: _betaCtrl.text.trim(),
          ),
        );
    if (!mounted) return;
    final state = ref.read(registerControllerProvider);
    _maybeShowSnackBar(state.message);
    ref.read(registerControllerProvider.notifier).resetMessage();
    if (state.status == RegisterStatus.awaitingCode) {
      setState(() => _stepTwo = true);
      _startResendCountdown();
    }
  }

  /// 点击「注册」。
  Future<void> _onRegister() async {
    // 重校验第一步字段（防止第二步直接改了第一步的输入后没触发校验）。
    if (!_formKey.currentState!.validate()) return;
    final codeError = _validateCode(_codeCtrl.text);
    if (codeError != null) {
      _maybeShowSnackBar(codeError);
      return;
    }
    FocusScope.of(context).unfocus();
    await ref
        .read(registerControllerProvider.notifier)
        .register(
          RegisterForm(
            email: _emailCtrl.text.trim(),
            phone: _phoneCtrl.text.trim(),
            password: _passwordCtrl.text,
            betaCode: _betaCtrl.text.trim(),
            code: _codeCtrl.text.trim(),
          ),
        );
    if (!mounted) return;
    final state = ref.read(registerControllerProvider);
    _maybeShowSnackBar(state.message);
    ref.read(registerControllerProvider.notifier).resetMessage();
  }

  void _maybeShowSnackBar(String? message) {
    if (message == null || message.isEmpty) return;
    if (!mounted) return;
    final tokens = ref.read(currentTokensProvider);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: tokens.text,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(registerControllerProvider);
    final submitting =
        state.status == RegisterStatus.sendingCode ||
        state.status == RegisterStatus.registering;

    return AccountPageScaffold(
      pageTitle: '注册',
      heading: '创建 LifeScale 账号',
      subtitle: '邮箱用于验证和密码恢复，手机号可配合密码登录；本地记录不依赖账号。',
      tokens: tokens,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AccountStepIndicator(current: _stepTwo ? 2 : 1, tokens: tokens),
            const SizedBox(height: 24),
            _stepTwo
                ? _buildStepTwo(state, tokens)
                : _buildStepOne(state, tokens, submitting),
            const SizedBox(height: 22),
            Divider(color: tokens.cardBorder, height: 1),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('已有账号？', style: TextStyle(color: tokens.muted)),
                TextButton(
                  onPressed: submitting
                      ? null
                      : () => context.pushReplacement('/account/login'),
                  child: const Text('去登录'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ── 第一步：账号信息 ──

  Widget _buildStepOne(
    RegisterState state,
    ToneTokens tokens,
    bool submitting,
  ) {
    final sending = state.status == RegisterStatus.sendingCode;
    final canResend = _resendCountdown <= 0 && !sending;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          controller: _emailCtrl,
          decoration: accountInputDecoration(
            label: '邮箱',
            hint: '用于接收验证邮件和找回密码',
            icon: Icons.mail_outline,
            tokens: tokens,
          ),
          keyboardType: TextInputType.emailAddress,
          autocorrect: false,
          validator: _validateEmail,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _phoneCtrl,
          decoration: accountInputDecoration(
            label: '手机号',
            hint: '11 位中国大陆手机号',
            icon: Icons.phone_outlined,
            tokens: tokens,
          ),
          keyboardType: TextInputType.phone,
          autocorrect: false,
          validator: _validatePhone,
        ),
        Padding(
          padding: const EdgeInsets.only(top: 7, left: 4),
          child: Text(
            '可用于手机号 + 密码登录；暂不支持短信验证码登录。',
            style: TextStyle(color: tokens.muted, fontSize: 12),
          ),
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _passwordCtrl,
          decoration: accountInputDecoration(
            label: '密码',
            hint: '8-20 位，含字母与数字',
            icon: Icons.lock_outline,
            tokens: tokens,
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () {
                setState(() => _obscurePassword = !_obscurePassword);
              },
            ),
          ),
          obscureText: _obscurePassword,
          autocorrect: false,
          validator: _validatePassword,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: _betaCtrl,
          decoration: accountInputDecoration(
            label: '内测码',
            hint: '请输入内测邀请码',
            icon: Icons.card_giftcard_outlined,
            tokens: tokens,
          ),
          autocorrect: false,
          validator: _validateBeta,
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: canResend ? _onSendCode : null,
          icon: sending
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send_outlined),
          label: Text(
            _resendCountdown > 0
                ? '重新发送（$_resendCountdown s）'
                : (sending ? '发送中…' : '发送验证码'),
          ),
          style: FilledButton.styleFrom(
            backgroundColor: tokens.primary,
            minimumSize: const Size.fromHeight(52),
          ),
        ),
      ],
    );
  }

  // ── 第二步：验证码 + 注册 ──

  Widget _buildStepTwo(RegisterState state, ToneTokens tokens) {
    final registering = state.status == RegisterStatus.registering;
    final sending = state.status == RegisterStatus.sendingCode;
    final success =
        state.status == RegisterStatus.success && state.registeredUser != null;
    if (success) {
      return _buildSuccess(state.registeredUser!, tokens);
    }
    final email = _emailCtrl.text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: tokens.cardBorder),
          ),
          child: Text(
            '已向 $email 发送验证邮件，10 分钟内有效',
            style: TextStyle(fontSize: 12, color: tokens.muted),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: _codeCtrl,
                decoration: accountInputDecoration(
                  label: '邮箱验证码',
                  hint: '6 位数字',
                  icon: Icons.pin_outlined,
                  tokens: tokens,
                ),
                keyboardType: TextInputType.number,
                autocorrect: false,
                validator: _validateCode,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 56,
              child: FilledButton(
                onPressed: (_resendCountdown > 0 || sending) ? null : _onSendCode,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: sending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : Text(
                        _resendCountdown > 0 ? '${_resendCountdown}s' : '发送',
                        style: const TextStyle(fontSize: 14),
                      ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        FilledButton.icon(
          onPressed: registering ? null : _onRegister,
          icon: registering
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_circle_outline),
          label: Text(registering ? '注册中…' : '注册'),
          style: FilledButton.styleFrom(
            backgroundColor: tokens.primary,
            minimumSize: const Size.fromHeight(52),
          ),
        ),
        TextButton(
          onPressed: registering ? null : () => setState(() => _stepTwo = false),
          child: const Text('返回修改账号信息'),
        ),
      ],
    );
  }

  /// 注册成功后的账号资料展示。
  Widget _buildSuccess(UserInfo user, ToneTokens tokens) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(Icons.check_circle, color: tokens.success, size: 48),
        const SizedBox(height: 8),
        Center(
          child: Text(
            '注册成功，已登录',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: tokens.text,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: tokens.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: tokens.cardBorder),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _profileRow(
                '昵称',
                user.nickname.isEmpty ? '未设置' : user.nickname,
                tokens,
              ),
              const SizedBox(height: 6),
              _profileRow('邮箱', user.email, tokens),
              const SizedBox(height: 6),
              _profileRow('手机号', user.phone, tokens),
              const SizedBox(height: 6),
              _profileRow(
                '手机号状态',
                user.phoneVerified ? '已验证' : '未完成短信验证，可使用密码登录',
                tokens,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          '本地记录不受影响；下次启动将保持登录态。',
          style: TextStyle(fontSize: 12, color: tokens.muted),
        ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: () => context.pop(true),
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            backgroundColor: tokens.primary,
          ),
          child: const Text('完成'),
        ),
      ],
    );
  }

  Widget _profileRow(String label, String value, ToneTokens tokens) {
    return Row(
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(fontSize: 12, color: tokens.muted),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(fontSize: 13, color: tokens.text),
          ),
        ),
      ],
    );
  }
}
