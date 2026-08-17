import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/design_tokens.dart';
import '../../../core/theme/theme_providers.dart';
import '../../../shared/widgets/app_widgets.dart';
import 'knowledge_base_controller.dart';
import 'trash_controller.dart';

/// 回收站页（R-123）。
///
/// 列表项展示原路径 + 剩余保留天数；恢复（不覆盖同名）/ 彻底删除（二次确认）；
/// 即将过期提示横幅。
class TrashPage extends ConsumerStatefulWidget {
  const TrashPage({super.key});

  @override
  ConsumerState<TrashPage> createState() => _TrashPageState();
}

class _TrashPageState extends ConsumerState<TrashPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(trashControllerProvider.notifier).load();
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(trashControllerProvider);

    ref.listen(trashControllerProvider, (_, next) {
      if (next.message != null && next.message!.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(next.message!)));
        ref.read(trashControllerProvider.notifier).clearMessage();
      }
      if (next.error != null && next.error!.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(next.error!)));
        ref.read(trashControllerProvider.notifier).clearMessage();
      }
    });

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAF7),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          color: tokens.text,
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text('回收站'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '删除项保留 30 天，到期自动清理',
                style: TextStyle(color: tokens.muted, fontSize: 12),
              ),
            ),
          ),
          if (state.expiringSoonCount > 0)
            HintBanner(
              tokens: tokens,
              icon: Icons.warning_amber_outlined,
              text: '有 ${state.expiringSoonCount} 个回收项将在 7 天内自动清理，如需保留请及时恢复。',
              color: tokens.warning,
            ),
          Expanded(child: _body(state, tokens)),
        ],
      ),
    );
  }

  Widget _body(TrashState state, ToneTokens tokens) {
    if (state.status == TrashStatus.loading) {
      return Center(child: CircularProgressIndicator(color: tokens.primary));
    }
    if (state.status == TrashStatus.error) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, color: tokens.muted, size: 48),
            const SizedBox(height: 12),
            Text(
              state.error ?? '加载失败',
              style: TextStyle(color: tokens.muted, fontSize: 14),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () =>
                  ref.read(trashControllerProvider.notifier).load(),
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (state.items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delete_outline, color: tokens.muted, size: 48),
            const SizedBox(height: 12),
            Text('回收站是空的', style: TextStyle(color: tokens.muted, fontSize: 14)),
          ],
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
      itemCount: state.items.length,
      itemBuilder: (context, i) {
        final item = state.items[i];
        return _TrashCard(
          tokens: tokens,
          originalPath: item.originalPath,
          isDirectory: item.isDirectory,
          remainingDays: item.remainingDays,
          onRestore: () => _restore(item.originalPath, tokens),
          onPurge: () =>
              _confirmPurge(item.originalPath, item.originalPath, tokens),
        );
      },
    );
  }

  Future<void> _restore(String originalPath, ToneTokens tokens) async {
    final path = await ref
        .read(trashControllerProvider.notifier)
        .restore(originalPath);
    if (path == null) {
      // 同名占用 → 提示改名（R123-2 不覆盖）。
      final suggested = _suggestName(originalPath);
      final newName = await _showRenameForRestore(suggested, tokens);
      if (newName == null || newName.isEmpty) return;
      await ref
          .read(trashControllerProvider.notifier)
          .restore(originalPath, suggestedName: newName);
    }
    // 恢复成功后刷新知识库当前目录，使恢复的笔记立即出现（无需手动下拉刷新）。
    await ref
        .read(knowledgeBaseControllerProvider.notifier)
        .openDirectory(ref.read(knowledgeBaseControllerProvider).currentDir);
  }

  String _suggestName(String originalPath) {
    final base = originalPath.split('/').last.replaceAll(RegExp(r'\.md$'), '');
    return '$base-恢复';
  }

  Future<String?> _showRenameForRestore(
    String suggested,
    ToneTokens tokens,
  ) async {
    final ctrl = TextEditingController(text: suggested);
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('原路径已占用'),
        content: const Text(
          '原路径已被同名项占用，请改名或选择其他路径恢复，不会覆盖现有文件。',
          style: TextStyle(fontSize: 13),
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
            child: const Text('改名恢复'),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmPurge(
    String originalPath,
    String displayName,
    ToneTokens tokens,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('彻底删除'),
        content: const Text('彻底删除后不可恢复，确认？'),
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
            child: const Text('彻底删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(trashControllerProvider.notifier).purge(originalPath);
  }
}

class _TrashCard extends StatelessWidget {
  const _TrashCard({
    required this.tokens,
    required this.originalPath,
    required this.isDirectory,
    required this.remainingDays,
    required this.onRestore,
    required this.onPurge,
  });
  final ToneTokens tokens;
  final String originalPath;
  final bool isDirectory;
  final int remainingDays;
  final VoidCallback onRestore;
  final VoidCallback onPurge;

  @override
  Widget build(BuildContext context) {
    final expiringSoon = remainingDays <= 7;
    // 标题：路径末尾（文件去掉 .md，文件夹保留原名）。
    final lastSegment = originalPath.split('/').last;
    final title = isDirectory
        ? lastSegment
        : lastSegment.replaceAll(RegExp(r'\.md$'), '');
    // 副标题：父目录路径（不含文件名本身）。
    final parentPath = originalPath.contains('/')
        ? originalPath.substring(0, originalPath.lastIndexOf('/'))
        : '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
            border: Border.all(color: DesignTokens.border),
          ),
          child: Row(
            children: [
              // 32×32 主题色方块图标。
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tokens.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  isDirectory
                      ? Icons.folder_outlined
                      : Icons.description_outlined,
                  color: tokens.primary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 10),
              // 标题 + 副标题（父路径 · 剩余天数）。
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.text,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      parentPath.isEmpty
                          ? '剩余 $remainingDays 天'
                          : '$parentPath · 剩余 $remainingDays 天',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: expiringSoon ? tokens.warning : tokens.muted,
                        fontSize: 11,
                        fontWeight: expiringSoon
                            ? FontWeight.w700
                            : FontWeight.normal,
                      ),
                    ),
                  ],
                ),
              ),
              // 右侧：恢复 + 彻底删除。
              TextButton(
                onPressed: onRestore,
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(40, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('恢复'),
              ),
              IconButton(
                icon: const Icon(Icons.delete_forever, size: 20),
                color: tokens.error,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                onPressed: onPurge,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
