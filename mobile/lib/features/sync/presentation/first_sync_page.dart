import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/service/api_exception.dart';
import '../../../core/service/sync_service.dart'
    show SyncFileBaseline, SyncQueueEntry, SyncService, SyncState;
import '../../../core/storage/app_paths.dart';
import '../../../core/theme/design_tokens.dart';
import '../../../core/theme/theme_providers.dart';
import '../../data_export/data_export_providers.dart';
import '../../knowledge_base/presentation/knowledge_base_controller.dart';
import '../data/sync_model.dart';
import '../data/sync_repository.dart';
import 'sync_messages.dart';

/// 首次同步引导页（类 Notion/iCloud 引导式）。
///
/// 流程：① 数据处理说明同意 → ② 分析中 → ③ 三选项卡片选择 → ④ 确认执行。
class FirstSyncPage extends ConsumerStatefulWidget {
  const FirstSyncPage({super.key});

  @override
  ConsumerState<FirstSyncPage> createState() => _FirstSyncPageState();
}

enum _Stage { consent, analyzing, options, running, done }

class _FirstSyncPageState extends ConsumerState<FirstSyncPage> {
  _Stage _stage = _Stage.consent;
  AnalysisInfo? _analysis;
  String? _selected;
  String? _error;
  String _accessToken = '';

  @override
  void initState() {
    super.initState();
    _loadToken();
  }

  Future<void> _loadToken() async {
    final token = await ref.read(secureTokenStoreProvider).getAccessToken();
    if (!mounted) return;
    setState(() => _accessToken = token ?? '');
  }

  Future<void> _runAnalysis() async {
    final syncService = ref.read(syncServiceProvider);
    final repo = ref.read(syncRepositoryProvider);
    setState(() {
      _stage = _Stage.analyzing;
      _error = null;
    });
    final entries = await syncService.scanLocalManifest();
    final result = await repo.analyze(
      accessToken: _accessToken,
      localEntries: entries,
    );
    if (!mounted) return;
    if (result is AnalysisError) {
      setState(() {
        _error = mapSyncErrorMessage(result.code, result.message);
        _stage = _Stage.consent;
      });
      return;
    }
    final info = (result as AnalysisSuccess).analysis;
    setState(() {
      _analysis = info;
      _selected = info.suggestedPath == 'ALREADY_SYNCED'
          ? null
          : info.suggestedPath;
      _stage = _Stage.options;
    });
  }

  Future<void> _confirm() async {
    if (_selected == null || _analysis == null) return;
    final syncService = ref.read(syncServiceProvider);
    final repo = ref.read(syncRepositoryProvider);
    setState(() {
      _stage = _Stage.running;
      _error = null;
    });

    // 上传路径：遍历本地文件逐个上传到对象存储。
    if (_selected == 'UPLOAD') {
      final manifest = await syncService.scanLocalManifest();
      int uploaded = 0;
      for (final entry in manifest) {
        if (!mounted) return;
        final bytes = await File(
          '${AppPaths.vaultRoot.path}/${entry.path.replaceAll('/', Platform.pathSeparator)}',
        ).readAsBytes();
        try {
          final upload = await repo.uploadFile(
            accessToken: _accessToken,
            entry: entry,
            content: bytes,
          );
          if (upload is UploadError) {
            if (!mounted) return;
            setState(() {
              _error = '上传失败（${entry.path}）。已上传 $uploaded 个文件，本地仓库未受影响。';
              _stage = _Stage.options;
            });
            return;
          }
          final committed = (upload as UploadSuccess).info;
          await syncService.upsertBaseline(
            SyncFileBaseline(
              normalizedPath: entry.path,
              objectId: committed.objectId,
              serverVersion: committed.versionNo,
              baselineHash: committed.contentHash.isEmpty
                  ? entry.contentHash
                  : committed.contentHash,
            ),
          );
          uploaded++;
        } on ApiException catch (e) {
          if (!mounted) return;
          setState(() {
            _error = mapSyncErrorMessage(e.code, e.message);
            _stage = _Stage.options;
          });
          return;
        }
      }
    } else {
      final error = await _executeRestoreOrMerge(syncService, repo, _selected!);
      if (error != null) {
        if (!mounted) return;
        setState(() {
          _error = error;
          _stage = _Stage.options;
        });
        return;
      }
    }

    final result = await repo.commitBaseline(
      accessToken: _accessToken,
      path: _selected!,
      mutationId: 'baseline:${DateTime.now().millisecondsSinceEpoch}',
    );
    if (!mounted) return;
    if (result is SyncSimpleError) {
      setState(() {
        _error = mapSyncErrorMessage(result.code, result.message);
        _stage = _Stage.options;
      });
      return;
    }
    // 拉取真实 cursor（后端 commitBaseline 已把 cursor 设为当前 headRev）
    String cursor = '0';
    String vaultId = 'enabled';
    final vaultResult = await repo.getVault(accessToken: _accessToken);
    if (vaultResult case VaultSuccess(:final vault)) {
      cursor = vault.cursor.isNotEmpty ? vault.cursor : '0';
      vaultId = vault.vaultId;
    }
    // 推进本地同步状态（用真实 revision cursor，不是占位串）
    await syncService.saveState(
      SyncState(enabled: true, vaultId: vaultId, cursor: cursor),
    );
    if (!mounted) return;
    if (_selected == 'RESTORE' || _selected == 'MERGE') {
      // RESTORE/MERGE 直接原子写入活动仓库，不会经过知识库控制器的
      // 日常写操作。同步成功后主动重建可派生缓存并刷新文件树，确保用户
      // 无需重启或切换账号即可立即看到刚恢复的文件。
      try {
        final cacheRebuild = await ref.read(cacheRebuildServiceProvider.future);
        await cacheRebuild.rebuild();
      } catch (_) {
        // 派生缓存可随时重建，失败不能阻断已校验并落盘的恢复结果。
      }
      await ref.read(knowledgeBaseControllerProvider.notifier).loadRoot();
      if (!mounted) return;
    }
    // 注入 token 到全局缓存并启动 SyncEngine（增量同步循环）
    updateCachedAccessToken(_accessToken);
    final engine = ref.read(syncEngineProvider);
    engine.updateAccessToken(_accessToken);
    engine.start();
    setState(() => _stage = _Stage.done);
  }

  Future<String?> _executeRestoreOrMerge(
    SyncService syncService,
    SyncRepository repo,
    String mode,
  ) async {
    final cloud = await repo.getManifest(accessToken: _accessToken);
    if (cloud == null) return '无法读取云端文件清单，请检查网络后重试。';
    final local = await syncService.scanLocalManifest();
    final localByPath = {for (final entry in local) entry.path: entry};
    final remoteByPath = {for (final entry in cloud.files) entry.path: entry};

    for (final remote in cloud.files) {
      final localEntry = localByPath[remote.path];
      if (localEntry?.contentHash == remote.contentHash) {
        await syncService.upsertBaseline(
          SyncFileBaseline(
            normalizedPath: remote.path,
            objectId: remote.objectId,
            serverVersion: remote.versionNo,
            baselineHash: remote.contentHash,
            lastSourceDeviceId: remote.sourceDeviceId ?? '',
          ),
        );
        continue;
      }
      if (mode == 'MERGE' && localEntry != null) {
        final file = File(AppPaths.resolveVaultPath(localEntry.path));
        final mutationId =
            'initial-conflict:${DateTime.now().microsecondsSinceEpoch}';
        await syncService.enqueueChange(
          SyncQueueEntry(
            mutationId: mutationId,
            path: localEntry.path,
            operation: 'UPLOAD',
            contentHash: localEntry.contentHash,
            size: localEntry.size,
            status: 'PENDING',
            objectId: remote.objectId,
            baseVersion: 0,
            baselineHash: remote.contentHash,
          ),
        );
        final result = await repo.uploadFile(
          accessToken: _accessToken,
          entry: localEntry,
          content: await file.readAsBytes(),
          objectId: remote.objectId,
          baseVersion: 0,
          mutationId: mutationId,
        );
        if (result is UploadError && result.code == 40924) {
          await syncService.markConflict(mutationId, result.message);
        } else if (result is UploadError) {
          return '冲突候选保全失败（${remote.path}）：${result.message}';
        }
        await syncService.upsertBaseline(
          SyncFileBaseline(
            normalizedPath: remote.path,
            objectId: remote.objectId,
            serverVersion: remote.versionNo,
            baselineHash: remote.contentHash,
            lastSourceDeviceId: remote.sourceDeviceId ?? '',
          ),
        );
        continue;
      }
      try {
        final bytes = await repo.downloadContent(
          accessToken: _accessToken,
          objectId: remote.objectId,
          versionNo: remote.versionNo,
        );
        await syncService.applyRemoteChange(
          kind: 'UPSERT',
          path: remote.path,
          contentBytes: bytes,
          contentHash: remote.contentHash,
        );
        await syncService.upsertBaseline(
          SyncFileBaseline(
            normalizedPath: remote.path,
            objectId: remote.objectId,
            serverVersion: remote.versionNo,
            baselineHash: remote.contentHash,
            lastSourceDeviceId: remote.sourceDeviceId ?? '',
          ),
        );
      } catch (_) {
        return '恢复失败（${remote.path}），原文件保持不变。';
      }
    }

    for (final directory in cloud.directories) {
      await syncService.applyRemoteChange(kind: 'DIR_UPSERT', path: directory);
    }
    for (final localEntry in local) {
      if (remoteByPath.containsKey(localEntry.path)) continue;
      if (mode == 'RESTORE') {
        await syncService.applyRemoteChange(
          kind: 'DELETE',
          path: localEntry.path,
        );
      } else {
        final bytes = await File(
          AppPaths.resolveVaultPath(localEntry.path),
        ).readAsBytes();
        final result = await repo.uploadFile(
          accessToken: _accessToken,
          entry: localEntry,
          content: bytes,
        );
        if (result is UploadError) {
          return '上传本机文件失败（${localEntry.path}）：${result.message}';
        }
        final info = (result as UploadSuccess).info;
        await syncService.upsertBaseline(
          SyncFileBaseline(
            normalizedPath: localEntry.path,
            objectId: info.objectId,
            serverVersion: info.versionNo,
            baselineHash: info.contentHash.isEmpty
                ? localEntry.contentHash
                : info.contentHash,
          ),
        );
      }
    }
    if (mode == 'RESTORE') {
      final expectedPaths = <String>[
        ...cloud.directories,
        ...cloud.files.map((entry) => entry.path),
      ];
      await syncService.pruneLocalOnlyEmptyDirs(expectedPaths);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    return Scaffold(
      backgroundColor: DesignTokens.bg,
      appBar: AppBar(
        backgroundColor: DesignTokens.bg,
        elevation: 0,
        title: const Text('开启云同步'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            if (_stage == _Stage.running) return;
            if (_stage == _Stage.done) {
              context.pop(true);
            } else {
              context.pop();
            }
          },
        ),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
          children: [
            _hero(tokens),
            const SizedBox(height: 18),
            if (_error != null) ...[
              _errorCard(tokens, _error!),
              const SizedBox(height: 14),
            ],
            ..._stageContent(tokens),
          ],
        ),
      ),
    );
  }

  Widget _hero(ToneTokens tokens) {
    return Column(
      children: [
        Container(
          width: 64,
          height: 64,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: DesignTokens.primarySoft,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Icon(
            Icons.cloud_done_outlined,
            color: tokens.primary,
            size: 34,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          '把你的记录安全同步到云端',
          style: TextStyle(
            color: tokens.text,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '在桌面与手机间连续使用同一套文件，新设备登录后即可恢复。',
          textAlign: TextAlign.center,
          style: TextStyle(color: tokens.muted, fontSize: 13, height: 1.5),
        ),
      ],
    );
  }

  List<Widget> _stageContent(ToneTokens tokens) {
    switch (_stage) {
      case _Stage.consent:
        return [
          _safetyNotice(tokens),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _runAnalysis,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              backgroundColor: tokens.primary,
            ),
            child: const Text('同意并开始分析'),
          ),
        ];
      case _Stage.analyzing:
        return [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(child: CircularProgressIndicator()),
          ),
          Center(
            child: Text(
              '正在分析本地与云端状态，分析期间不会上传任何文件正文……',
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.muted, fontSize: 13, height: 1.5),
            ),
          ),
        ];
      case _Stage.options:
      case _Stage.running:
        return _optionsContent(tokens);
      case _Stage.done:
        return [
          _successCard(tokens),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: () => context.pop(true),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
              backgroundColor: tokens.primary,
            ),
            child: const Text('完成'),
          ),
        ];
    }
  }

  List<Widget> _optionsContent(ToneTokens tokens) {
    final summary = _analysis?.summary;
    if (summary == null) return const [];
    return [
      _statsRow(tokens, summary),
      const SizedBox(height: 16),
      if (summary.conflict > 0) ...[
        _conflictNotice(tokens, summary.conflict),
        const SizedBox(height: 14),
      ],
      ...[
        'UPLOAD',
        'RESTORE',
        'MERGE',
      ].map((k) => _optionCard(tokens, k, summary)),
      const SizedBox(height: 16),
      _impactNotice(tokens),
      const SizedBox(height: 18),
      FilledButton(
        onPressed: _selected == null || _stage == _Stage.running
            ? null
            : _confirm,
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(50),
          backgroundColor: tokens.primary,
        ),
        child: _stage == _Stage.running
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white,
                ),
              )
            : Text(_confirmLabel(summary)),
      ),
    ];
  }

  Widget _statsRow(ToneTokens tokens, AnalysisSummary s) {
    return Row(
      children: [
        Expanded(child: _stat(tokens, '本地', s.localCount, false)),
        const SizedBox(width: 8),
        Expanded(child: _stat(tokens, '云端', s.remoteCount, false)),
        const SizedBox(width: 8),
        Expanded(child: _stat(tokens, '相同', s.same, false)),
        const SizedBox(width: 8),
        Expanded(child: _stat(tokens, '冲突', s.conflict, s.conflict > 0)),
      ],
    );
  }

  Widget _stat(ToneTokens tokens, String label, int value, bool danger) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        children: [
          Text(
            '$value',
            style: TextStyle(
              color: danger ? DesignTokens.error : tokens.text,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(label, style: TextStyle(color: tokens.muted, fontSize: 11)),
        ],
      ),
    );
  }

  Widget _optionCard(ToneTokens tokens, String kind, AnalysisSummary s) {
    final meta = syncPathMeta[kind]!;
    final enabled = _analysis!.optionsEnabled(kind);
    final selected = _selected == kind;
    final recommended = _analysis!.suggestedPath == kind;
    final count = _pathCount(kind, s);
    return Opacity(
      opacity: enabled ? 1.0 : 0.45,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: selected ? DesignTokens.primarySoft : DesignTokens.surface,
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            onTap: enabled && _stage != _Stage.running
                ? () => setState(() => _selected = kind)
                : null,
            borderRadius: BorderRadius.circular(14),
            child: Container(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
              decoration: BoxDecoration(
                border: Border.all(
                  color: selected ? tokens.primary : tokens.cardBorder,
                  width: selected ? 1.8 : 1,
                ),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: DesignTokens.primarySoft,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      _pathIcon(kind),
                      color: tokens.primary,
                      size: 22,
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
                              meta.label,
                              style: TextStyle(
                                color: tokens.text,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (recommended) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: DesignTokens.primarySoft,
                                  border: Border.all(color: tokens.primary),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '推荐',
                                  style: TextStyle(
                                    color: tokens.primary,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          meta.impact,
                          style: TextStyle(
                            color: tokens.muted,
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (count != null) ...[
                    const SizedBox(width: 8),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '$count',
                          style: TextStyle(
                            color: tokens.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '个文件',
                          style: TextStyle(color: tokens.muted, fontSize: 11),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  IconData _pathIcon(String kind) {
    switch (kind) {
      case 'UPLOAD':
        return Icons.cloud_upload_outlined;
      case 'RESTORE':
        return Icons.cloud_download_outlined;
      case 'MERGE':
        return Icons.merge_outlined;
      default:
        return Icons.cloud_outlined;
    }
  }

  int? _pathCount(String kind, AnalysisSummary s) {
    switch (kind) {
      case 'UPLOAD':
        return s.localOnly + s.same + s.conflict;
      case 'RESTORE':
        return s.remoteOnly + s.same + s.conflict;
      case 'MERGE':
        return s.localOnly + s.remoteOnly + s.conflict;
      default:
        return null;
    }
  }

  String _confirmLabel(AnalysisSummary s) {
    switch (_selected) {
      case 'UPLOAD':
        return '上传 ${s.localCount} 个文件';
      case 'RESTORE':
        return '恢复 ${s.remoteCount} 个文件';
      case 'MERGE':
        return '开始合并';
      default:
        return '确认';
    }
  }

  Widget _safetyNotice(ToneTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: DesignTokens.primarySoft.withValues(alpha: 0.3),
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: tokens.muted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '开启后，本机仓库的文件（Markdown、图片、附件等）将通过加密传输保存到云端。'
              '服务端具备读取和恢复数据的能力，以便跨设备恢复；本地记录始终优先可用。',
              style: TextStyle(color: tokens.muted, fontSize: 12, height: 1.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _impactNotice(ToneTokens tokens) {
    final text = _selected == 'UPLOAD'
        ? '将用本机文件覆盖云端，云端原有内容会被本机版本取代。'
        : _selected == 'RESTORE'
        ? '将用云端文件覆盖本机，本机原有内容会被云端版本取代。'
        : _selected == 'MERGE'
        ? '保留双方内容，相同文件跳过，仅本地或仅云端的文件互相补齐，冲突文件保留双方。'
        : '请选择一种处理方式。';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        style: TextStyle(color: tokens.muted, fontSize: 12, height: 1.5),
      ),
    );
  }

  Widget _conflictNotice(ToneTokens tokens, int count) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DesignTokens.error.withValues(alpha: 0.08),
        border: Border.all(color: DesignTokens.error.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_outlined,
            size: 18,
            color: DesignTokens.error,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '$count 个文件双方内容不同，不会被自动覆盖，将保留双方版本并标记为冲突待处理。',
              style: TextStyle(color: tokens.text, fontSize: 12, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }

  Widget _errorCard(ToneTokens tokens, String message) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DesignTokens.error.withValues(alpha: 0.08),
        border: Border.all(color: DesignTokens.error.withValues(alpha: 0.4)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 18, color: DesignTokens.error),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: tokens.text, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _successCard(ToneTokens tokens) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        border: Border.all(color: tokens.cardBorder),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: [
          Icon(Icons.check_circle, color: tokens.primary, size: 40),
          const SizedBox(height: 12),
          Text(
            '同步已开启',
            style: TextStyle(
              color: tokens.text,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '云端基线已建立，本机文件已纳入同步。增量同步已启动，后续变更会自动收敛。',
            textAlign: TextAlign.center,
            style: TextStyle(color: tokens.muted, fontSize: 12, height: 1.5),
          ),
        ],
      ),
    );
  }
}

/// AnalysisOptions 便捷扩展：按 kind 判断是否可选。
extension OptionsEnabled on AnalysisInfo {
  bool optionsEnabled(String kind) {
    switch (kind) {
      case 'UPLOAD':
        return options.upload;
      case 'RESTORE':
        return options.restore;
      case 'MERGE':
        return options.merge;
      default:
        return false;
    }
  }
}
