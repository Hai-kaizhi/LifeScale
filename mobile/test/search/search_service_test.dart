import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/features/search/data/search_service.dart';

import '../test_env.dart';

/// 单元测试：SearchService（R-118 全文搜索，v0.2.2 纯内存扫描版）。
///
/// v0.2.2 起搜索改为 Dart 内存扫描（真机系统 SQLite 无 FTS5 模块）。
/// 覆盖业务规则：R118-1（只索引 Markdown）、R118-2（增量更新）、
/// R118-3（结果带片段与来源、中文/英文/单字）、R118-5（重建）。
void main() {
  late TestEnv env;
  late SearchService service;

  setUp(() async {
    env = await TestEnv.setUp();
    service = SearchService();
  });

  tearDown(() async {
    await env.tearDown();
  });

  group('R118-1/R118-2 索引增量', () {
    test('indexFile 后可被检索', () async {
      await env.writeExternalFile('notes/a.md', '# 笔记A\n关键词出现在这里');
      await service.indexFile('notes/a.md');
      final hits = await service.search('关键词');
      expect(hits, isNotEmpty);
      expect(hits.first.relativePath, 'notes/a.md');
    });

    test('unindexFile 后不可被检索', () async {
      await env.writeExternalFile('notes/b.md', '内容含目标词');
      await service.indexFile('notes/b.md');
      expect((await service.search('目标词')).length, 1);
      service.unindexFile('notes/b.md');
      expect((await service.search('目标词')), isEmpty);
    });

    test('indexFile 跳过非 Markdown 文件', () async {
      await env.writeExternalFile('notes/c.txt', '纯文本目标词');
      await service.indexFile('notes/c.txt');
      expect((await service.search('目标词')), isEmpty);
    });
  });

  group('R118-3 片段与来源', () {
    test('SearchHit 含 relativePath 与 snippet', () async {
      await env.writeExternalFile('notes/d.md', '标题\n这里是命中目标词附近的内容');
      await service.indexFile('notes/d.md');
      final hits = await service.search('目标词');
      expect(hits.length, 1);
      expect(hits.first.relativePath, 'notes/d.md');
      expect(hits.first.snippet, contains('目标词'));
    });

    test('displayName 去除 .md 后缀', () {
      expect(SearchService.displayName('工作笔记/会议.md'), '会议');
    });

    test('parentDisplay 返回父目录', () {
      expect(SearchService.parentDisplay('工作笔记/会议.md'), '工作笔记');
      expect(SearchService.parentDisplay('根.md'), '根目录');
    });
  });

  group('R118-5 重建', () {
    test('rebuildIndex 遍历全部 Markdown 重新索引', () async {
      await env.writeExternalFile('notes/x.md', '内容一关键词');
      await env.writeExternalFile('notes/y.md', '内容二关键词');
      final count = await service.rebuildIndex();
      expect(count, greaterThanOrEqualTo(2));
      final hits = await service.search('关键词');
      expect(hits.length, greaterThanOrEqualTo(2));
    });

    test('hasIndex 反映索引状态', () async {
      expect(service.hasIndex(), isFalse);
      await env.writeExternalFile('notes/z.md', '内容');
      await service.indexFile('notes/z.md');
      // indexFile 不标记 _ready；ensureReady/rebuildIndex 才标记。
      service.unindexFile('notes/z.md');
      await service.ensureReady();
      expect(service.hasIndex(), isTrue);
    });
  });

  group('中文/英文/单字检索', () {
    test('中文关键词可命中', () async {
      await env.writeExternalFile('notes/cn.md', '今天是周三，天气晴朗');
      await service.rebuildIndex();
      final hits = await service.search('天气');
      expect(hits, isNotEmpty);
      expect(hits.first.snippet, contains('天气'));
    });

    test('单字可命中', () async {
      await env.writeExternalFile('notes/single.md', '测试内容包含单字猫');
      await service.rebuildIndex();
      final hits = await service.search('猫');
      expect(hits, isNotEmpty);
    });

    test('大小写不敏感', () async {
      await env.writeExternalFile('notes/en.md', 'Hello World Flutter');
      await service.rebuildIndex();
      expect((await service.search('flutter')).length, 1);
      expect((await service.search('FLUTTER')).length, 1);
    });
  });
}
