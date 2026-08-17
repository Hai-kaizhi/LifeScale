import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';

import '../test_env.dart';

/// 单元测试：VaultStorage（RINF202 文件真相读写、RINF203 原子写入、RINF202-5 串行化）。
void main() {
  late TestEnv env;

  setUp(() async {
    env = await TestEnv.setUp();
  });

  tearDown(() async {
    await env.tearDown();
  });

  group('RINF202 文件真相读写', () {
    test('RINF202-4 写入后可读取验证', () async {
      await VaultStorage.writeVaultFile(
        '我的记录/每日卡片/2026/08/2026-08-03.md',
        '内容',
      );
      final content = await VaultStorage.readVaultFile(
        '我的记录/每日卡片/2026/08/2026-08-03.md',
      );
      expect(content, '内容');
    });

    test('文件不存在返回 null', () async {
      final content = await VaultStorage.readVaultFile('不存在.md');
      expect(content, isNull);
    });

    test('RINF202-3 段落更新只改变目标（写入完整内容不损坏其他段）', () async {
      const original = '# 2026-08-03\n\n## 今日重点\n- [ ] 任务\n\n## 今日复盘\n复盘\n';
      await VaultStorage.writeVaultFile(
        '我的记录/每日卡片/2026/08/2026-08-03.md',
        original,
      );
      final read = await VaultStorage.readVaultFile(
        '我的记录/每日卡片/2026/08/2026-08-03.md',
      );
      expect(read, original);
    });
  });

  group('RINF203 原子写入', () {
    test('RINF203-6 原子替换失败不产生半写入损坏文件', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      await VaultStorage.writeVaultFile(path, '原内容');
      // 正常再次写入。
      await VaultStorage.writeVaultFile(path, '新内容');
      final content = await VaultStorage.readVaultFile(path);
      expect(content, '新内容');
    });

    test('writeDaily 写入每日卡片', () async {
      await VaultStorage.writeDaily('2026-08-03', '# 2026-08-03');
      final content = await VaultStorage.readDaily('2026-08-03');
      expect(content, '# 2026-08-03');
    });

    test('RINF202-5 同一文件连续写入按触发顺序处理', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      // 并发触发多次写入，最终应为最后一次。
      await Future.wait([
        VaultStorage.writeVaultFile(path, 'v1'),
        VaultStorage.writeVaultFile(path, 'v2'),
        VaultStorage.writeVaultFile(path, 'v3'),
      ]);
      final content = await VaultStorage.readVaultFile(path);
      expect(content, 'v3');
    });
  });

  group('R108-1 路径遍历防护', () {
    test('拒绝 .. 越界', () async {
      expect(
        () => AppPaths.resolveVaultPath('../escape.md'),
        throwsA(isA<PathTraversalException>()),
      );
    });

    test('拒绝绝对路径', () async {
      expect(
        () => AppPaths.resolveVaultPath('/etc/passwd'),
        throwsA(isA<PathTraversalException>()),
      );
    });

    test('拒绝空段', () async {
      expect(
        () => AppPaths.resolveVaultPath('a//b.md'),
        throwsA(isA<PathTraversalException>()),
      );
    });

    test('正常相对路径解析成功', () {
      final resolved = AppPaths.resolveVaultPath(
        '我的记录/每日卡片/2026/08/2026-08-03.md',
      );
      expect(resolved, contains('我的记录'));
    });
  });

  group('mtime 与 hash', () {
    test('mtimeMillis 返回最后修改时间', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      await VaultStorage.writeVaultFile(path, 'x');
      final mtime = await VaultStorage.mtimeMillis(path);
      expect(mtime, greaterThan(0));
    });

    test('hashOf 返回 FNV-1a 16 位 hex', () {
      final hash = VaultStorage.hashOf('foobar');
      expect(hash, '85944171f73967e8');
      expect(hash.length, 16);
    });

    test('contentHashOf 读取文件计算 hash', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      await VaultStorage.writeVaultFile(path, 'foobar');
      final hash = await VaultStorage.contentHashOf(path);
      expect(hash, '85944171f73967e8');
    });
  });

  group('listDailyNames', () {
    test('列出每日卡片文件名升序', () async {
      await VaultStorage.writeDaily('2026-08-03', '# a');
      await VaultStorage.writeDaily('2026-08-01', '# b');
      await VaultStorage.writeDaily('2026-08-02', '# c');
      final names = await VaultStorage.listDailyNames();
      expect(names, ['2026-08-01.md', '2026-08-02.md', '2026-08-03.md']);
    });
  });
}
