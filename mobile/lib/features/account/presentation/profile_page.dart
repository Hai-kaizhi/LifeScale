import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/theme/design_tokens.dart';
import '../../../core/theme/theme_providers.dart';
import '../data/account_repository.dart';
import '../domain/register_state.dart';

/// 个人资料页：展示模式 + 昵称行内编辑。
///
/// 打开默认展示当前资料（昵称/邮箱/手机号），点昵称行铅笔进入行内编辑；
/// 暂时只允许修改昵称（POST /users/me/profile，1-40 字符），邮箱/手机号只读展示。
/// 资料以服务端为单一真相源：进入页面拉取最新 /users/me，
/// 任何端（移动/桌面/Web）修改后重新拉取即同步（对齐桌面端 SettingsCenterModal）。
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  UserInfo? _user;
  bool _loading = true;
  String? _loadError;

  final _nicknameCtrl = TextEditingController();
  bool _editingNickname = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  @override
  void dispose() {
    _nicknameCtrl.dispose();
    super.dispose();
  }

  Future<String?> _getAccessToken() async {
    return ref.read(secureTokenStoreProvider).getAccessToken();
  }

  Future<void> _loadProfile() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final token = await _getAccessToken();
    if (!mounted) return;
    if (token == null || token.isEmpty) {
      setState(() {
        _loading = false;
        _loadError = '未登录';
      });
      return;
    }
    final result =
        await ref.read(accountRepositoryProvider).getCurrentUser(accessToken: token);
    if (!mounted) return;
    setState(() {
      _loading = false;
      switch (result) {
        case LoginSuccess(:final user):
          _user = user;
        case LoginError(:final message):
          _loadError = message;
      }
    });
  }

  void _startEditNickname() {
    _nicknameCtrl.text = _user?.nickname ?? '';
    setState(() => _editingNickname = true);
  }

  void _cancelEditNickname() {
    setState(() => _editingNickname = false);
  }

  bool get _canSaveNickname {
    final nickname = _nicknameCtrl.text.trim();
    return nickname.isNotEmpty &&
        nickname.length <= 40 &&
        nickname != (_user?.nickname ?? '');
  }

  Future<void> _saveNickname() async {
    if (!_canSaveNickname) return;
    final token = await _getAccessToken();
    if (token == null || token.isEmpty) return;
    setState(() => _saving = true);
    final result = await ref.read(accountRepositoryProvider).updateProfile(
          accessToken: token,
          nickname: _nicknameCtrl.text.trim(),
        );
    if (!mounted) return;
    setState(() => _saving = false);
    switch (result) {
      case ProfileSuccess(:final user):
        // 以服务端响应为准（与桌面端 saveSession 合并行为一致），其它端同步。
        setState(() {
          _user = user;
          _editingNickname = false;
        });
        _showSnack('昵称已更新');
      case ProfileError(:final message):
        _showSnack(message);
    }
  }

  void _showSnack(String message) {
    final tokens = ref.read(currentTokensProvider);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: const TextStyle(color: Colors.white)),
        behavior: SnackBarBehavior.floating,
        backgroundColor: tokens.text,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    return Scaffold(
      backgroundColor: DesignTokens.bg,
      appBar: AppBar(
        backgroundColor: DesignTokens.bg,
        elevation: 0,
        title: Text('个人资料', style: TextStyle(color: tokens.text)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: tokens.text),
          onPressed: () => context.pop(),
        ),
      ),
      body: SafeArea(
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          children: [
            if (_loading)
              const Padding(
                padding: EdgeInsets.only(top: 140),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_loadError != null)
              _errorView(tokens)
            else if (_user != null) ...[
              _headerCard(tokens, _user!),
              const SizedBox(height: 16),
              _profileCard(tokens, _user!),
              const SizedBox(height: 16),
              Text(
                '昵称修改后所有设备同步生效',
                textAlign: TextAlign.center,
                style: TextStyle(color: tokens.muted, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _errorView(ToneTokens tokens) => Padding(
        padding: const EdgeInsets.only(top: 120),
        child: Column(
          children: [
            Icon(Icons.cloud_off_outlined, color: tokens.muted, size: 40),
            const SizedBox(height: 12),
            Text(
              _loadError ?? '加载失败',
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.muted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _loadProfile,
              style: FilledButton.styleFrom(backgroundColor: tokens.primary),
              child: const Text('重试'),
            ),
          ],
        ),
      );

  /// 头部卡片：头像 + 昵称 + 账号编码。
  Widget _headerCard(ToneTokens tokens, UserInfo user) {
    final title = user.nickname.isNotEmpty ? user.nickname : 'LifeScale 用户';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: DesignTokens.shadowColor, blurRadius: 20, offset: Offset(0, 8)),
        ],
      ),
      child: Row(
        children: [
          _avatar(tokens, title),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(color: tokens.text, fontSize: 18, fontWeight: FontWeight.w800),
                ),
                if (user.userCode.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    '账号编码 ${user.userCode}',
                    style: TextStyle(color: tokens.muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatar(ToneTokens tokens, String? title) => Container(
        width: 56,
        height: 56,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: DesignTokens.primarySoft,
          borderRadius: BorderRadius.circular(16),
        ),
        child: title == null
            ? Icon(Icons.person_outline, color: tokens.primary, size: 30)
            : Text(
                title.characters.first.toUpperCase(),
                style: TextStyle(color: tokens.primary, fontSize: 22, fontWeight: FontWeight.w900),
              ),
      );

  /// 资料列表卡片：昵称（可编辑）/ 邮箱 / 手机号。
  Widget _profileCard(ToneTokens tokens, UserInfo user) {
    return Container(
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(color: DesignTokens.shadowColor, blurRadius: 20, offset: Offset(0, 8)),
        ],
      ),
      child: Column(
        children: [
          _nicknameRow(tokens, user),
          _divider(tokens),
          // 邮箱恒为已验证（后端无 emailVerified 字段，对齐桌面端写死标签）。
          _infoRow(tokens, '邮箱', user.email.isNotEmpty ? user.email : '未设置', verified: true),
          _divider(tokens),
          _infoRow(tokens, '手机号', user.phone.isNotEmpty ? user.phone : '未设置', verified: user.phoneVerified),
        ],
      ),
    );
  }

  Widget _divider(ToneTokens tokens) =>
      Divider(height: 1, thickness: 1, color: tokens.cardBorder);

  Widget _nicknameRow(ToneTokens tokens, UserInfo user) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: _editingNickname ? _nicknameEditRow(tokens) : _nicknameViewRow(tokens, user),
      );

  /// 昵称展示行：值 + 铅笔编辑按钮。
  Widget _nicknameViewRow(ToneTokens tokens, UserInfo user) {
    return Row(
      children: [
        _label(tokens, '昵称'),
        Expanded(
          child: Text(
            user.nickname.isNotEmpty ? user.nickname : '未设置',
            style: TextStyle(color: tokens.text, fontSize: 15, fontWeight: FontWeight.w600),
          ),
        ),
        IconButton(
          tooltip: '编辑昵称',
          onPressed: _saving ? null : _startEditNickname,
          icon: Icon(Icons.edit_outlined, size: 20, color: tokens.primary),
        ),
      ],
    );
  }

  /// 昵称编辑行：输入框 + 保存 + 取消（对齐桌面端行内编辑）。
  Widget _nicknameEditRow(ToneTokens tokens) {
    final canSave = _canSaveNickname;
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _nicknameCtrl,
            autofocus: true,
            maxLength: 40,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              hintText: '1-40 个字符',
              hintStyle: const TextStyle(color: DesignTokens.textMuted),
              isDense: true,
              counterText: '',
              filled: true,
              fillColor: DesignTokens.surfaceWarm,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: tokens.cardBorder),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: '保存',
          onPressed: (canSave && !_saving) ? _saveNickname : null,
          icon: _saving
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(Icons.check_circle_outline, size: 28, color: canSave ? DesignTokens.success : tokens.cardBorder),
        ),
        IconButton(
          tooltip: '取消',
          onPressed: _saving ? null : _cancelEditNickname,
          icon: Icon(Icons.cancel_outlined, size: 28, color: tokens.muted),
        ),
      ],
    );
  }

  Widget _label(ToneTokens tokens, String text) => SizedBox(
        width: 72,
        child: Text(text, style: TextStyle(color: tokens.muted, fontSize: 14)),
      );

  /// 只读信息行：标签 + 值 + 验证状态标签。
  Widget _infoRow(ToneTokens tokens, String label, String value,
      {required bool verified}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Row(
        children: [
          _label(tokens, label),
          Expanded(
            child: Text(
              value,
              style: TextStyle(color: tokens.text, fontSize: 15),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          _statusTag(tokens, verified),
        ],
      ),
    );
  }

  Widget _statusTag(ToneTokens tokens, bool verified) {
    final color = verified ? DesignTokens.success : tokens.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: verified
            ? DesignTokens.success.withValues(alpha: 0.12)
            : tokens.cardBorder.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        verified ? '已验证' : '未验证',
        style: TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}
