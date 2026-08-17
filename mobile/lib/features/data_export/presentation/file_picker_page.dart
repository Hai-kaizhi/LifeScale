import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifescale_mobile/core/providers.dart';
import 'package:lifescale_mobile/core/contract/paths.dart' as vault_paths;
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/theme/theme_providers.dart';
import 'package:lifescale_mobile/features/knowledge_base/data/vault_tree_service.dart';
import 'package:lifescale_mobile/features/knowledge_base/presentation/knowledge_base_controller.dart';
import 'package:lifescale_mobile/features/knowledge_base/presentation/vault_browser_widgets.dart';
import 'package:lifescale_mobile/shared/widgets/markdown_preview.dart';
import 'package:path/path.dart' as p;
import 'package:screenshot/screenshot.dart';

import '../data/file_share_service.dart';
import '../data_export_providers.dart';
import '../domain/export_models.dart';

class VaultFilePickerPage extends ConsumerStatefulWidget {
  const VaultFilePickerPage({super.key});

  @override
  ConsumerState<VaultFilePickerPage> createState() =>
      _VaultFilePickerPageState();
}

class _VaultFilePickerPageState extends ConsumerState<VaultFilePickerPage> {
  String _currentDir = '';
  VaultTreeScope _scope = VaultTreeScope.user;
  final Set<String> _selected = {};
  List<TreeNode> _visibleNodes = const [];
  late Future<_PickerData> _data = _load();

  VaultTreeService get _tree => ref.read(vaultTreeServiceProvider);

  Future<_PickerData> _load() async {
    final nodes = await _tree.listDirectory(_currentDir, scope: _scope);
    return _PickerData(nodes: nodes);
  }

  void _reload() {
    setState(() => _data = _load());
  }

  void _open(String path, VaultTreeScope scope) {
    setState(() {
      _currentDir = path;
      _scope = scope;
      _data = _load();
    });
  }

  void _back() {
    if (_currentDir.isEmpty) {
      Navigator.pop(context);
      return;
    }
    final parent = p.posix.dirname(_currentDir);
    if (parent == '.') {
      _open('', VaultTreeScope.user);
    } else {
      _open(
        parent,
        vault_paths.isGeneratedPath(parent)
            ? VaultTreeScope.generated
            : VaultTreeScope.user,
      );
    }
  }

  void _toggle(String path) {
    setState(() {
      if (!_selected.add(path)) _selected.remove(path);
    });
  }

  void _toggleVisible() {
    final files = _visibleNodes.map((node) => node.relativePath).toSet();
    setState(() {
      if (files.isNotEmpty && files.every(_selected.contains)) {
        _selected.removeAll(files);
      } else {
        _selected.addAll(files);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    return PopScope(
      canPop: _currentDir.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _currentDir.isNotEmpty) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _back,
          ),
          title: const Text('选择文件或文件夹'),
          actions: [
            if (_visibleNodes.isNotEmpty)
              TextButton(onPressed: _toggleVisible, child: const Text('全选本页')),
          ],
        ),
        body: FutureBuilder(
          future: _data,
          builder: (context, snapshot) {
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final data = snapshot.data!;
            _visibleNodes = data.nodes;
            if (_currentDir.isEmpty) {
              return RefreshIndicator(
                onRefresh: () async => _reload(),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                  children: [_nodes(data.nodes, tokens)],
                ),
              );
            }
            return Column(
              children: [
                _PickerBreadcrumb(
                  currentDir: _currentDir,
                  readOnly: _scope == VaultTreeScope.generated,
                ),
                Expanded(
                  child: data.nodes.isEmpty
                      ? const Center(child: Text('这个文件夹暂无可选文件'))
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(18, 10, 18, 24),
                          children: data.nodes
                              .map((node) => _node(node, tokens))
                              .toList(),
                        ),
                ),
              ],
            );
          },
        ),
        bottomNavigationBar: SafeArea(
          child: Container(
            padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: Color(0xFFE8E3DA))),
            ),
            child: Row(
              children: [
                TextButton(
                  onPressed: _selected.isEmpty ? null : _showSelected,
                  child: Text('已选 ${_selected.length} 项'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _selected.isEmpty ? null : _next,
                  child: const Text('下一步'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _nodes(List<TreeNode> nodes, ToneTokens tokens) {
    if (nodes.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(30),
        child: Text(
          '暂无个人文件',
          textAlign: TextAlign.center,
          style: TextStyle(color: tokens.muted),
        ),
      );
    }
    return Column(children: nodes.map((node) => _node(node, tokens)).toList());
  }

  Widget _node(TreeNode node, ToneTokens tokens) => VaultEntryTile(
    tokens: tokens,
    node: node,
    selecting: true,
    selected: _selected.contains(node.relativePath),
    onTap: () => node.isDirectory
        ? _open(
            node.relativePath,
            node.readOnly ? VaultTreeScope.generated : VaultTreeScope.user,
          )
        : _toggle(node.relativePath),
    onSelectionChanged: () => _toggle(node.relativePath),
  );

  Future<void> _showSelected() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(title: Text('已选 ${_selected.length} 项')),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: (_selected.toList()..sort())
                      .map(
                        (path) => ListTile(
                          leading: Icon(vaultEntryIcon(_selectionKind(path))),
                          title: Text(p.posix.basename(path)),
                          subtitle: Text(path),
                          trailing: IconButton(
                            tooltip: '移除',
                            onPressed: () {
                              _toggle(path);
                              Navigator.pop(sheetContext);
                              _showSelected();
                            },
                            icon: const Icon(Icons.close),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _next() async {
    final paths = _selected.toList()..sort();
    if (paths.length == 1 &&
        File(AppPaths.resolveVaultPath(paths.single)).existsSync()) {
      await showFileShareOptions(context, ref, paths.single);
      return;
    }
    final service = ref.read(fileShareServiceProvider);
    late final ShareSelectionAnalysis analysis;
    try {
      analysis = await service.analyzeSelection(paths);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('选中的文件已发生变化，请刷新后重试')));
      }
      return;
    }
    if (!mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认批量分享'),
        content: Text(
          '将把 ${analysis.selectedPaths.length} 个选中项'
          '${analysis.selectedDirectoryPaths.isEmpty ? '' : '（其中 ${analysis.selectedDirectoryPaths.length} 个文件夹）'}、'
          '${analysis.expandedFilePaths.length} 个文件和 '
          '${analysis.attachmentPaths.length} 个引用附件打包为一个 ZIP。'
          '${analysis.missingPaths.isEmpty ? '' : '\n\n缺失附件：\n${analysis.missingPaths.join('\n')}'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('返回'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('继续分享'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final result = await service.share(
        FileShareRequest(relativePaths: paths, format: ShareFormat.original),
      );
      if (mounted) _showShareResult(context, result);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('批量分享准备失败，请稍后重试')));
      }
    }
  }

  VaultEntryKind _selectionKind(String path) {
    if (Directory(AppPaths.resolveVaultPath(path)).existsSync()) {
      return VaultEntryKind.folder;
    }
    return classifyVaultEntry(path);
  }
}

class _PickerData {
  const _PickerData({required this.nodes});
  final List<TreeNode> nodes;
}

class _PickerBreadcrumb extends StatelessWidget {
  const _PickerBreadcrumb({required this.currentDir, required this.readOnly});
  final String currentDir;
  final bool readOnly;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
    color: readOnly ? Theme.of(context).colorScheme.primaryContainer : null,
    child: Row(
      children: [
        if (readOnly) ...[
          const Icon(Icons.lock_outline, size: 15),
          const SizedBox(width: 5),
        ],
        Expanded(
          child: Text(
            currentDir,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

Future<void> showFileShareOptions(
  BuildContext context,
  WidgetRef ref,
  String relativePath,
) async {
  final isMarkdown = relativePath.toLowerCase().endsWith('.md');
  final format = await showModalBottomSheet<ShareFormat>(
    context: context,
    showDragHandle: true,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const ListTile(title: Text('选择分享格式')),
          ListTile(
            leading: const Icon(Icons.file_present_outlined),
            title: const Text('原始格式'),
            subtitle: const Text('Markdown 无附件直接分享；有附件时打包 ZIP'),
            onTap: () => Navigator.pop(context, ShareFormat.original),
          ),
          if (isMarkdown)
            ListTile(
              leading: const Icon(Icons.photo_size_select_actual_outlined),
              title: const Text('长图'),
              subtitle: const Text('1080px 宽 PNG，生成后可缩放预览'),
              onTap: () => Navigator.pop(context, ShareFormat.longImage),
            ),
          if (isMarkdown)
            ListTile(
              leading: const Icon(Icons.text_snippet_outlined),
              title: const Text('纯文本'),
              subtitle: const Text('可复制或调用系统分享'),
              onTap: () => Navigator.pop(context, ShareFormat.plainText),
            ),
        ],
      ),
    ),
  );
  if (format == null || !context.mounted) return;
  final includeSource = ref.read(prefsStoreProvider).shareSourceEnabled;
  final service = ref.read(fileShareServiceProvider);
  if (format == ShareFormat.original) {
    final analysis = isMarkdown
        ? await service.analyzeAttachments(relativePath)
        : const AttachmentAnalysis(paths: [], missing: []);
    if (!context.mounted) return;
    if (analysis.paths.isNotEmpty || analysis.missing.isNotEmpty) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('确认附件'),
          content: Text(
            '将打包 ${analysis.paths.length} 个本地附件。'
            '${analysis.missing.isEmpty ? '' : '\n\n缺失附件：\n${analysis.missing.join('\n')}'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('返回'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('继续分享'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    final result = await service.share(
      FileShareRequest(
        relativePaths: [relativePath],
        format: format,
        includeSource: includeSource,
      ),
    );
    if (context.mounted) _showShareResult(context, result);
  } else if (format == ShareFormat.plainText) {
    final markdown = await service.readMarkdownSnapshot(relativePath);
    final text = markdownToPlainText(
      markdown,
      sourcePath: includeSource ? relativePath : null,
    );
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('纯文本预览'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(child: SelectableText(text)),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('已复制到剪贴板')));
              }
            },
            child: const Text('复制'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(dialogContext);
              final result = await service.share(
                FileShareRequest(
                  relativePaths: [relativePath],
                  format: ShareFormat.plainText,
                  includeSource: includeSource,
                ),
              );
              if (context.mounted) _showShareResult(context, result);
            },
            child: const Text('系统分享'),
          ),
        ],
      ),
    );
  } else {
    await _createLongImage(context, ref, relativePath);
  }
}

Future<void> _createLongImage(
  BuildContext context,
  WidgetRef ref,
  String relativePath,
) async {
  final markdown = await ref
      .read(fileShareServiceProvider)
      .readMarkdownSnapshot(relativePath);
  if (!context.mounted) return;
  final tokens = ref.read(currentTokensProvider);
  final includeSource = ref.read(prefsStoreProvider).shareSourceEnabled;
  final loading = showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => const Center(
      child: Card(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 16),
              Text('正在生成长图…'),
            ],
          ),
        ),
      ),
    ),
  );
  Directory? operationDir;
  try {
    operationDir = await Directory(
      p.join(
        AppPaths.tempDir.path,
        'lifescale-op-${DateTime.now().microsecondsSinceEpoch}-long-image',
      ),
    ).create(recursive: true);
    final content = Container(
      width: 540,
      color: const Color(0xFFFAFAF7),
      padding: const EdgeInsets.all(32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LifeScaleMarkdownPreview(
            markdown: markdown,
            relativePath: relativePath,
            tokens: tokens,
            selectable: false,
          ),
          if (includeSource) ...[
            const SizedBox(height: 28),
            Divider(color: tokens.muted.withValues(alpha: .25)),
            const SizedBox(height: 8),
            Text(
              '来自 LifeScale · $relativePath',
              style: TextStyle(color: tokens.muted, fontSize: 11),
            ),
          ],
        ],
      ),
    );
    final bytes = await ScreenshotController().captureFromLongWidget(
      content,
      pixelRatio: 2,
      constraints: const BoxConstraints.tightFor(width: 540),
      delay: const Duration(milliseconds: 100),
    );
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    final width = frame.image.width;
    final height = frame.image.height;
    frame.image.dispose();
    codec.dispose();
    if (width != 1080 || height > 30000) {
      throw StateError(
        height > 30000 ? '内容超过 30,000px，请改用原始格式或纯文本' : '长图宽度生成异常',
      );
    }
    final file = File(
      p.join(
        operationDir.path,
        '${p.posix.basenameWithoutExtension(relativePath)}.png',
      ),
    );
    await file.writeAsBytes(bytes, flush: true);
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    await loading;
    if (!context.mounted) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => LongImagePreviewPage(file: file)),
    );
  } catch (error) {
    if (context.mounted) Navigator.of(context, rootNavigator: true).pop();
    await loading;
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('无法生成长图：$error')));
    }
  } finally {
    if (operationDir != null && await operationDir.exists()) {
      await operationDir.delete(recursive: true);
    }
  }
}

class LongImagePreviewPage extends ConsumerWidget {
  const LongImagePreviewPage({required this.file, super.key});
  final File file;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(
      title: const Text('长图预览'),
      actions: [
        IconButton(
          tooltip: '系统分享',
          icon: const Icon(Icons.share_outlined),
          onPressed: () async {
            final result = await ref
                .read(fileShareServiceProvider)
                .shareGeneratedImage(file.path);
            if (context.mounted) _showShareResult(context, result);
          },
        ),
      ],
    ),
    body: InteractiveViewer(
      minScale: .5,
      maxScale: 4,
      child: Center(child: Image.file(file)),
    ),
  );
}

void _showShareResult(BuildContext context, FileShareResult result) {
  final message = switch (result.status) {
    OperationStatus.completed => '已打开系统分享',
    OperationStatus.cancelled => '已取消分享',
    OperationStatus.failed => result.message ?? '分享失败',
  };
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}
