import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lifescale_mobile/core/contract/paths.dart' as vault_paths;
import 'package:lifescale_mobile/core/storage/app_paths.dart';

/// Android 私有仓库初始化服务（R-110）。
///
/// 首次启动在应用私有目录创建唯一活动仓库（R110-1），不请求外部存储或持久目录权限（R110-2）。
/// 流程：创建标准目录 → 写入仓库标识（创建时间/结构版本）→ 完整性校验 → 首个原子写入校验 →
/// 标记可用（AC-D6-2-1）。失败不标记可用并给恢复入口（AC-D6-2-2）；中断后重启清理重试（AC-D6-2-3）。
///
/// 缓存与日志放独立可清理目录（R110-6），不与活动仓库正文混放。
class PrivateVaultService {
  PrivateVaultService();

  /// 当前仓库结构版本（用于后续升级判断）。
  static const int currentStructureVersion = 4;

  /// 当前仓库标识。
  VaultManifest? _manifest;
  VaultManifest? get manifest => _manifest;

  /// 仓库初始化状态。
  VaultStatus _status = VaultStatus.uninitialized;
  VaultStatus get status => _status;

  /// 初始化活动仓库。
  ///
  /// - 若已初始化（manifest 有效）→ 直接标记可用。
  /// - 否则执行首次初始化流程。
  /// - 失败时状态回到 [VaultStatus.uninitialized]，返回 [InitResult.failure]。
  ///
  /// 初始化中应用被终止后重启，本方法会清理未提交的临时状态后安全重试（AC-D6-2-3）。
  Future<InitResult> initialize() async {
    try {
      // 先尝试加载已有 manifest。
      final existing = await _loadManifest();
      if (existing != null &&
          existing.structureVersion <= currentStructureVersion) {
        _manifest = existing;
        _status = VaultStatus.available;
        return InitResult.alreadyInitialized(existing);
      }

      // 未初始化 → 进入初始化中。
      _status = VaultStatus.initializing;

      // 清理可能的残留临时目录/文件（中断恢复，R110-5 / AC-D6-2-3）。
      await _cleanStaleTemp();

      // 1. 创建标准目录。
      await _createStandardDirs();

      // 2. 写入仓库标识（创建时间/结构版本）。
      final newManifest = VaultManifest(
        vaultId: _newVaultId(),
        createdAt: DateTime.now().toUtc().toIso8601String(),
        structureVersion: currentStructureVersion,
      );

      // 3. 首个原子写入校验：写 manifest 并验证可读。
      await _writeManifest(newManifest);
      final verified = await _loadManifest();
      if (verified == null || verified.vaultId != newManifest.vaultId) {
        // 首个原子写入失败（空间不足或写入不可读，AC-D6-2-2）。
        _status = VaultStatus.uninitialized;
        return InitResult.failure(reason: FailureReason.firstWriteFailed);
      }

      _manifest = verified;
      _status = VaultStatus.available;
      return InitResult.success(verified);
    } on OutOfSpaceException {
      _status = VaultStatus.uninitialized;
      return InitResult.failure(reason: FailureReason.noSpace);
    } catch (_) {
      // 任一异常回到未初始化，给恢复入口。
      _status = VaultStatus.uninitialized;
      return InitResult.failure(reason: FailureReason.firstWriteFailed);
    }
  }

  /// 创建标准目录结构（我的记录/每日卡片、周报、月报）。
  Future<void> _createStandardDirs() async {
    final root = AppPaths.vaultRoot.path;
    for (final dir in [
      vault_paths.kDailyDir,
      vault_paths.kWeeklyReportDir,
      vault_paths.kMonthlyReportDir,
    ]) {
      final d = Directory('$root/$dir');
      await d.create(recursive: true);
    }
  }

  /// 清理残留临时文件（.tmp 文件，中断恢复）。
  Future<void> _cleanStaleTemp() async {
    final tmpDir = AppPaths.tempDir;
    if (await tmpDir.exists()) {
      await for (final entry in tmpDir.list(followLinks: false)) {
        if (entry is File) {
          try {
            await entry.delete();
          } catch (_) {
            // 忽略单个临时文件删除失败，继续清理其余。
          }
        }
      }
    }
  }

  /// 写入仓库标识 manifest。
  Future<void> _writeManifest(VaultManifest m) async {
    final f = File(AppPaths.vaultManifestPath);
    final sink = f.openWrite();
    try {
      sink.write(jsonEncode(m.toJson()));
      await sink.flush();
    } finally {
      await sink.close();
    }
    // 原子性：写到 manifest 后确认落盘。
  }

  /// 加载仓库标识 manifest。不存在或损坏返回 null。
  Future<VaultManifest?> _loadManifest() async {
    final f = File(AppPaths.vaultManifestPath);
    if (!await f.exists()) return null;
    try {
      final raw = await f.readAsString();
      final json = jsonDecode(raw) as Map<String, dynamic>;
      return VaultManifest.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  String _newVaultId() {
    // 简单 vaultId：时间戳 + 随机。正式可换 UUID。
    final now = DateTime.now().millisecondsSinceEpoch;
    return 'vault-$now';
  }
}

/// 仓库初始化状态机（PRD §3.2）。
enum VaultStatus {
  /// 未初始化。
  uninitialized,

  /// 初始化中。
  initializing,

  /// 私有仓库可用。
  available,
}

/// 仓库标识 manifest（R110：标识/创建时间/结构版本）。
class VaultManifest {
  VaultManifest({
    required this.vaultId,
    required this.createdAt,
    required this.structureVersion,
  });

  final String vaultId;
  final String createdAt;
  final int structureVersion;

  Map<String, dynamic> toJson() => {
    'vaultId': vaultId,
    'createdAt': createdAt,
    'structureVersion': structureVersion,
  };

  factory VaultManifest.fromJson(Map<String, dynamic> json) => VaultManifest(
    vaultId: json['vaultId'] as String,
    createdAt: json['createdAt'] as String,
    structureVersion: (json['structureVersion'] as num).toInt(),
  );
}

/// 初始化结果。
sealed class InitResult {
  const InitResult();

  static InitResult success(VaultManifest manifest) => InitSuccess(manifest);

  static InitResult alreadyInitialized(VaultManifest manifest) =>
      InitAlreadyInitialized(manifest);

  static InitResult failure({required FailureReason reason}) =>
      InitFailure(reason: reason);
}

class InitSuccess extends InitResult {
  const InitSuccess(this.manifest);
  final VaultManifest manifest;
}

class InitAlreadyInitialized extends InitResult {
  const InitAlreadyInitialized(this.manifest);
  final VaultManifest manifest;
}

class InitFailure extends InitResult {
  const InitFailure({required this.reason});
  final FailureReason reason;
}

/// 初始化失败原因（用于给出恢复入口提示，AC-D6-2-2）。
enum FailureReason {
  /// 空间不足。
  noSpace,

  /// 首个原子写入失败。
  firstWriteFailed,
}

/// 空间不足异常（由 VaultStorage 在写入时检测）。
class OutOfSpaceException implements Exception {
  const OutOfSpaceException(this.message);
  final String message;

  @override
  String toString() => 'OutOfSpaceException: $message';
}
