import 'dart:io';
import 'dart:typed_data';

import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

/// 平台无关的仓库二进制读取端口。导出/附件绝不经 UTF-8 文本转换。
abstract interface class RepositoryReadPort {
  Future<Uint8List?> readBytes(String relativePath);
  Future<List<RepositoryEntry>> listFiles();
}

class RepositoryEntry {
  const RepositoryEntry({required this.relativePath, required this.size});

  final String relativePath;
  final int size;
}

class FileSystemRepositoryReadPort implements RepositoryReadPort {
  const FileSystemRepositoryReadPort();

  @override
  Future<Uint8List?> readBytes(String relativePath) async {
    final file = File(AppPaths.resolveVaultPath(relativePath));
    return await file.exists() ? file.readAsBytes() : null;
  }

  @override
  Future<List<RepositoryEntry>> listFiles() async {
    final root = AppPaths.vaultRoot;
    if (!await root.exists()) return const [];
    final result = <RepositoryEntry>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      if (entity is Link || entity is! File) continue;
      final relative = p.posix.joinAll(
        p.split(p.relative(entity.path, from: root.path)),
      );
      if (_excluded(relative)) continue;
      result.add(
        RepositoryEntry(relativePath: relative, size: await entity.length()),
      );
    }
    result.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    return result;
  }

  bool _excluded(String relative) {
    final segments = p.posix.split(relative);
    if (segments.isEmpty) return true;
    if (AppPaths.isInternalRuntimePath(relative)) return true;
    final lower = relative.toLowerCase();
    return lower.endsWith('.tmp') ||
        lower.endsWith('.lock') ||
        lower.endsWith('.log') ||
        lower.endsWith('.credential') ||
        lower.endsWith('.credentials');
  }
}
