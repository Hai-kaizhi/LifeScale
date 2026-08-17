import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/operation/repository_read_port.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';
import 'package:lifescale_mobile/features/data_export/data/cache_rebuild_service.dart';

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

  test('R127 重复重建投影 ID 稳定，搜索按跨端规则排序', () async {
    await env.writeExternalFile('notes/c.md', '# 普通\n目标 目标 目标\n- 重复');
    await env.writeExternalFile('notes/b.md', '# 目标标题\n目标\n- 重复');
    await env.writeExternalFile('notes/a.md', '# 普通\n目标 目标\n- 重复');
    final service = CacheRebuildService(
      cache,
      const FileSystemRepositoryReadPort(),
    );
    expect((await service.rebuild()).phase, CacheRebuildPhase.completed);
    final firstIds = await cache.listActiveProjectionIds();
    final firstGeneration = await cache.activeGeneration();
    expect((await cache.searchDocuments('目标')).map((hit) => hit.relativePath), [
      'notes/b.md',
      'notes/c.md',
      'notes/a.md',
    ]);
    expect((await service.rebuild()).phase, CacheRebuildPhase.completed);
    expect(await cache.activeGeneration(), isNot(firstGeneration));
    expect(await cache.listActiveProjectionIds(), firstIds);
  });

  test('R127 单个异常 UTF-8 文件不中断其余文档', () async {
    await env.writeExternalFile('notes/good.md', '# 正常\n可搜索');
    await env.writeExternalBytes('notes/bad.md', [0xff, 0xfe, 0xc3, 0x28]);
    final result = await CacheRebuildService(
      cache,
      const FileSystemRepositoryReadPort(),
    ).rebuild();
    expect(result.phase, CacheRebuildPhase.completed);
    expect(result.abnormalFiles, ['notes/bad.md']);
    expect(
      (await cache.searchDocuments('可搜索')).single.relativePath,
      'notes/good.md',
    );
  });

  test('R127 取消新代构建后继续使用旧 generation', () async {
    await env.writeExternalFile('notes/old.md', '# 旧代\n稳定内容');
    final service = CacheRebuildService(
      cache,
      const FileSystemRepositoryReadPort(),
    );
    await service.rebuild();
    final oldGeneration = await cache.activeGeneration();
    for (var i = 0; i < 40; i++) {
      await env.writeExternalFile('notes/new-$i.md', '# 新文档 $i\n待取消');
    }
    final future = service.rebuild();
    service.cancel();
    expect((await future).phase, CacheRebuildPhase.cancelled);
    expect(await cache.activeGeneration(), oldGeneration);
    expect(
      (await cache.searchDocuments('稳定内容')).single.relativePath,
      'notes/old.md',
    );
  });
}
