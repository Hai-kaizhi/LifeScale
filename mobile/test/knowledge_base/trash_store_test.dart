import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// 单元测试：回收站衍生元数据（R-123）。
///
/// 覆盖业务规则：R123-1（默认 30 天保留、到期清理）、R123-3（原文件内容是恢复依据）。
/// R123-2（恢复不覆盖同名）在 trash_controller 集成层覆盖。
void main() {
  late DerivativeCache cache;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    // 每个测试用独立临时 db 路径。
    final tmp = await Directory.systemTemp.createTemp('trash_test_');
    await AppPaths.initForTest(tmp);
    cache = await DerivativeCache.open();
  });

  tearDown(() async {
    await cache.close();
  });

  group('R123-1 30 天保留', () {
    test('addTrashItem 后 listTrashItems 可见，保留 30 天', () async {
      await cache.addTrashItem(
        originalPath: 'notes/a.md',
        content: '内容A',
        isDirectory: false,
      );
      final items = await cache.listTrashItems();
      expect(items.length, 1);
      expect(items.first.originalPath, 'notes/a.md');
      expect(items.first.content, '内容A');
      // 默认保留 30 天，剩余天数应接近 29~30。
      expect(items.first.remainingDays, lessThanOrEqualTo(30));
      expect(items.first.remainingDays, greaterThanOrEqualTo(29));
    });

    test('过期项被 purgeExpired 清理', () async {
      // 删除时间设为 31 天前 → 已过期。
      final deletedAt = DateTime.now().subtract(const Duration(days: 31));
      await cache.addTrashItem(
        originalPath: 'notes/old.md',
        content: '旧',
        isDirectory: false,
        deletedAt: deletedAt,
      );
      final purged = await cache.purgeExpired();
      expect(purged, 1);
      final items = await cache.listTrashItems();
      expect(items, isEmpty);
    });

    test('未过期项不被 purgeExpired 清理', () async {
      await cache.addTrashItem(
        originalPath: 'notes/fresh.md',
        content: '新',
        isDirectory: false,
      );
      final purged = await cache.purgeExpired();
      expect(purged, 0);
      expect((await cache.listTrashItems()).length, 1);
    });
  });

  group('R123-3 原文件内容是恢复依据', () {
    test('getTrashItem 返回完整原内容', () async {
      await cache.addTrashItem(
        originalPath: '工作笔记/会议.md',
        content: '# 会议纪要\n- 结论A',
        isDirectory: false,
      );
      final item = await cache.getTrashItem('工作笔记/会议.md');
      expect(item, isNotNull);
      expect(item!.content, contains('会议纪要'));
      expect(item.content, contains('结论A'));
    });

    test('removeTrashItem 后 getTrashItem 返回 null', () async {
      await cache.addTrashItem(
        originalPath: 'x.md',
        content: '',
        isDirectory: false,
      );
      await cache.removeTrashItem('x.md');
      expect(await cache.getTrashItem('x.md'), isNull);
    });
  });

  group('排序与剩余天数', () {
    test('列表按删除时间倒序', () async {
      await cache.addTrashItem(
        originalPath: 'a.md',
        content: '',
        isDirectory: false,
        deletedAt: DateTime.now().subtract(const Duration(days: 2)),
      );
      await cache.addTrashItem(
        originalPath: 'b.md',
        content: '',
        isDirectory: false,
        deletedAt: DateTime.now(),
      );
      final items = await cache.listTrashItems();
      expect(items.first.originalPath, 'b.md');
    });

    test('TrashItem.remainingDays 计算', () async {
      final item = TrashItem(
        originalPath: 'x.md',
        content: '',
        isDirectory: false,
        deletedAt: DateTime.now().subtract(const Duration(days: 1)),
        expireAt: DateTime.now().add(const Duration(days: 5)),
      );
      expect(item.remainingDays, 5);
    });
  });
}
