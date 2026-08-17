import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/service/sync_service.dart' show SyncState;
import '../../../core/theme/design_tokens.dart';
import '../../../core/theme/theme_providers.dart';
import '../../../features/knowledge_base/presentation/vault_browser_widgets.dart'
    show formatBytes;
import '../data/sync_repository.dart';
import '../data/sync_model.dart';
import '../domain/cloud_manifest_tree.dart';
import '../domain/sync_engine.dart';

/// 云同步设置入口页（R-INF-210 / R-144 / R-151）。
///
/// 展示当前同步状态，提供开启入口（跳转 FirstSyncPage 引导）、
/// 立即同步（R-151 手动触发）、关闭入口。
class SyncSettingsPage extends ConsumerStatefulWidget {
  const SyncSettingsPage({super.key});

  @override
  ConsumerState<SyncSettingsPage> createState() => _SyncSettingsPageState();
}

class _SyncSettingsPageState extends ConsumerState<SyncSettingsPage> {
  SyncState? _state;
  SyncCloudStatus? _cloudStatus;
  SyncRunStatus _runStatus = const SyncRunStatus();
  bool _nowSyncing = false;
  bool _subscribed = false;
  bool _loggedIn = false;
  // 云端文件清单（v0.4.1+ 云端文件区）
  SyncManifest? _cloudManifest;
  bool _manifestLoading = false;
  String? _manifestError;
  String _cloudDir = '';

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    final results = await Future.wait<dynamic>([
      ref.read(syncServiceProvider).loadState(),
      if (token != null)
        ref.read(syncRepositoryProvider).getStatus(accessToken: token)
      else
        Future<SyncCloudStatus?>.value(null),
    ]);
    final s = results[0] as SyncState;
    final cloud = results[1] as SyncCloudStatus?;
    if (!mounted) return;
    setState(() {
      _state = s;
      _cloudStatus = cloud;
      _loggedIn = token != null;
    });
    // 订阅 SyncEngine 状态（已开启且已登录时引擎才在 AppShell 启动）
    if (s.enabled && _loggedIn && !_subscribed) {
      _subscribed = true;
      ref.read(syncEngineProvider).subscribe((status) {
        if (mounted) setState(() => _runStatus = status);
      });
    }
    // 已开启时并行拉取云端文件清单（云端文件区）
    if (s.enabled && _loggedIn) {
      await _loadCloudManifest();
    }
  }

  /// 拉取云端文件清单（GET /sync/manifest）。
  Future<void> _loadCloudManifest() async {
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    if (token == null) return;
    if (mounted) {
      setState(() {
        _manifestLoading = true;
        _manifestError = null;
      });
    }
    final manifest = await ref
        .read(syncRepositoryProvider)
        .getManifest(accessToken: token);
    if (!mounted) return;
    setState(() {
      _manifestLoading = false;
      if (manifest == null) {
        _manifestError = '云端文件读取失败，请检查网络后重试';
      } else {
        _cloudManifest = manifest;
        // 当前浏览目录可能已不存在（清单刷新后），回退到根
        if (_cloudDir.isNotEmpty &&
            !CloudManifestTree(manifest).containsDir(_cloudDir)) {
          _cloudDir = '';
        }
      }
    });
  }

  /// 手动触发一次同步（R-151 立即同步）。
  Future<void> _runSyncNow() async {
    if (_nowSyncing) return;
    final tokenStore = ref.read(secureTokenStoreProvider);
    final token = await tokenStore.getAccessToken();
    if (token == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录后再操作')),
      );
      return;
    }
    setState(() => _nowSyncing = true);
    try {
      updateCachedAccessToken(token);
      final engine = ref.read(syncEngineProvider);
      final ok = await engine.runOnce();
      if (!mounted) return;
      if (ok) {
        await _loadCloudManifest();
      }
      if (!mounted) return;
      final message = ok
          ? '同步完成，已是最新'
          : switch (engine.status.phase) {
              'waiting-network' => '网络不可用，稍后会自动重试',
              _ => '同步未完成，请稍后重试',
            };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    } finally {
      if (mounted) setState(() => _nowSyncing = false);
    }
  }

  /// 关闭云同步确认弹窗（两选项 + 清除二次确认）。
  Future<void> _showDisableDialog() async {
    final tokens = ref.read(currentTokensProvider);
    bool clearCloud = false;
    bool confirmed = false;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('关闭云同步'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('关闭后本地文件不受影响。请选择云端数据的处理方式：',
                    style: TextStyle(fontSize: 13, height: 1.5)),
                const SizedBox(height: 12),
                RadioListTile<bool>(
                  value: false,
                  groupValue: clearCloud,
                  title: const Text('仅停止同步'),
                  subtitle: const Text('云端数据保留，再次开启可恢复'),
                  onChanged: (v) => setDialogState(() => clearCloud = v ?? false),
                ),
                RadioListTile<bool>(
                  value: true,
                  groupValue: clearCloud,
                  title: const Text('停止并清除云端数据'),
                  subtitle: const Text('不可恢复，本机文件不受影响'),
                  onChanged: (v) => setDialogState(() { clearCloud = v ?? true; confirmed = false; }),
                ),
                if (clearCloud) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: DesignTokens.error.withValues(alpha: 0.08),
                      border: Border.all(color: DesignTokens.error.withValues(alpha: 0.4)),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('清除后：云端全部文件、版本历史与删除标记将被删除，且不可恢复。',
                            style: TextStyle(fontSize: 12, height: 1.5)),
                        CheckboxListTile(
                          value: confirmed,
                          onChanged: (v) => setDialogState(() => confirmed = v ?? false),
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: const Text('我确认清除，且理解不可恢复', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
            FilledButton(
              onPressed: (clearCloud && !confirmed)
                  ? null
                  : () => Navigator.of(ctx).pop(true),
              style: FilledButton.styleFrom(
                backgroundColor: clearCloud ? DesignTokens.error : tokens.primary,
              ),
              child: Text(clearCloud ? '确认清除并关闭' : '停止同步'),
            ),
          ],
        ),
      ),
    );
    if (result != true) return;
    await _performDisable(clearCloud);
  }

  Future<void> _performDisable(bool clearCloud) async {
    final repo = ref.read(syncRepositoryProvider);
    final tokenStore = ref.read(secureTokenStoreProvider);
    final syncService = ref.read(syncServiceProvider);
    final token = await tokenStore.getAccessToken();
    if (token == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先登录后再操作')),
      );
      return;
    }
    final result = await repo.disableSync(accessToken: token, clearCloud: clearCloud);
    if (!mounted) return;
    switch (result) {
      case DisableSuccess():
        // 清本地队列与状态，回到未开启
        await syncService.clearQueue();
        await syncService.saveState(const SyncState(enabled: false, vaultId: '', cursor: ''));
        if (!mounted) return;
        setState(() => _state = const SyncState(enabled: false, vaultId: '', cursor: ''));
        await _loadState();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.cleared ? '云同步已关闭，云端数据已清除' : '云同步已关闭，云端数据已保留')),
        );
      case DisableError():
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(result.message.isNotEmpty ? result.message : '关闭失败，请稍后重试')),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    // 同步偏好按账号隔离存储（重新登录同一账号可恢复）；未登录时无论本地
    // 偏好如何都不展示"已开启"状态，避免出现"未登录却显示已同步"的矛盾。
    final enabled = (_state?.enabled ?? false) && _loggedIn;
    return Scaffold(
      backgroundColor: DesignTokens.bg,
      appBar: AppBar(
        backgroundColor: DesignTokens.bg,
        elevation: 0,
        title: const Text('云同步'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          children: [
            _statusCard(tokens, enabled),
            const SizedBox(height: 16),
            if (!enabled)
              FilledButton.icon(
                onPressed: () async {
                  final opened = await context.push('/settings/sync/first');
                  if (opened == true && mounted) _loadState();
                },
                icon: const Icon(Icons.cloud_outlined),
                label: const Text('开启云同步'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: tokens.primary),
              )
            else ...[
              FilledButton.icon(
                onPressed: _nowSyncing ? null : _runSyncNow,
                icon: _nowSyncing
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.sync),
                label: Text(_nowSyncing ? '正在同步…' : '立即同步'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50), backgroundColor: tokens.primary),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _showDisableDialog,
                icon: const Icon(Icons.power_settings_new),
                label: const Text('关闭云同步'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  foregroundColor: DesignTokens.error,
                  side: const BorderSide(color: Color(0x55C0504D)),
                ),
              ),
            ],
            if (enabled) ...[
              const SizedBox(height: 16),
              _cloudFilesSection(tokens),
            ],
            const SizedBox(height: 16),
            _safetyCard(tokens),
          ],
        ),
      ),
    );
  }

  /// 云端文件区：展示云端清单（内嵌，四态：加载/失败/空/列表）。
  Widget _cloudFilesSection(ToneTokens tokens) {
    final manifest = _cloudManifest;
    final tree = manifest == null ? null : CloudManifestTree(manifest);
    final fileCount = tree?.fileCount ?? 0;
    final totalSize = tree?.totalSize ?? 0;
    final summary = manifest == null
        ? '云端文件'
        : '云端文件 · $fileCount 个文件 · ${formatBytes(totalSize)}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                summary,
                style: TextStyle(color: tokens.text, fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.refresh, size: 18),
              color: tokens.muted,
              tooltip: '刷新云端文件',
              onPressed: _manifestLoading ? null : _loadCloudManifest,
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (_manifestLoading)
          _cloudCard(
            tokens,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 22),
              child: Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              ),
            ),
          )
        else if (_manifestError != null)
          _cloudCard(
            tokens,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 14),
              child: Row(
                children: [
                  Icon(Icons.error_outline, size: 20, color: tokens.muted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _manifestError!,
                      style: TextStyle(color: tokens.muted, fontSize: 12),
                    ),
                  ),
                  TextButton(
                    onPressed: _loadCloudManifest,
                    child: const Text('重试', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ),
          )
        else if (tree == null || fileCount == 0)
          _cloudCard(
            tokens,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Column(
                children: [
                  Icon(Icons.cloud_off_outlined, size: 36, color: tokens.muted),
                  const SizedBox(height: 10),
                  Text(
                    '云端还没有文件',
                    style: TextStyle(color: tokens.text, fontSize: 14, fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '开启云同步后，知识库文件会自动备份到这里',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.muted, fontSize: 12),
                  ),
                ],
              ),
            ),
          )
        else
          _cloudCard(
            tokens,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _cloudBreadcrumb(tokens, tree),
                ..._cloudDirRows(tokens, tree),
              ],
            ),
          ),
      ],
    );
  }

  Widget _cloudCard(ToneTokens tokens, {required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      child: child,
    );
  }

  /// 面包屑常驻显示：根目录显示"我的云端"，进入子目录后为
  /// "我的云端 > 目录名 > …"——避免点击文件夹时路径突然出现。
  Widget _cloudBreadcrumb(ToneTokens tokens, CloudManifestTree tree) {
    final crumbs = CloudManifestTree.breadcrumbs(_cloudDir);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < crumbs.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => setState(() => _cloudDir = crumbs[i]),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                    child: Text(
                      i == 0 ? '我的云端' : crumbs[i].split('/').last,
                      style: TextStyle(
                        color: i == crumbs.length - 1 ? tokens.text : tokens.muted,
                        fontSize: 12,
                        fontWeight: i == crumbs.length - 1 ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _cloudDirRows(ToneTokens tokens, CloudManifestTree tree) {
    final rows = <Widget>[];
    for (final dir in tree.childDirs(_cloudDir)) {
      rows.add(_cloudRow(
        tokens,
        icon: Icons.folder_outlined,
        name: dir.split('/').last,
        onTap: () => setState(() => _cloudDir = dir),
      ));
    }
    for (final f in tree.childFiles(_cloudDir)) {
      final meta = [
        formatBytes(f.size),
        if (f.updatedAt != null) _cloudRelativeTime(f.updatedAt!),
      ].join(' · ');
      rows.add(_cloudRow(
        tokens,
        icon: _cloudFileIcon(f.mediaType),
        name: f.path.split('/').last,
        meta: meta,
      ));
    }
    return rows;
  }

  Widget _cloudRow(
    ToneTokens tokens, {
    required IconData icon,
    required String name,
    String? meta,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: DesignTokens.primarySoft,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: tokens.primary, size: 19),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: tokens.text, fontSize: 14, fontWeight: FontWeight.w800),
                  ),
                  if (meta != null) ...[
                    const SizedBox(height: 2),
                    Text(meta, style: TextStyle(color: tokens.muted, fontSize: 11)),
                  ],
                ],
              ),
            ),
            if (onTap != null) Icon(Icons.chevron_right, size: 19, color: tokens.muted),
          ],
        ),
      ),
    );
  }

  static IconData _cloudFileIcon(String mediaType) {
    final t = mediaType.toLowerCase();
    if (t.contains('markdown') || t.contains('text')) return Icons.description_outlined;
    if (t.contains('image')) return Icons.image_outlined;
    if (t.contains('pdf')) return Icons.picture_as_pdf_outlined;
    return Icons.attach_file;
  }

  /// 相对时间（与知识库 _relativeTime 规则一致：刚刚/X分钟前/X小时前/X天前/日期）。
  String _cloudRelativeTime(DateTime time) {
    final delta = DateTime.now().difference(time);
    if (delta.inMinutes < 1) return '刚刚';
    if (delta.inMinutes < 60) return '${delta.inMinutes}分钟前';
    if (delta.inHours < 24) return '${delta.inHours}小时前';
    if (delta.inDays < 30) return '${delta.inDays}天前';
    return '${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')}';
  }

  Widget _statusCard(ToneTokens tokens, bool enabled) {
    final phaseText = _phaseText(_runStatus.phase);
    final metaParts = <String>[];
    if (enabled) {
      metaParts.add(_formatSyncTime(_runStatus.lastSyncAt));
      if (_runStatus.pendingCount > 0) metaParts.add('待上传 ${_runStatus.pendingCount} 项');
      if (_runStatus.conflictCount > 0) metaParts.add('冲突 ${_runStatus.conflictCount} 项');
      if (_runStatus.quotaLimit > 0) {
        metaParts.add('${_formatBytes(_runStatus.quotaUsed)} / ${_formatBytes(_runStatus.quotaLimit)}');
      }
    }
    return GestureDetector(
      onTap: _runStatus.conflictCount > 0
        ? () => ref.read(cloudConflictOpenSignalProvider.notifier).state++
        : null,
      child: Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          color: DesignTokens.surface,
          border: Border.all(color: tokens.cardBorder),
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [BoxShadow(color: DesignTokens.shadowColor, blurRadius: 20, offset: Offset(0, 8))],
        ),
        child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: DesignTokens.primarySoft,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              enabled ? Icons.check_circle_outline : Icons.cloud_outlined,
              color: tokens.primary,
              size: 26,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      enabled
                          ? '云同步已开启'
                          : !_loggedIn
                              ? '云同步未开启'
                              : _cloudStatus?.currentDeviceEnabled == true
                                  ? '本设备同步状态待恢复'
                                  : _cloudStatus?.accountState == 'CLOUD_READY'
                                      ? '云端已有同步数据，本设备未开启'
                                      : '云同步未开启',
                      style: TextStyle(color: tokens.text, fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    if (enabled) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: _phaseColor(_runStatus.phase).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          phaseText,
                          style: TextStyle(color: _phaseColor(_runStatus.phase), fontSize: 11, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  enabled
                      ? (metaParts.isNotEmpty ? metaParts.join(' · ') : '自动同步运行中（每 60 秒检查一次）')
                      : !_loggedIn
                          ? '登录账号后可开启云同步，安全备份你的本地数据。'
                          : _cloudStatus?.currentDeviceEnabled == true
                              ? '服务端保留了本设备的开启记录，请点击下方按钮重新校验本地与云端基线。'
                              : _cloudStatus?.accountState == 'CLOUD_READY'
                                  ? '账号云端仓库已建立；开启本设备后会先安全比较本地与云端文件。'
                                  : '开启后将先分析本地与云端状态，再由你选择处理方式。',
                  style: TextStyle(color: tokens.muted, fontSize: 12, height: 1.5),
                ),
              ],
            ),
            ),
            if (_runStatus.conflictCount > 0)
              Icon(Icons.chevron_right, color: tokens.muted),
          ],
        ),
      ),
    );
  }

  String _phaseText(String phase) {
    switch (phase) {
      case 'syncing':
        return '同步中';
      case 'waiting-network':
        return '等待网络';
      case 'error-retryable':
        return '可重试错误';
      case 'conflict-pending':
        return '冲突待处理';
      case 'paused':
        return '已暂停';
      case 'idle':
        // idle 表示引擎未在运行，不等价于"全部同步完成"
        return '空闲';
      default:
        return '状态未知';
    }
  }

  Color _phaseColor(String phase) {
    switch (phase) {
      case 'error-retryable':
        return const Color(0xFFE6A23C);
      case 'conflict-pending':
        return DesignTokens.error;
      case 'waiting-network':
        return const Color(0xFF3B82F6);
      default:
        return const Color(0xFF34A853);
    }
  }

  String _formatSyncTime(int? lastSyncAt) {
    if (lastSyncAt == null) return '尚未同步';
    final diff = DateTime.now().millisecondsSinceEpoch - lastSyncAt;
    if (diff < 60000) return '刚刚同步';
    if (diff < 3600000) return '${(diff ~/ 60000)} 分钟前同步';
    final d = DateTime.fromMillisecondsSinceEpoch(lastSyncAt);
    return '最近同步 ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var idx = 0;
    var val = bytes.toDouble();
    while (val >= 1024 && idx < units.length - 1) {
      val /= 1024;
      idx++;
    }
    return '${val.toStringAsFixed(idx == 0 ? 0 : 1)} ${units[idx]}';
  }

  Widget _safetyCard(ToneTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: DesignTokens.primarySoft.withValues(alpha: 0.25),
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.shield_outlined, size: 18, color: tokens.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '云端采用加密传输与服务端静态加密。服务端具备读取和恢复数据的能力，'
              '以便跨设备恢复。关闭同步不会删除本机文件。',
              style: TextStyle(color: tokens.muted, fontSize: 12, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }
}
