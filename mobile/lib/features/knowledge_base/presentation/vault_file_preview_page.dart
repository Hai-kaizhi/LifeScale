import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../core/storage/app_paths.dart';
import '../../../core/providers.dart';
import '../../../core/theme/theme_providers.dart';
import '../../../shared/widgets/markdown_preview.dart';
import '../../data_export/presentation/file_picker_page.dart';
import '../data/vault_tree_service.dart';
import '../../sync/presentation/version_history_page.dart';
import 'vault_browser_widgets.dart';

class VaultFilePreviewPage extends ConsumerWidget {
  const VaultFilePreviewPage({required this.relativePath, super.key});

  final String relativePath;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ref.watch(currentTokensProvider);
    if (relativePath.trim().isEmpty) {
      return const Scaffold(body: Center(child: Text('未指定要预览的文件')));
    }
    final name = p.posix.basename(relativePath);
    final kind = classifyVaultEntry(name);
    late final File file;
    try {
      file = File(AppPaths.resolveVaultPath(relativePath));
    } catch (_) {
      return const Scaffold(body: Center(child: Text('文件路径无效')));
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(name, overflow: TextOverflow.ellipsis),
        actions: [
          FutureBuilder<bool>(
            future: _hasCloudConflict(ref, relativePath),
            builder: (context, snapshot) => snapshot.data == true ? IconButton(
              tooltip: '处理同步冲突',
              onPressed: () => ref.read(cloudConflictOpenSignalProvider.notifier).state++,
              icon: const Icon(Icons.warning_amber_rounded),
            ) : const SizedBox.shrink(),
          ),
          FutureBuilder<bool>(
            future: _canShowHistory(ref),
            builder: (context, snapshot) => snapshot.data == true ? IconButton(
              tooltip: '历史版本',
              onPressed: () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => VersionHistoryPage(relativePath: relativePath),
                ));
                if (context.mounted) (context as Element).markNeedsBuild();
              },
              icon: const Icon(Icons.history),
            ) : const SizedBox.shrink(),
          ),
          IconButton(
            tooltip: '分享',
            onPressed: () => showFileShareOptions(context, ref, relativePath),
            icon: const Icon(Icons.share_outlined),
          ),
        ],
      ),
      body: FutureBuilder<_PreviewData>(
        future: _load(file, kind),
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return Center(
              child: CircularProgressIndicator(color: tokens.primary),
            );
          }
          if (snapshot.hasError || !snapshot.hasData) {
            return const Center(child: Text('文件无法读取或已经不存在'));
          }
          final data = snapshot.data!;
          return switch (kind) {
            VaultEntryKind.markdown => SingleChildScrollView(
              child: LifeScaleMarkdownPreview(
                markdown: data.text ?? '',
                relativePath: relativePath,
                tokens: tokens,
                padding: const EdgeInsets.all(18),
              ),
            ),
            VaultEntryKind.image => Container(
              color: Colors.black,
              alignment: Alignment.center,
              child: InteractiveViewer(
                minScale: .5,
                maxScale: 5,
                child: Image.file(
                  file,
                  errorBuilder: (_, _, _) => const Text(
                    '图片无法预览',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ),
            VaultEntryKind.text => SingleChildScrollView(
              padding: const EdgeInsets.all(18),
              child: SelectableText(
                data.text ?? '',
                style: TextStyle(
                  color: tokens.text,
                  fontFamily: 'monospace',
                  fontSize: 14,
                  height: 1.6,
                ),
              ),
            ),
            VaultEntryKind.attachment => _AttachmentDetails(
              relativePath: relativePath,
              name: name,
              size: data.size,
              modifiedAt: data.modifiedAt,
              tokens: tokens,
              onShare: () => showFileShareOptions(context, ref, relativePath),
            ),
            VaultEntryKind.folder => const SizedBox.shrink(),
          };
        },
      ),
    );
  }

  Future<_PreviewData> _load(File file, VaultEntryKind kind) async {
    final stat = await file.stat();
    String? text;
    if (kind == VaultEntryKind.markdown || kind == VaultEntryKind.text) {
      text = await file.readAsString();
    }
    return _PreviewData(text: text, size: stat.size, modifiedAt: stat.modified);
  }
}

Future<bool> _canShowHistory(WidgetRef ref) async {
  final state = await ref.read(syncServiceProvider).loadState();
  final token = await ref.read(secureTokenStoreProvider).getAccessToken();
  return state.enabled && token != null;
}

Future<bool> _hasCloudConflict(WidgetRef ref, String path) async {
  final state = await ref.read(syncServiceProvider).loadState();
  if (!state.enabled) return false;
  final token = await ref.read(secureTokenStoreProvider).getAccessToken();
  if (token == null) return false;
  final conflicts = await ref.read(syncRepositoryProvider).listConflicts(accessToken: token);
  return conflicts?.conflicts.any((item) => item.path == path) ?? false;
}

class _AttachmentDetails extends StatelessWidget {
  const _AttachmentDetails({
    required this.relativePath,
    required this.name,
    required this.size,
    required this.modifiedAt,
    required this.tokens,
    required this.onShare,
  });

  final String relativePath;
  final String name;
  final int size;
  final DateTime modifiedAt;
  final ToneTokens tokens;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.attach_file, size: 54, color: tokens.primary),
                const SizedBox(height: 14),
                Text(
                  name,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: tokens.text,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 18),
                _detail(
                  '类型',
                  p.extension(name).isEmpty ? '无扩展名附件' : p.extension(name),
                ),
                _detail('大小', formatBytes(size)),
                _detail(
                  '修改时间',
                  modifiedAt.toLocal().toString().split('.').first,
                ),
                _detail('位置', relativePath),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: onShare,
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('分享文件'),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  Widget _detail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 72,
          child: Text(label, style: TextStyle(color: tokens.muted)),
        ),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );
}

class _PreviewData {
  const _PreviewData({
    required this.text,
    required this.size,
    required this.modifiedAt,
  });
  final String? text;
  final int size;
  final DateTime modifiedAt;
}
