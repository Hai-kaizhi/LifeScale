import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/theme/theme_providers.dart';
import '../data/account_repository.dart';

/// 修改密码页（R-136 校验原密码）：原密码 + 新密码 + 确认 + [修改密码]。
///
/// 成功后其他设备会话失效需重新登录（后端处理）；原密码错误不改密码。
class ChangePasswordPage extends ConsumerStatefulWidget {
  const ChangePasswordPage({super.key});

  @override
  ConsumerState<ChangePasswordPage> createState() =>
      _ChangePasswordPageState();
}

class _ChangePasswordPageState extends ConsumerState<ChangePasswordPage> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _oldPwdCtrl = TextEditingController();
  final TextEditingController _newPwdCtrl = TextEditingController();
  final TextEditingController _confirmPwdCtrl = TextEditingController();

  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _oldPwdCtrl.dispose();
    _newPwdCtrl.dispose();
    _confirmPwdCtrl.dispose();
    super.dispose();
  }

  String? _validatePassword(String? v, {String label = '新密码'}) {
    final value = v ?? '';
    if (value.isEmpty) return '请输入$label';
    if (value.length < 8 || value.length > 20) return '$label长度需 8-20 位';
    if (!RegExp(r'[A-Za-z]').hasMatch(value) ||
        !RegExp(r'\d').hasMatch(value)) {
      return '$label需含字母和数字';
    }
    return null;
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_newPwdCtrl.text != _confirmPwdCtrl.text) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('两次输入的新密码不一致')));
      return;
    }
    final tokenStore = ref.read(secureTokenStoreProvider);
    final accessToken = await tokenStore.getAccessToken();
    if (!mounted) return;
    if (accessToken == null || accessToken.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录后再修改密码')),
      );
      return;
    }
    setState(() => _busy = true);
    final repo = ref.read(accountRepositoryProvider);
    final result = await repo.changePassword(
      accessToken: accessToken,
      oldPassword: _oldPwdCtrl.text,
      newPassword: _newPwdCtrl.text,
    );
    setState(() => _busy = false);
    if (!mounted) return;
    switch (result) {
      case SimpleSuccess(:final message):
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(message ?? '密码修改成功，其他设备需重新登录')),
        );
        _oldPwdCtrl.clear();
        _newPwdCtrl.clear();
        _confirmPwdCtrl.clear();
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
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAF7),
        elevation: 0,
        title: Text('修改密码', style: TextStyle(color: tokens.text)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: tokens.text),
          onPressed: () => context.pop(),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
          child: Form(
            key: _formKey,
            child: ListView(
              children: [
                TextFormField(
                  controller: _oldPwdCtrl,
                  decoration: const InputDecoration(
                    labelText: '原密码',
                    border: OutlineInputBorder(),
                  ),
                  obscureText: _obscure,
                  validator: (v) =>
                      (v == null || v.isEmpty) ? '请输入原密码' : null,
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _newPwdCtrl,
                  decoration: InputDecoration(
                    labelText: '新密码',
                    border: const OutlineInputBorder(),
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
                  validator: (v) => _validatePassword(v),
                ),
                const SizedBox(height: 14),
                TextFormField(
                  controller: _confirmPwdCtrl,
                  decoration: const InputDecoration(
                    labelText: '确认新密码',
                    border: OutlineInputBorder(),
                  ),
                  obscureText: _obscure,
                  validator: (v) =>
                      (v == null || v.isEmpty) ? '请再次输入新密码' : null,
                ),
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _busy ? null : _submit,
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('修改密码'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
