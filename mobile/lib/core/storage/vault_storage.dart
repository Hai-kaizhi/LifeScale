import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/paths.dart' as vault_paths;
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

/// 文件真相存储原语（R-INF-202、R-INF-203）。
///
/// 复用旧移动端 `VaultStorage._atomicWriteString` 的按路径串行化 + tmp/rename 原子写模式。
/// 文件内容哈希用 FNV-1a 64-bit（对齐桌面端，AC-D6-1-1），不再用旧 SHA-256 作文件指纹。
///
/// 本类只负责字节级原子读写与路径校验；指纹校验/冲突判定在 FileKernelService。
class VaultStorage {
  VaultStorage._();

  /// 按路径串行化的进行中写入链（同一文件连续写入按触发顺序处理，RINF202-5）。
  static final Map<String, Future<void>> _writeChains = {};

  /// 读取 vault 相对路径的文本内容。文件不存在返回 null。
  static Future<String?> readVaultFile(String relativePath) async {
    final abs = AppPaths.resolveVaultPath(relativePath);
    final f = File(abs);
    if (!await f.exists()) return null;
    return await f.readAsString();
  }

  /// 读取每日卡片（按日期定位，返回内容或 null）。
  static Future<String?> readDaily(String date) async {
    return readVaultFile(vault_paths.dailyCardPath(date));
  }

  /// 列出每日卡片文件名（`YYYY-MM-DD.md` 基名，升序）。
  static Future<List<String>> listDailyNames() async {
    final root = AppPaths.vaultRoot.path;
    final dir = Directory(p.join(root, vault_paths.kDailyDir));
    if (!await dir.exists()) return const [];
    final names = <String>[];
    await for (final entry in dir.list(recursive: true, followLinks: false)) {
      if (entry is File && entry.path.endsWith('.md')) {
        names.add(p.basename(entry.path));
      }
    }
    names.sort();
    return names;
  }

  /// 原子写入文本到 vault 相对路径。
  ///
  /// 流程：在应用私有仓库内写临时文件 → flush → 原子替换（rename）。
  /// 按路径串行化（同一文件连续写入按顺序处理）。
  /// 返回新内容的 FNV-1a 指纹（调用方负责附带 mtime 形成完整 FileFingerprint）。
  static Future<String> writeVaultFile(
    String relativePath,
    String content,
  ) async {
    return globalVaultOperationCoordinator.runWrite(() async {
      final abs = AppPaths.resolveVaultPath(relativePath);
      await _atomicWriteString(abs, content);
      return fnv1a64OfString(content);
    });
  }

  /// 原子写入每日卡片。
  static Future<String> writeDaily(String date, String markdown) async {
    return writeVaultFile(vault_paths.dailyCardPath(date), markdown);
  }

  /// 删除 vault 相对路径文件（用于回收站等，本版本暂不调用，保留接口）。
  static Future<void> deleteVaultFile(String relativePath) async {
    await globalVaultOperationCoordinator.runWrite(() async {
      final abs = AppPaths.resolveVaultPath(relativePath);
      final f = File(abs);
      if (await f.exists()) await f.delete();
    });
  }

  /// 二进制读取，供附件/导出使用。
  static Future<List<int>?> readVaultBytes(String relativePath) async {
    final file = File(AppPaths.resolveVaultPath(relativePath));
    return await file.exists() ? file.readAsBytes() : null;
  }

  /// 二进制原子写入，恢复图片/附件时不破坏字节。
  static Future<String> writeVaultBytes(String relativePath, List<int> bytes) {
    return globalVaultOperationCoordinator.runWrite(() async {
      final abs = AppPaths.resolveVaultPath(relativePath);
      await _atomicWriteBytes(abs, bytes);
      return fnv1a64Hex(bytes);
    });
  }

  /// 判断文件是否存在。
  static Future<bool> exists(String relativePath) async {
    final abs = AppPaths.resolveVaultPath(relativePath);
    return File(abs).exists();
  }

  /// 取文件最后修改时间（毫秒，Unix epoch）。
  static Future<int> mtimeMillis(String relativePath) async {
    final abs = AppPaths.resolveVaultPath(relativePath);
    final stat = await File(abs).stat();
    return stat.modified.millisecondsSinceEpoch;
  }

  /// 读取文件字节并计算 FNV-1a 指纹（用于缓存校验的 Tier 2）。
  static Future<String> contentHashOf(String relativePath) async {
    final content = await readVaultFile(relativePath);
    if (content == null) {
      throw FileSystemException('文件不存在', relativePath);
    }
    return fnv1a64OfString(content);
  }

  /// 计算字符串的 FNV-1a 64-bit 哈希（便捷方法）。
  static String hashOf(String content) => fnv1a64OfString(content);

  // ── 内部：按路径串行化的原子写 ──

  static Future<void> _atomicWriteString(String absPath, String content) async {
    await _atomicWriteBytes(absPath, utf8.encode(content));
  }

  static Future<void> _atomicWriteBytes(String absPath, List<int> bytes) async {
    final previous = _writeChains[absPath] ?? Future<void>.value();
    final completer = Completer<void>();
    final next = previous
        .catchError((Object _) {})
        .then((_) async {
          // 确保父目录存在（首次写入嵌套路径时父目录可能尚未创建）。
          final parent = File(absPath).parent;
          if (!await parent.exists()) {
            await parent.create(recursive: true);
          }
          // 临时文件名含微秒时间戳与内容 hashCode，避免并发碰撞。
          final tmpName =
              '$absPath.${DateTime.now().microsecondsSinceEpoch}.${bytes.hashCode}.tmp';
          final tmpFile = File(tmpName);
          final sink = tmpFile.openWrite();
          try {
            sink.add(bytes);
            await sink.flush();
          } finally {
            await sink.close();
          }
          // 原子替换：先删目标（若存在）再 rename。
          final target = File(absPath);
          if (await target.exists()) {
            await target.delete();
          }
          await tmpFile.rename(absPath);
          completer.complete();
        })
        .catchError((Object error, StackTrace stackTrace) {
          completer.completeError(error, stackTrace);
        });
    _writeChains[absPath] = next.whenComplete(() {
      if (_writeChains[absPath] == next) {
        _writeChains.remove(absPath);
      }
    });
    return completer.future;
  }

  /// UTF-8 编码字节数（用于导出 manifest 的 size 字段，保留接口供 v0.2.3 用）。
  static int byteLength(String content) => utf8.encode(content).length;
}
