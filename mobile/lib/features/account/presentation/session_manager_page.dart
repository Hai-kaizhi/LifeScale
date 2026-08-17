import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/theme/theme_providers.dart';
import '../data/account_repository.dart';

/// 登录设备管理页（R-139 会话列表与多端撤销）。
///
/// 列出本人当前及其他登录会话；当前会话单独标记（通过退出结束）；
/// 撤销其他会话需二次确认；目标已过期撤销幂等成功。
class SessionManagerPage extends ConsumerStatefulWidget {
  const SessionManagerPage({super.key});

  @override
  ConsumerState<SessionManagerPage> createState() => _SessionManagerPageState();
}

class _SessionManagerPageState extends ConsumerState<SessionManagerPage> {
  List<SessionItem> _sessions = [];
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    if (token == null || token.isEmpty) return;
    setState(() => _loading = true);
    final result = await ref.read(accountRepositoryProvider).listSessions(accessToken: token);
    setState(() {
      _sessions = result;
      _loading = false;
    });
  }

  Future<void> _revoke(SessionItem item) async {
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    if (token == null) return;
    final result = await ref.read(accountRepositoryProvider).revokeSession(
          accessToken: token,
          jti: item.jti,
        );
    if (!mounted) return;
    final msg = result is SimpleSuccess ? (result.message ?? '已撤销') : (result as SimpleError).message;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _load();
  }

  Future<void> _revokeOthers() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('撤销全部其他设备'),
        content: const Text('其他设备下次刷新时将被要求重新登录。确定？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('确定')),
        ],
      ),
    );
    if (confirmed != true) return;
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    if (token == null) return;
    final result = await ref.read(accountRepositoryProvider).revokeOtherSessions(accessToken: token);
    if (!mounted) return;
    final msg = result is SimpleSuccess ? (result.message ?? '已撤销') : (result as SimpleError).message;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAF7),
        elevation: 0,
        title: Text('登录设备', style: TextStyle(color: tokens.text)),
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: tokens.text),
          onPressed: () => context.pop(),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.delete_sweep_outlined, color: tokens.muted),
            tooltip: '撤销全部其他设备',
            onPressed: _revokeOthers,
          ),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _sessions.isEmpty
                ? Center(child: Text('点击右上角刷新', style: TextStyle(color: tokens.muted)))
                : ListView.separated(
                    itemCount: _sessions.length,
                    separatorBuilder: (_, __) => Divider(color: tokens.cardBorder, height: 1),
                    itemBuilder: (context, index) {
                      final s = _sessions[index];
                      return ListTile(
                        leading: Icon(s.isCurrent ? Icons.phone_android : Icons.devices, color: tokens.muted),
                        title: Text('${s.deviceId} · ${s.platform}', style: TextStyle(color: tokens.text)),
                        subtitle: Text(
                          '状态：${s.status} · 活动：${s.gmtActive.isNotEmpty ? s.gmtActive : "—"}',
                          style: TextStyle(fontSize: 12, color: tokens.muted),
                        ),
                        trailing: s.isCurrent
                            ? const Chip(label: Text('本设备'))
                            : TextButton(
                                onPressed: () => _revoke(s),
                                child: const Text('撤销', style: TextStyle(color: Colors.red)),
                              ),
                      );
                    },
                  ),
      ),
    );
  }
}
