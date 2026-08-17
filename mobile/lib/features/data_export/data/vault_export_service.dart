import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter/services.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/operation/repository_read_port.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;

import '../domain/export_models.dart';

class VaultExportService {
  VaultExportService(this._reader, this._coordinator);

  final RepositoryReadPort _reader;
  final VaultOperationCoordinator _coordinator;
  static const MethodChannel _channel = MethodChannel('lifescale/file_export');
  static const String operationPrefix = 'lifescale-op-';

  Future<VaultExportResult> export(VaultExportRequest request) async {
    Directory? operationDir;
    File? zipFile;
    try {
      request.cancellationToken?.throwIfCancelled();
      operationDir = await Directory(
        p.join(
          AppPaths.tempDir.path,
          '$operationPrefix${DateTime.now().microsecondsSinceEpoch}-export',
        ),
      ).create(recursive: true);
      final snapshotDir = await Directory(
        p.join(operationDir.path, 'snapshot'),
      ).create();
      final manifestEntries = <Map<String, Object>>[];
      var totalBytes = 0;

      await _coordinator.runConsistentSnapshot(() async {
        final entries = await _reader.listFiles();
        for (var i = 0; i < entries.length; i++) {
          request.cancellationToken?.throwIfCancelled();
          final entry = entries[i];
          final source = File(AppPaths.resolveVaultPath(entry.relativePath));
          final target = File(
            p.joinAll([snapshotDir.path, ...p.posix.split(entry.relativePath)]),
          );
          await target.parent.create(recursive: true);
          final output = target.openWrite();
          final hash = Fnv1a64Sink();
          var size = 0;
          try {
            await for (final chunk in source.openRead()) {
              request.cancellationToken?.throwIfCancelled();
              hash.add(chunk);
              size += chunk.length;
              output.add(chunk);
            }
            await output.flush();
          } finally {
            await output.close();
          }
          manifestEntries.add({
            'path': entry.relativePath,
            'size': size,
            'contentHash': hash.hex,
          });
          totalBytes += size;
          request.onProgress?.call((i + 1) / (entries.length + 1) * .75);
        }
      });
      if (manifestEntries.isEmpty) {
        return const VaultExportResult(
          status: OperationStatus.failed,
          message: '文档库是空的，暂无可导出的内容',
        );
      }

      final manifest = <String, Object>{
        'schemaVersion': 1,
        'generatedAtUtc': DateTime.now().toUtc().toIso8601String(),
        'hashAlgorithm': 'fnv1a-64',
        'fileCount': manifestEntries.length,
        'totalBytes': totalBytes,
        'files': manifestEntries,
      };
      await File(
        p.join(snapshotDir.path, 'export-manifest.json'),
      ).writeAsString(
        const JsonEncoder.withIndent('  ').convert(manifest),
        flush: true,
      );
      request.cancellationToken?.throwIfCancelled();
      zipFile = File(p.join(operationDir.path, request.suggestedFileName));
      final encoder = ZipFileEncoder();
      await encoder.zipDirectory(
        snapshotDir,
        filename: zipFile.path,
        followLinks: false,
        onProgress: (value) => request.onProgress?.call(.75 + value * .25),
      );
      request.cancellationToken?.throwIfCancelled();
      final response = await _channel.invokeMapMethod<String, Object?>(
        'saveDocument',
        {
          'sourcePath': zipFile.path,
          'suggestedName': request.suggestedFileName,
        },
      );
      final state = response?['status'] as String?;
      if (state == 'cancelled') {
        return const VaultExportResult(status: OperationStatus.cancelled);
      }
      if (state != 'completed') {
        return VaultExportResult(
          status: OperationStatus.failed,
          message: response?['message'] as String? ?? '系统保存失败，请重试',
        );
      }
      return VaultExportResult(
        status: OperationStatus.completed,
        fileCount: manifestEntries.length,
        totalBytes: totalBytes,
      );
    } on OperationCancelledException {
      return const VaultExportResult(status: OperationStatus.cancelled);
    } on FileSystemException catch (error) {
      return VaultExportResult(
        status: OperationStatus.failed,
        message: error.osError?.errorCode == 28
            ? '存储空间不足，导出已停止'
            : '导出失败：${error.message}',
      );
    } on PlatformException catch (error) {
      return VaultExportResult(
        status: OperationStatus.failed,
        message: error.message ?? '系统保存失败，请重试',
      );
    } catch (error) {
      return VaultExportResult(
        status: OperationStatus.failed,
        message: '导出失败：$error',
      );
    } finally {
      if (operationDir != null && await operationDir.exists()) {
        await operationDir.delete(recursive: true);
      }
    }
  }

  static Future<void> cleanupInterruptedOperations() async {
    if (!await AppPaths.tempDir.exists()) return;
    await for (final entity in AppPaths.tempDir.list(followLinks: false)) {
      if (entity is Directory &&
          p.basename(entity.path).startsWith(operationPrefix)) {
        await entity.delete(recursive: true);
      }
    }
  }
}
