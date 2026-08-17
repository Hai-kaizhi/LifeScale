import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/providers.dart';
import '../../core/service/api_exception.dart';
import '../../core/service/sync_service.dart';
import '../../core/theme/design_tokens.dart';
import '../../core/theme/theme_providers.dart';
import '../account/data/account_repository.dart';
import '../account/domain/register_state.dart';
import '../knowledge_base/presentation/trash_controller.dart';
import '../sync/data/sync_repository.dart';

class MinePage extends ConsumerStatefulWidget {
  const MinePage({super.key});

  @override
  ConsumerState<MinePage> createState() => _MinePageState();
}

class _MinePageState extends ConsumerState<MinePage> {
  bool? _loggedIn;
  UserInfo? _user;
  bool _profileUnavailable = false;
  bool _deletingAccount = false;

  @override
  void initState() {
    super.initState();
    _refreshAuthState();
  }

  Future<void> _refreshAuthState() async {
    final tokenStore = ref.read(secureTokenStoreProvider);
    final token = await tokenStore.getAccessToken();
    if (!mounted) return;
    if (token == null || token.isEmpty) {
      setState(() {
        _loggedIn = false;
        _user = null;
        _profileUnavailable = false;
      });
      return;
    }

    setState(() {
      _loggedIn = true;
      _profileUnavailable = false;
    });
    final result = await ref
        .read(accountRepositoryProvider)
        .getCurrentUser(accessToken: token);
    if (!mounted) return;
    switch (result) {
      case LoginSuccess(:final user):
        setState(() {
          _user = user;
          _profileUnavailable = false;
        });
      case LoginError(:final code):
        if (_isAuthExpired(code)) {
          // 令牌已失效（登录过期/无效）：清凭据并降级为未登录，
          // 展示登录入口（本地记录不受影响，允许不登录继续使用）。
          await tokenStore.clear();
          updateCachedAccessToken(null);
          if (!mounted) return;
          setState(() {
            _loggedIn = false;
            _user = null;
            _profileUnavailable = false;
          });
        } else {
          // 非鉴权错误（网络/服务端）：保留登录态，提示资料暂时无法加载，
          // 卡片可点击跳转登录页或重试。
          setState(() {
            _user = null;
            _profileUnavailable = true;
          });
        }
    }
  }

  /// 判断错误码是否为登录态失效（40101/40102/40103）。
  bool _isAuthExpired(int code) {
    return code == ResultCode.unauthorized ||
        code == ResultCode.tokenInvalid ||
        code == ResultCode.tokenExpired;
  }

  Future<void> _logout() async {
    final engine = ref.read(syncEngineProvider);
    engine.stop();
    engine.updateAccessToken(null);
    final tokenStore = ref.read(secureTokenStoreProvider);
    final repo = ref.read(accountRepositoryProvider);
    final token = await tokenStore.getAccessToken();
    if (token != null && token.isNotEmpty) {
      await repo.logout(accessToken: token);
    }
    await tokenStore.clear();
    updateCachedAccessToken(null);
    if (!mounted) return;
    setState(() {
      _loggedIn = false;
      _user = null;
      _profileUnavailable = false;
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('已退出登录，本地记录不受影响')));
  }

  Future<void> _deleteAccount() async {
    if (_deletingAccount) return;
    setState(() => _deletingAccount = true);

    final tokenStore = ref.read(secureTokenStoreProvider);
    final token = await tokenStore.getAccessToken();
    if (token == null || token.isEmpty) {
      if (mounted) {
        setState(() => _deletingAccount = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('登录状态已失效，请重新登录后再试')));
      }
      return;
    }

    final result = await ref
        .read(syncRepositoryProvider)
        .deleteAccount(accessToken: token);
    if (!mounted) return;
    switch (result) {
      case SyncSimpleOk():
        final engine = ref.read(syncEngineProvider);
        engine.stop();
        engine.updateAccessToken(null);
        final syncService = ref.read(syncServiceProvider);
        final currentState = await syncService.loadState();
        await syncService.saveState(
          SyncState(
            enabled: false,
            vaultId: currentState.vaultId,
            cursor: currentState.cursor,
          ),
        );
        await tokenStore.clear();
        updateCachedAccessToken(null);
        if (!mounted) return;
        setState(() {
          _deletingAccount = false;
          _loggedIn = false;
          _user = null;
          _profileUnavailable = false;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('账号已注销，本机文件和回收站已保留')));
      case SyncSimpleError(:final message):
        setState(() => _deletingAccount = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final loggedIn = _loggedIn == true;
    return Scaffold(
      backgroundColor: DesignTokens.bg,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _refreshAuthState,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
            children: [
              Text(
                '我的',
                style: TextStyle(
                  color: tokens.text,
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 16),
              _accountCard(tokens, loggedIn),
              const SizedBox(height: 22),
              if (loggedIn) ...[
                _section('账号与安全', tokens, [
                  _tile(
                    Icons.person_outline,
                    '个人资料',
                    '昵称、邮箱与手机号',
                    tokens,
                    () async {
                      await context.push('/account/profile');
                      if (mounted) _refreshAuthState();
                    },
                  ),
                  _tile(
                    Icons.devices_outlined,
                    '登录设备',
                    '查看与撤销其他设备',
                    tokens,
                    () => context.push('/account/sessions'),
                  ),
                  _tile(
                    Icons.lock_outline,
                    '修改密码',
                    '修改后其他设备需重新登录',
                    tokens,
                    () => context.push('/account/change-password'),
                  ),
                ]),
                const SizedBox(height: 18),
              ],
              _section('本地数据', tokens, [
                _tile(
                  Icons.cloud_outlined,
                  '云同步',
                  '在桌面与手机间同步文件',
                  tokens,
                  () => context.push('/settings/sync'),
                ),
                _tile(
                  Icons.delete_outline,
                  '回收站',
                  '删除项保留 30 天，可恢复',
                  tokens,
                  () {
                    ref.read(trashControllerProvider.notifier).load();
                    context.push('/trash');
                  },
                ),
                _tile(
                  Icons.ios_share_outlined,
                  '数据与导出',
                  '导出、分享与本地缓存维护',
                  tokens,
                  () => context.push('/data-export'),
                ),
              ]),
              const SizedBox(height: 18),
              _section('其他', tokens, [
                _tile(
                  Icons.info_outline,
                  '关于 LifeScale',
                  'v0.5.0 · 本地优先个人记录工具',
                  tokens,
                  () => context.push('/about'),
                ),
              ]),
              if (loggedIn) ...[
                const SizedBox(height: 18),
                OutlinedButton.icon(
                  onPressed: _confirmLogout,
                  icon: const Icon(Icons.logout),
                  label: const Text('退出登录'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                    foregroundColor: DesignTokens.error,
                    side: const BorderSide(color: Color(0x55C0504D)),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton.icon(
                  onPressed: _deletingAccount ? null : _confirmDeleteAccount,
                  icon: _deletingAccount
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.delete_forever_outlined),
                  label: Text(_deletingAccount ? '正在注销…' : '注销账号'),
                  style: TextButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    foregroundColor: DesignTokens.error,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _accountCard(ToneTokens tokens, bool loggedIn) {
    if (_loggedIn == null) {
      return _cardShell(
        tokens,
        const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (!loggedIn) {
      return _cardShell(
        tokens,
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _avatar(tokens, null),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '登录 LifeScale',
                        style: TextStyle(
                          color: tokens.text,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '管理账号资料与登录设备；本地记录不依赖账号。',
                        style: TextStyle(
                          color: tokens.muted,
                          fontSize: 12,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: () async {
                await context.push('/account/login');
                if (mounted) _refreshAuthState();
              },
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(50),
                backgroundColor: tokens.primary,
              ),
              child: const Text('登录'),
            ),
            TextButton(
              onPressed: () async {
                await context.push('/account/register');
                if (mounted) _refreshAuthState();
              },
              child: const Text('还没有账号？去注册'),
            ),
          ],
        ),
      );
    }

    final title = _user?.nickname.isNotEmpty == true
        ? _user!.nickname
        : 'LifeScale 用户';
    return _cardShell(
      tokens,
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(tokens, title),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: tokens.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  _profileUnavailable
                      ? '账号资料加载失败，点击重新登录'
                      : (_user?.email ?? '正在加载账号资料…'),
                  style: TextStyle(
                    color: _profileUnavailable
                        ? DesignTokens.error
                        : tokens.muted,
                    fontSize: 12,
                  ),
                ),
                if (_user?.phone.isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  Text(
                    _user!.phone,
                    style: TextStyle(color: tokens.muted, fontSize: 12),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: '个人资料',
            onPressed: () async {
              if (_profileUnavailable) {
                // 资料加载失败：去登录页重新登录（允许返回，本地记录不受影响）
                await context.push('/account/login');
              } else {
                await context.push('/account/profile');
              }
              if (mounted) _refreshAuthState();
            },
            icon: Icon(_profileUnavailable ? Icons.login : Icons.chevron_right),
          ),
        ],
      ),
    );
  }

  Widget _avatar(ToneTokens tokens, String? title) => Container(
    width: 52,
    height: 52,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: DesignTokens.primarySoft,
      borderRadius: BorderRadius.circular(16),
    ),
    child: title == null
        ? Icon(Icons.person_outline, color: tokens.primary, size: 28)
        : Text(
            title.characters.first.toUpperCase(),
            style: TextStyle(
              color: tokens.primary,
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),
  );

  Widget _cardShell(ToneTokens tokens, Widget child) => Container(
    constraints: const BoxConstraints(minHeight: 96),
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(
      color: DesignTokens.surface,
      border: Border.all(color: tokens.cardBorder),
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [
        BoxShadow(
          color: DesignTokens.shadowColor,
          blurRadius: 20,
          offset: Offset(0, 8),
        ),
      ],
    ),
    child: child,
  );

  Widget _section(String title, ToneTokens tokens, List<Widget> children) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Text(
              title,
              style: TextStyle(
                color: tokens.muted,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: DesignTokens.surface,
              border: Border.all(color: tokens.cardBorder),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Column(
              children: [
                for (var index = 0; index < children.length; index++) ...[
                  children[index],
                  if (index < children.length - 1)
                    Divider(height: 1, indent: 58, color: tokens.cardBorder),
                ],
              ],
            ),
          ),
        ],
      );

  Widget _tile(
    IconData icon,
    String title,
    String subtitle,
    ToneTokens tokens,
    VoidCallback onTap,
  ) => ListTile(
    minTileHeight: 68,
    leading: Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: DesignTokens.primarySoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(icon, color: tokens.primary, size: 20),
    ),
    title: Text(
      title,
      style: TextStyle(color: tokens.text, fontWeight: FontWeight.w600),
    ),
    subtitle: Text(
      subtitle,
      style: TextStyle(color: tokens.muted, fontSize: 12),
    ),
    trailing: Icon(Icons.chevron_right, color: tokens.muted),
    onTap: onTap,
  );

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('确定退出当前账号？退出后本地记录不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('退出'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _logout();
  }

  Future<void> _confirmDeleteAccount() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('注销账号'),
        content: const Text(
          '注销后，全部设备将立即退出，云端文件、版本历史、冲突和删除记录将被清除。'
          '本机文件与本地回收站会保留。此操作不可恢复，确定继续吗？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: FilledButton.styleFrom(backgroundColor: DesignTokens.error),
            child: const Text('确认注销'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _deleteAccount();
  }
}
