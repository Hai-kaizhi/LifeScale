import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/theme_providers.dart';
import '../domain/login_state.dart';
import 'account_ui.dart';
import 'login_controller.dart';

class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _identifierCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscurePassword = true;
  bool _handledSuccess = false;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(
      () => ref.read(loginControllerProvider.notifier).reset(),
    );
  }

  @override
  void dispose() {
    _identifierCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  String? _validateIdentifier(String? raw) {
    final value = (raw ?? '').trim();
    if (value.isEmpty) return '请输入邮箱或手机号';
    final email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value);
    final normalizedPhone = value.replaceAll(RegExp(r'[\s-]'), '');
    final phone = RegExp(r'^(?:(?:\+|00)?86)?1[3-9]\d{9}$').hasMatch(normalizedPhone);
    if (!email && !phone) return '请输入正确的邮箱或手机号';
    return null;
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    FocusScope.of(context).unfocus();
    await ref.read(loginControllerProvider.notifier).login(
      LoginForm(
        identifier: _identifierCtrl.text.trim(),
        password: _passwordCtrl.text,
      ),
    );
  }

  void _consumeState(LoginState state) {
    if (state.message == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(state.message!)));
      ref.read(loginControllerProvider.notifier).resetMessage();
      if (state.status == LoginStatus.success && !_handledSuccess) {
        _handledSuccess = true;
        context.pop(true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(loginControllerProvider);
    final loggingIn = state.status == LoginStatus.loggingIn;
    if (state.message != null) _consumeState(state);

    return AccountPageScaffold(
      pageTitle: '登录',
      heading: '欢迎回来',
      subtitle: '使用邮箱或手机号配合密码登录；本地记录不依赖账号。',
      tokens: tokens,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextFormField(
              controller: _identifierCtrl,
              decoration: accountInputDecoration(
                label: '邮箱或手机号',
                hint: 'name@example.com / 13812345678',
                icon: Icons.person_outline,
                tokens: tokens,
              ),
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              validator: _validateIdentifier,
            ),
            const SizedBox(height: 14),
            TextFormField(
              controller: _passwordCtrl,
              decoration: accountInputDecoration(
                label: '密码',
                icon: Icons.lock_outline,
                tokens: tokens,
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () => setState(
                    () => _obscurePassword = !_obscurePassword,
                  ),
                ),
              ),
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              validator: (value) => (value ?? '').isEmpty ? '请输入密码' : null,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '暂不支持手机号验证码登录',
                    style: TextStyle(color: tokens.muted, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: () => context.push('/account/forgot-password'),
                  child: const Text('忘记密码？'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: loggingIn ? null : _submit,
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
                backgroundColor: tokens.primary,
              ),
              child: loggingIn
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('登录'),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('还没有账号？', style: TextStyle(color: tokens.muted)),
                TextButton(
                  onPressed: () => context.pushReplacement('/account/register'),
                  child: const Text('去注册'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
