import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/operation/draft_flush_registry.dart';
import 'package:lifescale_mobile/core/operation/repository_read_port.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';
import 'package:lifescale_mobile/features/data_export/data/cache_clear_service.dart';
import 'package:lifescale_mobile/features/data_export/data/cache_rebuild_service.dart';
import 'package:lifescale_mobile/features/knowledge_base/data/durable_trash_store.dart';

import '../test_env.dart';

void main() {
  late TestEnv env;
  late DerivativeCache cache;
  setUp(() async {
    env = await TestEnv.setUp();
    cache = await DerivativeCache.open();
  });
  tearDown(() async {
    await cache.close();
    await env.tearDown();
  });

  test('R128 清缓存前后用户路径/hash 不变且恢复区保留', () async {
    await env.writeExternalBytes('notes/a.md', [35, 32, 65, 10, 0, 255]);
    await env.writeExternalFile('trash.md', '待恢复');
    final coordinator = VaultOperationCoordinator(DraftFlushRegistry());
    final trash = DurableTrashStore(coordinator);
    await trash.moveFromVault('trash.md', isDirectory: false);
    await File(
      '${AppPaths.logDir.path}${Platform.pathSeparator}old.log',
    ).writeAsString('log');
    await File(AppPaths.vaultManifestPath).writeAsString('{"vaultId":"v"}');
    const reader = FileSystemRepositoryReadPort();
    final rebuild = CacheRebuildService(cache, reader);
    final before = await reader.readBytes('notes/a.md');
    final result = await CacheClearService(
      cache,
      reader,
      coordinator,
      rebuild,
    ).clear();
    expect(result.completed, isTrue);
    await rebuild.rebuild();
    expect(await reader.readBytes('notes/a.md'), before);
    expect((await trash.list()).single.originalPath, 'trash.md');
    expect(
      await File(AppPaths.vaultManifestPath).readAsString(),
      '{"vaultId":"v"}',
    );
    expect(await AppPaths.logDir.list().isEmpty, isTrue);
  });
}
