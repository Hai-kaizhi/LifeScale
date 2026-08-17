import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/operation/draft_flush_registry.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/operation/repository_read_port.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/features/data_export/data/vault_export_service.dart';
import 'package:lifescale_mobile/features/data_export/domain/export_models.dart';

import '../test_env.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('lifescale/file_export');
  late TestEnv env;
  Uint8List? exportedBytes;

  setUp(() async {
    env = await TestEnv.setUp();
    exportedBytes = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          final source = File((call.arguments as Map)['sourcePath'] as String);
          exportedBytes = await source.readAsBytes();
          return <String, Object>{'status': 'completed'};
        });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    await env.tearDown();
  });

  test('R125 标准 ZIP 含排序 manifest、二进制 hash 并排除内部目录', () async {
    await env.writeExternalFile('notes/a.md', '# A');
    await File(
      '${env.vaultRootPath}${Platform.pathSeparator}asset.bin',
    ).writeAsBytes([0, 255, 1, 2]);
    await env.writeExternalFile('.lifescale/secret.md', '不得导出');
    await env.writeExternalFile(
      'flutter_assets/kernel_blob.bin',
      'Flutter 调试运行时，不得导出',
    );
    await env.writeExternalFile(
      'res_timestamp-1-1786017998653',
      'Flutter 调试时间戳，不得导出',
    );
    final service = VaultExportService(
      const FileSystemRepositoryReadPort(),
      VaultOperationCoordinator(DraftFlushRegistry()),
    );
    final result = await service.export(
      const VaultExportRequest(
        suggestedFileName: 'lifescale-vault-20260806.zip',
      ),
    );
    expect(result.status, OperationStatus.completed);
    final archive = ZipDecoder().decodeBytes(exportedBytes!);
    final names = archive.files.map((file) => file.name).toList();
    expect(
      names,
      containsAll(['notes/a.md', 'asset.bin', 'export-manifest.json']),
    );
    expect(names.any((name) => name.startsWith('.lifescale')), isFalse);
    expect(names.any((name) => name.startsWith('flutter_assets/')), isFalse);
    expect(names.any((name) => name.startsWith('res_timestamp-')), isFalse);
    final manifestFile = archive.files.singleWhere(
      (file) => file.name == 'export-manifest.json',
    );
    final manifest = jsonDecode(utf8.decode(manifestFile.readBytes()!)) as Map;
    expect(manifest['schemaVersion'], 1);
    expect(manifest['hashAlgorithm'], 'fnv1a-64');
    expect(manifest['fileCount'], 2);
    final files = manifest['files'] as List;
    expect(files.map((item) => item['path']), ['asset.bin', 'notes/a.md']);
    expect((files.first as Map)['contentHash'], fnv1a64Hex([0, 255, 1, 2]));
  });

  test('R125 空仓库不生成 ZIP', () async {
    final service = VaultExportService(
      const FileSystemRepositoryReadPort(),
      VaultOperationCoordinator(DraftFlushRegistry()),
    );
    final result = await service.export(
      const VaultExportRequest(suggestedFileName: 'empty.zip'),
    );
    expect(result.status, OperationStatus.failed);
    expect(result.message, contains('文档库是空的'));
    expect(exportedBytes, isNull);
  });
}
