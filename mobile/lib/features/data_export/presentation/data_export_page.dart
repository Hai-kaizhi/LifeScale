import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/providers.dart';
import '../data/cache_rebuild_service.dart';
import '../data_export_providers.dart';
import '../domain/export_models.dart';

class DataExportPage extends ConsumerStatefulWidget {
  const DataExportPage({super.key});

  @override
  ConsumerState<DataExportPage> createState() => _DataExportPageState();
}

class _DataExportPageState extends ConsumerState<DataExportPage> {
  bool _exporting = false;
  double _exportProgress = 0;
  CancellationToken? _exportToken;
  CacheRebuildState _rebuild = const CacheRebuildState();
  StreamSubscription<CacheRebuildState>? _rebuildSubscription;
  Timer? _rebuildDelay;
  DateTime? _rebuildShownAt;
  CacheRebuildState? _pendingRebuild;

  @override
  void dispose() {
    _rebuildSubscription?.cancel();
    _rebuildDelay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = ref.watch(prefsStoreProvider);
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('数据与导出')),
      body: ListTileTheme(
        data: ListTileThemeData(
          titleTextStyle: TextStyle(
            color: colors.onSurface,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
          subtitleTextStyle: TextStyle(
            color: colors.onSurfaceVariant,
            fontSize: 12,
            height: 1.35,
          ),
        ),
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const _SectionTitle('导出与分享'),
            ListTile(
              leading: const Icon(Icons.folder_zip_outlined),
              title: const Text('导出文档库副本'),
              subtitle: Text(
                _exporting
                    ? '正在生成 ${(100 * _exportProgress).round()}%'
                    : '标准 ZIP，可在其他位置长期保存',
              ),
              trailing: _exporting
                  ? IconButton(
                      tooltip: '取消',
                      onPressed: _exportToken?.cancel,
                      icon: const Icon(Icons.close),
                    )
                  : const Icon(Icons.chevron_right),
              onTap: _exporting ? null : _exportVault,
            ),
            if (_exporting) LinearProgressIndicator(value: _exportProgress),
            ListTile(
              leading: const Icon(Icons.share_outlined),
              title: const Text('分享文件'),
              subtitle: const Text('从文档库选择文件并选择分享格式'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push('/data-export/file-picker'),
            ),
            SwitchListTile(
              secondary: const Icon(Icons.source_outlined),
              title: const Text('分享时标注来源'),
              subtitle: const Text('在纯文本等产物末尾标注 LifeScale 与文件路径'),
              value: prefs.shareSourceEnabled,
              onChanged: (value) async {
                await prefs.setShareSourceEnabled(value);
                if (mounted) setState(() {});
              },
            ),
            const _SectionTitle('缓存维护'),
            ListTile(
              leading: const Icon(Icons.refresh),
              title: const Text('重建缓存'),
              subtitle: Text(
                _rebuild.running
                    ? '${_rebuild.processed}/${_rebuild.total}，旧缓存仍可使用'
                    : '重新生成日历投影和搜索索引，不修改文档',
              ),
              trailing: _rebuild.running
                  ? IconButton(
                      tooltip: '取消',
                      onPressed: _cancelRebuild,
                      icon: const Icon(Icons.close),
                    )
                  : const Icon(Icons.chevron_right),
              onTap: _rebuild.running ? null : _startRebuild,
            ),
            if (_rebuild.running)
              LinearProgressIndicator(
                value: _rebuild.total == 0 ? null : _rebuild.progress,
              ),
            if (_rebuild.abnormalFiles.isNotEmpty)
              ExpansionTile(
                title: Text('异常文件（${_rebuild.abnormalFiles.length}）'),
                children: [
                  for (final path in _rebuild.abnormalFiles)
                    ListTile(dense: true, title: Text(path)),
                ],
              ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('清缓存'),
              subtitle: const Text('清除索引、临时文件与日志；不会删除文档或回收站'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _confirmClearCache,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _exportVault() async {
    final token = CancellationToken();
    setState(() {
      _exportToken = token;
      _exporting = true;
      _exportProgress = 0;
    });
    final fileName =
        'lifescale-vault-${DateFormat('yyyyMMdd').format(DateTime.now())}.zip';
    final result = await ref
        .read(vaultExportServiceProvider)
        .export(
          VaultExportRequest(
            suggestedFileName: fileName,
            cancellationToken: token,
            onProgress: (value) {
              if (mounted) setState(() => _exportProgress = value);
            },
          ),
        );
    if (!mounted) return;
    setState(() {
      _exporting = false;
      _exportToken = null;
    });
    switch (result.status) {
      case OperationStatus.completed:
        _message(
          '导出完成：${result.fileCount} 个文件，${_formatBytes(result.totalBytes)}',
        );
        final prefs = ref.read(prefsStoreProvider);
        if (!prefs.exportNoticeShown) {
          await prefs.markExportNoticeShown();
          if (mounted) {
            await showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('导出完成'),
                content: const Text('v0.4 将提供可选的云同步能力；当前版本仍完全本地运行。'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('知道了'),
                  ),
                ],
              ),
            );
          }
        }
      case OperationStatus.cancelled:
        _message('已取消导出');
      case OperationStatus.failed:
        _message(result.message ?? '导出失败');
    }
  }

  Future<void> _startRebuild() async {
    final service = await ref.read(cacheRebuildServiceProvider.future);
    _rebuildSubscription ??= service.states.listen(_handleRebuildState);
    final result = await service.rebuild();
    if (mounted && result.message != null) _message(result.message!);
  }

  void _handleRebuildState(CacheRebuildState next) {
    if (!mounted) return;
    if (next.running) {
      _pendingRebuild = next;
      if (_rebuildShownAt != null) {
        setState(() => _rebuild = next);
        return;
      }
      _rebuildDelay ??= Timer(const Duration(milliseconds: 50), () {
        _rebuildDelay = null;
        final pending = _pendingRebuild;
        if (!mounted || pending == null || !pending.running) return;
        _rebuildShownAt = DateTime.now();
        setState(() => _rebuild = pending);
      });
      return;
    }
    _pendingRebuild = next;
    _rebuildDelay?.cancel();
    _rebuildDelay = null;
    final shownAt = _rebuildShownAt;
    if (shownAt == null) {
      setState(() => _rebuild = next);
      return;
    }
    final remaining =
        const Duration(milliseconds: 200) - DateTime.now().difference(shownAt);
    if (remaining <= Duration.zero) {
      _rebuildShownAt = null;
      setState(() => _rebuild = next);
    } else {
      Timer(remaining, () {
        if (!mounted) return;
        _rebuildShownAt = null;
        setState(() => _rebuild = _pendingRebuild ?? next);
      });
    }
  }

  Future<void> _cancelRebuild() async {
    final service = await ref.read(cacheRebuildServiceProvider.future);
    service.cancel();
  }

  Future<void> _confirmClearCache() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清缓存？'),
        content: const Text('会清除可重建的索引、临时文件和日志。文档库与回收站内容不会被删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清缓存'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final service = await ref.read(cacheClearServiceProvider.future);
    final result = await service.clear();
    if (mounted) _message(result.message);
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.value);
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 20, 16, 8),
    child: Text(value, style: Theme.of(context).textTheme.titleSmall),
  );
}
