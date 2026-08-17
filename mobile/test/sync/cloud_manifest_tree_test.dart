import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/features/sync/data/sync_model.dart';
import 'package:lifescale_mobile/features/sync/domain/cloud_manifest_tree.dart';

ManifestFileEntry file(String path, {int size = 10}) => ManifestFileEntry(
  objectId: 'obj-$path',
  versionNo: 1,
  path: path,
  contentHash: 'hash',
  size: size,
  mediaType: 'text/markdown',
);

void main() {
  group('CloudManifestTree 目录分组与排序', () {
    test('文件路径父目录自动收集，目录在前字母序', () {
      final manifest = SyncManifest(
        headRev: 10,
        files: [
          file('b.md'),
          file('a/b.md'),
          file('a/c/d.md'),
          file('a/c/e.md'),
        ],
        directories: const ['empty/'],
      );
      final tree = CloudManifestTree(manifest);

      // 根目录：目录在前（a、empty），文件 b.md 在后
      expect(tree.childDirs(''), ['a', 'empty']);
      expect(tree.childFiles('').map((f) => f.path), ['b.md']);

      // a/ 下：目录 c（完整路径）、文件 b.md
      expect(tree.childDirs('a'), ['a/c']);
      expect(tree.childFiles('a').map((f) => f.path), ['a/b.md']);

      // a/c/ 下：无目录，文件按字母序
      expect(tree.childDirs('a/c'), isEmpty);
      expect(tree.childFiles('a/c').map((f) => f.path), ['a/c/d.md', 'a/c/e.md']);
    });

    test('显式空目录（含尾部斜杠）被规范化并出现', () {
      const manifest = SyncManifest(
        headRev: 0,
        files: <ManifestFileEntry>[],
        directories: ['empty/', 'nested/deep/'],
      );
      final tree = CloudManifestTree(manifest);

      expect(tree.childDirs(''), ['empty', 'nested']);
      expect(tree.childDirs('nested'), ['nested/deep']);
      expect(tree.childFiles('empty'), isEmpty);
    });

    test('面包屑从根到当前，首项为空串', () {
      expect(CloudManifestTree.breadcrumbs(''), ['']);
      expect(
        CloudManifestTree.breadcrumbs('我的记录/每日卡片'),
        ['', '我的记录', '我的记录/每日卡片'],
      );
    });

    test('文件数与总大小统计', () {
      final manifest = SyncManifest(
        headRev: 3,
        files: [file('a.md', size: 100), file('b/c.md', size: 250)],
        directories: const [],
      );
      final tree = CloudManifestTree(manifest);

      expect(tree.fileCount, 2);
      expect(tree.totalSize, 350);
    });
  });
}
