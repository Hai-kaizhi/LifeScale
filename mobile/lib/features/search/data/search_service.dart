import 'dart:io';

import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:lifescale_mobile/core/storage/derivative_cache.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:path/path.dart' as p;

/// 搜索命中（R-118：相对路径 + 命中片段）。
class SearchHit {
  const SearchHit({required this.relativePath, required this.snippet});

  final String relativePath;
  final String snippet;
}

/// 搜索服务（R-118 全文搜索）。
///
/// v0.2.2 起改为**纯 Dart 内存扫描**——真机系统 SQLite 不含 FTS5 模块，
/// 无法用 FTS5 全文索引。改为：启动时遍历活动仓库全部 .md 读入内存
///（path → content 映射），搜索时字符串包含匹配（中英文/单字都支持，R118-3），
/// 文件写入/删除/移动时增量更新内存映射。
///
/// 个人记录仓库规模小，内存扫描足够快；仓库正文本身是唯一真相，
/// 内存映射是衍生数据，可随时重建（R118-5）。
class SearchService {
  SearchService({DerivativeCache? cache}) : _cache = cache;

  final DerivativeCache? _cache;

  /// 内存索引：相对路径 → 正文内容。衍生数据，可重建。
  final Map<String, String> _index = {};

  /// 索引是否已就绪（首次扫描完成）。
  bool _ready = false;
  bool get isReady => _ready;

  /// 全量扫描活动仓库，构建内存索引（R118-5 可重建）。
  /// 返回本次索引的文件数。
  Future<int> rebuildIndex() async {
    // 始终在非活动 Map 构建，完成后一次切换；重建期间旧代继续服务。
    final next = <String, String>{};
    final mdFiles = await _listAllMarkdown();
    for (final rel in mdFiles) {
      final content = await VaultStorage.readVaultFile(rel);
      if (content != null) {
        next[rel] = content;
      }
    }
    _index
      ..clear()
      ..addAll(next);
    _ready = true;
    return _index.length;
  }

  /// 确保索引就绪（首次访问时自动扫描一次）。
  Future<void> ensureReady() async {
    if (_ready) return;
    await rebuildIndex();
  }

  /// 全文检索，返回带片段与来源的结果（R118-3）。
  /// 内存扫描：大小写不敏感的包含匹配，支持中文/英文/单字。
  Future<List<SearchHit>> search(String keyword) async {
    await ensureReady();
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];
    final lower = trimmed.toLowerCase();
    final cached = await _cache?.searchDocuments(trimmed);
    if (cached != null && cached.isNotEmpty) {
      return cached
          .map(
            (document) => SearchHit(
              relativePath: document.relativePath,
              snippet: _snippetAround(document.content, trimmed),
            ),
          )
          .toList();
    }
    final hits = <SearchHit>[];
    _index.forEach((path, content) {
      if (content.toLowerCase().contains(lower)) {
        hits.add(
          SearchHit(
            relativePath: path,
            snippet: _snippetAround(content, trimmed),
          ),
        );
      }
    });
    hits.sort((a, b) {
      final aContent = _index[a.relativePath] ?? '';
      final bContent = _index[b.relativePath] ?? '';
      final aTitle = displayName(a.relativePath).toLowerCase().contains(lower);
      final bTitle = displayName(b.relativePath).toLowerCase().contains(lower);
      final titleOrder = (bTitle ? 1 : 0).compareTo(aTitle ? 1 : 0);
      if (titleOrder != 0) return titleOrder;
      final countOrder = _occurrences(
        bContent.toLowerCase(),
        lower,
      ).compareTo(_occurrences(aContent.toLowerCase(), lower));
      return countOrder != 0
          ? countOrder
          : a.relativePath.compareTo(b.relativePath);
    });
    return hits;
  }

  /// 索引增量更新：某文件写入后同步索引（R118-2）。
  Future<void> indexFile(String relativePath) async {
    // 只索引 Markdown（R118-1）。
    if (!relativePath.toLowerCase().endsWith('.md')) return;
    if (relativePath.startsWith('.lifescale')) return;
    final content = await VaultStorage.readVaultFile(relativePath);
    if (content == null) {
      _index.remove(relativePath);
    } else {
      _index[relativePath] = content;
    }
  }

  /// 索引增量更新：某文件被删除/移动后移除索引（R118-2）。
  void unindexFile(String relativePath) {
    _index.remove(relativePath);
  }

  /// 索引状态：是否存在可用索引（R118-4）。
  bool hasIndex() => _ready && _index.isNotEmpty;

  /// 遍历活动仓库根，收集全部 .md 相对路径（排除 .lifescale）。
  Future<List<String>> _listAllMarkdown() async {
    final root = AppPaths.vaultRoot.path;
    final result = <String>[];
    final rootDir = Directory(root);
    if (!await rootDir.exists()) return const [];
    await for (final entry in rootDir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entry is File && entry.path.toLowerCase().endsWith('.md')) {
        final rel = p.relative(entry.path, from: root);
        final relPosix = p.posix.joinAll(p.split(rel));
        if (relPosix.startsWith('.lifescale')) continue;
        result.add(relPosix);
      }
    }
    return result;
  }

  /// 围绕首个命中位置截取约 60 字符片段（R118-3 片段标注）。
  String _snippetAround(String content, String keyword) {
    final lower = content.toLowerCase();
    final idx = lower.indexOf(keyword.toLowerCase());
    if (idx < 0) {
      return content.length > 60 ? '${content.substring(0, 60)}…' : content;
    }
    final start = (idx - 25).clamp(0, content.length);
    final end = (idx + keyword.length + 25).clamp(0, content.length);
    final prefix = start > 0 ? '…' : '';
    final suffix = end < content.length ? '…' : '';
    return '$prefix${content.substring(start, end)}$suffix';
  }

  /// 由相对路径取友好显示名（去 .md，R118-3 来源标注）。
  static String displayName(String relativePath) {
    final base = p.posix.basename(relativePath);
    return base.replaceAll(RegExp(r'\.md$'), '');
  }

  /// 由相对路径取父目录显示（用于来源标注的"路径"部分）。
  static String parentDisplay(String relativePath) {
    final parent = p.posix.dirname(relativePath);
    if (parent == '.') return '根目录';
    return parent;
  }

  static int _occurrences(String content, String query) {
    var count = 0;
    var offset = 0;
    while ((offset = content.indexOf(query, offset)) >= 0) {
      count++;
      offset += query.length;
    }
    return count;
  }
}
