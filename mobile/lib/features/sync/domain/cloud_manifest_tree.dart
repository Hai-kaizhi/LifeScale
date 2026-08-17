import '../data/sync_model.dart';

/// 云端清单目录浏览工具（drill-in 模式，与移动端知识库一致）。
///
/// 后端 manifest 是扁平结构：`files`（文件路径）+ `directories`（显式空目录）。
/// 目录集合 = 显式目录 ∪ 所有文件路径的父目录前缀；按 `/` 分段过滤当前目录的
/// 直接子项，排序规则：目录在前、字母序（与桌面端 cloudTree 保持一致）。
class CloudManifestTree {
  CloudManifestTree(this.manifest);

  final SyncManifest manifest;

  late final Set<String> _allDirs = _collectDirs();

  Set<String> _collectDirs() {
    final dirs = <String>{};
    for (final d in manifest.directories) {
      // 显式目录自身及其全部父目录都要入集合
      var current = _normalize(d);
      while (current.isNotEmpty) {
        dirs.add(current);
        current = _parentOf(current);
      }
    }
    for (final f in manifest.files) {
      var parent = _parentOf(f.path);
      while (parent.isNotEmpty) {
        dirs.add(parent);
        parent = _parentOf(parent);
      }
    }
    return dirs;
  }

  /// 当前目录下的直接子目录（字母序）。
  List<String> childDirs(String dir) {
    final normalized = _normalize(dir);
    return _allDirs.where((d) => _parentOf(d) == normalized).toList()..sort();
  }

  /// 当前目录下的直接子文件（字母序）。
  List<ManifestFileEntry> childFiles(String dir) {
    final normalized = _normalize(dir);
    final files = manifest.files
        .where((f) => _parentOf(f.path) == normalized)
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    return files;
  }

  /// 目录是否存在于清单中（显式目录或文件前缀目录）。
  bool containsDir(String dir) => _allDirs.contains(_normalize(dir));

  /// 目录面包屑（从根到当前；首项恒为 ''，与知识库 breadcrumb 一致）。
  static List<String> breadcrumbs(String dir) {
    final normalized = _normalize(dir);
    final parts = normalized.isEmpty ? <String>[] : normalized.split('/');
    return [
      '',
      for (var i = 0; i < parts.length; i++)
        parts.sublist(0, i + 1).join('/'),
    ];
  }

  /// 云端文件总数。
  int get fileCount => manifest.files.length;

  /// 云端文件总大小（字节）。
  int get totalSize =>
      manifest.files.fold(0, (sum, f) => sum + f.size);

  static String _normalize(String path) =>
      path.replaceAll('\\', '/').replaceAll(RegExp(r'/+$'), '');

  static String _parentOf(String path) {
    final normalized = _normalize(path);
    final idx = normalized.lastIndexOf('/');
    return idx <= 0 ? '' : normalized.substring(0, idx);
  }
}
