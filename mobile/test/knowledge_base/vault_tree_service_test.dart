import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';
import 'package:lifescale_mobile/features/knowledge_base/data/vault_tree_service.dart';
import 'package:lifescale_mobile/features/knowledge_base/data/vault_order_store.dart';
import 'package:lifescale_mobile/features/knowledge_base/presentation/knowledge_base_controller.dart';

import '../test_env.dart';

/// 单元测试：VaultTreeService（R-116 浏览、R-117 文件 CRUD）。
///
/// 覆盖业务规则：R116-1（保护 .lifescale、覆盖全部 Markdown）、
/// R117-1（路径合法、禁止越界）、R117-2（重名不覆盖）、R117-3（删除）。
void main() {
  late TestEnv env;
  late VaultTreeService service;

  setUp(() async {
    env = await TestEnv.setUp();
    service = VaultTreeService(FileKernelService());
  });

  tearDown(() async {
    await env.tearDown();
  });

  group('R116-1 浏览', () {
    test('根目录显示唯一的我的记录，并排除内部运行时内容', () async {
      // 用户自建笔记 + 文件夹。
      await env.writeExternalFile('工作笔记/会议.md', '# 会议');
      await env.writeExternalFile('README.md', '# 说明');
      // 生成区通过唯一的“我的记录”根文件夹进入。
      await env.writeExternalFile(
        '我的记录/每日卡片/2026/08/2026-08-05.md',
        '# 2026-08-05',
      );
      // .lifescale 内部应被排除。
      await env.writeExternalFile('.lifescale/cache/x.md', 'internal');
      await env.writeExternalFile(
        'flutter_assets/kernel_blob.bin',
        'debug runtime',
      );
      await env.writeExternalFile('res_timestamp-1-test', 'debug timestamp');

      final root = await service.listDirectory('');
      final names = root.map((n) => n.name).toList();
      expect(names, containsAll(['我的记录', '工作笔记', 'README.md']));
      expect(root.first.name, '我的记录');
      expect(names, isNot(contains('.lifescale')));
      expect(names, isNot(contains('flutter_assets')));
      expect(names, isNot(contains('res_timestamp-1-test')));
    });

    test('默认按创建时间从旧到新，新项在最下面', () async {
      final orderStore = VaultOrderStore();
      service = VaultTreeService(FileKernelService(), null, orderStore);
      await env.writeExternalFile('older.md', 'old');
      await env.writeExternalFile('newer-folder/x.md', 'new');
      await orderStore.registerCreated('older.md', DateTime(2026, 1, 1));
      await orderStore.registerCreated('newer-folder', DateTime(2026, 1, 2));
      final root = await service.listDirectory('');
      expect(root.map((node) => node.name), ['older.md', 'newer-folder']);
    });

    test('人工拖拽顺序持久化且优先，后续新建项追加到末尾', () async {
      final first = await service.createNote('', 'first');
      final second = await service.createNote('', 'second');
      await service.reorder('', [second, first]);
      var root = await service.listDirectory('');
      expect(root.map((node) => node.relativePath), [second, first]);

      final reloaded = VaultTreeService(FileKernelService());
      root = await reloaded.listDirectory('');
      expect(root.map((node) => node.relativePath), [second, first]);
      final newest = await reloaded.createNote('', 'newest');
      root = await reloaded.listDirectory('');
      expect(root.map((node) => node.relativePath), [second, first, newest]);
    });

    test('生成记录可在只读分区浏览并统计，个人内容不会被误归类', () async {
      await env.writeExternalFile('我的记录/每日卡片/2026/08/2026-08-06.md', '# daily');
      await env.writeExternalFile('我的记录/自建.md', '# personal');

      final root = await service.listDirectory('');
      expect(root.map((node) => node.name), contains('我的记录'));
      final personal = await service.listDirectory('我的记录');
      expect(personal.map((node) => node.name), containsAll(['每日卡片', '自建.md']));
      final personalNote = personal.singleWhere((node) => node.name == '自建.md');
      expect(personalNote.origin, VaultEntryOrigin.user);
      expect(personalNote.readOnly, isFalse);
      final daily = personal.singleWhere((node) => node.name == '每日卡片');
      expect(daily.origin, VaultEntryOrigin.generated);
      expect(daily.readOnly, isTrue);

      final generated = await service.listDirectory(
        '我的记录/每日卡片/2026/08',
        scope: VaultTreeScope.generated,
      );
      expect(generated.single.name, '2026-08-06.md');
      expect(generated.single.origin, VaultEntryOrigin.generated);
      expect(generated.single.readOnly, isTrue);
      final counts = await service.generatedDocumentCounts();
      expect(counts['我的记录/每日卡片'], 1);
    });

    test('真实文件名和类型区分无扩展名附件与 Markdown', () async {
      await env.writeExternalFile('123', 'binary-ish');
      await env.writeExternalFile('123.md', '# note');
      final root = await service.listDirectory('');
      final attachment = root.singleWhere((node) => node.name == '123');
      final markdown = root.singleWhere((node) => node.name == '123.md');
      expect(attachment.kind, VaultEntryKind.attachment);
      expect(markdown.kind, VaultEntryKind.markdown);
      expect(attachment.title, '123');
      expect(markdown.title, '123.md');
    });

    test('逐级返回从子目录回到我的记录，再回知识库根目录', () async {
      await env.writeExternalFile('我的记录/每日卡片/2026/a.md', '# a');
      final controller = KnowledgeBaseController(service);
      await controller.openDirectory('我的记录/每日卡片');
      expect(controller.state.currentDir, '我的记录/每日卡片');
      expect(await controller.navigateUp(), isTrue);
      expect(controller.state.currentDir, '我的记录');
      expect(await controller.navigateUp(), isTrue);
      expect(controller.state.currentDir, isEmpty);
      expect(await controller.navigateUp(), isFalse);
      controller.dispose();
    });
  });

  group('R117-1 路径合法性', () {
    test('validatePath 拒绝 .. 越界', () {
      final err = service.validatePath('../逃逸.md');
      expect(err, isNotNull);
    });

    test('validatePath 拒绝绝对路径', () {
      final err = service.validatePath('/绝对.md');
      expect(err, isNotNull);
    });

    test('validatePath 接受合法相对路径', () {
      expect(service.validatePath('工作笔记/会议.md'), isNull);
    });

    test('isReadOnly 保护生成区与 .lifescale', () {
      expect(service.isReadOnly('我的记录/每日卡片/2026/08/2026-08-05.md'), isTrue);
      expect(service.isReadOnly('.lifescale/cache/x'), isTrue);
      expect(service.isReadOnly('工作笔记/会议.md'), isFalse);
    });

    test('生成区从服务层阻断新建、保存和删除', () async {
      const path = '我的记录/每日卡片/2026/08/2026-08-05.md';
      await env.writeExternalFile(path, '# read only');
      expect(
        () => service.createNote('我的记录/每日卡片', 'x'),
        throwsA(isA<VaultTreeException>()),
      );
      final result = await service.saveNote(
        relativePath: path,
        content: '# changed',
      );
      expect(result, isA<WriteError>());
      expect(
        () => service.deletePhysical(path),
        throwsA(isA<VaultTreeException>()),
      );
    });
  });

  group('R117-2 重名不覆盖', () {
    test('createNote 同名抛异常', () async {
      await service.createNote('', '笔记');
      expect(
        () => service.createNote('', '笔记'),
        throwsA(isA<VaultTreeException>()),
      );
    });

    test('createFolder 同名抛异常', () async {
      await service.createFolder('', '工作');
      expect(
        () => service.createFolder('', '工作'),
        throwsA(isA<VaultTreeException>()),
      );
    });

    test('rename 目标重名抛异常', () async {
      final a = await service.createNote('', 'a');
      await service.createNote('', 'b');
      expect(() => service.rename(a, 'b'), throwsA(isA<VaultTreeException>()));
    });
  });

  group('R117-3/R117-4 删除与树修订号', () {
    test('deletePhysical 后文件不存在且修订号自增', () async {
      final initial = service.treeRevision;
      final path = await service.createNote('', '待删');
      expect(await service.exists(path), isTrue);
      await service.deletePhysical(path);
      expect(await service.exists(path), isFalse);
      expect(service.treeRevision, greaterThan(initial));
    });

    test('createNote 后修订号自增', () async {
      final initial = service.treeRevision;
      await service.createNote('', '新笔记');
      expect(service.treeRevision, initial + 1);
    });
  });

  group('R-116 创建/重命名规范化', () {
    test('createNote 去除非法字符', () async {
      final path = await service.createNote('', 'a/b:c?d');
      // 非法字符被去除，文件名只剩合法部分 + .md。
      expect(path, isNot(contains('/')));
      expect(path, endsWith('.md'));
    });

    test('rename 成功并返回新路径', () async {
      final old = await service.createNote('', '原名');
      final next = await service.rename(old, '新名');
      expect(await service.exists(old), isFalse);
      expect(await service.exists(next), isTrue);
    });
  });
}
