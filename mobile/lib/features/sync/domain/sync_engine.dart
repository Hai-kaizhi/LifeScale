import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/service/sync_service.dart';
import 'package:lifescale_mobile/features/sync/data/sync_model.dart';
import 'package:lifescale_mobile/features/sync/data/sync_repository.dart';

import 'network_guard.dart';

/// 同步运行状态（v0.4.1 R-151 派生）。
class SyncRunStatus {
  final String
  phase; // idle/syncing/waiting-network/error-retryable/conflict-pending/paused
  final int pendingCount;
  final int conflictCount;
  final int lastSyncRev;
  final int? lastSyncAt;
  final String? lastError;
  final int quotaUsed;
  final int quotaLimit;

  const SyncRunStatus({
    this.phase = 'idle',
    this.pendingCount = 0,
    this.conflictCount = 0,
    this.lastSyncRev = 0,
    this.lastSyncAt,
    this.lastError,
    this.quotaUsed = 0,
    this.quotaLimit = 0,
  });

  SyncRunStatus copyWith({
    String? phase,
    int? pendingCount,
    int? conflictCount,
    int? lastSyncRev,
    int? lastSyncAt,
    String? lastError,
    int? quotaUsed,
    int? quotaLimit,
  }) => SyncRunStatus(
    phase: phase ?? this.phase,
    pendingCount: pendingCount ?? this.pendingCount,
    conflictCount: conflictCount ?? this.conflictCount,
    lastSyncRev: lastSyncRev ?? this.lastSyncRev,
    lastSyncAt: lastSyncAt ?? this.lastSyncAt,
    lastError: lastError ?? this.lastError,
    quotaUsed: quotaUsed ?? this.quotaUsed,
    quotaLimit: quotaLimit ?? this.quotaLimit,
  );
}

/// 同步运行循环（v0.4.1 R-145/R-147）：增量上传 + 增量拉取的发动机。
///
/// - 上传循环：消费 pending 队列 → uploadFile → 成功后 markConfirmed。
/// - 拉取循环：定时轮询（不超过 60 秒）+ 上传后触发 → getChanges → 下载应用 → 推进游标。
/// - 任意可用网络均可同步；无网络时变更继续入队。
///
/// 本地优先：失败不阻断本地读写，进入重试。
class SyncEngine {
  SyncEngine({
    required this.repository,
    required this.syncService,
    required this.networkGuard,
    required this.getAccessToken,
  });

  final SyncRepository repository;
  final SyncService syncService;
  final NetworkGuard networkGuard;
  final String? Function() getAccessToken;
  String? _accessToken;

  Timer? _pullTimer;
  bool _uploadRunning = false;
  bool _pullRunning = false;
  bool _cycleRunning = false;
  /// 失败退避重试（R5，对齐桌面 SyncRunner）：2s → 4s → … → 60s。
  Timer? _retryTimer;
  int _backoffMs = 2000;
  static const int _maxBackoffMs = 60000;
  /// rev → 连续应用失败次数；≥3 次后跳过该变更避免阻塞后续拉取（R4）。
  final Map<int, int> _failedPullRevs = <int, int>{};
  SyncRunStatus _status = const SyncRunStatus();
  final _listeners = <void Function(SyncRunStatus)>[];

  /// 显式注入当前会话令牌。
  ///
  /// 启动恢复不能只依赖 provider 文件中的全局缓存：应用冷启动时 provider
  /// 的创建时机可能早于缓存恢复。引擎持有当前令牌，仍以 getter 作为兼容兜底。
  void updateAccessToken(String? token) {
    _accessToken = token?.isNotEmpty == true ? token : null;
  }

  String? _currentAccessToken() => _accessToken ?? getAccessToken();

  /// 启动同步循环（订阅网络变化 + 定时拉取）。幂等。
  void start() {
    if (_pullTimer != null) return;
    debugPrint('[SyncEngine] start() called');
    networkGuard.addListener(_onNetworkChange);
    _pullTimer = Timer.periodic(const Duration(seconds: 60), (_) => runCycle());
    // 启动即执行一个完整的单飞周期：本地清单核对 → 上传 → 拉取。
    runCycle();
  }

  Future<void> runCycle() async {
    if (_cycleRunning) return;
    _cycleRunning = true;
    try {
      await reconcileLocalManifest();
      await runUploadCycle();
      await runPullCycle();
    } finally {
      _cycleRunning = false;
    }
  }

  /// 每轮补齐（R-145/V9）：核对本地文件、删除项和空目录并入队。
  /// Rust/本地 enqueue 按 path upsert：已确认项保留，待处理项更新为最新。
  Future<void> reconcileLocalManifest() async {
    try {
      final state = await syncService.loadState();
      if (!state.enabled) return;
      final entries = await syncService.scanLocalManifest();
      final queue = await syncService.loadPending();
      final conflictPaths = queue
          .where((entry) => entry.status == 'CONFLICT')
          .map((entry) => entry.path)
          .toSet();
      final localPaths = entries.map((entry) => entry.path).toSet();
      for (final e in entries) {
        if (conflictPaths.contains(e.path)) continue;
        final baseline = await syncService.getBaseline(e.path);
        if (baseline?.baselineHash == e.contentHash) continue;
        final objectId =
            baseline?.objectId ?? 'obj_local_${fnv1a64OfString(e.path)}';
        final baseVersion = baseline?.serverVersion ?? 0;
        await syncService.enqueueChange(
          SyncQueueEntry(
            mutationId:
                'local:UPLOAD:$objectId:$baseVersion:${e.path}:${e.contentHash}',
            path: e.path,
            operation: 'UPLOAD',
            contentHash: e.contentHash,
            size: e.size,
            status: 'PENDING',
            objectId: objectId,
            baseVersion: baseVersion,
            baselineHash: baseline?.baselineHash ?? '',
          ),
        );
      }
      final baselines = await syncService.listBaselines();
      final baselinePaths = baselines
          .map((baseline) => baseline.normalizedPath)
          .toSet();
      for (final pending in queue) {
        if (pending.status == 'PENDING' &&
            pending.operation == 'UPLOAD' &&
            !localPaths.contains(pending.path) &&
            !baselinePaths.contains(pending.path)) {
          // 新文件尚未形成云端对象就被删除：取消幽灵上传，不生成 tombstone。
          await syncService.markConfirmed(pending.mutationId);
        }
      }
      for (final baseline in baselines) {
        final path = baseline.normalizedPath;
        if (localPaths.contains(path) || conflictPaths.contains(path)) continue;
        await syncService.enqueueChange(
          SyncQueueEntry(
            mutationId:
                'local:DELETE:${baseline.objectId}:${baseline.serverVersion}:$path',
            path: path,
            operation: 'DELETE',
            contentHash: '',
            size: 0,
            status: 'PENDING',
            objectId: baseline.objectId,
            baseVersion: baseline.serverVersion,
            baselineHash: baseline.baselineHash,
          ),
        );
      }
      final dirs = await syncService.scanEmptyDirs();
      for (final d in dirs) {
        await syncService.enqueueChange(
          SyncQueueEntry(
            mutationId: 'local:DIR_UPSERT:$d',
            path: d,
            operation: 'DIR_UPSERT',
            contentHash: '',
            size: 0,
            status: 'PENDING',
          ),
        );
      }
    } catch (_) {
      // 补齐失败不阻断同步
    }
  }

  /// 拉云端活跃目录清单，创建本地缺失的目录（V9 完全同步兜底）。
  Future<void> reconcileCloudDirs() async {
    try {
      final token = _currentAccessToken();
      if (token == null) return;
      final dirs = await repository.listDirs(accessToken: token);
      if (dirs == null) return;
      for (final d in dirs) {
        await syncService.applyRemoteChange(kind: 'DIR_UPSERT', path: d);
      }
    } catch (_) {
      // 目录补齐失败不阻断同步
    }
  }

  /// 停止同步循环。
  void stop() {
    _pullTimer?.cancel();
    _pullTimer = null;
    _clearRetryTimer();
    _failedPullRevs.clear();
    networkGuard.removeListener(_onNetworkChange);
    _setPhase('idle');
  }

  /// 订阅状态变更。返回取消订阅函数。
  void Function() subscribe(void Function(SyncRunStatus) listener) {
    _listeners.add(listener);
    listener(_status);
    return () => _listeners.remove(listener);
  }

  SyncRunStatus get status => _status;

  /// 手动触发一次上传+拉取（R-151 立即同步）。返回是否成功完成（无错误）。
  ///
  /// 未登录/无网络时返回 false，避免"什么都没同步却提示成功"（R6）。
  Future<bool> runOnce() async {
    _clearRetryTimer();
    if (_currentAccessToken() == null) return false;
    _setPhase('syncing');
    await runCycle();
    if (_status.phase == 'syncing') {
      _status = _status.copyWith(
        lastSyncAt: DateTime.now().millisecondsSinceEpoch,
        phase: 'idle',
      );
      _notify();
    }
    return _status.phase != 'error-retryable' &&
        _status.phase != 'waiting-network';
  }

  /// 错误后安排退避重试（R5）：2s 起指数倍增，封顶 60s，与桌面端对齐。
  void _scheduleRetry() {
    if (_retryTimer != null) return;
    final wait = _backoffMs;
    _backoffMs = (_backoffMs * 2) > _maxBackoffMs
        ? _maxBackoffMs
        : _backoffMs * 2;
    _retryTimer = Timer(Duration(milliseconds: wait), () {
      _retryTimer = null;
      runCycle();
    });
  }

  void _clearRetryTimer() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _backoffMs = 2000;
  }

  void _onNetworkChange() {
    if (networkGuard.shouldAllowSync) {
      runCycle();
    }
  }

  /// 上传循环：消费 pending 队列。
  Future<void> runUploadCycle() async {
    if (_uploadRunning) return;
    final token = _currentAccessToken();
    if (token == null) return;
    // 网络门控：无可用网络时暂停请求，蜂窝与 Wi-Fi 均允许。
    if (!networkGuard.shouldAllowSync) {
      _setPhase('waiting-network');
      return;
    }
    _uploadRunning = true;
    try {
      final pending = await syncService.loadPending();
      final todo = pending.where((e) => e.status == 'PENDING').toList();
      _status = _status.copyWith(pendingCount: todo.length);
      _notify();

      for (final entry in todo) {
        if (entry.operation == 'DELETE') {
          final del = await repository.deleteObject(
            accessToken: token,
            objectId: entry.objectId.isEmpty ? entry.path : entry.objectId,
            mutationId: entry.mutationId,
            path: entry.path,
          );
          if (del is SyncSimpleOk) {
            await syncService.markConfirmed(entry.mutationId);
            await syncService.removeBaseline(entry.path);
          } else if (del is SyncSimpleError) {
            _status = _status.copyWith(
              lastError: del.message,
              phase: 'error-retryable',
            );
            _notify();
            _scheduleRetry();
            return;
          }
        } else if (entry.operation == 'DIR_UPSERT') {
          // V9：空目录条目上传
          final dirResult = await repository.upsertDir(
            accessToken: token,
            dirPath: entry.path,
            mutationId: entry.mutationId,
          );
          if (dirResult is SyncSimpleOk) {
            await syncService.markConfirmed(entry.mutationId);
            _status = _status.copyWith(
              pendingCount: (_status.pendingCount - 1).clamp(0, 1 << 31),
            );
            _notify();
          } else if (dirResult is SyncSimpleError) {
            _status = _status.copyWith(
              lastError: dirResult.message,
              phase: 'error-retryable',
            );
            _notify();
            _scheduleRetry();
            return;
          }
        } else if (entry.operation == 'DIR_DELETE') {
          final dirResult = await repository.deleteDir(
            accessToken: token,
            dirPath: entry.path,
            mutationId: entry.mutationId,
          );
          if (dirResult is SyncSimpleOk) {
            await syncService.markConfirmed(entry.mutationId);
            _status = _status.copyWith(
              pendingCount: (_status.pendingCount - 1).clamp(0, 1 << 31),
            );
            _notify();
          } else if (dirResult is SyncSimpleError) {
            _status = _status.copyWith(
              lastError: dirResult.message,
              phase: 'error-retryable',
            );
            _notify();
            _scheduleRetry();
            return;
          }
        } else {
          // 读取本地文件字节
          final bytes = await _readLocalFile(entry.path);
          if (bytes == null) continue;
          final manifestEntry = LocalManifestEntry(
            path: entry.path,
            contentHash: entry.contentHash,
            size: entry.size,
            mediaType: _guessMediaType(entry.path),
            deleted: false,
          );
          final upload = await repository.uploadFile(
            accessToken: token,
            entry: manifestEntry,
            content: bytes,
            objectId: entry.objectId,
            baseVersion: entry.baseVersion,
            mutationId: entry.mutationId,
          );
          if (upload is UploadSuccess) {
            await syncService.markConfirmed(entry.mutationId);
            await syncService.upsertBaseline(
              SyncFileBaseline(
                normalizedPath: entry.path,
                objectId: upload.info.objectId,
                serverVersion: upload.info.versionNo,
                baselineHash: upload.info.contentHash.isEmpty
                    ? entry.contentHash
                    : upload.info.contentHash,
              ),
            );
            _status = _status.copyWith(
              pendingCount: (_status.pendingCount - 1).clamp(0, 1 << 31),
            );
            _notify();
          } else if (upload is UploadError && upload.code == 40924) {
            await syncService.markConflict(entry.mutationId, upload.message);
            _status = _status.copyWith(
              pendingCount: (_status.pendingCount - 1).clamp(0, 1 << 31),
              conflictCount: _status.conflictCount + 1,
              phase: 'conflict-pending',
            );
            _notify();
          } else {
            final message = upload is UploadError ? upload.message : '上传失败';
            await syncService.markRetry(
              entry.mutationId,
              message,
              DateTime.now().add(const Duration(seconds: 2)),
            );
            _status = _status.copyWith(
              lastError: message,
              phase: 'error-retryable',
            );
            _notify();
            _scheduleRetry();
            return;
          }
        }
      }
      _status = _status.copyWith(lastError: null);
      if (_status.phase == 'error-retryable') _setPhase('idle');
    } finally {
      _uploadRunning = false;
    }
  }

  /// 拉取循环：getChanges → 下载应用 → 推进游标。
  Future<void> runPullCycle() async {
    if (_pullRunning) return;
    final token = _currentAccessToken();
    if (token == null) {
      debugPrint('[SyncEngine] pull: no token, skip');
      return;
    }
    if (!networkGuard.shouldAllowSync) {
      debugPrint(
        '[SyncEngine] pull: network guard blocked (shouldAllowSync=false)',
      );
      _setPhase('waiting-network');
      return;
    }
    _pullRunning = true;
    try {
      final state = await syncService.loadState();
      if (!state.enabled) {
        debugPrint('[SyncEngine] pull: sync not enabled, skip');
        return;
      }
      var currentCursor = _parseCursor(state.cursor);
      debugPrint(
        '[SyncEngine] pull: cursor=$currentCursor, fetching changes...',
      );
      var hasMore = true;
      while (hasMore) {
        final result = await repository.getChanges(
          accessToken: token,
          cursor: currentCursor,
        );
        if (result is ChangesetError) {
          debugPrint(
            '[SyncEngine] pull: getChanges error code=${result.code} msg=${result.message}',
          );
          _status = _status.copyWith(
            lastError: result.message,
            phase: 'error-retryable',
          );
          _notify();
          _scheduleRetry();
          return;
        }
        final changeset = (result as ChangesetSuccess).changeset;
        debugPrint(
          '[SyncEngine] pull: got ${changeset.changes.length} changes, headRev=${changeset.headRev}, hasMore=${changeset.hasMore}',
        );
        if (changeset.changes.isEmpty) break;
        _setPhase('syncing');
        for (final change in changeset.changes) {
          final applied = await _applyChange(token, change);
          if (!applied) {
            final failed = (_failedPullRevs[change.rev] ?? 0) + 1;
            if (failed >= 3) {
              // 降级（R4）：同一 rev 连续失败 3 次后跳过，避免卡死后续所有变更。
              // 该变更保持本地旧版本，lastError 可见；后续新 rev 仍可正常到达。
              _failedPullRevs.remove(change.rev);
              _status = _status.copyWith(
                lastError:
                    '1 项远端变更（rev ${change.rev}）无法应用，已跳过避免阻塞同步',
                phase: 'error-retryable',
              );
              _notify();
              _scheduleRetry();
              continue;
            }
            _failedPullRevs[change.rev] = failed;
            _scheduleRetry();
            return;
          }
          _failedPullRevs.remove(change.rev);
        }
        debugPrint(
          '[SyncEngine] pull: applied all, advancing cursor to ${changeset.nextCursor}',
        );
        currentCursor = changeset.nextCursor;
        await repository.ack(accessToken: token, cursor: currentCursor);
        await syncService.saveState(
          state.copyWith(cursor: currentCursor.toString()),
        );
        hasMore = changeset.hasMore;
        _status = _status.copyWith(lastSyncRev: currentCursor);
      }
      final quota = await repository.getQuota(accessToken: token);
      if (quota != null) {
        _status = _status.copyWith(
          quotaUsed: quota.usedBytes,
          quotaLimit: quota.limitBytes,
        );
      }
      _status = _status.copyWith(
        lastError: null,
        lastSyncAt: DateTime.now().millisecondsSinceEpoch,
      );
      // 完整周期成功：重置退避基数（R5）
      _backoffMs = 2000;
      if (_status.phase == 'syncing' || _status.phase == 'error-retryable') {
        _setPhase('idle');
      }
      _notify();
    } finally {
      _pullRunning = false;
    }
  }

  Future<bool> _applyChange(String token, ChangeEntry change) async {
    if (change.kind == 'DELETE') {
      final queue = await syncService.loadPending();
      final existingConflict = queue.any(
        (entry) => entry.path == change.path && entry.status == 'CONFLICT',
      );
      if (existingConflict) return true;
      final pending = queue.any(
        (entry) =>
            entry.path == change.path &&
            (entry.status == 'PENDING' || entry.status == 'UPLOADING'),
      );
      final baseline = await syncService.getBaseline(change.path);
      final localBytes = await _readLocalFile(change.path);
      final localHash = localBytes == null
          ? null
          : fnv1a64Hex(Uint8List.fromList(localBytes));
      final locallyEdited =
          localBytes != null &&
          (pending || baseline == null || localHash != baseline.baselineHash);
      if (locallyEdited) {
        final mutation =
            'delete-edit:${change.objectId}:${change.rev}:$localHash';
        final entry = SyncQueueEntry(
          mutationId: mutation,
          path: change.path,
          operation: 'UPLOAD',
          contentHash: localHash!,
          size: localBytes.length,
          status: 'PENDING',
          objectId: baseline?.objectId ?? change.objectId,
          baseVersion: baseline?.serverVersion ?? 0,
          baselineHash: baseline?.baselineHash ?? '',
        );
        await syncService.enqueueChange(entry);
        final upload = await repository.uploadFile(
          accessToken: token,
          entry: LocalManifestEntry(
            path: change.path,
            contentHash: localHash,
            size: localBytes.length,
            mediaType: _guessMediaType(change.path),
            deleted: false,
          ),
          content: localBytes,
          objectId: entry.objectId,
          baseVersion: entry.baseVersion,
          mutationId: mutation,
        );
        if (upload is UploadError && upload.code == 40924) {
          await syncService.markConflict(mutation, upload.message);
          _status = _status.copyWith(
            conflictCount: _status.conflictCount + 1,
            phase: 'conflict-pending',
          );
          _notify();
          return true;
        }
        if (upload is UploadSuccess) {
          await syncService.markConfirmed(mutation);
          await syncService.upsertBaseline(
            SyncFileBaseline(
              normalizedPath: change.path,
              objectId: upload.info.objectId,
              serverVersion: upload.info.versionNo,
              baselineHash: upload.info.contentHash.isEmpty
                  ? localHash
                  : upload.info.contentHash,
            ),
          );
          return true;
        }
        final message = upload is UploadError ? upload.message : '删除与编辑冲突登记失败';
        _status = _status.copyWith(
          lastError: message,
          phase: 'error-retryable',
        );
        _notify();
        return false;
      }
      try {
        await syncService.applyRemoteChange(kind: 'DELETE', path: change.path);
        await syncService.removeBaseline(change.path);
        return true;
      } catch (e) {
        _status = _status.copyWith(
          lastError: '远端删除应用失败: $e',
          phase: 'error-retryable',
        );
        _notify();
        return false;
      }
    }
    if (change.kind == 'DIR_UPSERT' || change.kind == 'DIR_DELETE') {
      // V9：空目录条目（创建/删除目录）
      await syncService.applyRemoteChange(kind: change.kind, path: change.path);
      return true;
    }
    if (change.kind == 'MOVE') {
      if (change.previousPath == null) return false;
      try {
        await syncService.applyRemoteChange(
          kind: 'MOVE',
          path: change.path,
          previousPath: change.previousPath,
        );
        await syncService.moveBaseline(change.previousPath!, change.path);
        await syncService.upsertBaseline(
          SyncFileBaseline(
            normalizedPath: change.path,
            objectId: change.objectId,
            serverVersion: change.versionNo ?? 0,
            baselineHash: change.contentHash ?? '',
            lastSourceDeviceId: change.sourceDeviceId ?? '',
          ),
        );
        return true;
      } catch (e) {
        _status = _status.copyWith(
          lastError: '远端移动目标被占用: $e',
          phase: 'error-retryable',
        );
        _notify();
        return false;
      }
    }
    // UPSERT：下载正文 → 应用
    try {
      final bytes = await repository.downloadContent(
        accessToken: token,
        objectId: change.objectId,
        versionNo: change.versionNo,
      );
      // 冲突保护：本地已一致则跳过
      final localBytes = await _readLocalFile(change.path);
      final baseline = await syncService.getBaseline(change.path);
      if (localBytes != null && change.contentHash != null) {
        final localHash = fnv1a64Hex(Uint8List.fromList(localBytes));
        if (localHash == change.contentHash) {
          await syncService.upsertBaseline(
            SyncFileBaseline(
              normalizedPath: change.path,
              objectId: change.objectId,
              serverVersion: change.versionNo ?? 0,
              baselineHash: change.contentHash!,
              lastSourceDeviceId: change.sourceDeviceId ?? '',
            ),
          );
          return true;
        }
        if (baseline == null || localHash != baseline.baselineHash) {
          final mutation = 'conflict:${DateTime.now().microsecondsSinceEpoch}';
          final candidate = LocalManifestEntry(
            path: change.path,
            contentHash: localHash,
            size: localBytes.length,
            mediaType: _guessMediaType(change.path),
            deleted: false,
          );
          final upload = await repository.uploadFile(
            accessToken: token,
            entry: candidate,
            content: localBytes,
            objectId: baseline?.objectId ?? change.objectId,
            baseVersion: baseline?.serverVersion ?? 0,
            mutationId: mutation,
          );
          if (upload is UploadError && upload.code == 40924) {
            await syncService.enqueueChange(
              SyncQueueEntry(
                mutationId: mutation,
                path: change.path,
                operation: 'UPLOAD',
                contentHash: localHash,
                size: localBytes.length,
                status: 'PENDING',
                objectId: baseline?.objectId ?? change.objectId,
                baseVersion: baseline?.serverVersion ?? 0,
                baselineHash: baseline?.baselineHash ?? '',
              ),
            );
            await syncService.markConflict(mutation, upload.message);
            _status = _status.copyWith(
              conflictCount: _status.conflictCount + 1,
              phase: 'conflict-pending',
            );
            _notify();
            return true;
          }
          return false;
        }
      }
      await syncService.applyRemoteChange(
        kind: 'UPSERT',
        path: change.path,
        contentBytes: bytes,
        contentHash: change.contentHash,
      );
      await syncService.upsertBaseline(
        SyncFileBaseline(
          normalizedPath: change.path,
          objectId: change.objectId,
          serverVersion: change.versionNo ?? 0,
          baselineHash: change.contentHash ?? '',
          lastSourceDeviceId: change.sourceDeviceId ?? '',
        ),
      );
      return true;
    } catch (e) {
      _status = _status.copyWith(
        lastError: '应用变更失败: $e',
        phase: 'error-retryable',
      );
      _notify();
      return false;
    }
  }

  Future<List<int>?> _readLocalFile(String relPath) async {
    try {
      final full = await syncService.resolveFilePath(relPath);
      final f = File(full);
      if (!await f.exists()) return null;
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }

  void _setPhase(String phase) {
    _status = _status.copyWith(phase: phase);
    _notify();
  }

  void _notify() {
    for (final l in _listeners) {
      l(_status);
    }
  }

  int _parseCursor(String cursor) {
    if (cursor.isEmpty) return 0;
    final n = int.tryParse(cursor);
    return (n != null && n >= 0) ? n : 0;
  }

  String _guessMediaType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.md')) return 'text/markdown';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.pdf')) return 'application/pdf';
    return 'application/octet-stream';
  }
}
