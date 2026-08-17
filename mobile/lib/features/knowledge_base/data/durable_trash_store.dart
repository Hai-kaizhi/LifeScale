import 'dart:convert';
import 'dart:io';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';
import 'package:path/path.dart' as p;

class DurableTrashStore {
  DurableTrashStore(this._coordinator);

  final VaultOperationCoordinator _coordinator;

  Future<void> moveFromVault(String originalPath, {required bool isDirectory}) {
    return _coordinator.runWrite(() async {
      final sourcePath = AppPaths.resolveVaultPath(originalPath);
      final source = isDirectory ? Directory(sourcePath) : File(sourcePath);
      if (!await source.exists()) {
        throw FileSystemException('原文件不存在', sourcePath);
      }
      final now = DateTime.now().toUtc();
      final id =
          '${now.microsecondsSinceEpoch}-${fnv1a64OfString(originalPath)}';
      final staging = Directory(p.join(AppPaths.trashDir.path, '.pending-$id'));
      final destination = Directory(p.join(AppPaths.trashDir.path, id));
      await staging.create(recursive: true);
      try {
        final payload = p.join(staging.path, 'payload');
        if (isDirectory) {
          await _copyDirectory(Directory(sourcePath), Directory(payload));
        } else {
          await File(sourcePath).copy(payload);
        }
        await File(p.join(staging.path, 'metadata.json')).writeAsString(
          jsonEncode({
            'schemaVersion': 1,
            'originalPath': originalPath,
            'isDirectory': isDirectory,
            'deletedAt': now.toIso8601String(),
            'expireAt': now
                .add(const Duration(days: DerivativeCache.trashRetentionDays))
                .toIso8601String(),
          }),
          flush: true,
        );
        await staging.rename(destination.path); // 元数据与快照先提交
        if (isDirectory) {
          await Directory(sourcePath).delete(recursive: true);
        } else {
          await File(sourcePath).delete();
        }
      } catch (_) {
        if (await staging.exists()) await staging.delete(recursive: true);
        rethrow;
      }
    });
  }

  Future<List<TrashItem>> list({DateTime? now}) async {
    final current = now ?? DateTime.now();
    final result = <TrashItem>[];
    if (!await AppPaths.trashDir.exists()) return result;
    await for (final entity in AppPaths.trashDir.list(followLinks: false)) {
      if (entity is! Directory ||
          p.basename(entity.path).startsWith('.pending-')) {
        continue;
      }
      final data = await _metadata(entity);
      if (data == null) continue;
      final expireAt = DateTime.parse(data['expireAt'] as String).toLocal();
      if (!expireAt.isAfter(current)) continue;
      result.add(
        TrashItem(
          originalPath: data['originalPath'] as String,
          content: '',
          isDirectory: data['isDirectory'] as bool,
          deletedAt: DateTime.parse(data['deletedAt'] as String).toLocal(),
          expireAt: expireAt,
        ),
      );
    }
    result.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return result;
  }

  Future<void> restore(String originalPath, String targetPath) {
    return _coordinator.runWrite(() async {
      final itemDir = await _find(originalPath);
      if (itemDir == null) throw StateError('回收项不存在');
      final data = (await _metadata(itemDir))!;
      final isDirectory = data['isDirectory'] as bool;
      final target = AppPaths.resolveVaultPath(targetPath);
      if (File(target).existsSync() || Directory(target).existsSync()) {
        throw StateError('目标位置已存在同名项');
      }
      if (isDirectory) {
        await _copyDirectory(
          Directory(p.join(itemDir.path, 'payload')),
          Directory(target),
        );
      } else {
        await File(target).parent.create(recursive: true);
        await File(p.join(itemDir.path, 'payload')).copy(target);
      }
      await itemDir.delete(recursive: true);
    });
  }

  Future<bool> contains(String originalPath) async =>
      await _find(originalPath) != null;

  Future<void> purge(String originalPath) async {
    final item = await _find(originalPath);
    if (item != null) await item.delete(recursive: true);
  }

  Future<int> purgeExpired({DateTime? now}) async {
    final current = now ?? DateTime.now();
    var count = 0;
    if (!await AppPaths.trashDir.exists()) return 0;
    await for (final entity in AppPaths.trashDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      if (p.basename(entity.path).startsWith('.pending-')) {
        await entity.delete(recursive: true);
        continue;
      }
      final data = await _metadata(entity);
      if (data != null &&
          !DateTime.parse(
            data['expireAt'] as String,
          ).isAfter(current.toUtc())) {
        await entity.delete(recursive: true);
        count++;
      }
    }
    return count;
  }

  /// v0.2.2 数据库回收项一次性迁移到持久恢复区。
  Future<void> migrateLegacy(DerivativeCache cache) async {
    for (final item in await cache.listTrashItems()) {
      if (await contains(item.originalPath)) {
        await cache.removeTrashItem(item.originalPath);
        continue;
      }
      final now = item.deletedAt.toUtc();
      final id =
          '${now.microsecondsSinceEpoch}-${fnv1a64OfString(item.originalPath)}';
      final dir = await Directory(
        p.join(AppPaths.trashDir.path, id),
      ).create(recursive: true);
      final payload = p.join(dir.path, 'payload');
      if (item.isDirectory) {
        await Directory(payload).create(recursive: true);
        final raw = jsonDecode(item.content) as List<dynamic>;
        for (final value in raw) {
          final map = value as Map<String, dynamic>;
          final file = File(
            p.joinAll([payload, ...p.posix.split(map['path'] as String)]),
          );
          await file.parent.create(recursive: true);
          await file.writeAsString(map['content'] as String, flush: true);
        }
      } else {
        await File(payload).writeAsString(item.content, flush: true);
      }
      await File(p.join(dir.path, 'metadata.json')).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'originalPath': item.originalPath,
          'isDirectory': item.isDirectory,
          'deletedAt': now.toIso8601String(),
          'expireAt': item.expireAt.toUtc().toIso8601String(),
        }),
        flush: true,
      );
      await cache.removeTrashItem(item.originalPath);
    }
  }

  Future<Directory?> _find(String originalPath) async {
    if (!await AppPaths.trashDir.exists()) return null;
    await for (final entity in AppPaths.trashDir.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final data = await _metadata(entity);
      if (data?['originalPath'] == originalPath) return entity;
    }
    return null;
  }

  Future<Map<String, dynamic>?> _metadata(Directory dir) async {
    try {
      final file = File(p.join(dir.path, 'metadata.json'));
      if (!await file.exists()) return null;
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> _copyDirectory(Directory source, Directory destination) async {
    await destination.create(recursive: true);
    await for (final entity in source.list(
      recursive: false,
      followLinks: false,
    )) {
      if (entity is Link) throw StateError('回收区不接受符号链接');
      final target = p.join(destination.path, p.basename(entity.path));
      if (entity is File) {
        await entity.copy(target);
      } else if (entity is Directory) {
        await _copyDirectory(entity, Directory(target));
      }
    }
  }
}
