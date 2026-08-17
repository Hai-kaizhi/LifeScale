import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 应用私有仓库路径解析（R-110）。
///
/// 活动仓库固定在应用私有目录（getApplicationDocumentsDirectory 返回 app-private）。
/// 不请求外部存储或持久目录权限（R110-2）。
///
/// ⚠️ v0.2 关键：与旧移动端不同，**不**创建 sync.db / lifescale.db 路径——
/// 文件真相模型下 SQLite 仅作衍生缓存（R-INF-204），缓存与日志放独立可清理目录。
class AppPaths {
  AppPaths._();

  /// 应用私有根目录（活动仓库根）。null 表示未初始化。
  static late Directory appDocs;

  /// 活动仓库根（= appDocs，私有目录即仓库根）。
  static late Directory vaultRoot;

  /// 缓存与日志目录（独立可清理，不与仓库正文混放，R110-6）。
  static late Directory metaDir;

  /// 衍生缓存数据库目录（FTS5 等可重建缓存）。
  static late Directory cacheDir;

  /// 临时文件目录（原子写的 .tmp、导出打包临时文件）。
  static late Directory tempDir;

  /// 持久恢复区。它属于用户数据，不是缓存，清缓存不得删除。
  static late Directory trashDir;

  /// 可清理日志目录。
  static late Directory logDir;

  static bool _initialized = false;

  /// 初始化所有路径并创建目录。在 bootstrap 阶段调用一次。
  static Future<void> init() async {
    if (_initialized) return;
    appDocs = await getApplicationDocumentsDirectory();
    // v0.4.1 架构调整：用户仓库根与 Flutter 运行时目录物理隔离。
    // appDocs（app_flutter）是 Flutter 引擎自动放置运行时资源（flutter_assets/res_timestamp-*）的目录，
    // 不再作为仓库根；用户数据统一放 appDocs/vault 子目录（与桌面端"纯净仓库 + .lifescale 内部收纳"模型对齐）。
    vaultRoot = Directory(p.join(appDocs.path, 'vault'));
    metaDir = Directory(p.join(vaultRoot.path, '.lifescale'));
    cacheDir = Directory(p.join(metaDir.path, 'cache'));
    tempDir = Directory(p.join(metaDir.path, 'tmp'));
    trashDir = Directory(p.join(metaDir.path, 'trash'));
    logDir = Directory(p.join(metaDir.path, 'logs'));
    await _migrateLegacyVaultIfNeeded();
    await _ensureDirs();
    _initialized = true;
  }

  /// 测试用：指定 docs 路径初始化（绕过平台通道）。
  static Future<void> initForTest(Directory docsDir) async {
    appDocs = docsDir;
    vaultRoot = Directory(p.join(docsDir.path, 'vault'));
    metaDir = Directory(p.join(vaultRoot.path, '.lifescale'));
    cacheDir = Directory(p.join(metaDir.path, 'cache'));
    tempDir = Directory(p.join(metaDir.path, 'tmp'));
    trashDir = Directory(p.join(metaDir.path, 'trash'));
    logDir = Directory(p.join(metaDir.path, 'logs'));
    await _migrateLegacyVaultIfNeeded();
    await _ensureDirs();
    _initialized = true;
  }

  /// 旧版本（vaultRoot = appDocs 根）数据迁移到 appDocs/vault。
  ///
  /// 仅当 vault 目录尚不存在且 appDocs 根存在旧用户内容时执行：
  /// - 排除 Flutter 运行时内部路径（flutter_assets/res_timestamp-*，isInternalRuntimePath）；
  /// - 搬移用户文件/目录 + 旧 .lifescale（同步队列/回收站等）；
  /// - 迁移为一次性动作（vault 已存在则跳过）。
  static Future<void> _migrateLegacyVaultIfNeeded() async {
    try {
      if (await vaultRoot.exists()) return;
      if (!await appDocs.exists()) return;
      await for (final entity in appDocs.list(followLinks: false)) {
        final name = p.basename(entity.path);
        final rel = p.relative(entity.path, from: appDocs.path).replaceAll(r'\', '/');
        // 跳过 Flutter 运行时内部文件（不属于用户内容，不迁移）
        if (rel.isEmpty || isInternalRuntimePath(rel)) continue;
        // 跳过新 vault 自身
        if (name == 'vault') continue;
        try {
          await entity.rename(p.join(vaultRoot.path, name));
        } catch (_) {
          // 跨目录 rename 失败时退化为 copy + delete
          final target = p.join(vaultRoot.path, name);
          if (entity is Directory) {
            await _copyDirectory(entity, Directory(target));
            await entity.delete(recursive: true);
          } else if (entity is File) {
            await entity.copy(target);
            await entity.delete();
          }
        }
      }
    } catch (_) {
      // 迁移失败不阻断启动：用户可在下次启动重试（幂等：vault 已存在则跳过）
    }
  }

  static Future<void> _copyDirectory(Directory src, Directory dst) async {
    await dst.create(recursive: true);
    await for (final entity in src.list(followLinks: false)) {
      final target = p.join(dst.path, p.basename(entity.path));
      if (entity is Directory) {
        await _copyDirectory(entity, Directory(target));
      } else if (entity is File) {
        await entity.copy(target);
      }
    }
  }

  static Future<void> _ensureDirs() async {
    await metaDir.create(recursive: true);
    await cacheDir.create(recursive: true);
    await tempDir.create(recursive: true);
    await trashDir.create(recursive: true);
    await logDir.create(recursive: true);
  }

  /// 由 vault 相对路径解析绝对路径（含路径遍历防护，R108-1）。
  ///
  /// 拒绝 `..` 越界、绝对路径。规范化后必须仍在仓库根下。
  static String resolveVaultPath(String relativePath) {
    // 先校验原始输入：拒绝绝对路径、空段（连续斜杠/前导/尾随斜杠）。
    if (p.posix.isAbsolute(relativePath)) {
      throw const PathTraversalException('文件位置无效：不允许绝对路径');
    }
    final rawParts = relativePath.split('/');
    for (final raw in rawParts) {
      if (raw.isEmpty) {
        throw const PathTraversalException('文件位置无效：路径含空段');
      }
    }
    // 规范化后再校验 `..` 越界。
    final normalized = p.posix.normalize(relativePath);
    final parts = p.posix.split(normalized);
    for (final part in parts) {
      if (part == '..') {
        throw const PathTraversalException('文件位置无效：不允许 .. 越界');
      }
    }
    // 在 Windows 上，最终落盘需用平台分隔符连接。
    return p.joinAll(<String>[vaultRoot.path, ...parts]);
  }

  /// 由 vault 相对路径解析为绝对路径（只读解析，不做越界校验；用于已校验的内部常量）。
  static String joinVault(String relativePath) =>
      p.join(vaultRoot.path, relativePath);

  /// Flutter 调试运行时会把热重载产物解压到 Android 的 app_flutter
  /// （恰好也是 getApplicationDocumentsDirectory）。这些文件不是用户文档，
  /// 不得出现在文件树、分享选择器或整库导出中。
  static bool isInternalRuntimePath(String relativePath) {
    final normalized = relativePath.replaceAll('\\', '/');
    final segments = p.posix.split(normalized);
    if (segments.isEmpty) return true;
    if (segments.first == '.lifescale' || segments.first == 'flutter_assets') {
      return true;
    }
    return segments.length == 1 && segments.first.startsWith('res_timestamp-');
  }

  /// 衍生缓存数据库文件路径（R-INF-204）。
  static String get derivativeCachePath =>
      p.join(cacheDir.path, 'derivative.db');

  /// 仓库标识文件路径（R-110：仓库标识/创建时间/结构版本）。
  static String get vaultManifestPath =>
      p.join(metaDir.path, 'vault_manifest.json');

  /// 知识库人工排序与稳定创建时间元数据。
  static String get vaultOrderPath => p.join(metaDir.path, 'vault_order.json');
}

/// 路径越界异常（R108-1）。
class PathTraversalException implements Exception {
  const PathTraversalException(this.message);
  final String message;

  @override
  String toString() => 'PathTraversalException: $message';
}
