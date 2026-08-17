import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/service/sync_service.dart';
import '../../sync/data/sync_model.dart';
import '../../sync/data/sync_repository.dart';

class VersionHistoryPage extends ConsumerStatefulWidget {
  const VersionHistoryPage({required this.relativePath, super.key});
  final String relativePath;

  @override
  ConsumerState<VersionHistoryPage> createState() => _VersionHistoryPageState();
}

class _VersionHistoryPageState extends ConsumerState<VersionHistoryPage> {
  bool _loading = true;
  String? _error;
  SyncFileBaseline? _baseline;
  List<VersionEntry> _versions = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    final service = ref.read(syncServiceProvider);
    final baseline = await service.getBaseline(widget.relativePath);
    if (token == null || baseline == null) {
      if (mounted) {
        setState(() { _loading = false; _error = token == null
          ? '登录已失效，请重新登录后查看历史版本。' : '此文件尚未建立云端对象映射，请先完成一次同步。'; });
      }
      return;
    }
    final history = await ref.read(syncRepositoryProvider).listVersions(
      accessToken: token, objectId: baseline.objectId);
    if (!mounted) return;
    setState(() {
      _baseline = baseline;
      _versions = history?.versions ?? const [];
      _loading = false;
      if (history == null) _error = '版本历史加载失败，请检查网络后重试。';
    });
  }

  Future<void> _restore(VersionEntry version) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('恢复这个历史版本？'),
      content: Text('将恢复 ${_formatTime(version.gmtCreate)} 的版本（${_formatBytes(version.size)}），并覆盖当前文件。'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('恢复并覆盖')),
      ],
    ));
    if (confirmed != true || _baseline == null) return;
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    if (token == null) return;
    final repo = ref.read(syncRepositoryProvider);
    final result = await repo.rollback(accessToken: token, objectId: _baseline!.objectId,
      targetVersionNo: version.versionNo, mutationId: 'rollback:${DateTime.now().microsecondsSinceEpoch}');
    if (result is SyncSimpleError) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result.message)));
      }
      return;
    }
    final history = await repo.listVersions(accessToken: token, objectId: _baseline!.objectId);
    final current = history?.versions.where((item) => item.current).firstOrNull;
    if (current == null) return;
    try {
      final bytes = await repo.downloadContent(accessToken: token, objectId: _baseline!.objectId,
        versionNo: current.versionNo);
      final service = ref.read(syncServiceProvider);
      await service.applyRemoteChange(kind: 'UPSERT', path: widget.relativePath,
        contentBytes: bytes, contentHash: current.contentHash);
      await service.upsertBaseline(SyncFileBaseline(normalizedPath: widget.relativePath,
        objectId: _baseline!.objectId, serverVersion: current.versionNo, baselineHash: current.contentHash));
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('历史版本已恢复')));
      }
      await _load();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('云端已回滚，但本机刷新失败，请立即同步重试')));
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('历史版本')),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _error != null
      ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(_error!, textAlign: TextAlign.center), const SizedBox(height: 12),
          OutlinedButton(onPressed: _load, child: const Text('重试')),
        ]))
      : ListView(padding: const EdgeInsets.all(18), children: [
          Card(child: Padding(padding: const EdgeInsets.all(18), child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.relativePath.split('/').last,
                style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
              const SizedBox(height: 6),
              Text('共 ${_versions.length} 个版本 · 保留最近 90 天'),
              const Divider(height: 28),
              ..._versions.map((version) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Row(children: [
                  Text(_formatTime(version.gmtCreate)),
                  if (version.current) ...[const SizedBox(width: 8), const Chip(label: Text('当前内容'))],
                ]),
                subtitle: Text(_formatBytes(version.size)),
                trailing: version.current ? null : IconButton(
                  tooltip: '恢复并覆盖当前文件', icon: const Icon(Icons.restore_outlined),
                  onPressed: () => _restore(version),
                ),
              )),
            ],
          ))),
          const Padding(padding: EdgeInsets.all(28), child: Center(child: Text('没有更多历史版本'))),
        ]),
  );
}

String _formatTime(String raw) {
  final date = DateTime.tryParse(raw)?.toLocal();
  if (date == null) return raw;
  return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')} '
    '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

String _formatBytes(int bytes) => bytes < 1024 ? '$bytes B' : '${(bytes / 1024).toStringAsFixed(1)} KB';
