import 'dart:async';

import 'draft_flush_registry.dart';

/// 仓库写入/一致快照协调器。
///
/// 快照开始后阻挡新写入并等待既有写入结束；复制完成立即放行。所有等待按到达
/// 顺序完成，避免重建、导出和清缓存互相踩踏。
class VaultOperationCoordinator {
  VaultOperationCoordinator(this.drafts);

  final DraftFlushRegistry drafts;
  int _activeWrites = 0;
  bool _exclusivePending = false;
  Future<void> _tail = Future<void>.value();

  Future<T> runWrite<T>(Future<T> Function() action) async {
    while (_exclusivePending) {
      await _tail;
    }
    _activeWrites++;
    try {
      return await action();
    } finally {
      _activeWrites--;
    }
  }

  Future<T> runConsistentSnapshot<T>(Future<T> Function() copyAction) async {
    await drafts.flushAll();
    return runExclusive(copyAction);
  }

  Future<T> runExclusive<T>(Future<T> Function() action) {
    final previous = _tail;
    final completer = Completer<void>();
    _tail = completer.future;
    return () async {
      await previous;
      _exclusivePending = true;
      try {
        while (_activeWrites > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
        return await action();
      } finally {
        _exclusivePending = false;
        completer.complete();
      }
    }();
  }
}

/// 进程内唯一协调域。测试可直接使用，也由 Riverpod 暴露同一实例。
final DraftFlushRegistry globalDraftFlushRegistry = DraftFlushRegistry();
final VaultOperationCoordinator globalVaultOperationCoordinator =
    VaultOperationCoordinator(globalDraftFlushRegistry);
