import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/contract/fingerprint.dart';
import '../../../core/providers.dart';
import '../../../core/service/file_kernel_service.dart';
import '../../../core/util/mutation_queue.dart';
import '../data/vault_tree_service.dart';
import '../domain/knowledge_base_state.dart';
import 'knowledge_base_controller.dart';

/// 笔记编辑器控制器（R-116 编辑）。
///
/// 设计要点（对齐 v0.2.1 TodayController 范式）：
/// - 内存草稿（[NoteEditorState.draft]）是权威展示来源；保存成功只更新
///   [lastSavedFingerprint]，不替换草稿——避免保存回声重载编辑器、丢焦点（R116-6）。
/// - 串行 latest-wins 自动保存（停止输入约 1.2s 后触发）；旧响应不覆盖新草稿（R116-6）。
/// - 含未知/受保护语法的文件强制源码模式（R116-2）——源码模式下未知片段逐字保留。
/// - 模式切换不丢草稿/选择/滚动（R116-4）——切换时草稿在 state 中保持，UI 层保留滚动。
/// - 脏草稿期间外部修改进入显式冲突，不自动覆盖（R116-7/R117-5）。
class NoteEditorController extends StateNotifier<NoteEditorState> {
  NoteEditorController(
    this._service,
    String relativePath, {
    this.onSaved,
  }) : super(NoteEditorState(relativePath: relativePath));

  final VaultTreeService _service;

  /// 保存成功后的回调（R2b）：触发即时同步（上传+拉取），
  /// 不再依赖下一个 60s 轮询的清单扫描才发现内容变更。
  final Future<void> Function()? onSaved;

  final MutationQueue _mutationQueue = MutationQueue();
  int _saveSeq = 0;
  Timer? _debounce;
  bool get hasDirtyDraft => state.dirty;

  /// 加载文件内容到草稿。
  Future<void> load() async {
    try {
      final read = await _service.readFile(state.relativePath);
      if (read == null) {
        // 文件不存在（新建场景）：草稿置空，首次创建用 null 指纹。
        state = state.copyWith(draft: '', forceSourceMode: false);
        return;
      }
      final force = _containsUnknownSyntax(read.content);
      state = state.copyWith(
        draft: read.content,
        lastSavedFingerprint: read.fingerprint,
        forceSourceMode: force,
        mode: force ? EditorMode.source : state.mode,
      );
    } catch (e) {
      state = state.copyWith(error: '加载失败：$e');
    }
  }

  /// 用户编辑输入（更新内存草稿，触发防抖自动保存）。
  void edit(String content) {
    state = state.copyWith(draft: content, dirty: true, clearMessage: true);
    _scheduleSave();
  }

  /// 切换编辑/预览模式（R116-4 不丢草稿）。
  void switchMode(EditorMode mode) {
    // 强制源码模式时不允许切到预览（R116-2）。
    if (state.forceSourceMode && mode == EditorMode.preview) {
      state = state.copyWith(message: '该文档含编辑器无法安全呈现的语法，已切换为源码模式，原文会完整保留。');
      return;
    }
    state = state.copyWith(mode: mode);
  }

  /// 手动保存（立即触发，绕过防抖）。
  Future<void> save() async {
    _debounce?.cancel();
    await _saveNow();
  }

  // ── 冲突决断（R116-7/R117-5 不自动覆盖）──

  /// 保留本地草稿：以草稿为基线重新读磁盘取当前指纹再写回。
  Future<void> resolveConflictKeepDraft() async {
    if (!state.conflict.isPending) return;
    state = state.copyWith(conflict: const EditorConflict.none());
    await _saveNow(forceReloadBaseline: true);
  }

  /// 载入磁盘最新版：丢弃草稿差异。
  Future<void> resolveConflictLoadDisk() async {
    if (!state.conflict.isPending) return;
    state = state.copyWith(conflict: const EditorConflict.none());
    await load();
  }

  /// 消费一次性消息。
  void clearMessage() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
  }

  // ── 内部 ──

  void _scheduleSave() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 1200), _saveNow);
  }

  Future<void> _saveNow({bool forceReloadBaseline = false}) async {
    final mySeq = ++_saveSeq;
    state = state.copyWith(saving: true, conflict: const EditorConflict.none());
    await _mutationQueue.run(state.relativePath, () async {
      if (mySeq != _saveSeq) return; // 过期请求丢弃

      FileFingerprint? expected = state.lastSavedFingerprint;
      if (forceReloadBaseline) {
        final fresh = await _service.readFile(state.relativePath);
        expected = fresh?.fingerprint;
      }

      final result = await _service.saveNote(
        relativePath: state.relativePath,
        content: state.draft,
        expectedFingerprint: expected,
      );

      if (mySeq != _saveSeq) return;

      switch (result) {
        case WriteSuccess(:final fingerprint):
          state = state.copyWith(
            lastSavedFingerprint: fingerprint,
            dirty: false,
            saving: false,
          );
          // R2b：落盘成功即触发一次同步循环（未登录/未开启时内部安全跳过）
          await onSaved?.call();
        case WriteConflict(:final diskLatest, :final localDraft):
          state = state.copyWith(
            saving: false,
            conflict: EditorConflict.pending(
              diskContent: diskLatest?.content,
              localDraft: localDraft,
            ),
            message: '文件已被外部修改，请选择保留你的修改或载入最新版本',
          );
        case WriteError(:final message):
          state = state.copyWith(
            saving: false,
            message: message.isEmpty ? '保存失败，已保留内容，请重试' : '保存失败：$message',
          );
      }
    });
  }

  /// 粗判是否含未知/受保护语法（R116-2）。
  /// 检测 frontmatter、HTML 注释、自定义扩展等编辑器无法安全往返的片段。
  bool _containsUnknownSyntax(String content) {
    if (content.startsWith('---\n')) return true; // YAML frontmatter
    if (content.contains('<!-- ')) return true; // HTML 注释
    if (RegExp(r'\[\[.+\]\]').hasMatch(content)) return true; // 双链
    return false;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}

/// 编辑器 controller provider：由路由参数 family 提供按文件路径的独立实例。
final noteEditorControllerProvider = StateNotifierProvider.family
    .autoDispose<NoteEditorController, NoteEditorState, String>((
      ref,
      relativePath,
    ) {
      final service = ref.watch(vaultTreeServiceProvider);
      final controller = NoteEditorController(
        service,
        relativePath,
        onSaved: () => ref.read(syncEngineProvider).runOnce(),
      );
      final registry = ref.watch(draftFlushRegistryProvider);
      registry.register(controller, () async {
        if (!controller.hasDirtyDraft) return;
        await controller.save();
        if (controller.hasDirtyDraft) throw StateError('笔记草稿保存失败');
      });
      ref.onDispose(() => registry.unregister(controller));
      return controller;
    });
