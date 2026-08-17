import 'dart:async';
import 'dart:io';

import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// 衍生缓存底座（R-INF-204）。
///
/// SQLite/FTS5 仅承载可重建的衍生数据（文件元数据、解析版本、全文索引），
/// **不是**业务真相。删除本缓存后所有业务语义必须能从活动仓库文件重建。
///
/// 3 层校验（对齐架构文档 §11）：mtime 快速过滤（Tier1,~1μs,99%）→
/// hash 比对（Tier2,~50μs,命中回填 last_verified_at）→ reparse（Tier3,~1ms）。
///
/// 对应需求：R-INF-204（衍生缓存底座 FTS5 可重建）。
class DerivativeCache {
  DerivativeCache._(this._db);

  final Database _db;

  /// 当前解析版本（缓存版本升级时旧缓存可被新版本重建替代，RINF204-5）。
  static const int currentParseVersion = 1;

  /// 打开/初始化衍生缓存数据库。
  ///
  /// [dbPath] 用于测试注入自定义路径；默认用 [AppPaths.derivativeCachePath]。
  static Future<DerivativeCache> open({String? dbPath}) async {
    final path = dbPath ?? AppPaths.derivativeCachePath;
    // 确保目录存在（sqflite 不自动建父目录的某些场景）。
    await Directory(p.dirname(path)).create(recursive: true);
    // version 5：普通 SQLite 代际倒排索引（不依赖系统 FTS5）。
    final db = await openDatabase(
      path,
      version: 5,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return DerivativeCache._(db);
  }

  static Future<void> _onCreate(Database db, int version) async {
    await _createGenerationTables(db);
    // 回收站元数据表（R-123：原路径/原内容/删除时间/保留截止/类型；可重建衍生数据）。
    await db.execute('''
      CREATE TABLE trash_items (
        original_path  TEXT PRIMARY KEY,
        content        TEXT NOT NULL,
        is_directory   INTEGER NOT NULL DEFAULT 0,
        deleted_at     INTEGER NOT NULL,
        expire_at      INTEGER NOT NULL
      )
    ''');
    await db.execute('CREATE INDEX idx_trash_expire ON trash_items(expire_at)');
  }

  static Future<void> _createGenerationTables(Database db) async {
    await db.execute('''CREATE TABLE IF NOT EXISTS cache_generations (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      state TEXT NOT NULL,
      created_at INTEGER NOT NULL,
      completed_at INTEGER,
      file_count INTEGER NOT NULL DEFAULT 0,
      error_count INTEGER NOT NULL DEFAULT 0
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS cache_state (
      singleton INTEGER PRIMARY KEY CHECK (singleton = 1),
      active_generation INTEGER
    )''');
    await db.insert('cache_state', {
      'singleton': 1,
      'active_generation': null,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await db.execute('''CREATE TABLE IF NOT EXISTS file_meta (
      generation_id INTEGER NOT NULL,
      relative_path TEXT NOT NULL,
      mtime_millis INTEGER NOT NULL,
      content_hash TEXT NOT NULL,
      parse_version INTEGER NOT NULL,
      last_verified_at INTEGER NOT NULL,
      PRIMARY KEY (generation_id, relative_path)
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS daily_projection (
      generation_id INTEGER NOT NULL,
      relative_path TEXT NOT NULL,
      item_id TEXT NOT NULL,
      kind TEXT NOT NULL,
      payload_json TEXT NOT NULL,
      PRIMARY KEY (generation_id, item_id)
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS search_documents (
      generation_id INTEGER NOT NULL,
      relative_path TEXT NOT NULL,
      title TEXT NOT NULL,
      content TEXT NOT NULL,
      PRIMARY KEY (generation_id, relative_path)
    )''');
    await db.execute('''CREATE TABLE IF NOT EXISTS search_terms (
      generation_id INTEGER NOT NULL,
      term TEXT NOT NULL,
      relative_path TEXT NOT NULL,
      PRIMARY KEY (generation_id, term, relative_path)
    )''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_search_terms_lookup '
      'ON search_terms(generation_id, term)',
    );
  }

  /// 版本升级：
  /// - 旧库（version 1）补建 trash_items 表（R-123，v0.2.2 新增）。
  /// - version 2/3→4：移除 FTS5 search_index（真机 SQLite 无 FTS5 模块）。
  ///   全文搜索改由 SearchService 内存扫描（R118-3），不再依赖 FTS5。
  static Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS trash_items (
          original_path  TEXT PRIMARY KEY,
          content        TEXT NOT NULL,
          is_directory   INTEGER NOT NULL DEFAULT 0,
          deleted_at     INTEGER NOT NULL,
          expire_at      INTEGER NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_trash_expire ON trash_items(expire_at)',
      );
    }
    if (oldVersion < 4) {
      // 移除 FTS5 全文索引表（真机无 FTS5 模块，搜索改内存扫描）。
      await db.execute('DROP TABLE IF EXISTS search_index');
    }
    if (oldVersion < 5) {
      // file_meta 是纯衍生缓存，可安全丢弃并按代际结构重建。
      await db.execute('DROP TABLE IF EXISTS file_meta');
      await _createGenerationTables(db);
    }
  }

  /// 3 层校验：判断某文件缓存是否仍有效。
  ///
  /// 返回 [CacheVerdict]：upToDate（缓存可用）/ reparsedNeeded（需重新解析）。
  /// [currentMtime] / [currentHash] 由调用方从磁盘读取后传入（避免本层直接读文件）。
  Future<CacheVerdict> verify({
    required String relativePath,
    required int currentMtime,
    required String currentHash,
  }) async {
    final generation = await activeGeneration();
    if (generation == null) return const CacheVerdict.reparseNeeded();
    final rows = await _db.query(
      'file_meta',
      where: 'generation_id = ? AND relative_path = ?',
      whereArgs: [generation, relativePath],
      limit: 1,
    );
    if (rows.isEmpty) {
      return const CacheVerdict.reparseNeeded();
    }
    final row = rows.first;
    final cachedMtime = row['mtime_millis'] as int;
    final cachedHash = row['content_hash'] as String;
    final cachedParseVersion = row['parse_version'] as int;

    // Tier 1：mtime 快速过滤（99% 命中）。
    if (cachedMtime == currentMtime &&
        cachedParseVersion == currentParseVersion) {
      // 回填 last_verified_at（保持新鲜，避免云盘 touch mtime 后频繁 Tier2）。
      await _backfillVerifiedAt(generation, relativePath);
      return const CacheVerdict.upToDate();
    }

    // Tier 2：hash 比对（mtime 变但内容没变，云盘 touch 场景）。
    if (cachedHash == currentHash) {
      // 命中 Tier 2：回填 mtime 与 last_verified_at，下次 Tier1 直接命中。
      await _db.update(
        'file_meta',
        {
          'mtime_millis': currentMtime,
          'last_verified_at': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'generation_id = ? AND relative_path = ?',
        whereArgs: [generation, relativePath],
      );
      return const CacheVerdict.upToDate();
    }

    // Tier 3：内容确实变了，需重新解析。
    return const CacheVerdict.reparseNeeded();
  }

  Future<void> _backfillVerifiedAt(int generation, String relativePath) async {
    await _db.update(
      'file_meta',
      {'last_verified_at': DateTime.now().millisecondsSinceEpoch},
      where: 'generation_id = ? AND relative_path = ?',
      whereArgs: [generation, relativePath],
    );
  }

  /// 写入/更新某文件的缓存元数据 + 全文索引。
  ///
  /// [content] 仅保留接口（v0.2.2 起全文索引不再用 FTS5，搜索由 SearchService
  /// 在 Dart 内存层完成）；此处只写 file_meta 缓存校验元数据。
  /// [parseVersion] 缺省为当前版本。
  Future<void> upsertFileMeta({
    required String relativePath,
    required int mtimeMillis,
    required String contentHash,
    String content = '',
    int? parseVersion,
  }) async {
    final generation = await _activeOrCreateGeneration();
    final now = DateTime.now().millisecondsSinceEpoch;
    await _db.insert('file_meta', {
      'generation_id': generation,
      'relative_path': relativePath,
      'mtime_millis': mtimeMillis,
      'content_hash': contentHash,
      'parse_version': parseVersion ?? currentParseVersion,
      'last_verified_at': now,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  // 注：全文检索（R-118）改由 SearchService 在 Dart 内存层字符串匹配完成，
  // 不再依赖 FTS5（真机系统 SQLite 不含 FTS5 模块）。DerivativeCache 不再提供
  // search / searchWithSnippet 方法。

  // ── 回收站衍生元数据（R-123）──

  /// 默认保留天数（R123-1）。
  static const int trashRetentionDays = 30;

  /// 添加回收项（删除移交时调用，R-123）。
  Future<void> addTrashItem({
    required String originalPath,
    required String content,
    required bool isDirectory,
    DateTime? deletedAt,
  }) async {
    final now = deletedAt ?? DateTime.now();
    final expire = now.add(const Duration(days: trashRetentionDays));
    await _db.insert('trash_items', {
      'original_path': originalPath,
      'content': content,
      'is_directory': isDirectory ? 1 : 0,
      'deleted_at': now.millisecondsSinceEpoch,
      'expire_at': expire.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// 列出全部未过期回收项（按删除时间倒序，R-123）。
  Future<List<TrashItem>> listTrashItems({DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final rows = await _db.query(
      'trash_items',
      where: 'expire_at > ?',
      whereArgs: [nowMs],
      orderBy: 'deleted_at DESC',
    );
    return rows.map(_rowToTrashItem).toList();
  }

  /// 取某回收项（用于恢复时读取原内容，R123-3 原文件内容是恢复依据）。
  Future<TrashItem?> getTrashItem(String originalPath) async {
    final rows = await _db.query(
      'trash_items',
      where: 'original_path = ?',
      whereArgs: [originalPath],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _rowToTrashItem(rows.first);
  }

  /// 删除某回收项记录（恢复或彻底删除后调用，R-123）。
  Future<void> removeTrashItem(String originalPath) async {
    await _db.delete(
      'trash_items',
      where: 'original_path = ?',
      whereArgs: [originalPath],
    );
  }

  /// 清理已过期回收项（到期自动彻底删除，R123-1 到期清理）。
  /// 返回被清理的数量。
  Future<int> purgeExpired({DateTime? now}) async {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return _db.delete(
      'trash_items',
      where: 'expire_at <= ?',
      whereArgs: [nowMs],
    );
  }

  TrashItem _rowToTrashItem(Map<String, Object?> row) {
    final deletedAt = DateTime.fromMillisecondsSinceEpoch(
      row['deleted_at'] as int,
    );
    final expireAt = DateTime.fromMillisecondsSinceEpoch(
      row['expire_at'] as int,
    );
    return TrashItem(
      originalPath: row['original_path'] as String,
      content: row['content'] as String? ?? '',
      isDirectory: (row['is_directory'] as int?) == 1,
      deletedAt: deletedAt,
      expireAt: expireAt,
    );
  }

  /// 移除某文件的缓存（不影响仓库文件本身）。
  Future<void> removeFileMeta(String relativePath) async {
    final generation = await activeGeneration();
    if (generation == null) return;
    await _db.delete(
      'file_meta',
      where: 'generation_id = ? AND relative_path = ?',
      whereArgs: [generation, relativePath],
    );
  }

  /// 清空全部衍生缓存（RINF204-2：删除缓存不得改写仓库文件）。
  ///
  /// 仅清空缓存表，不触碰仓库 .md 文件。
  Future<void> clearAll() async {
    await _db.transaction((txn) async {
      await txn.update('cache_state', {
        'active_generation': null,
      }, where: 'singleton = 1');
      await txn.delete('search_terms');
      await txn.delete('search_documents');
      await txn.delete('daily_projection');
      await txn.delete('file_meta');
      await txn.delete('cache_generations');
    });
  }

  /// 列出所有已缓存文件路径（用于重建时遍历）。
  Future<List<String>> listCachedPaths() async {
    final generation = await activeGeneration();
    if (generation == null) return const [];
    final rows = await _db.query(
      'file_meta',
      columns: ['relative_path'],
      where: 'generation_id = ?',
      whereArgs: [generation],
    );
    return rows.map((r) => r['relative_path'] as String).toList();
  }

  Future<int?> activeGeneration() async {
    final rows = await _db.query(
      'cache_state',
      columns: ['active_generation'],
      where: 'singleton = 1',
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first['active_generation'] as int?;
  }

  Future<int> beginGeneration() async {
    return _db.insert('cache_generations', {
      'state': 'building',
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<void> putGenerationDocument({
    required int generation,
    required String relativePath,
    required String title,
    required String content,
    required int mtimeMillis,
    required String contentHash,
    Iterable<CacheProjection> projections = const [],
  }) async {
    await _db.transaction((txn) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await txn.insert('file_meta', {
        'generation_id': generation,
        'relative_path': relativePath,
        'mtime_millis': mtimeMillis,
        'content_hash': contentHash,
        'parse_version': currentParseVersion,
        'last_verified_at': now,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await txn.insert('search_documents', {
        'generation_id': generation,
        'relative_path': relativePath,
        'title': title,
        'content': content,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      for (final gram in _grams(content.toLowerCase())) {
        await txn.insert('search_terms', {
          'generation_id': generation,
          'term': gram,
          'relative_path': relativePath,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final projection in projections) {
        await txn.insert('daily_projection', {
          'generation_id': generation,
          'relative_path': relativePath,
          'item_id': projection.itemId,
          'kind': projection.kind,
          'payload_json': projection.payloadJson,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }

  Future<void> activateGeneration(
    int generation, {
    required int fileCount,
    required int errorCount,
  }) async {
    await _db.transaction((txn) async {
      await txn.update(
        'cache_generations',
        {
          'state': 'completed',
          'completed_at': DateTime.now().millisecondsSinceEpoch,
          'file_count': fileCount,
          'error_count': errorCount,
        },
        where: 'id = ?',
        whereArgs: [generation],
      );
      await txn.update('cache_state', {
        'active_generation': generation,
      }, where: 'singleton = 1');
    });
    try {
      await cleanupInactiveGenerations();
    } catch (_) {
      // 新活动代已原子提交；旧代清理失败只占空间，不得把成功误报为失败。
    }
  }

  Future<void> abandonGeneration(int generation) async {
    await _deleteGeneration(generation);
  }

  Future<void> cleanupInactiveGenerations() async {
    final active = await activeGeneration();
    final rows = await _db.query('cache_generations', columns: ['id']);
    for (final row in rows) {
      final id = row['id'] as int;
      if (id != active) await _deleteGeneration(id);
    }
  }

  Future<void> _deleteGeneration(int generation) async {
    await _db.transaction((txn) async {
      for (final table in const [
        'search_terms',
        'search_documents',
        'daily_projection',
        'file_meta',
      ]) {
        await txn.delete(
          table,
          where: 'generation_id = ?',
          whereArgs: [generation],
        );
      }
      await txn.delete(
        'cache_generations',
        where: 'id = ?',
        whereArgs: [generation],
      );
    });
  }

  Future<int> _activeOrCreateGeneration() async {
    final active = await activeGeneration();
    if (active != null) return active;
    final generation = await beginGeneration();
    await activateGeneration(generation, fileCount: 0, errorCount: 0);
    return generation;
  }

  Future<List<CachedSearchDocument>> searchDocuments(String query) async {
    final generation = await activeGeneration();
    if (generation == null) return const [];
    final normalized = query.toLowerCase();
    List<Map<String, Object?>> rows;
    final runes = normalized.runes.toList();
    if (runes.length >= 2) {
      final firstGram = String.fromCharCodes(runes.take(2));
      rows = await _db.rawQuery(
        '''SELECT d.relative_path, d.title, d.content
        FROM search_documents d INNER JOIN search_terms t
        ON d.generation_id = t.generation_id AND d.relative_path = t.relative_path
        WHERE d.generation_id = ? AND t.term = ?''',
        [generation, firstGram],
      );
    } else {
      rows = await _db.query(
        'search_documents',
        columns: ['relative_path', 'title', 'content'],
        where: 'generation_id = ?',
        whereArgs: [generation],
      );
    }
    final matches = <CachedSearchDocument>[];
    for (final row in rows) {
      final content = row['content'] as String;
      final title = row['title'] as String;
      final haystack = content.toLowerCase();
      if (!haystack.contains(normalized) &&
          !title.toLowerCase().contains(normalized)) {
        continue;
      }
      matches.add(
        CachedSearchDocument(
          relativePath: row['relative_path'] as String,
          title: title,
          content: content,
          titleMatched: title.toLowerCase().contains(normalized),
          occurrenceCount: _occurrences(haystack, normalized),
        ),
      );
    }
    matches.sort((a, b) {
      final titleOrder = (b.titleMatched ? 1 : 0).compareTo(
        a.titleMatched ? 1 : 0,
      );
      if (titleOrder != 0) return titleOrder;
      final countOrder = b.occurrenceCount.compareTo(a.occurrenceCount);
      return countOrder != 0
          ? countOrder
          : a.relativePath.compareTo(b.relativePath);
    });
    return matches;
  }

  Future<List<String>> listActiveProjectionIds() async {
    final generation = await activeGeneration();
    if (generation == null) return const [];
    final rows = await _db.query(
      'daily_projection',
      columns: ['item_id'],
      where: 'generation_id = ?',
      whereArgs: [generation],
      orderBy: 'item_id ASC',
    );
    return rows.map((row) => row['item_id'] as String).toList();
  }

  static Set<String> _grams(String text) {
    final chars = text.runes.toList();
    final result = <String>{};
    for (var i = 0; i + 1 < chars.length; i++) {
      result.add(String.fromCharCodes(chars.sublist(i, i + 2)));
    }
    return result;
  }

  static int _occurrences(String content, String query) {
    if (query.isEmpty) return 0;
    var count = 0;
    var offset = 0;
    while ((offset = content.indexOf(query, offset)) >= 0) {
      count++;
      offset += query.length;
    }
    return count;
  }

  Future<void> close() => _db.close();
}

/// 缓存校验结论。
class CacheVerdict {
  const CacheVerdict.upToDate() : upToDate = true;
  const CacheVerdict.reparseNeeded() : upToDate = false;

  final bool upToDate;

  bool get needsReparse => !upToDate;
}

class CacheProjection {
  const CacheProjection({
    required this.itemId,
    required this.kind,
    required this.payloadJson,
  });
  final String itemId;
  final String kind;
  final String payloadJson;
}

class CachedSearchDocument {
  const CachedSearchDocument({
    required this.relativePath,
    required this.title,
    required this.content,
    required this.titleMatched,
    required this.occurrenceCount,
  });
  final String relativePath;
  final String title;
  final String content;
  final bool titleMatched;
  final int occurrenceCount;
}

/// 回收站项（R-123：原路径/原内容/删除时间/保留截止/类型）。
class TrashItem {
  const TrashItem({
    required this.originalPath,
    required this.content,
    required this.isDirectory,
    required this.deletedAt,
    required this.expireAt,
  });

  final String originalPath;
  final String content;
  final bool isDirectory;
  final DateTime deletedAt;
  final DateTime expireAt;

  /// 剩余保留天数（向下取整，R-123 列表展示）。
  int get remainingDays {
    final ms = expireAt.difference(DateTime.now()).inMilliseconds;
    if (ms <= 0) return 0;
    return (ms / 86400000).floor();
  }
}
