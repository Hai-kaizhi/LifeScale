import 'dart:io';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/paths.dart' as vault_paths;
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

import 'vault_order_store.dart';

/// 知识库文件树服务（R-116 浏览、R-117 文件 CRUD）。
///
/// 负责"逐级进入 + 面包屑"式浏览整个活动仓库，以及文件/文件夹的
/// 新建/重命名/移动/删除。所有写入复用 [FileKernelService] 的指纹原子写入；
/// 路径合法性复用 [AppPaths.resolveVaultPath]；生成区与 `.lifescale` 受只读保护。
///
/// 业务规则：R116-1（覆盖全部 Markdown、保护 .lifescale）、R117-1（路径合法、
/// 不越界、大小写折叠后不重名）、R117-2（重名不覆盖）、R117-3（删除移交回收站）、
/// R117-4（变更前校验文件树修订号）。
class VaultTreeService {
  VaultTreeService(
    this._kernel, [
    VaultOperationCoordinator? coordinator,
    VaultOrderStore? orderStore,
    Future<void> Function(String path, bool isDirectory, bool deleted)?
    onVaultChanged,
  ]) : _coordinator = coordinator ?? globalVaultOperationCoordinator,
       _orderStore = orderStore ?? VaultOrderStore(),
       _onVaultChanged = onVaultChanged;

  final FileKernelService _kernel;
  final VaultOperationCoordinator _coordinator;
  final VaultOrderStore _orderStore;
  final Future<void> Function(String path, bool isDirectory, bool deleted)?
  _onVaultChanged;

  /// 单调递增的文件树修订号：任何变更类操作（新建/重命名/移动/删除）后自增。
  /// 调用方在执行变更前读取当前值，操作时携带；若期间被外部改动导致不一致，
  /// 由调用方刷新后重试（R117-4）。
  int _treeRevision = 0;
  int get treeRevision => _treeRevision;

  /// 列出某级目录下的文件夹与文件（R116-1 逐级进入）。
  ///
  /// [dirRelative] 为相对仓库根的目录路径，空串表示根目录。
  /// 普通浏览从仓库根目录直接呈现真实结构：根下只有一个
  /// `我的记录`，它内部再包含每日卡片、周报和月报。[scope] 仅用于
  /// 进入固定生成目录后继续传播只读语义。
  Future<List<TreeNode>> listDirectory(
    String dirRelative, {
    VaultTreeScope scope = VaultTreeScope.user,
  }) async {
    final abs = dirRelative.isEmpty
        ? AppPaths.vaultRoot.path
        : AppPaths.resolveVaultPath(dirRelative);
    final dir = Directory(abs);
    if (!await dir.exists()) return const [];
    final nodes = <TreeNode>[];
    await for (final entry in dir.list(followLinks: false)) {
      final name = p.basename(entry.path);
      // 排除隐藏/内部目录（.lifescale 等）。
      if (name.startsWith('.')) continue;
      final relative = dirRelative.isEmpty ? name : '$dirRelative/$name';
      if (AppPaths.isInternalRuntimePath(relative)) continue;
      if (scope == VaultTreeScope.generated &&
          !vault_paths.isGeneratedPath(relative)) {
        continue;
      }
      final stat = await entry.stat();
      final generated = vault_paths.isGeneratedPath(relative);
      if (entry is Directory) {
        nodes.add(
          TreeNode(
            name: name,
            relativePath: relative,
            kind: VaultEntryKind.folder,
            origin: generated
                ? VaultEntryOrigin.generated
                : VaultEntryOrigin.user,
            readOnly: generated,
            size: 0,
            modifiedAt: stat.modified,
            createdAt: stat.changed,
          ),
        );
      } else if (entry is File) {
        nodes.add(
          TreeNode(
            name: name,
            relativePath: relative,
            kind: classifyVaultEntry(name),
            origin: generated
                ? VaultEntryOrigin.generated
                : VaultEntryOrigin.user,
            readOnly: generated,
            size: stat.size,
            modifiedAt: stat.modified,
            createdAt: stat.changed,
          ),
        );
      }
    }
    final createdAt = await _orderStore.ensureCreatedAt({
      for (final node in nodes) node.relativePath: node.createdAt,
    });
    final normalized = nodes
        .map(
          (node) => node.copyWith(
            createdAt: createdAt[node.relativePath] ?? node.createdAt,
          ),
        )
        .toList();
    final manual = await _orderStore.readOrder(dirRelative);
    final ranks = <String, int>{
      for (var i = 0; i < manual.length; i++) manual[i]: i,
    };
    normalized.sort((a, b) {
      if (ranks.isNotEmpty) {
        final aRank = ranks[a.relativePath];
        final bRank = ranks[b.relativePath];
        if (aRank != null || bRank != null) {
          if (aRank == null) return 1;
          if (bRank == null) return -1;
          return aRank.compareTo(bRank);
        }
      }
      final aRecords = a.relativePath == vault_paths.kGeneratedRoot;
      final bRecords = b.relativePath == vault_paths.kGeneratedRoot;
      if (aRecords != bRecords) return aRecords ? -1 : 1;
      final byCreated = a.createdAt.compareTo(b.createdAt);
      return byCreated != 0 ? byCreated : a.name.compareTo(b.name);
    });
    return normalized;
  }

  /// 保存当前目录的完整人工顺序。新增但未在该列表中的项目会按
  /// 创建时间追加到已排序项之后。
  Future<void> reorder(String directory, List<String> orderedPaths) async {
    if (orderedPaths.toSet().length != orderedPaths.length) {
      throw const VaultTreeException('排序失败：列表中存在重复项');
    }
    for (final path in orderedPaths) {
      final parent = p.posix.dirname(path);
      final normalizedParent = parent == '.' ? '' : parent;
      if (normalizedParent != directory ||
          AppPaths.isInternalRuntimePath(path)) {
        throw const VaultTreeException('排序失败：文件位置已发生变化');
      }
    }
    await _coordinator.runWrite(
      () => _orderStore.writeOrder(directory, orderedPaths),
    );
    _treeRevision++;
  }

  Future<Map<String, int>> generatedDocumentCounts() async {
    final result = <String, int>{};
    for (final dir in <String>[
      vault_paths.kDailyDir,
      vault_paths.kWeeklyReportDir,
      vault_paths.kMonthlyReportDir,
    ]) {
      var count = 0;
      final root = Directory(AppPaths.resolveVaultPath(dir));
      if (await root.exists()) {
        await for (final entity in root.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is File && entity.path.toLowerCase().endsWith('.md')) {
            count++;
          }
        }
      }
      result[dir] = count;
    }
    return result;
  }

  /// 读取文件内容 + 指纹（R-116 编辑）。文件不存在返回 null。
  Future<FileRead?> readFile(String relativePath) async {
    return _kernel.read(relativePath);
  }

  /// 判断某路径是否只读（生成区或 .lifescale 内部）——写操作前校验（R117-1）。
  bool isReadOnly(String relativePath) {
    if (AppPaths.isInternalRuntimePath(relativePath)) return true;
    return vault_paths.isGeneratedPath(relativePath);
  }

  /// 路径合法性校验（R117-1：禁止越界/绝对路径/空段）。
  /// 合法返回 null，非法返回中文错误原因。
  String? validatePath(String relativePath) {
    try {
      AppPaths.resolveVaultPath(relativePath);
      return null;
    } on PathTraversalException catch (e) {
      return e.message;
    }
  }

  /// 判断目标路径是否已存在（R117-2 重名不覆盖）。
  Future<bool> exists(String relativePath) async {
    final abs = AppPaths.resolveVaultPath(relativePath);
    return File(abs).existsSync() || Directory(abs).existsSync();
  }

  /// 新建 Markdown 笔记（R-117）。返回新文件的相对路径。
  ///
  /// 目标位置存在重名时抛 [VaultTreeException]，调用方提示改名（R117-2）。
  Future<String> createNote(String dirRelative, String title) async {
    if (dirRelative.isNotEmpty && isReadOnly(dirRelative)) {
      throw const VaultTreeException('LifeScale 记录为只读，不能在这里新建笔记');
    }
    final safe = _safeName(title);
    final path = dirRelative.isEmpty ? '$safe.md' : '$dirRelative/$safe.md';
    final err = validatePath(path);
    if (err != null) throw VaultTreeException(err);
    if (await exists(path)) {
      throw const VaultTreeException('该位置已存在同名项，请改名后重试');
    }
    // 首次创建：expectedFingerprint=null（期望文件不存在）。
    final result = await _kernel.write(
      relativePath: path,
      content: '',
      expectedFingerprint: null,
    );
    if (result is WriteError) {
      throw VaultTreeException('创建失败：${result.message}');
    }
    if (result is WriteConflict) {
      throw const VaultTreeException('该位置已存在同名项，请改名后重试');
    }
    await _orderStore.registerCreated(path, DateTime.now());
    _treeRevision++;
    await _notifyVaultChanged(path, false, false);
    return path;
  }

  /// 新建文件夹（R-117）。
  Future<String> createFolder(String dirRelative, String name) async {
    if (dirRelative.isNotEmpty && isReadOnly(dirRelative)) {
      throw const VaultTreeException('LifeScale 记录为只读，不能在这里新建文件夹');
    }
    final safe = _safeName(name);
    final path = dirRelative.isEmpty ? safe : '$dirRelative/$safe';
    final err = validatePath(path);
    if (err != null) throw VaultTreeException(err);
    if (await exists(path)) {
      throw const VaultTreeException('该位置已存在同名项，请改名后重试');
    }
    final abs = AppPaths.resolveVaultPath(path);
    await _coordinator.runWrite(() => Directory(abs).create(recursive: false));
    await _orderStore.registerCreated(path, DateTime.now());
    _treeRevision++;
    await _notifyVaultChanged(path, true, false);
    return path;
  }

  /// 重命名文件/文件夹（R-117）。目标重名时抛异常，不覆盖（R117-2）。
  Future<String> rename(String oldRelative, String newTitle) async {
    if (isReadOnly(oldRelative)) {
      throw const VaultTreeException('该项受保护，不可重命名');
    }
    final isDir = await _isDirectory(oldRelative);
    var safe = _safeName(newTitle);
    // 文件保留原扩展名（用户输入通常是标题，不含后缀）。
    if (!isDir) {
      final extension = p.posix.extension(oldRelative);
      if (extension.isNotEmpty && p.posix.extension(safe).isEmpty) {
        safe = '$safe$extension';
      }
    }
    final parent = p.posix.dirname(oldRelative);
    final newRel = parent == '.' ? safe : '$parent/$safe';
    if (newRel == oldRelative) return oldRelative;
    final err = validatePath(newRel);
    if (err != null) throw VaultTreeException(err);
    if (await exists(newRel)) {
      throw const VaultTreeException('该位置已存在同名项，请改名后重试');
    }
    final oldAbs = AppPaths.resolveVaultPath(oldRelative);
    final newAbs = AppPaths.resolveVaultPath(newRel);
    await _coordinator.runWrite(
      () => (isDir ? Directory(oldAbs) : File(oldAbs)).rename(newAbs),
    );
    await _orderStore.replacePath(oldRelative, newRel);
    _treeRevision++;
    await _notifyVaultChanged(oldRelative, isDir, true);
    await _notifyVaultChanged(newRel, isDir, false);
    return newRel;
  }

  /// 移动文件/文件夹到目标目录（R-117）。目标重名不覆盖（R117-2）。
  Future<String> move(String srcRelative, String destDirRelative) async {
    if (isReadOnly(srcRelative)) {
      throw const VaultTreeException('该项受保护，不可移动');
    }
    final base = p.posix.basename(srcRelative);
    final destRel = destDirRelative.isEmpty ? base : '$destDirRelative/$base';
    if (destRel == srcRelative) return srcRelative;
    final err = validatePath(destRel);
    if (err != null) throw VaultTreeException(err);
    if (await exists(destRel)) {
      throw const VaultTreeException('该位置已存在同名项，请改名后重试');
    }
    final isDir = await _isDirectory(srcRelative);
    final srcAbs = AppPaths.resolveVaultPath(srcRelative);
    final destAbs = AppPaths.resolveVaultPath(destRel);
    // 确保目标父目录存在。
    await File(destAbs).parent.create(recursive: true);
    await _coordinator.runWrite(
      () => (isDir ? Directory(srcAbs) : File(srcAbs)).rename(destAbs),
    );
    await _orderStore.replacePath(srcRelative, destRel);
    _treeRevision++;
    await _notifyVaultChanged(srcRelative, isDir, true);
    await _notifyVaultChanged(destRel, isDir, false);
    return destRel;
  }

  /// 保存笔记内容（R-116 编辑）。带预期指纹校验，返回写入结果。
  Future<WriteResult> saveNote({
    required String relativePath,
    required String content,
    FileFingerprint? expectedFingerprint,
  }) async {
    if (isReadOnly(relativePath)) {
      return const WriteError(message: 'LifeScale 记录为只读，请从今日或回看页面修改');
    }
    final result = await _kernel.write(
      relativePath: relativePath,
      content: content,
      expectedFingerprint: expectedFingerprint,
    );
    if (result is! WriteError && result is! WriteConflict) {
      await _notifyVaultChanged(relativePath, false, false);
    }
    return result;
  }

  /// 物理删除文件（仅回收站彻底删除时调用；常规删除走回收站移交 R-123）。
  Future<void> deletePhysical(String relativePath) async {
    if (isReadOnly(relativePath)) {
      throw const VaultTreeException('LifeScale 记录为只读，不可删除');
    }
    final isDirectory = await _isDirectory(relativePath);
    await _coordinator.runWrite(() async {
      final abs = AppPaths.resolveVaultPath(relativePath);
      final f = File(abs);
      if (await f.exists()) {
        await f.delete();
      } else {
        final d = Directory(abs);
        if (await d.exists()) await d.delete(recursive: true);
      }
    });
    await _orderStore.removePath(relativePath);
    _treeRevision++;
    await _notifyVaultChanged(relativePath, isDirectory, true);
  }

  /// 递归收集目录下所有文件（相对路径 + 内容），用于删除文件夹前序列化快照。
  /// [baseDirRelative] 是目录的仓库相对路径；返回的 path 是相对该目录的子路径
  /// （如 "子目录/笔记.md"），content 为文件正文。
  Future<List<({String path, String content})>> collectTreeFiles(
    String baseDirRelative,
  ) async {
    final result = <({String path, String content})>[];
    final abs = baseDirRelative.isEmpty
        ? AppPaths.vaultRoot.path
        : AppPaths.resolveVaultPath(baseDirRelative);
    final dir = Directory(abs);
    if (!await dir.exists()) return result;
    final vaultRootPath = AppPaths.vaultRoot.path;
    await for (final entry in dir.list(recursive: true, followLinks: false)) {
      if (entry is! File) continue;
      final name = p.basename(entry.path);
      if (name.startsWith('.')) continue;
      if (!name.toLowerCase().endsWith('.md')) continue;
      // 相对于仓库根的完整路径（用 p.relative 正确处理平台分隔符，无前导斜杠）。
      final fullRel = p.relative(entry.path, from: vaultRootPath);
      // 统一为 posix 风格（/ 分隔），再相对删除目录取子路径。
      final fullPosix = p.posix.joinAll(p.split(fullRel));
      final subPath = baseDirRelative.isEmpty
          ? fullPosix
          : fullPosix.substring(baseDirRelative.length + 1);
      // 单个文件读取失败不应中断整个收集（删除文件夹时尽力快照）。
      try {
        final content = await entry.readAsString();
        result.add((path: subPath, content: content));
      } catch (_) {
        // 跳过无法读取的文件，其余正常收集。
      }
    }
    return result;
  }

  /// 从序列化的文件列表重建目录树（恢复文件夹用）。
  /// [baseDirRelative] 是恢复目标目录的仓库相对路径；
  /// [files] 是 collectTreeFiles 收集的 (子路径, 内容) 列表。
  /// 逐个创建父目录 + 写入文件内容（不校验指纹，恢复创建场景）。
  Future<void> restoreTree(
    String baseDirRelative,
    List<({String path, String content})> files,
  ) async {
    for (final f in files) {
      final fullRel = baseDirRelative.isEmpty
          ? f.path
          : '$baseDirRelative/${f.path}';
      // 确保父目录存在。
      final parent = p.posix.dirname(fullRel);
      if (parent != '.') {
        final parentAbs = AppPaths.resolveVaultPath(parent);
        await Directory(parentAbs).create(recursive: true);
      }
      await _kernel.write(
        relativePath: fullRel,
        content: f.content,
        expectedFingerprint: null, // 恢复创建，期望文件不存在
      );
    }
    _treeRevision++;
    await _notifyVaultChanged(baseDirRelative, true, false);
  }

  Future<void> _notifyVaultChanged(
    String path,
    bool isDirectory,
    bool deleted,
  ) async {
    final callback = _onVaultChanged;
    if (callback != null) {
      await callback(path, isDirectory, deleted);
    }
  }

  Future<bool> _isDirectory(String relativePath) async {
    final abs = AppPaths.resolveVaultPath(relativePath);
    return Directory(abs).existsSync();
  }

  /// 规范化文件/文件夹名：去除非法字符、限长（R117-1）。
  String _safeName(String raw) {
    var s = raw.trim();
    // 去除文件系统非法字符：\ / : * ? " < > |
    s = s.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    if (s.isEmpty) s = '未命名';
    if (s.length > 60) s = s.substring(0, 60);
    return s;
  }
}

enum VaultTreeScope { user, generated }

enum VaultEntryOrigin { generated, user }

enum VaultEntryKind { folder, markdown, image, text, attachment }

VaultEntryKind classifyVaultEntry(String name) {
  final lower = name.toLowerCase();
  if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
    return VaultEntryKind.markdown;
  }
  if (lower.endsWith('.png') ||
      lower.endsWith('.jpg') ||
      lower.endsWith('.jpeg') ||
      lower.endsWith('.gif') ||
      lower.endsWith('.webp') ||
      lower.endsWith('.bmp')) {
    return VaultEntryKind.image;
  }
  if (lower.endsWith('.txt') ||
      lower.endsWith('.json') ||
      lower.endsWith('.csv') ||
      lower.endsWith('.tsv') ||
      lower.endsWith('.yaml') ||
      lower.endsWith('.yml') ||
      lower.endsWith('.xml')) {
    return VaultEntryKind.text;
  }
  return VaultEntryKind.attachment;
}

/// 文件树节点。文件名始终保留真实扩展名，避免 `123` 与 `123.md` 混淆。
class TreeNode {
  const TreeNode({
    required this.name,
    required this.relativePath,
    required this.kind,
    required this.origin,
    required this.readOnly,
    required this.size,
    required this.modifiedAt,
    DateTime? createdAt,
  }) : createdAt = createdAt ?? modifiedAt;

  final String name;
  final String relativePath; // 相对仓库根
  final VaultEntryKind kind;
  final VaultEntryOrigin origin;
  final bool readOnly;
  final int size;
  final DateTime modifiedAt;
  final DateTime createdAt;

  String get title => name;
  bool get isDirectory => kind == VaultEntryKind.folder;
  bool get isMarkdown => kind == VaultEntryKind.markdown;
  bool get isImage => kind == VaultEntryKind.image;
  bool get isText => kind == VaultEntryKind.text;

  TreeNode copyWith({DateTime? createdAt}) => TreeNode(
    name: name,
    relativePath: relativePath,
    kind: kind,
    origin: origin,
    readOnly: readOnly,
    size: size,
    modifiedAt: modifiedAt,
    createdAt: createdAt ?? this.createdAt,
  );
}

/// 文件树操作异常。
class VaultTreeException implements Exception {
  const VaultTreeException(this.message);
  final String message;

  @override
  String toString() => message;
}
