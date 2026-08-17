import 'dart:async';
import 'dart:io';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/operation/repository_read_port.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';

import 'cache_rebuild_service.dart';

class CacheClearResult {
  const CacheClearResult({required this.completed, required this.message});
  final bool completed;
  final String message;
}

class CacheClearService {
  CacheClearService(
    this._cache,
    this._reader,
    this._coordinator,
    this._rebuild,
  );

  final DerivativeCache _cache;
  final RepositoryReadPort _reader;
  final VaultOperationCoordinator _coordinator;
  final CacheRebuildService _rebuild;

  Future<CacheClearResult> clear() async {
    try {
      await _coordinator.runExclusive(() async {
        final before = await _snapshotHashes();
        await _cache.clearAll();
        await _deleteChildren(AppPaths.tempDir, preserveActiveOperations: true);
        await _deleteChildren(AppPaths.logDir);
        final after = await _snapshotHashes();
        if (!_same(before, after)) {
          throw StateError('用户文件复核不一致，已停止后续操作');
        }
      });
      // 不阻塞设置页；旧缓存已清空时读路径会自动文件直读。
      unawaited(_rebuild.rebuild());
      return const CacheClearResult(completed: true, message: '缓存已清理，正在后台重建');
    } catch (error) {
      return CacheClearResult(completed: false, message: '清理失败：$error');
    }
  }

  Future<Map<String, String>> _snapshotHashes() async {
    final result = <String, String>{};
    for (final entry in await _reader.listFiles()) {
      final bytes = await _reader.readBytes(entry.relativePath);
      if (bytes == null) throw StateError('复核时文件消失：${entry.relativePath}');
      result[entry.relativePath] = fnv1a64Hex(bytes);
    }
    return result;
  }

  bool _same(Map<String, String> a, Map<String, String> b) {
    if (a.length != b.length) return false;
    return a.entries.every((entry) => b[entry.key] == entry.value);
  }

  Future<void> _deleteChildren(
    Directory directory, {
    bool preserveActiveOperations = false,
  }) async {
    if (!await directory.exists()) return;
    await for (final entity in directory.list(followLinks: false)) {
      if (preserveActiveOperations && entity is Directory) {
        final name = entity.path.split(Platform.pathSeparator).last;
        final modified = (await entity.stat()).modified;
        if (name.startsWith('lifescale-op-') &&
            DateTime.now().difference(modified) < const Duration(hours: 1)) {
          continue;
        }
      }
      if (entity is File) {
        await entity.delete();
      } else if (entity is Directory) {
        await entity.delete(recursive: true);
      }
    }
  }
}
