import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/operation/draft_flush_registry.dart';
import 'package:lifescale_mobile/core/operation/vault_operation_coordinator.dart';
import 'package:lifescale_mobile/features/data_export/data/file_share_service.dart';

import '../test_env.dart';

void main() {
  late TestEnv env;
  setUp(() async => env = await TestEnv.setUp());
  tearDown(() async => env.tearDown());

  test('R126 本地附件去重，远程/data/锚点排除，缺失项单列', () async {
    await env.writeExternalFile('notes/a.md', '''# A
![图](../assets/p.png)
[附件](../assets/a.pdf)
[重复](../assets/a.pdf)
[远程](https://example.com/x.png)
![data](data:image/png;base64,AAAA)
[锚点](#part)
![缺失](../assets/missing.png)
''');
    await env.writeExternalFile('assets/p.png', 'png');
    await env.writeExternalFile('assets/a.pdf', 'pdf');
    final service = FileShareService(
      VaultOperationCoordinator(DraftFlushRegistry()),
    );
    final result = await service.analyzeAttachments('notes/a.md');
    expect(result.paths, ['assets/a.pdf', 'assets/p.png']);
    expect(result.missing, ['assets/missing.png']);
  });

  test('R126 纯文本保留列表、代码、链接 URL、表格并用图片占位', () {
    final plain = markdownToPlainText('''# 标题
- [ ] 一级
  - 二级
![图](a.png)
[官网](https://example.com)
```
print("code")
```
| A | B |
:::unknown
''', sourcePath: 'notes/a.md');
    expect(plain, contains('一级'));
    expect(plain, contains('  - 二级'));
    expect(plain, contains('[图片]'));
    expect(plain, contains('官网（https://example.com）'));
    expect(plain, contains('print("code")'));
    expect(plain, contains('| A | B |'));
    expect(plain, contains(':::unknown'));
    expect(plain, endsWith('来源：LifeScale · notes/a.md'));
  });

  test('R126 多选跨目录聚合附件、缺失项并稳定去重排序', () async {
    await env.writeExternalFile('a/one.md', '![same](../assets/x.png)');
    await env.writeExternalFile(
      'b/two.md',
      '![same](../assets/x.png)\n![missing](missing.png)',
    );
    await env.writeExternalFile('assets/x.png', 'png');
    final service = FileShareService(
      VaultOperationCoordinator(DraftFlushRegistry()),
    );
    final analysis = await service.analyzeSelection([
      'b/two.md',
      'a/one.md',
      'assets/x.png',
      'a/one.md',
    ]);
    expect(analysis.selectedPaths, ['a/one.md', 'assets/x.png', 'b/two.md']);
    expect(analysis.selectedDirectoryPaths, isEmpty);
    expect(analysis.expandedFilePaths, analysis.selectedPaths);
    expect(analysis.attachmentPaths, ['assets/x.png']);
    expect(analysis.missingPaths, ['b/missing.png']);
    expect(analysis.packagePaths, ['a/one.md', 'assets/x.png', 'b/two.md']);
  });

  test('R126 选中文件夹时递归保留目录、文件和 Markdown 附件', () async {
    await env.writeExternalFile('projects/a/note.md', '![pic](images/p.png)');
    await env.writeExternalFile('projects/a/images/p.png', 'png');
    await env.writeExternalFile('projects/a/raw.bin', 'raw');
    await env.writeExternalFile('projects/a/.hidden/secret.md', 'hidden');
    final service = FileShareService(
      VaultOperationCoordinator(DraftFlushRegistry()),
    );
    final analysis = await service.analyzeSelection(['projects/a']);
    expect(analysis.selectedDirectoryPaths, ['projects/a']);
    expect(
      analysis.expandedDirectoryPaths,
      containsAll(['projects/a', 'projects/a/images']),
    );
    expect(analysis.expandedFilePaths, [
      'projects/a/images/p.png',
      'projects/a/note.md',
      'projects/a/raw.bin',
    ]);
    expect(analysis.attachmentPaths, ['projects/a/images/p.png']);
    expect(analysis.packagePaths, analysis.expandedFilePaths);
  });
}
