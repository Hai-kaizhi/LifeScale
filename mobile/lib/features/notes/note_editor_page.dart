import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/design_tokens.dart';
import '../../core/theme/theme_providers.dart';
import '../../shared/widgets/markdown_preview.dart';
import '../knowledge_base/domain/knowledge_base_state.dart';
import '../knowledge_base/presentation/note_editor_controller.dart';
import '../data_export/presentation/file_picker_page.dart';

/// 笔记编辑器页（R-116 编辑）。
///
/// 源码模式（TextField，未知语法逐字保留）+ 预览模式（Markdown 渲染）手动切换。
/// 内存草稿是权威展示来源；自动保存串行 latest-wins；脏草稿期间外部修改进入显式冲突。
class NoteEditorPage extends ConsumerStatefulWidget {
  const NoteEditorPage({super.key, required this.relativePath});

  final String relativePath;

  @override
  ConsumerState<NoteEditorPage> createState() => _NoteEditorPageState();
}

class _NoteEditorPageState extends ConsumerState<NoteEditorPage> {
  late final TextEditingController _sourceCtrl;

  bool _listenerAttached = false;

  @override
  void initState() {
    super.initState();
    _sourceCtrl = TextEditingController();
    // 首帧后加载文件内容到草稿与源码输入框。
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await ref
          .read(noteEditorControllerProvider(widget.relativePath).notifier)
          .load();
      final draft = ref
          .read(noteEditorControllerProvider(widget.relativePath))
          .draft;
      _sourceCtrl.text = draft;
      if (!_listenerAttached) {
        _sourceCtrl.addListener(_onSourceChanged);
        _listenerAttached = true;
      }
    });
  }

  @override
  void dispose() {
    if (_listenerAttached) {
      _sourceCtrl.removeListener(_onSourceChanged);
    }
    _sourceCtrl.dispose();
    super.dispose();
  }

  void _onSourceChanged() {
    ref
        .read(noteEditorControllerProvider(widget.relativePath).notifier)
        .edit(_sourceCtrl.text);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(noteEditorControllerProvider(widget.relativePath));

    // 一次性消息。
    ref.listen(noteEditorControllerProvider(widget.relativePath), (_, next) {
      if (next.message != null && next.message!.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(next.message!)));
        ref
            .read(noteEditorControllerProvider(widget.relativePath).notifier)
            .clearMessage();
      }
      // 冲突弹层。
      if (next.conflict.isPending) {
        _showConflictDialog(next);
      }
    });

    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      appBar: AppBar(
        backgroundColor: const Color(0xFFFAFAF7),
        elevation: 0,
        title: Text(
          _titleFromPath(widget.relativePath),
          style: TextStyle(
            color: tokens.text,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          color: tokens.text,
          onPressed: () {
            // 返回前冲刷待保存草稿。
            if (state.dirty) {
              ref
                  .read(
                    noteEditorControllerProvider(widget.relativePath).notifier,
                  )
                  .save();
            }
            Navigator.of(context).pop();
          },
        ),
        actions: [
          IconButton(
            tooltip: '分享',
            icon: const Icon(Icons.share_outlined),
            onPressed: () async {
              final controller = ref.read(
                noteEditorControllerProvider(widget.relativePath).notifier,
              );
              await controller.save();
              if (!context.mounted) return;
              if (controller.hasDirtyDraft) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('草稿尚未保存，已停止分享')));
                return;
              }
              await showFileShareOptions(context, ref, widget.relativePath);
            },
          ),
          if (state.saving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          else if (state.dirty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: Text(
                  '未保存',
                  style: TextStyle(color: tokens.warning, fontSize: 12),
                ),
              ),
            ),
          // 模式切换（R-116 双模）。
          _ModeToggle(
            tokens: tokens,
            mode: state.mode,
            forceSourceMode: state.forceSourceMode,
            onChanged: (m) => ref
                .read(
                  noteEditorControllerProvider(widget.relativePath).notifier,
                )
                .switchMode(m),
          ),
        ],
      ),
      body: Column(
        children: [
          if (state.forceSourceMode)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 4),
              child: const Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 16,
                    color: DesignTokens.warning,
                  ),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '该文档含编辑器无法安全呈现的语法，已切换为源码模式，原文会完整保留。',
                      style: TextStyle(
                        color: DesignTokens.warning,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: state.mode == EditorMode.preview && !state.forceSourceMode
                ? _buildPreview(tokens, state.draft)
                : _buildSource(tokens),
          ),
        ],
      ),
    );
  }

  Widget _buildSource(ToneTokens tokens) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
      child: TextField(
        controller: _sourceCtrl,
        maxLines: null,
        expands: true,
        // expands:true 时内容默认垂直居中观感；强制从顶部开始输入。
        textAlignVertical: TextAlignVertical.top,
        style: TextStyle(
          color: tokens.text,
          fontSize: 14,
          fontFamily: 'monospace',
          height: 1.6,
        ),
        decoration: InputDecoration(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: const BorderSide(color: DesignTokens.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: tokens.primary, width: 1.5),
          ),
          contentPadding: const EdgeInsets.all(16),
        ),
      ),
    );
  }

  Widget _buildPreview(ToneTokens tokens, String content) {
    return SingleChildScrollView(
      child: LifeScaleMarkdownPreview(
        markdown: content,
        relativePath: widget.relativePath,
        tokens: tokens,
        padding: const EdgeInsets.fromLTRB(18, 8, 18, 18),
      ),
    );
  }

  void _showConflictDialog(NoteEditorState state) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('文件已被外部修改'),
        content: const Text('请选择保留你的修改或载入最新版本。系统不会自动覆盖任何一方。'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              ref
                  .read(
                    noteEditorControllerProvider(widget.relativePath).notifier,
                  )
                  .resolveConflictLoadDisk()
                  .then((_) {
                    final draft = ref
                        .read(noteEditorControllerProvider(widget.relativePath))
                        .draft;
                    _sourceCtrl.text = draft;
                  });
            },
            child: const Text('载入最新版'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              ref
                  .read(
                    noteEditorControllerProvider(widget.relativePath).notifier,
                  )
                  .resolveConflictKeepDraft();
            },
            child: const Text('保留我的修改'),
          ),
        ],
      ),
    );
  }

  String _titleFromPath(String path) {
    final segs = path.split('/');
    return segs.isEmpty ? path : segs.last.replaceAll(RegExp(r'\.md$'), '');
  }
}

class _ModeToggle extends StatelessWidget {
  const _ModeToggle({
    required this.tokens,
    required this.mode,
    required this.forceSourceMode,
    required this.onChanged,
  });
  final ToneTokens tokens;
  final EditorMode mode;
  final bool forceSourceMode;
  final ValueChanged<EditorMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: SegmentedButton<EditorMode>(
        style: const ButtonStyle(
          visualDensity: VisualDensity(horizontal: -3, vertical: -2),
        ),
        segments: const [
          ButtonSegment(
            value: EditorMode.source,
            label: Text('编辑', style: TextStyle(fontSize: 12)),
          ),
          ButtonSegment(
            value: EditorMode.preview,
            label: Text('预览', style: TextStyle(fontSize: 12)),
          ),
        ],
        selected: {forceSourceMode ? EditorMode.source : mode},
        onSelectionChanged: (s) => onChanged(s.first),
      ),
    );
  }
}
