import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/theme_providers.dart';
import '../../shared/widgets/app_widgets.dart';
import '../knowledge_base/data/vault_tree_service.dart';
import '../knowledge_base/domain/knowledge_base_state.dart';
import '../knowledge_base/presentation/knowledge_base_controller.dart';
import '../knowledge_base/presentation/trash_controller.dart';
import '../knowledge_base/presentation/vault_browser_widgets.dart';
import '../data_export/presentation/file_picker_page.dart';

/// 笔记/知识库页（R-116 浏览、R-117 文件 CRUD）。
///
/// 逐级进入文件夹 + 面包屑导航（WPS 式）；文件夹/笔记混合列表；FAB 新建；
/// 长按列表项拖拽排序；重命名/删除等操作从“更多”按钮进入。
class NotesPage extends ConsumerStatefulWidget {
  const NotesPage({super.key});

  @override
  ConsumerState<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends ConsumerState<NotesPage> {
  @override
  void initState() {
    super.initState();
    // 首帧后加载根目录（仅首次进入 tab 时）。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = ref.read(knowledgeBaseControllerProvider);
      if (state.status == KbStatus.loading && state.nodes.isEmpty) {
        ref.read(knowledgeBaseControllerProvider.notifier).loadRoot();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(knowledgeBaseControllerProvider);

    // 一次性消息 SnackBar。
    ref.listen(knowledgeBaseControllerProvider, (_, next) {
      final msg = next.message;
      if (msg == null || msg.isEmpty) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text(msg)));
      ref.read(knowledgeBaseControllerProvider.notifier).clearMessage();
    });

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      body: SafeArea(
        child: Column(
          children: [
            _TopBar(tokens: tokens),
            if (state.currentDir.isNotEmpty)
              _BreadcrumbBar(
                tokens: tokens,
                breadcrumb: state.breadcrumb,
                onBack: () => ref
                    .read(knowledgeBaseControllerProvider.notifier)
                    .navigateUp(),
                onTap: (i) => ref
                    .read(knowledgeBaseControllerProvider.notifier)
                    .jumpToBreadcrumb(i),
              ),
            Expanded(child: _body(state, tokens)),
          ],
        ),
      ),
      floatingActionButton: state.isGeneratedArea
          ? null
          : FloatingActionButton(
              onPressed: () => _showCreateSheet(context, tokens),
              backgroundColor: tokens.primary,
              child: const Icon(Icons.add, color: Colors.white),
            ),
    );
  }

  Widget _body(KnowledgeBaseState state, ToneTokens tokens) {
    switch (state.status) {
      case KbStatus.loading:
        return Center(child: CircularProgressIndicator(color: tokens.primary));
      case KbStatus.error:
        return StatePanel(
          tokens: tokens,
          icon: Icons.error_outline,
          title: '加载失败',
          message: state.error ?? '请重试',
          actionLabel: '重试',
          onAction: () => ref
              .read(knowledgeBaseControllerProvider.notifier)
              .openDirectory(state.currentDir),
        );
      case KbStatus.ready:
        if (state.currentDir.isEmpty) {
          if (state.nodes.isNotEmpty) {
            return _reorderableList(state, tokens, root: true);
          }
          return RefreshIndicator(
            onRefresh: () =>
                ref.read(knowledgeBaseControllerProvider.notifier).loadRoot(),
            color: tokens.primary,
            child: ListView(
              padding: const EdgeInsets.only(bottom: 90),
              children: [
                Padding(
                  padding: const EdgeInsets.all(32),
                  child: Text(
                    '还没有个人文件，点 + 新建第一篇笔记',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: tokens.muted),
                  ),
                ),
              ],
            ),
          );
        }
        if (state.nodes.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.folder_open, color: tokens.muted, size: 48),
                  const SizedBox(height: 12),
                  Text(
                    '这个文件夹还是空的，点 + 新建第一篇笔记',
                    style: TextStyle(color: tokens.muted, fontSize: 14),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        }
        return _reorderableList(state, tokens);
    }
  }

  Widget _reorderableList(
    KnowledgeBaseState state,
    ToneTokens tokens, {
    bool root = false,
  }) => RefreshIndicator(
    onRefresh: () => ref
        .read(knowledgeBaseControllerProvider.notifier)
        .openDirectory(state.currentDir),
    color: tokens.primary,
    child: ReorderableListView.builder(
      buildDefaultDragHandles: true,
      padding: EdgeInsets.fromLTRB(18, root ? 8 : 4, 18, 90),
      itemCount: state.nodes.length,
      onReorder: (oldIndex, newIndex) => ref
          .read(knowledgeBaseControllerProvider.notifier)
          .reorder(oldIndex, newIndex),
      proxyDecorator: (child, _, animation) => AnimatedBuilder(
        animation: animation,
        builder: (context, _) => Material(
          color: Colors.transparent,
          elevation: 6 * animation.value,
          borderRadius: BorderRadius.circular(14),
          child: child,
        ),
      ),
      itemBuilder: (context, index) => _entry(state.nodes[index], tokens),
    ),
  );

  Widget _entry(TreeNode node, ToneTokens tokens) => VaultEntryTile(
    key: ValueKey(node.relativePath),
    tokens: tokens,
    node: node,
    onTap: () => _onTapNode(node),
    onMore: node.readOnly && node.isDirectory
        ? null
        : () => _showActionSheet(context, node, tokens),
  );

  void _onTapNode(TreeNode node) {
    if (node.isDirectory) {
      ref
          .read(knowledgeBaseControllerProvider.notifier)
          .openDirectory(node.relativePath);
    } else if (node.isMarkdown && !node.readOnly) {
      context.push(
        '/notes/editor?path=${Uri.encodeComponent(node.relativePath)}',
      );
    } else {
      context.push(
        '/vault/preview?path=${Uri.encodeComponent(node.relativePath)}',
      );
    }
  }

  void _showCreateSheet(BuildContext context, ToneTokens tokens) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.note_add_outlined, color: tokens.primary),
              title: const Text('新建笔记'),
              onTap: () {
                Navigator.pop(sheetCtx);
                _showCreateNoteDialog(tokens);
              },
            ),
            ListTile(
              leading: Icon(
                Icons.create_new_folder_outlined,
                color: tokens.primary,
              ),
              title: const Text('新建文件夹'),
              onTap: () {
                Navigator.pop(sheetCtx);
                _showCreateFolderDialog(tokens);
              },
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: tokens.muted),
              title: const Text('回收站'),
              onTap: () {
                Navigator.pop(sheetCtx);
                ref.read(trashControllerProvider.notifier).load();
                context.push('/trash');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateNoteDialog(ToneTokens tokens) async {
    final ctrl = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建笔记'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入笔记标题',
            labelText: '标题',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (title == null || title.isEmpty) return;
    final path = await ref
        .read(knowledgeBaseControllerProvider.notifier)
        .createNote(title);
    if (path != null && mounted) {
      context.push('/notes/editor?path=${Uri.encodeComponent(path)}');
    }
  }

  Future<void> _showCreateFolderDialog(ToneTokens tokens) async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建文件夹'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '输入文件夹名称',
            labelText: '名称',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    await ref.read(knowledgeBaseControllerProvider.notifier).createFolder(name);
  }

  void _showActionSheet(
    BuildContext context,
    TreeNode node,
    ToneTokens tokens,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  node.title,
                  style: TextStyle(
                    color: tokens.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
            if (!node.isDirectory)
              ListTile(
                leading: const Icon(Icons.share_outlined),
                title: const Text('分享'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  showFileShareOptions(context, ref, node.relativePath);
                },
              ),
            if (!node.readOnly)
              ListTile(
                leading: const Icon(Icons.drive_file_rename_outline),
                title: const Text('重命名'),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _showRenameDialog(node, tokens);
                },
              ),
            if (!node.readOnly)
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: Color(0xFFC0504D),
                ),
                title: const Text(
                  '删除（移至回收站）',
                  style: TextStyle(color: Color(0xFFC0504D)),
                ),
                onTap: () {
                  Navigator.pop(sheetCtx);
                  _confirmDelete(node);
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _showRenameDialog(TreeNode node, ToneTokens tokens) async {
    final ctrl = TextEditingController(text: node.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(labelText: '新名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: tokens.primary,
              foregroundColor: Colors.white,
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (newName == null || newName.isEmpty || newName == node.title) return;
    await ref
        .read(knowledgeBaseControllerProvider.notifier)
        .rename(node, newName);
  }

  Future<void> _confirmDelete(TreeNode node) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除'),
        content: Text(
          node.isDirectory
              ? '该文件夹下有内容将整体进入回收站，删除后可在回收站保留 30 天，确认删除？'
              : '删除后可在回收站保留 30 天，确认删除「${node.title}」？',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFC0504D),
              foregroundColor: Colors.white,
            ),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // 删除移交回收站（R-123）：先存原内容到回收元数据，再物理删除。
    await ref
        .read(trashControllerProvider.notifier)
        .moveToTrash(node.relativePath, isDirectory: node.isDirectory);
    await ref
        .read(knowledgeBaseControllerProvider.notifier)
        .openDirectory(ref.read(knowledgeBaseControllerProvider).currentDir);
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.tokens});
  final ToneTokens tokens;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
      child: Row(
        children: [
          Icon(Icons.menu_book_outlined, color: tokens.primary, size: 24),
          const SizedBox(width: 8),
          Text(
            '知识库',
            style: TextStyle(
              color: tokens.text,
              fontSize: 20,
              fontWeight: FontWeight.w900,
            ),
          ),
          const Spacer(),
          IconButton(
            icon: const Icon(Icons.search),
            color: tokens.text,
            onPressed: () => context.push('/search'),
          ),
        ],
      ),
    );
  }
}

class _BreadcrumbBar extends StatelessWidget {
  const _BreadcrumbBar({
    required this.tokens,
    required this.breadcrumb,
    required this.onBack,
    required this.onTap,
  });
  final ToneTokens tokens;
  final List<String> breadcrumb;
  final VoidCallback onBack;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final visible = breadcrumb.indexed
        .where((item) => item.$2.isNotEmpty)
        .toList();
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          IconButton(
            tooltip: '返回上一级',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back, size: 20),
          ),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.only(right: 18),
              itemCount: visible.length,
              separatorBuilder: (_, __) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Icon(Icons.chevron_right, size: 18, color: tokens.muted),
              ),
              itemBuilder: (context, visibleIndex) {
                final item = visible.elementAt(visibleIndex);
                final originalIndex = item.$1;
                final isLast = visibleIndex == visible.length - 1;
                return GestureDetector(
                  onTap: isLast ? null : () => onTap(originalIndex),
                  child: Center(
                    child: Text(
                      item.$2,
                      style: TextStyle(
                        color: isLast ? tokens.text : tokens.primary,
                        fontSize: 13,
                        fontWeight: isLast ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
