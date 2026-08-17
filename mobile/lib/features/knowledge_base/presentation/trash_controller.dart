import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/storage/derivative_cache.dart';
import '../data/durable_trash_store.dart';
import '../data/vault_tree_service.dart';
import 'knowledge_base_controller.dart';

/// 回收站控制器（R-123）。
///
/// 回收元数据为衍生数据（存 DerivativeCache.trash_items）；原文件内容仍是恢复依据
/// （R123-3）。删除移交时把原内容存入回收元数据 + 物理删除原文件；恢复时从回收元数据
/// 取原内容重新写入仓库（原路径或改名，不覆盖同名 R123-2）。
class TrashController extends StateNotifier<TrashState> {
  TrashController(
    this._cache,
    this._tree,
    this._store,
    this._cacheLoader, [
    this._onVaultChanged,
  ]) : super(const TrashState());

  final DerivativeCache? _cache;
  final VaultTreeService _tree;
  final DurableTrashStore _store;

  /// 获取 cache 的异步加载器：cache 首次未就绪时通过它等待初始化完成。
  final Future<DerivativeCache> Function() _cacheLoader;
  final Future<void> Function(String path, bool isDirectory, bool deleted)?
  _onVaultChanged;

  /// 确保 cache 就绪：若当前为 null，通过 loader 等待初始化后赋值。
  /// 解决应用启动后首次操作时 DerivativeCache 尚未异步打开完成的问题。
  Future<DerivativeCache?> _ensureCache() async {
    if (_cache != null) return _cache;
    try {
      final c = await _cacheLoader();
      return c;
    } catch (_) {
      return null;
    }
  }

  /// 加载回收站列表（含剩余天数，R-123）。
  Future<void> load() async {
    final cache = await _ensureCache();
    if (cache == null) {
      state = state.copyWith(status: TrashStatus.error, error: '缓存正在初始化，请稍后重试');
      return;
    }
    state = state.copyWith(status: TrashStatus.loading, clearError: true);
    try {
      await _store.migrateLegacy(cache);
      await _store.purgeExpired();
      final items = await _store.list();
      state = state.copyWith(status: TrashStatus.ready, items: items);
    } catch (e) {
      state = state.copyWith(status: TrashStatus.error, error: '加载失败：$e');
    }
  }

  /// 删除移交：把文件移入回收站（R-123）。
  /// 单文件：读取内容存入回收元数据；文件夹：递归收集所有子文件序列化为 JSON 快照。
  /// 然后物理删除原文件/目录。
  ///
  /// 快照收集失败不阻止删除（保证 deletePhysical 一定执行）。
  /// cache 未就绪时通过 [_ensureCache] 等待初始化完成（解决启动后首次删除失败）。
  Future<bool> moveToTrash(
    String relativePath, {
    bool isDirectory = false,
  }) async {
    try {
      // 只有二进制快照和元数据均提交成功后才移除源文件。
      await _store.moveFromVault(relativePath, isDirectory: isDirectory);
      await _onVaultChanged?.call(relativePath, isDirectory, true);
      return true;
    } catch (e) {
      state = state.copyWith(error: '删除失败：$e');
      return false;
    }
  }

  /// 恢复（R123-2 不覆盖同名）。
  /// 单文件：写入原内容；文件夹：从 JSON 快照重建目录树。
  /// 原路径可用则恢复到原路径；被占用则 [suggestedName] 改名后恢复。
  /// 返回实际恢复到的相对路径；失败返回 null。
  Future<String?> restore(String originalPath, {String? suggestedName}) async {
    final items = await _store.list();
    final item = items
        .where((value) => value.originalPath == originalPath)
        .firstOrNull;
    if (item == null) {
      state = state.copyWith(error: '回收项不存在');
      return null;
    }
    final target = suggestedName != null && suggestedName.isNotEmpty
        ? _renameForRestore(originalPath, suggestedName, item.isDirectory)
        : originalPath;
    // 原路径被占用且未提供改名 → 提示（不覆盖）。
    if (target == originalPath && await _tree.exists(originalPath)) {
      state = state.copyWith(error: '原路径已被同名项占用，请改名或选择其他路径恢复，不会覆盖现有文件');
      return null;
    }
    try {
      await _store.restore(originalPath, target);
      await _onVaultChanged?.call(target, item.isDirectory, false);
      await load();
      state = state.copyWith(
        message: target == originalPath ? '已恢复到原路径' : '已恢复到新路径 $target',
      );
      return target;
    } catch (e) {
      state = state.copyWith(error: '恢复失败：$e');
      return null;
    }
  }

  /// 彻底删除（手动，需二次确认；到期自动清理在 load 中执行）。
  Future<bool> purge(String originalPath) async {
    try {
      await _store.purge(originalPath);
      await load();
      state = state.copyWith(message: '已彻底删除');
      return true;
    } catch (e) {
      state = state.copyWith(error: '彻底删除失败：$e');
      return false;
    }
  }

  /// 消费一次性消息。
  void clearMessage() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
    if (state.error != null) {
      state = state.copyWith(clearError: true);
    }
  }

  /// 为恢复构造改名后的目标路径（同级目录 + 新名）。
  /// 文件夹不加后缀；单文件加 .md。
  String _renameForRestore(
    String originalPath,
    String suggestedName,
    bool isDirectory,
  ) {
    var safe = suggestedName.trim();
    if (isDirectory) {
      safe = safe.replaceAll(RegExp(r'\.md$'), '');
    } else {
      safe = safe.replaceAll(RegExp(r'\.md$'), '');
      if (!safe.toLowerCase().endsWith('.md')) safe = '$safe.md';
    }
    final parent = originalPath.contains('/')
        ? originalPath.substring(0, originalPath.lastIndexOf('/'))
        : '';
    return parent.isEmpty ? safe : '$parent/$safe';
  }
}

enum TrashStatus { loading, ready, error }

class TrashState {
  const TrashState({
    this.status = TrashStatus.loading,
    this.items = const [],
    this.message,
    this.error,
  });

  final TrashStatus status;
  final List<TrashItem> items;
  final String? message;
  final String? error;

  /// 即将过期（剩余 ≤7 天）的项数量（顶部提示，R-123）。
  int get expiringSoonCount => items.where((i) => i.remainingDays <= 7).length;

  TrashState copyWith({
    TrashStatus? status,
    List<TrashItem>? items,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) {
    return TrashState(
      status: status ?? this.status,
      items: items ?? this.items,
      message: clearMessage ? null : (message ?? this.message),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

final trashControllerProvider =
    StateNotifierProvider<TrashController, TrashState>((ref) {
      final cacheAsync = ref.watch(derivativeCacheProvider);
      final tree = ref.watch(vaultTreeServiceProvider);
      final store = DurableTrashStore(
        ref.watch(vaultOperationCoordinatorProvider),
      );
      // DerivativeCache 由 FutureProvider 异步打开；首帧可能未就绪。
      final cache = cacheAsync.maybeWhen(data: (c) => c, orElse: () => null);
      // cacheLoader：cache 未就绪时通过 future 等待初始化完成（解决启动后首次操作失败）。
      return TrashController(
        cache,
        tree,
        store,
        () => ref.read(derivativeCacheProvider.future),
        (path, isDirectory, deleted) async {
          if (isDirectory) {
            await ref
                .read(syncServiceProvider)
                .enqueueDirectoryChange(path, deleted: deleted);
          }
          unawaited(ref.read(syncEngineProvider).runOnce());
        },
      );
    });
