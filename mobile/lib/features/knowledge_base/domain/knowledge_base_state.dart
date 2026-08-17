import '../../../core/contract/fingerprint.dart';
import '../../../core/contract/paths.dart' as vault_paths;
import '../data/vault_tree_service.dart';

/// 知识库浏览状态。
enum KbStatus { loading, ready, error }

/// 编辑器模式（R-116 双模：源码 / 预览）。
enum EditorMode { source, preview }

/// 知识库浏览 + 编辑 UI 状态（R-116 浏览、R-117 文件 CRUD）。
class KnowledgeBaseState {
  const KnowledgeBaseState({
    this.status = KbStatus.loading,
    this.currentDir = '',
    this.breadcrumb = const [''],
    this.nodes = const [],
    this.selectedNode,
    this.treeRevision = 0,
    this.message,
    this.error,
  });

  /// 当前所在目录相对路径（'' 表示根）。
  final String currentDir;

  /// 面包屑：从根到当前级的目录名列表；首项恒为 ''（代表"全部"）。
  final List<String> breadcrumb;

  /// 当前级文件/文件夹列表。
  final List<TreeNode> nodes;

  /// 选中的节点（点击进入下级或编辑）。
  final TreeNode? selectedNode;

  /// 文件树修订号（变更类操作前校验，R117-4）。
  final int treeRevision;

  final KbStatus status;

  /// 一次性提示（SnackBar）。
  final String? message;

  final String? error;

  bool get isGeneratedArea => vault_paths.isGeneratedPath(currentDir);

  KnowledgeBaseState copyWith({
    KbStatus? status,
    String? currentDir,
    List<String>? breadcrumb,
    List<TreeNode>? nodes,
    TreeNode? selectedNode,
    bool clearSelectedNode = false,
    int? treeRevision,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) {
    return KnowledgeBaseState(
      status: status ?? this.status,
      currentDir: currentDir ?? this.currentDir,
      breadcrumb: breadcrumb ?? this.breadcrumb,
      nodes: nodes ?? this.nodes,
      selectedNode: clearSelectedNode
          ? null
          : (selectedNode ?? this.selectedNode),
      treeRevision: treeRevision ?? this.treeRevision,
      message: clearMessage ? null : (message ?? this.message),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 笔记编辑器 UI 状态（R-116 编辑）。
///
/// 内存草稿（[draft]）是用户编辑的权威展示来源；保存成功只更新
/// [lastSavedFingerprint]，不替换草稿——避免保存回声重载编辑器（R116-6）。
class NoteEditorState {
  const NoteEditorState({
    required this.relativePath,
    this.draft = '',
    this.lastSavedFingerprint,
    this.dirty = false,
    this.saving = false,
    this.mode = EditorMode.source,
    this.forceSourceMode = false,
    this.conflict = const EditorConflict.none(),
    this.message,
    this.error,
  });

  final String relativePath;

  /// 内存草稿（用户编辑的权威来源，源码文本逐字保留，未知语法天然不丢）。
  final String draft;

  /// 上一次成功保存取得的指纹（下次保存的预期指纹）。
  final FileFingerprint? lastSavedFingerprint;

  final bool dirty;
  final bool saving;
  final EditorMode mode;

  /// 强制源码模式（含未知/受保护语法时置 true，R116-2）。
  final bool forceSourceMode;

  final EditorConflict conflict;
  final String? message;
  final String? error;

  NoteEditorState copyWith({
    String? draft,
    FileFingerprint? lastSavedFingerprint,
    bool? dirty,
    bool? saving,
    EditorMode? mode,
    bool? forceSourceMode,
    EditorConflict? conflict,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) {
    return NoteEditorState(
      relativePath: relativePath,
      draft: draft ?? this.draft,
      lastSavedFingerprint: lastSavedFingerprint ?? this.lastSavedFingerprint,
      dirty: dirty ?? this.dirty,
      saving: saving ?? this.saving,
      mode: mode ?? this.mode,
      forceSourceMode: forceSourceMode ?? this.forceSourceMode,
      conflict: conflict ?? this.conflict,
      message: clearMessage ? null : (message ?? this.message),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 编辑器写冲突（脏草稿期间文件被外部修改，R116-7/R117-5）。
class EditorConflict {
  const EditorConflict.none()
    : phase = ConflictPhase.none,
      diskContent = null,
      localDraft = '';
  const EditorConflict.pending({
    required this.diskContent,
    required this.localDraft,
  }) : phase = ConflictPhase.pending;

  final ConflictPhase phase;
  final String? diskContent;
  final String localDraft;

  bool get isPending => phase == ConflictPhase.pending;
}

enum ConflictPhase { none, pending }
