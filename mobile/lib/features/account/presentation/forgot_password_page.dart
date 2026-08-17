import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/theme/theme_providers.dart';
import 'account_ui.dart';
import '../data/account_repository.dart';

/// 忘记密码页（R-135 邮箱重置）：两步表单。
///
/// 第一步：邮箱 + [发送重置邮件]（防账号枚举：统一"已发送"文案）；
/// 第二步：重置令牌 + 新密码 + [重置密码]。
class ForgotPasswordPage extends ConsumerStatefulWidget {
  const ForgotPasswordPage({super.key});

  @override
  ConsumerState<ForgotPasswordPage> createState() =>
      _ForgotPasswordPageState();
}

class _ForgotPasswordPageState extends ConsumerState<ForgotPasswordPage> {
  final GlobalKey<FormState> _requestFormKey = GlobalKey<FormState>();
  final GlobalKey<FormState> _confirmFormKey = GlobalKey<FormState>();
  final TextEditingController _emailCtrl = TextEditingController();
  final TextEditingController _tokenCtrl = TextEditingController();
  final TextEditingController _newPwdCtrl = TextEditingController();
  final TextEditingController _confirmPwdCtrl = TextEditingController();

  bool _stepTwo = false;
  bool _busy = false;
  bool _obscure = true;

  /// 重发倒计时（秒）。>0 时禁用发送按钮。
  int _resendCountdown = 0;
  Timer? _resendTimer;

  /// 启动 60 秒倒计时（发送成功后）。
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

  @override
  void dispose() {
    _resendTimer?.cancel();
    _emailCtrl.dispose();
    _tokenCtrl.dispose();
    _newPwdCtrl.dispose();
    _confirmPwdCtrl.dispose();
    super.dispose();
  }

  String? _validateEmail(String? v) {
    final value = (v ?? '').trim();
    if (value.isEmpty) return '请输入邮箱';
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value)) {
      return '邮箱格式不正确';
    }
    return null;
  }

  String? _validatePassword(String? v) {
    final value = v ?? '';
    if (value.isEmpty) return '请输入新密码';
    if (value.length < 8 || value.length > 20) return '密码长度需 8-20 位';
    if (!RegExp(r'[A-Za-z]').hasMatch(value) ||
        !RegExp(r'\d').hasMatch(value)) {
      return '密码需含字母和数字';
    }
    return null;
  }

  Future<void> _sendRequest() async {
    if (!(_requestFormKey.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    final repo = ref.read(accountRepositoryProvider);
    final result = await repo.requestPasswordReset(
      email: _emailCtrl.text.trim(),
    );
    setState(() => _busy = false);
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(result.displayMessage)));
    _startResendCountdown();
    setState(() => _stepTwo = true);
  }

  Future<void> _confirmReset() async {
    if (!(_confirmFormKey.currentState?.validate() ?? false)) return;
    if (_newPwdCtrl.text != _confirmPwdCtrl.text) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('两次输入的新密码不一致')));
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(accountRepositoryProvider);
    final result = await repo.confirmPasswordReset(
      resetToken: _tokenCtrl.text.trim(),
      newPassword: _newPwdCtrl.text,
    );
    setState(() => _busy = false);
    if (!mounted) return;
    switch (result) {
      case SimpleSuccess(:final message):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message ?? '密码已重置，请使用新密码登录')),
        );
        context.pop();
      case SimpleError(:final message):
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    return AccountPageScaffold(
      pageTitle: '找回密码',
      heading: _stepTwo ? '设置新密码' : '通过注册邮箱找回',
      subtitle: '即使你使用手机号登录，也需要通过已验证的注册邮箱恢复密码。',
      tokens: tokens,
      child: _stepTwo ? _buildConfirm(tokens) : _buildRequest(tokens),
    );
  }

  Widget _buildRequest(tokens) => Form(
    key: _requestFormKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '输入注册邮箱',
          style: TextStyle(
            color: tokens.text,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '无论该邮箱是否已注册，都将显示相同结果以保护账号安全。',
          style: TextStyle(fontSize: 12, color: tokens.muted),
        ),
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: TextFormField(
                controller: _emailCtrl,
                decoration: accountInputDecoration(
                  label: '注册邮箱',
                  hint: 'name@example.com',
                  icon: Icons.mail_outline,
                  tokens: tokens,
                ),
                keyboardType: TextInputType.emailAddress,
                validator: _validateEmail,
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              height: 56,
              child: FilledButton(
                onPressed: (_busy || _resendCountdown > 0) ? null : _sendRequest,
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: _busy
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
      ],
    ),
  );

  Widget _buildConfirm(tokens) => Form(
    key: _confirmFormKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '设置新密码',
          style: TextStyle(
            color: tokens.text,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          '请查收邮件，复制 10 分钟内有效的一次性重置令牌。',
          style: TextStyle(fontSize: 12, color: tokens.muted),
        ),
        const SizedBox(height: 18),
        TextFormField(
          controller: _tokenCtrl,
          decoration: accountInputDecoration(
            label: '重置令牌',
            hint: '邮件中的一次性令牌',
            icon: Icons.key_outlined,
            tokens: tokens,
          ),
          validator: (v) =>
              (v == null || v.trim().isEmpty) ? '请输入重置令牌' : null,
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _newPwdCtrl,
          decoration: accountInputDecoration(
            label: '新密码',
            icon: Icons.lock_outline,
            tokens: tokens,
            suffixIcon: IconButton(
              icon: Icon(
                _obscure
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              onPressed: () => setState(() => _obscure = !_obscure),
            ),
          ),
          obscureText: _obscure,
          validator: _validatePassword,
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _confirmPwdCtrl,
          decoration: accountInputDecoration(
            label: '确认新密码',
            icon: Icons.lock_reset_outlined,
            tokens: tokens,
          ),
          obscureText: _obscure,
          validator: (v) =>
              (v == null || v.isEmpty) ? '请再次输入新密码' : null,
        ),
        const SizedBox(height: 22),
        SizedBox(
          width: double.infinity,
            child: FilledButton(
              onPressed: _busy ? null : _confirmReset,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('重置密码'),
          ),
        ),
      ],
    ),
  );
}
