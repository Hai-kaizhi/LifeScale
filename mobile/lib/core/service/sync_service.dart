import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/storage/app_paths.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// 同步引擎骨架（R-INF-210）：本地同步状态与活动仓库清单扫描。
///
/// 与桌面 Rust SyncQueueStore 对齐：
/// - 同步状态（enabled / vaultId / cursor）持久化到 SharedPreferences；
/// - 队列持久化到独立 sync.db（衍生缓存，可重建，不与文件真相混放）；
/// - 清单扫描复用 FNV-1a 指纹（与桌面逐字节一致），排除 .lifescale / 索引 / 锁 / 临时。
///
/// 本版本只入队持久化与扫描，不消费队列执行上传（由 SyncRepository 调后端）。
class SyncService {
  SyncService._();
  static final SyncService instance = SyncService._();

  static const _kEnabled = 'lifescale_sync_enabled';
  static const _kVaultId = 'lifescale_sync_vault_id';
  static const _kCursor = 'lifescale_sync_cursor';
  static const _kAccountKey = 'lifescale_sync_account_key';
  static const _kDbName = 'sync.db';

  Database? _db;
  String _activeAccountKey = '';

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }

  /// 将同步派生状态绑定到当前登录账号。
  ///
  /// 队列和 baseline 属于账号作用域，不能在 A 退出、B 登录后继续复用；否则 B
  /// 可能跳过自己的 manifest 并把 A 的 cursor/objectId 当成本账号基线。活动仓库
  /// 始终不动，旧账号的派生库也保留，重新登录该账号时可继续使用。
  Future<bool> prepareForAccount(String accountKey) async {
    final normalized = accountKey.trim();
    if (normalized.isEmpty) return false;
    final prefs = await SharedPreferences.getInstance();
    final previous = prefs.getString(_kAccountKey) ?? '';
    if (previous == normalized) {
      _activeAccountKey = normalized;
      return false;
    }
    await close();
    _activeAccountKey = normalized;
    await prefs.setString(_kAccountKey, normalized);
    final suffix = _accountSuffix(normalized);
    if (!prefs.containsKey('${_kEnabled}_$suffix')) {
      await prefs.setBool('${_kEnabled}_$suffix', false);
      await prefs.setString('${_kVaultId}_$suffix', '');
      await prefs.setString('${_kCursor}_$suffix', '');
    }
    return true;
  }

  /// 优先使用 JWT 中由服务端签发的 userId；测试/旧响应无法解析时使用稳定兜底键。
  Future<bool> prepareForAccessToken(
    String accessToken, {
    String fallbackAccountKey = '',
  }) {
    final tokenAccount = accountKeyFromAccessToken(accessToken);
    return prepareForAccount(tokenAccount ?? fallbackAccountKey);
  }

  static String? accountKeyFromAccessToken(String accessToken) {
    try {
      final parts = accessToken.split('.');
      if (parts.length != 3) return null;
      final payload = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      if (payload is! Map) return null;
      final userId = payload['userId']?.toString().trim() ?? '';
      return userId.isEmpty ? null : 'user:$userId';
    } catch (_) {
      return null;
    }
  }

  /// 读取当前同步状态。
  Future<SyncState> loadState() async {
    final prefs = await SharedPreferences.getInstance();
    _activeAccountKey = prefs.getString(_kAccountKey) ?? _activeAccountKey;
    final suffix = _activeAccountKey.isEmpty
        ? ''
        : '_${_accountSuffix(_activeAccountKey)}';
    return SyncState(
      enabled: prefs.getBool('$_kEnabled$suffix') ?? false,
      vaultId: prefs.getString('$_kVaultId$suffix') ?? '',
      cursor: prefs.getString('$_kCursor$suffix') ?? '',
    );
  }

  /// 保存同步状态。
  Future<void> saveState(SyncState state) async {
    final prefs = await SharedPreferences.getInstance();
    _activeAccountKey = prefs.getString(_kAccountKey) ?? _activeAccountKey;
    final suffix = _activeAccountKey.isEmpty
        ? ''
        : '_${_accountSuffix(_activeAccountKey)}';
    await prefs.setBool('$_kEnabled$suffix', state.enabled);
    await prefs.setString('$_kVaultId$suffix', state.vaultId);
    await prefs.setString('$_kCursor$suffix', state.cursor);
  }

  static String _accountSuffix(String accountKey) =>
      fnv1a64OfString(accountKey);

  /// 扫描活动仓库生成本地清单（首次分析用）。R-INF-210 / R-144。
  ///
  /// 排除规则（技术文档 §1.4 决策 2）与桌面一致。
  Future<List<LocalManifestEntry>> scanLocalManifest() async {
    final entries = <LocalManifestEntry>[];
    await _walk(AppPaths.vaultRoot, AppPaths.vaultRoot, entries);
    entries.sort((a, b) => a.path.compareTo(b.path));
    return entries;
  }

  /// 扫描活动仓库中的空目录（V9 完全同步）。
  /// 返回空目录相对路径（以 / 结尾），排除内部目录。
  Future<List<String>> scanEmptyDirs() async {
    final dirs = <String>[];
    await _walkEmptyDirs(AppPaths.vaultRoot, AppPaths.vaultRoot, dirs);
    dirs.sort();
    return dirs;
  }

  /// RESTORE 收口：删除云端清单中不存在的本地空目录。
  ///
  /// 本地多余文件会先由恢复流程移入 `.lifescale/trash`；这里再从最深层空目录
  /// 开始逐轮清理，因此既能移除旧版本/测试残留的目录树，也不会递归删除任何
  /// 尚有内容的目录。云端文件的父目录和显式空目录均由 [expectedPaths] 保留。
  Future<List<String>> pruneLocalOnlyEmptyDirs(
    Iterable<String> expectedPaths,
  ) async {
    final expected = <String>{};
    for (final raw in expectedPaths) {
      var normalized = raw.replaceAll(r'\', '/');
      while (normalized.endsWith('/')) {
        normalized = normalized.substring(0, normalized.length - 1);
      }
      if (normalized.isEmpty || AppPaths.isInternalRuntimePath(normalized)) {
        continue;
      }
      var current = normalized;
      while (current.isNotEmpty && current != '.') {
        expected.add(current);
        final parent = p.posix.dirname(current);
        if (parent == '.' || parent == current) break;
        current = parent;
      }
    }

    final removed = <String>[];
    while (true) {
      final leaves = await scanEmptyDirs();
      final stale =
          leaves.where((path) {
            final normalized = path.endsWith('/')
                ? path.substring(0, path.length - 1)
                : path;
            return normalized.isNotEmpty && !expected.contains(normalized);
          }).toList()..sort(
            (a, b) => b.split('/').length.compareTo(a.split('/').length),
          );
      if (stale.isEmpty) break;

      var deletedThisRound = 0;
      for (final path in stale) {
        await applyRemoteChange(kind: 'DIR_DELETE', path: path);
        final normalized = path.endsWith('/')
            ? path.substring(0, path.length - 1)
            : path;
        final dir = Directory(AppPaths.resolveVaultPath(normalized));
        if (!await dir.exists()) {
          removed.add('$normalized/');
          deletedThisRound++;
        }
      }
      if (deletedThisRound == 0) break;
    }
    return removed;
  }

  Future<void> _walkEmptyDirs(
    Directory root,
    Directory dir,
    List<String> out,
  ) async {
    if (!await dir.exists()) return;
    var hasChildren = false;
    final childDirs = <Directory>[];
    await for (final entity in dir.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final rel = p
          .relative(entity.path, from: root.path)
          .replaceAll(r'\', '/');
      // 排除 Flutter 运行时内部路径（flutter_assets / res_timestamp-* / .lifescale）
      if (rel.isEmpty || AppPaths.isInternalRuntimePath(rel)) continue;
      if (name == '.lifescale' || name == '.git' || name == '.obsidian') {
        continue;
      }
      if (name.startsWith('.')) continue;
      hasChildren = true;
      if (entity is Directory) {
        childDirs.add(entity);
      }
    }
    if (!hasChildren) {
      if (dir.path != root.path) {
        final rel = p.relative(dir.path, from: root.path).replaceAll(r'\', '/');
        if (rel.isNotEmpty) out.add('$rel/');
      }
      return;
    }
    for (final child in childDirs) {
      await _walkEmptyDirs(root, child, out);
    }
  }

  /// 变更入队持久化（稳定读取后调用）。RINF210-3/4。
  Future<void> enqueueChange(SyncQueueEntry entry) async {
    final db = await _openDb();
    final updated = await db.update(
      'sync_queue',
      {
        'mutation_id': entry.mutationId,
        'operation': entry.operation,
        'content_hash': entry.contentHash,
        'size': entry.size,
        'status': 'PENDING',
        'object_id': entry.objectId,
        'base_version': entry.baseVersion,
        'baseline_hash': entry.baselineHash,
        'retry_count': 0,
        'last_error': '',
        'next_retry_at': null,
      },
      where: "path = ? AND status = 'PENDING'",
      whereArgs: [entry.path],
    );
    if (updated > 0) return;
    await db.insert('sync_queue', {
      'mutation_id': entry.mutationId,
      'path': entry.path,
      'operation': entry.operation,
      'content_hash': entry.contentHash,
      'size': entry.size,
      'status': 'PENDING',
      'object_id': entry.objectId,
      'base_version': entry.baseVersion,
      'baseline_hash': entry.baselineHash,
      'retry_count': entry.retryCount,
      'last_error': entry.lastError,
      'next_retry_at': entry.nextRetryAt,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// 把应用内发生的空目录创建/删除立即写入同步队列。
  ///
  /// Android 没有可靠覆盖全部文件系统来源的 watcher；目录又没有内容 hash，
  /// 无法仅凭文件清单推导其删除，因此目录 CRUD 必须显式记录事件。
  Future<void> enqueueDirectoryChange(
    String path, {
    required bool deleted,
  }) async {
    final state = await loadState();
    if (!state.enabled) return;
    var normalized = path.replaceAll(r'\', '/');
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    if (normalized.isEmpty || AppPaths.isInternalRuntimePath(normalized)) {
      return;
    }
    final directoryPath = '$normalized/';
    final operation = deleted ? 'DIR_DELETE' : 'DIR_UPSERT';
    await enqueueChange(
      SyncQueueEntry(
        mutationId: 'local:$operation:$directoryPath',
        path: directoryPath,
        operation: operation,
        contentHash: '',
        size: 0,
        status: 'PENDING',
      ),
    );
  }

  /// 读取全部待处理变更。
  Future<List<SyncQueueEntry>> loadPending() async {
    final db = await _openDb();
    final rows = await db.query('sync_queue', orderBy: 'created_at ASC');
    return rows
        .map(
          (r) => SyncQueueEntry(
            mutationId: r['mutation_id'] as String,
            path: r['path'] as String,
            operation: r['operation'] as String,
            contentHash: r['content_hash'] as String,
            size: r['size'] as int,
            status: r['status'] as String,
            objectId: r['object_id'] as String? ?? '',
            baseVersion: r['base_version'] as int? ?? 0,
            baselineHash: r['baseline_hash'] as String? ?? '',
            retryCount: r['retry_count'] as int? ?? 0,
            lastError: r['last_error'] as String? ?? '',
            nextRetryAt: r['next_retry_at'] as String?,
          ),
        )
        .toList();
  }

  /// 清空队列（基线建立后重置）。
  Future<void> clearQueue() async {
    final db = await _openDb();
    await db.delete('sync_queue');
  }

  /// 解析仓库内相对路径为绝对路径（供 SyncEngine 读取本地文件上传）。
  Future<String> resolveFilePath(String relPath) async {
    final rel = relPath.replaceAll(r'\', '/');
    return p.join(AppPaths.vaultRoot.path, rel);
  }

  /// 标记某条队列为已确认（v0.4.1 R-145 增量上传成功后调用）。
  Future<void> markConfirmed(String mutationId) async {
    final db = await _openDb();
    await db.update(
      'sync_queue',
      {'status': 'CONFIRMED'},
      where: 'mutation_id = ?',
      whereArgs: [mutationId],
    );
  }

  Future<void> markConflict(String mutationId, String message) async {
    final db = await _openDb();
    await db.update(
      'sync_queue',
      {'status': 'CONFLICT', 'last_error': message, 'next_retry_at': null},
      where: 'mutation_id = ?',
      whereArgs: [mutationId],
    );
  }

  Future<void> confirmConflictsForPath(String path) async {
    final db = await _openDb();
    await db.update(
      'sync_queue',
      {'status': 'CONFIRMED', 'last_error': '', 'next_retry_at': null},
      where: "path = ? AND status = 'CONFLICT'",
      whereArgs: [path],
    );
  }

  Future<void> markRetry(
    String mutationId,
    String message,
    DateTime nextRetryAt,
  ) async {
    final db = await _openDb();
    await db.rawUpdate(
      'UPDATE sync_queue SET retry_count = retry_count + 1, last_error = ?, '
      'next_retry_at = ?, status = ? WHERE mutation_id = ?',
      [message, nextRetryAt.toIso8601String(), 'PENDING', mutationId],
    );
  }

  Future<SyncFileBaseline?> getBaseline(String path) async {
    final db = await _openDb();
    final rows = await db.query(
      'sync_file_baseline',
      where: 'normalized_path = ?',
      whereArgs: [path],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return SyncFileBaseline.fromRow(rows.first);
  }

  /// 返回当前账号作用域下的全部文件同步基线。
  ///
  /// 同步引擎用它把“基线存在、活动仓库文件已不存在”识别为本地删除，
  /// 避免依赖某一个页面或 watcher 恰好捕获删除事件。
  Future<List<SyncFileBaseline>> listBaselines() async {
    final db = await _openDb();
    final rows = await db.query(
      'sync_file_baseline',
      orderBy: 'normalized_path ASC',
    );
    return rows.map(SyncFileBaseline.fromRow).toList();
  }

  Future<void> upsertBaseline(SyncFileBaseline baseline) async {
    final db = await _openDb();
    await db.insert(
      'sync_file_baseline',
      baseline.toRow(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeBaseline(String path) async {
    final db = await _openDb();
    await db.delete(
      'sync_file_baseline',
      where: 'normalized_path = ?',
      whereArgs: [path],
    );
  }

  Future<void> moveBaseline(String previousPath, String path) async {
    final db = await _openDb();
    await db.update(
      'sync_file_baseline',
      {'normalized_path': path, 'updated_at': DateTime.now().toIso8601String()},
      where: 'normalized_path = ?',
      whereArgs: [previousPath],
    );
  }

  /// 应用远端变更到本地仓库（v0.4.1 R-147 关键命令）。
  ///
  /// - UPSERT：原子写入文件字节 + 校验 hash；
  /// - DELETE：把文件移入本地回收站（`vault/.lifescale/trash/`）；
  /// - DIR_UPSERT：创建空目录（V9 完全同步）；
  /// - DIR_DELETE：删除空目录（V9）。
  ///
  /// 注意：移动端 file_kernel_service 的写回执机制（防 watcher 二次入队）由
  /// file_change 监听的 fingerprint 比对承接（与桌面 register_internal_write 对应），
  /// 本方法只负责落盘。
  Future<void> applyRemoteChange({
    required String kind,
    required String path,
    List<int>? contentBytes,
    String? contentHash,
    String? previousPath,
  }) async {
    final rel = path.replaceAll(r'\', '/');
    if (kind == 'DIR_UPSERT') {
      final dir = Directory(p.join(AppPaths.vaultRoot.path, rel));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      return;
    }
    if (kind == 'DIR_DELETE') {
      final dir = Directory(p.join(AppPaths.vaultRoot.path, rel));
      if (await dir.exists()) {
        try {
          await dir.delete(); // 仅删除空目录；非空由文件删除逻辑覆盖
        } catch (_) {
          // 非空目录删除失败：忽略（子内容仍存在）
        }
      }
      return;
    }
    if (kind == 'DELETE') {
      final target = File(p.join(AppPaths.vaultRoot.path, rel));
      if (await target.exists()) {
        final trashDir = Directory(
          p.join(AppPaths.vaultRoot.path, '.lifescale', 'trash'),
        );
        await trashDir.create(recursive: true);
        final stamp = DateTime.now().millisecondsSinceEpoch;
        final baseName = p.basename(target.path);
        final trashPath = p.join(trashDir.path, '$baseName.$stamp.bak');
        try {
          await target.rename(trashPath);
        } catch (_) {
          await target.copy(trashPath);
          await target.delete();
        }
      }
      return;
    }
    if (kind == 'MOVE') {
      if (previousPath == null || previousPath.isEmpty) {
        throw Exception('MOVE 缺少旧路径');
      }
      final source = File(
        p.join(AppPaths.vaultRoot.path, previousPath.replaceAll(r'\', '/')),
      );
      final target = File(p.join(AppPaths.vaultRoot.path, rel));
      if (await target.exists()) throw Exception('MOVE 目标已被占用');
      await target.parent.create(recursive: true);
      await source.rename(target.path);
      return;
    }
    // UPSERT
    final bytes = Uint8List.fromList(contentBytes ?? const []);
    // 校验 hash（若提供）
    if (contentHash != null && contentHash.isNotEmpty) {
      final actual = fnv1a64Hex(bytes);
      if (actual != contentHash) {
        throw Exception('hash mismatch: expected=$contentHash actual=$actual');
      }
    }
    final target = File(p.join(AppPaths.vaultRoot.path, rel));
    final parent = target.parent;
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
    // 原子写：tmp + rename
    final tmp = File(
      p.join(
        parent.path,
        '.lifescale-sync-${DateTime.now().microsecondsSinceEpoch}.tmp',
      ),
    );
    await tmp.writeAsBytes(bytes, flush: true);
    try {
      await tmp.rename(target.path);
    } catch (_) {
      await tmp.copy(target.path);
      await tmp.delete();
    }
  }

  Future<Database> _openDb() async {
    if (_db != null) return _db!;
    if (_activeAccountKey.isEmpty) {
      final prefs = await SharedPreferences.getInstance();
      _activeAccountKey = prefs.getString(_kAccountKey) ?? '';
    }
    final dbName = _activeAccountKey.isEmpty
        ? _kDbName
        : 'sync-${_accountSuffix(_activeAccountKey)}.db';
    final path = p.join(AppPaths.cacheDir.path, dbName);
    _db = await openDatabase(
      path,
      version: 2,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE IF NOT EXISTS sync_queue (
            mutation_id  TEXT PRIMARY KEY,
            path         TEXT NOT NULL,
            operation    TEXT NOT NULL,
            content_hash TEXT NOT NULL,
            size         INTEGER NOT NULL DEFAULT 0,
            status       TEXT NOT NULL DEFAULT 'PENDING',
            object_id    TEXT NOT NULL DEFAULT '',
            base_version INTEGER NOT NULL DEFAULT 0,
            baseline_hash TEXT NOT NULL DEFAULT '',
            retry_count  INTEGER NOT NULL DEFAULT 0,
            last_error   TEXT NOT NULL DEFAULT '',
            next_retry_at TEXT,
            created_at   TEXT NOT NULL DEFAULT (datetime('now'))
          )
        ''');
        await _createBaselineTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            "ALTER TABLE sync_queue ADD COLUMN object_id TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE sync_queue ADD COLUMN base_version INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            "ALTER TABLE sync_queue ADD COLUMN baseline_hash TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE sync_queue ADD COLUMN retry_count INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(
            "ALTER TABLE sync_queue ADD COLUMN last_error TEXT NOT NULL DEFAULT ''",
          );
          await db.execute(
            'ALTER TABLE sync_queue ADD COLUMN next_retry_at TEXT',
          );
          await _createBaselineTable(db);
        }
      },
    );
    return _db!;
  }

  static Future<void> _createBaselineTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_file_baseline (
        normalized_path TEXT PRIMARY KEY,
        object_id TEXT NOT NULL UNIQUE,
        server_version INTEGER NOT NULL,
        baseline_hash TEXT NOT NULL,
        last_source_device_id TEXT NOT NULL DEFAULT '',
        updated_at TEXT NOT NULL DEFAULT (datetime('now'))
      )
    ''');
  }

  Future<void> _walk(
    Directory root,
    Directory dir,
    List<LocalManifestEntry> out,
  ) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final rel = p
          .relative(entity.path, from: root.path)
          .replaceAll(r'\', '/');
      // 复用 UI 文件树同一排除规则：flutter_assets / res_timestamp-* / .lifescale
      // 等 Flutter 运行时内部文件不是用户文档（AppPaths.isInternalRuntimePath，R110）
      if (rel.isEmpty || AppPaths.isInternalRuntimePath(rel)) continue;
      if (entity is Directory) {
        if (name == '.lifescale' || name == '.git' || name == '.obsidian') {
          continue;
        }
        if (name.startsWith('.')) continue;
        await _walk(root, entity, out);
        continue;
      }
      if (entity is! File) continue;
      if (name.endsWith('.tmp') ||
          name.endsWith('.lock') ||
          name.endsWith('.swp') ||
          name.startsWith('~\$') ||
          name.endsWith('.lck')) {
        continue;
      }
      final bytes = await File(entity.path).readAsBytes();
      out.add(
        LocalManifestEntry(
          path: rel,
          contentHash: fnv1a64Hex(bytes),
          size: bytes.length,
          mediaType: _guessMediaType(name),
          deleted: false,
        ),
      );
    }
  }

  String _guessMediaType(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.md') || lower.endsWith('.markdown')) {
      return 'text/markdown';
    }
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.json')) return 'application/json';
    return 'application/octet-stream';
  }
}

/// 同步状态（本地：未启用/已启用 + 基线游标）。
class SyncState {
  final bool enabled;
  final String vaultId;
  final String cursor;
  const SyncState({
    required this.enabled,
    required this.vaultId,
    required this.cursor,
  });

  SyncState copyWith({bool? enabled, String? vaultId, String? cursor}) =>
      SyncState(
        enabled: enabled ?? this.enabled,
        vaultId: vaultId ?? this.vaultId,
        cursor: cursor ?? this.cursor,
      );
}

/// 本地清单条目（活动仓库扫描产出，跨端契约 camelCase）。
class LocalManifestEntry {
  final String path;
  final String contentHash;
  final int size;
  final String mediaType;
  final bool deleted;
  const LocalManifestEntry({
    required this.path,
    required this.contentHash,
    required this.size,
    required this.mediaType,
    required this.deleted,
  });

  Map<String, dynamic> toJson() => {
    'path': path,
    'contentHash': contentHash,
    'size': size,
    'mediaType': mediaType,
    'deleted': deleted,
  };
}

/// 同步队列条目（本地持久化）。
class SyncQueueEntry {
  final String mutationId;
  final String path;
  final String operation;
  final String contentHash;
  final int size;
  final String status;
  final String objectId;
  final int baseVersion;
  final String baselineHash;
  final int retryCount;
  final String lastError;
  final String? nextRetryAt;
  const SyncQueueEntry({
    required this.mutationId,
    required this.path,
    required this.operation,
    required this.contentHash,
    required this.size,
    required this.status,
    this.objectId = '',
    this.baseVersion = 0,
    this.baselineHash = '',
    this.retryCount = 0,
    this.lastError = '',
    this.nextRetryAt,
  });
}

class SyncFileBaseline {
  const SyncFileBaseline({
    required this.normalizedPath,
    required this.objectId,
    required this.serverVersion,
    required this.baselineHash,
    this.lastSourceDeviceId = '',
  });
  final String normalizedPath;
  final String objectId;
  final int serverVersion;
  final String baselineHash;
  final String lastSourceDeviceId;
  factory SyncFileBaseline.fromRow(Map<String, Object?> row) =>
      SyncFileBaseline(
        normalizedPath: row['normalized_path'] as String,
        objectId: row['object_id'] as String,
        serverVersion: row['server_version'] as int,
        baselineHash: row['baseline_hash'] as String,
        lastSourceDeviceId: row['last_source_device_id'] as String? ?? '',
      );
  Map<String, Object?> toRow() => {
    'normalized_path': normalizedPath,
    'object_id': objectId,
    'server_version': serverVersion,
    'baseline_hash': baselineHash,
    'last_source_device_id': lastSourceDeviceId,
    'updated_at': DateTime.now().toIso8601String(),
  };
}
