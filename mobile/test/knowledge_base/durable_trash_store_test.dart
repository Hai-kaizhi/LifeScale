import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/operation/draft_flush_registry.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/features/knowledge_base/data/durable_trash_store.dart';

import '../test_env.dart';

void main() {
  late TestEnv env;
  late DurableTrashStore store;
  setUp(() async {
    env = await TestEnv.setUp();
    store = DurableTrashStore(VaultOperationCoordinator(DraftFlushRegistry()));
  });
  tearDown(() async => env.tearDown());

  test('R128 二进制回收项不依赖缓存，缓存删除后仍可逐字节恢复', () async {
    await env.writeExternalBytes('assets/raw.bin', [0, 255, 7, 9]);
    await store.moveFromVault('assets/raw.bin', isDirectory: false);
    expect(
      File(AppPaths.resolveVaultPath('assets/raw.bin')).existsSync(),
      isFalse,
    );
    if (await AppPaths.cacheDir.exists()) {
      await AppPaths.cacheDir.delete(recursive: true);
      await AppPaths.cacheDir.create(recursive: true);
    }
    expect((await store.list()).single.originalPath, 'assets/raw.bin');
    await store.restore('assets/raw.bin', 'assets/raw.bin');
    expect(
      await File(AppPaths.resolveVaultPath('assets/raw.bin')).readAsBytes(),
      [0, 255, 7, 9],
    );
  });
}
