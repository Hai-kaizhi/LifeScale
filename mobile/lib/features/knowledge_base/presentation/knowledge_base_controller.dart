import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../data/vault_tree_service.dart';
import '../domain/knowledge_base_state.dart';

/// 知识库浏览控制器（R-116 浏览、R-117 文件 CRUD）。
///
/// 职责：逐级进入文件夹（面包屑导航）、新建笔记/文件夹、重命名、移动、删除（移交回收站）。
/// 编辑动作（打开某篇笔记编辑）由路由跳转到编辑器页 + [NoteEditorController] 承接。
class KnowledgeBaseController extends StateNotifier<KnowledgeBaseState> {
  KnowledgeBaseController(this._service) : super(const KnowledgeBaseState());

  final VaultTreeService _service;

  /// 进入知识库 tab 时加载根目录。
  Future<void> loadRoot() async {
    state = state.copyWith(
      status: KbStatus.loading,
      currentDir: '',
      breadcrumb: const [''],
      clearSelectedNode: true,
      clearError: true,
    );
    try {
      final nodes = await _service.listDirectory('');
      state = state.copyWith(
        status: KbStatus.ready,
        nodes: nodes,
        treeRevision: _service.treeRevision,
      );
    } catch (e) {
      state = state.copyWith(status: KbStatus.error, error: '加载失败：$e');
    }
  }

  /// 打开某级目录（面包屑逐级进入 / 返回）。
  /// [dirRelative] 为空串表示根目录。
  Future<void> openDirectory(String dirRelative) async {
    if (dirRelative.isEmpty) {
      await loadRoot();
      return;
    }
    state = state.copyWith(
      status: KbStatus.loading,
      currentDir: dirRelative,
      breadcrumb: _buildBreadcrumb(dirRelative),
      clearSelectedNode: true,
      clearError: true,
    );
    try {
      final nodes = await _service.listDirectory(
        dirRelative,
        scope: _service.isReadOnly(dirRelative)
            ? VaultTreeScope.generated
            : VaultTreeScope.user,
      );
      state = state.copyWith(
        status: KbStatus.ready,
        nodes: nodes,
        treeRevision: _service.treeRevision,
      );
    } catch (e) {
      state = state.copyWith(status: KbStatus.error, error: '加载失败：$e');
    }
  }

  /// 面包屑跳到某一级（index 0 = 根）。
  Future<void> jumpToBreadcrumb(int index) async {
    final parts = state.breadcrumb.where((s) => s.isNotEmpty).toList();
    final target = parts.sublist(0, index).join('/');
    if (state.isGeneratedArea &&
        target.isNotEmpty &&
        !_service.isReadOnly(target)) {
      await loadRoot();
      return;
    }
    await openDirectory(target);
  }

  /// Android 返回键与页面返回按钮共用的逐级返回。
  /// 返回 false 表示已经在知识库根目录，由 AppShell 切回“今日”。
  Future<bool> navigateUp() async {
    if (state.currentDir.isEmpty) return false;
    final parent = state.currentDir.split('/')..removeLast();
    await openDirectory(parent.join('/'));
    return true;
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= state.nodes.length) return;
    final previous = state.nodes;
    final next = List<TreeNode>.from(previous);
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= next.length) return;
    final item = next.removeAt(oldIndex);
    next.insert(newIndex, item);
    state = state.copyWith(nodes: next);
    try {
      await _service.reorder(
        state.currentDir,
        next.map((node) => node.relativePath).toList(),
      );
      state = state.copyWith(
        treeRevision: _service.treeRevision,
        message: '顺序已保存',
      );
    } catch (error) {
      state = state.copyWith(nodes: previous, message: '排序保存失败：$error');
    }
  }

  /// 新建笔记（R-117）。成功后进入编辑器（由 UI 跳转，返回新路径）。
  Future<String?> createNote(String title) async {
    try {
      final path = await _service.createNote(state.currentDir, title);
      // 刷新目录列表，使新建的笔记立即出现在列表中（与 createFolder 等写操作一致）。
      await openDirectory(state.currentDir);
      state = state.copyWith(message: '已创建');
      return path;
    } on VaultTreeException catch (e) {
      state = state.copyWith(message: e.message);
      return null;
    } catch (e) {
      state = state.copyWith(message: '创建失败：$e');
      return null;
    }
  }

  /// 新建文件夹（R-117）。
  Future<bool> createFolder(String name) async {
    try {
      await _service.createFolder(state.currentDir, name);
      await openDirectory(state.currentDir);
      state = state.copyWith(message: '已创建文件夹');
      return true;
    } on VaultTreeException catch (e) {
      state = state.copyWith(message: e.message);
      return false;
    } catch (e) {
      state = state.copyWith(message: '创建失败：$e');
      return false;
    }
  }

  /// 重命名（R-117）。成功后刷新当前目录。
  Future<bool> rename(TreeNode node, String newTitle) async {
    try {
      await _service.rename(node.relativePath, newTitle);
      await openDirectory(state.currentDir);
      state = state.copyWith(message: '已重命名');
      return true;
    } on VaultTreeException catch (e) {
      state = state.copyWith(message: e.message);
      return false;
    }
  }

  /// 移动（R-117）。destDirRelative 为目标目录相对路径。
  Future<bool> move(TreeNode node, String destDirRelative) async {
    try {
      await _service.move(node.relativePath, destDirRelative);
      await openDirectory(state.currentDir);
      state = state.copyWith(message: '已移动');
      return true;
    } on VaultTreeException catch (e) {
      state = state.copyWith(message: e.message);
      return false;
    }
  }

  /// 物理删除（仅回收站"彻底删除"用；常规删除走 [moveToTrash]）。
  Future<bool> deletePhysical(TreeNode node) async {
    try {
      await _service.deletePhysical(node.relativePath);
      await openDirectory(state.currentDir);
      state = state.copyWith(message: '已彻底删除');
      return true;
    } catch (e) {
      state = state.copyWith(message: '删除失败：$e');
      return false;
    }
  }

  /// 消费一次性消息。
  void clearMessage() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
  }

  /// 构造面包屑（首项 '' 代表"全部"根）。
  List<String> _buildBreadcrumb(String dirRelative) {
    if (dirRelative.isEmpty) return [''];
    final parts = dirRelative.split('/');
    return ['', ...parts];
  }
}

final knowledgeBaseControllerProvider =
    StateNotifierProvider<KnowledgeBaseController, KnowledgeBaseState>((ref) {
      final kernel = ref.watch(fileKernelServiceProvider);
      final coordinator = ref.watch(vaultOperationCoordinatorProvider);
      return KnowledgeBaseController(
        VaultTreeService(kernel, coordinator, null, (
          path,
          isDirectory,
          deleted,
        ) async {
          if (isDirectory) {
            await ref
                .read(syncServiceProvider)
                .enqueueDirectoryChange(path, deleted: deleted);
          }
          unawaited(ref.read(syncEngineProvider).runOnce());
        }),
      );
    });

/// 供编辑器页 / 移动页复用的服务 provider。
final vaultTreeServiceProvider = Provider<VaultTreeService>((ref) {
  final kernel = ref.watch(fileKernelServiceProvider);
  return VaultTreeService(
    kernel,
    ref.watch(vaultOperationCoordinatorProvider),
    null,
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
