import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';

import '../test_env.dart';

/// 单元测试：FileKernelService（RINF202/203/108 业务规则）。
void main() {
  late TestEnv env;
  late FileKernelService service;

  setUp(() async {
    env = await TestEnv.setUp();
    service = FileKernelService();
  });

  tearDown(() async {
    await env.tearDown();
  });

  group('read', () {
    test('读取文件返回内容与指纹', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      await VaultStorage.writeVaultFile(path, 'foobar');
      final read = await service.read(path);
      expect(read, isNotNull);
      expect(read!.content, 'foobar');
      expect(read.fingerprint.contentHash, '85944171f73967e8');
      expect(read.fingerprint.mtimeMillis, greaterThan(0));
    });

    test('文件不存在返回 null', () async {
      final read = await service.read('不存在.md');
      expect(read, isNull);
    });
  });

  group('write RINF203 预期指纹校验', () {
    test('首次创建（expectedFingerprint=null）成功', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      final result = await service.write(
        relativePath: path,
        content: 'first',
        expectedFingerprint: null,
      );
      expect(result, isA<WriteSuccess>());
      final success = result as WriteSuccess;
      expect(success.fingerprint.contentHash, VaultStorage.hashOf('first'));
    });

    test('R108-5 AC-D6-1-2 文件被外部修改时阻断覆盖', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      // 初始写入。
      final first = await service.write(
        relativePath: path,
        content: 'v1',
        expectedFingerprint: null,
      );
      final firstFp = (first as WriteSuccess).fingerprint;
      // 外部修改文件（绕过 service）。
      await env.writeExternalFile(path, '外部修改的内容');
      // 带 firstFp 写入应检测到冲突。
      final result = await service.write(
        relativePath: path,
        content: 'v2',
        expectedFingerprint: firstFp,
      );
      expect(result, isA<WriteConflict>());
      final conflict = result as WriteConflict;
      expect(conflict.diskLatest, isNotNull);
      expect(conflict.diskLatest!.content, '外部修改的内容');
      expect(conflict.localDraft, 'v2');
    });

    test('RINF203-3 指纹一致时成功覆盖', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      final first = await service.write(
        relativePath: path,
        content: 'v1',
        expectedFingerprint: null,
      );
      // 确认首次写入成功。
      expect(first, isA<WriteSuccess>());
      // 重新读取当前指纹（无外部修改，应一致）。
      final current = await service.read(path);
      final result = await service.write(
        relativePath: path,
        content: 'v2',
        expectedFingerprint: current!.fingerprint,
      );
      expect(result, isA<WriteSuccess>());
    });

    test('expectedFingerprint=null 但文件已存在→冲突', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-03.md';
      await service.write(
        relativePath: path,
        content: '已存在',
        expectedFingerprint: null,
      );
      final result = await service.write(
        relativePath: path,
        content: 'new',
        expectedFingerprint: null,
      );
      expect(result, isA<WriteConflict>());
    });
  });

  group('RINF203-1 指纹两层校验', () {
    test('RINF203-4 AC-D6-1-3 相同 mtime 不同 hash 判定为不同', () {
      final a = FileFingerprint(mtimeMillis: 1000, contentHash: 'aaa');
      final b = FileFingerprint(mtimeMillis: 1000, contentHash: 'bbb');
      final kernel = FileKernelService();
      // 私有方法通过 write 间接验证；这里直接用 contentEquals。
      expect(kernel.contentEquals(a, b), isFalse);
    });

    test('contentEquals 只看 hash（mtime 可能不同）', () {
      final a = FileFingerprint(mtimeMillis: 1000, contentHash: 'same');
      final b = FileFingerprint(mtimeMillis: 2000, contentHash: 'same');
      final kernel = FileKernelService();
      expect(kernel.contentEquals(a, b), isTrue);
    });
  });

  group('RINF203-5 FileChange 分类', () {
    test('internal/external/unknown', () {
      final kernel = FileKernelService();
      expect(
        kernel.classifyChange(isSelfWrite: true, known: true),
        FileChange.internal,
      );
      expect(
        kernel.classifyChange(isSelfWrite: false, known: true),
        FileChange.external,
      );
      expect(
        kernel.classifyChange(isSelfWrite: false, known: false),
        FileChange.unknown,
      );
    });
  });
}
