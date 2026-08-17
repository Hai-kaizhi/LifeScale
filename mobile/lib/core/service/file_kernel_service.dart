import 'dart:async';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';

/// 文件真相内核服务（R-INF-202 文件真相读写、R-INF-203 指纹原子写入、R-108 跨端契约）。
///
/// 统一写入流程（开发规范 §5 红线 + 技术文档 §4.3）：
/// 读当前文件 → 计算指纹 → 比对预期指纹（不一致→ external_conflict）→
/// 临时文件 + flush + 原子替换 → 返回新指纹 + 自写回执。
///
/// 首条业务输入立即写文件（绝不 SQLite-only）。指纹两层：mtime 快速过滤，hash 身份校验。
class FileKernelService {
  FileKernelService();

  /// 文件变更来源（FileChange 分类，RINF203-5）。
  FileChange classifyChange({required bool isSelfWrite, required bool known}) {
    if (isSelfWrite) return FileChange.internal;
    if (known) return FileChange.external;
    return FileChange.unknown;
  }

  /// 读取文件并返回内容 + 当前指纹。
  ///
  /// 文件不存在返回 null（调用方按业务处理：首次创建等）。
  Future<FileRead?> read(String relativePath) async {
    final content = await VaultStorage.readVaultFile(relativePath);
    if (content == null) return null;
    final mtime = await VaultStorage.mtimeMillis(relativePath);
    final hash = fnv1a64OfString(content);
    return FileRead(
      content: content,
      fingerprint: FileFingerprint(mtimeMillis: mtime, contentHash: hash),
    );
  }

  /// 列出每日卡片身份。业务仓储仍只通过文件内核访问文件系统。
  Future<List<String>> listDailyNames() => VaultStorage.listDailyNames();

  /// 原子写入文件（带预期指纹校验）。
  ///
  /// [expectedFingerprint]：
  /// - null：文件应不存在（首次创建）；
  /// - 非 null：当前磁盘指纹必须与之一致，否则返回 [WriteResult.conflict]。
  ///
  /// 返回 [WriteResult]：success（含新指纹）/ conflict（含磁盘最新版与本地草稿提示）/ error。
  Future<WriteResult> write({
    required String relativePath,
    required String content,
    FileFingerprint? expectedFingerprint,
  }) async {
    try {
      // 1. 读取当前文件并校验预期指纹。
      final current = await read(relativePath);
      if (expectedFingerprint == null) {
        // 期望文件不存在；若实际存在则视为冲突（避免误覆盖）。
        if (current != null) {
          return WriteResult.conflict(diskLatest: current, localDraft: content);
        }
      } else {
        if (current == null) {
          // 期望存在但已被删除。
          return WriteResult.conflict(diskLatest: null, localDraft: content);
        }
        // 指纹比对：先 mtime 快速过滤，不一致再 hash 确认。
        if (!_fingerprintMatches(current.fingerprint, expectedFingerprint)) {
          return WriteResult.conflict(diskLatest: current, localDraft: content);
        }
      }

      // 2. 原子写入（VaultStorage 内部 tmp + flush + rename，按路径串行化）。
      await VaultStorage.writeVaultFile(relativePath, content);

      // 3. 计算并返回新指纹（自写回执）。
      final newMtime = await VaultStorage.mtimeMillis(relativePath);
      final newHash = fnv1a64OfString(content);
      return WriteResult.success(
        fingerprint: FileFingerprint(
          mtimeMillis: newMtime,
          contentHash: newHash,
        ),
      );
    } catch (e) {
      return WriteResult.error(message: e.toString());
    }
  }

  /// 指纹比对：mtime 快速过滤 + hash 身份校验（RINF203-1）。
  ///
  /// mtime 相同但内容不同（hash 不同）→ 识别为不同版本（AC-D6-1-3）。
  bool _fingerprintMatches(FileFingerprint a, FileFingerprint b) {
    // mtime 不同 → 直接判不同。
    if (a.mtimeMillis != b.mtimeMillis) return false;
    // mtime 相同 → hash 才是权威（防止相同 mtime 不同内容被误判一致）。
    return a.contentHash == b.contentHash;
  }

  /// 判断两个指纹是否内容一致（mtime 可能不同，只看 hash）。
  bool contentEquals(FileFingerprint a, FileFingerprint b) =>
      a.contentHash == b.contentHash;

  /// 解析路径（含越界校验）。失败抛 [PathTraversalException]。
  String resolvePath(String relativePath) =>
      AppPaths.resolveVaultPath(relativePath);
}

/// 文件读取结果。
class FileRead {
  FileRead({required this.content, required this.fingerprint});
  final String content;
  final FileFingerprint fingerprint;
}

/// 文件变更来源分类（RINF203-5）。
enum FileChange {
  /// 应用自身写入（自写回执）。
  internal,

  /// 外部已知来源写入（外部编辑器等）。
  external,

  /// 未知来源。
  unknown,
}

/// 写入结果。
sealed class WriteResult {
  const WriteResult();

  static WriteResult success({required FileFingerprint fingerprint}) =>
      WriteSuccess(fingerprint: fingerprint);

  static WriteResult conflict({
    required FileRead? diskLatest,
    required String localDraft,
  }) => WriteConflict(diskLatest: diskLatest, localDraft: localDraft);

  static WriteResult error({required String message}) =>
      WriteError(message: message);
}

class WriteSuccess extends WriteResult {
  const WriteSuccess({required this.fingerprint});
  final FileFingerprint fingerprint;
}

class WriteConflict extends WriteResult {
  const WriteConflict({required this.diskLatest, required this.localDraft});
  final FileRead? diskLatest;
  final String localDraft;
}

class WriteError extends WriteResult {
  const WriteError({required this.message});
  final String message;
}
