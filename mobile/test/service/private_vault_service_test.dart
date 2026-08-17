import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/service/private_vault_service.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';

import '../test_env.dart';

/// 单元测试：PrivateVaultService（R-110 私有仓库初始化）。
void main() {
  late TestEnv env;

  setUp(() async {
    env = await TestEnv.setUp();
  });

  tearDown(() async {
    await env.tearDown();
  });

  group('R-110 私有仓库初始化', () {
    test('AC-D6-2-1 首次初始化成功并标记可用', () async {
      final service = PrivateVaultService();
      final result = await service.initialize();
      expect(result, isA<InitSuccess>());
      expect(service.status, VaultStatus.available);
      expect(service.manifest, isNotNull);
      expect(service.manifest!.vaultId, isNotEmpty);
      expect(service.manifest!.structureVersion, 4);
    });

    test('R110-1 manifest 包含 vaultId/createdAt/structureVersion', () async {
      final service = PrivateVaultService();
      await service.initialize();
      final m = service.manifest!;
      expect(m.vaultId.startsWith('vault-'), isTrue);
      expect(m.createdAt, isNotEmpty);
      expect(m.structureVersion, greaterThan(0));
    });

    test('再次初始化返回 alreadyInitialized', () async {
      final service = PrivateVaultService();
      await service.initialize();
      final result = await service.initialize();
      expect(result, isA<InitAlreadyInitialized>());
      expect(service.status, VaultStatus.available);
    });

    test('R110-3 创建标准目录（我的记录/每日卡片 等）', () async {
      final service = PrivateVaultService();
      await service.initialize();
      final root = AppPaths.vaultRoot.path;
      expect(await Directory('$root/我的记录/每日卡片').exists(), isTrue);
      expect(await Directory('$root/我的记录/周报').exists(), isTrue);
      expect(await Directory('$root/我的记录/月报').exists(), isTrue);
    });

    test('R110-6 缓存目录与仓库正文分离', () async {
      final service = PrivateVaultService();
      await service.initialize();
      expect(await AppPaths.cacheDir.exists(), isTrue);
      expect(await AppPaths.tempDir.exists(), isTrue);
      // cacheDir 在 .lifescale 下，不在仓库正文区。
      expect(AppPaths.cacheDir.path, contains('.lifescale'));
    });

    test('R110-5 AC-D6-2-3 中断恢复：残留临时文件被清理后重试成功', () async {
      // 模拟中断：在 tempDir 留残留临时文件。
      await AppPaths.tempDir.create(recursive: true);
      final stale = File('${AppPaths.tempDir.path}/stale.tmp');
      await stale.writeAsString('残留');
      expect(await stale.exists(), isTrue);

      final service = PrivateVaultService();
      final result = await service.initialize();
      expect(result, isA<InitSuccess>());
      // 残留临时文件应被清理。
      expect(await stale.exists(), isFalse);
    });
  });

  group('VaultStatus 状态机', () {
    test('初始状态为 uninitialized', () {
      final service = PrivateVaultService();
      expect(service.status, VaultStatus.uninitialized);
    });

    test('初始化后状态为 available', () async {
      final service = PrivateVaultService();
      await service.initialize();
      expect(service.status, VaultStatus.available);
    });
  });

  group('VaultManifest 序列化', () {
    test('toJson / fromJson 往返', () {
      final m = VaultManifest(
        vaultId: 'vault-123',
        createdAt: '2026-08-05T00:00:00Z',
        structureVersion: 4,
      );
      final json = m.toJson();
      final restored = VaultManifest.fromJson(json);
      expect(restored.vaultId, m.vaultId);
      expect(restored.createdAt, m.createdAt);
      expect(restored.structureVersion, m.structureVersion);
    });
  });
}
