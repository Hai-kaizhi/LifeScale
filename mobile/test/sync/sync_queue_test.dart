import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/service/sync_service.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory docs;
  final service = SyncService.instance;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    docs = await Directory.systemTemp.createTemp('lifescale-sync-queue-');
    await AppPaths.initForTest(docs);
  });

  tearDownAll(() async {
    await service.close();
    await docs.delete(recursive: true);
  });

  test('同一路径连续保存 100 次只保留最后一个待上传版本', () async {
    for (var i = 0; i < 100; i++) {
      await service.enqueueChange(
        SyncQueueEntry(
          mutationId: 'mutation-$i',
          path: 'notes/high-frequency.md',
          operation: 'UPLOAD',
          contentHash: 'hash-$i',
          size: i,
          status: 'PENDING',
          objectId: 'obj-stable',
          baseVersion: 7,
          baselineHash: 'baseline',
        ),
      );
    }

    final pending = (await service.loadPending())
        .where((entry) => entry.status == 'PENDING')
        .toList();
    expect(pending, hasLength(1));
    expect(pending.single.mutationId, 'mutation-99');
    expect(pending.single.contentHash, 'hash-99');
    expect(pending.single.size, 99);
    expect(pending.single.objectId, 'obj-stable');
    expect(pending.single.baseVersion, 7);
  });

  test('账号切换隔离 cursor、baseline 与待上传队列，旧账号数据仍可恢复', () async {
    await service.prepareForAccount('account-a');
    await service.saveState(
      const SyncState(enabled: true, vaultId: 'vault-a', cursor: '17'),
    );
    await service.enqueueChange(
      const SyncQueueEntry(
        mutationId: 'account-a-mutation',
        path: 'notes/account-a.md',
        operation: 'UPLOAD',
        contentHash: 'aaaaaaaaaaaaaaaa',
        size: 1,
        status: 'PENDING',
        objectId: 'object-a',
        baseVersion: 2,
        baselineHash: 'bbbbbbbbbbbbbbbb',
      ),
    );

    expect(await service.prepareForAccount('account-b'), isTrue);
    final accountBState = await service.loadState();
    expect(accountBState.enabled, isFalse);
    expect(accountBState.vaultId, isEmpty);
    expect(accountBState.cursor, isEmpty);
    expect(await service.loadPending(), isEmpty);

    await service.enqueueChange(
      const SyncQueueEntry(
        mutationId: 'account-b-mutation',
        path: 'notes/account-b.md',
        operation: 'UPLOAD',
        contentHash: 'cccccccccccccccc',
        size: 2,
        status: 'PENDING',
        objectId: 'object-b',
        baseVersion: 0,
        baselineHash: '',
      ),
    );

    expect(await service.prepareForAccount('account-a'), isTrue);
    final restoredAState = await service.loadState();
    expect(restoredAState.enabled, isTrue);
    expect(restoredAState.vaultId, 'vault-a');
    expect(restoredAState.cursor, '17');
    final restoredAQueue = await service.loadPending();
    expect(restoredAQueue, hasLength(1));
    expect(restoredAQueue.single.mutationId, 'account-a-mutation');
  });

  test('RESTORE 清理云端不存在的本地空目录并保留云端文件父目录', () async {
    await Directory(AppPaths.joinVault('assets')).create();
    await Directory(AppPaths.joinVault('empty/e2e')).create(recursive: true);
    await Directory(AppPaths.joinVault('我的记录/月报')).create(recursive: true);
    await File(AppPaths.joinVault('我的记录/周报/周报.md')).create(recursive: true);

    final removed = await service.pruneLocalOnlyEmptyDirs([
      '我的记录/月报/',
      '我的记录/周报/周报.md',
    ]);

    expect(removed, containsAll(['assets/', 'empty/e2e/', 'empty/']));
    expect(Directory(AppPaths.joinVault('assets')).existsSync(), isFalse);
    expect(Directory(AppPaths.joinVault('empty')).existsSync(), isFalse);
    expect(Directory(AppPaths.joinVault('我的记录/月报')).existsSync(), isTrue);
    expect(Directory(AppPaths.joinVault('我的记录/周报')).existsSync(), isTrue);
  });

  test('可枚举全部基线以识别未被页面事件捕获的本地删除', () async {
    await service.upsertBaseline(
      const SyncFileBaseline(
        normalizedPath: '附件/photo.png',
        objectId: 'object-photo',
        serverVersion: 3,
        baselineHash: '0123456789abcdef',
      ),
    );

    final baselines = await service.listBaselines();
    final attachment = baselines.singleWhere(
      (item) => item.normalizedPath == '附件/photo.png',
    );
    expect(attachment.objectId, 'object-photo');
    expect(attachment.serverVersion, 3);
  });

  test('空目录删除覆盖同路径待创建事件并保持单一待处理项', () async {
    await service.saveState(
      const SyncState(enabled: true, vaultId: 'vault-a', cursor: '17'),
    );
    await service.enqueueDirectoryChange('临时目录', deleted: false);
    await service.enqueueDirectoryChange('临时目录/', deleted: true);

    final items = (await service.loadPending())
        .where((entry) => entry.path == '临时目录/' && entry.status == 'PENDING')
        .toList();
    expect(items, hasLength(1));
    expect(items.single.operation, 'DIR_DELETE');
    expect(items.single.mutationId, 'local:DIR_DELETE:临时目录/');
  });
}
