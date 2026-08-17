//! 同步引擎骨架（R-INF-210）：本地持久化队列与本地清单扫描。
//!
//! 本模块只负责"客户端侧的变更入队持久化"与"活动仓库清单扫描"，
//! 不消费队列执行上传（由前端 HttpSyncPort 在首次分析路径中调用后端）。
//! 这样避免在 Rust 内引入 HTTP 客户端与异步运行时，保持桌面内核轻量。
//!
//! 跨端一致性：内容指纹 FNV-1a 64-bit（offset 0xcbf29ce484222325，prime 0x100000001b3），
//! 与 src-tauri/file_fingerprint.rs 及移动端 Fnv1a64Sink 逐字节一致。

use crate::CoreError;
use rusqlite::{params, Connection, OptionalExtension};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
};

/// 本地清单条目（活动仓库扫描产出）。
///
/// 跨端契约：contentHash 为 FNV-1a 64-bit hex；path 为正斜杠相对路径。
#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct LocalManifestEntry {
    pub path: String,
    pub content_hash: String,
    pub size: u64,
    pub media_type: String,
    pub deleted: bool,
}

/// 同步队列条目（变更入队持久化）。
#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SyncQueueEntry {
    pub mutation_id: String,
    pub path: String,
    pub operation: String,
    pub content_hash: String,
    pub size: u64,
    pub status: String,
    #[serde(default)]
    pub object_id: String,
    #[serde(default)]
    pub base_version: u64,
    #[serde(default)]
    pub baseline_hash: String,
    #[serde(default)]
    pub retry_count: u32,
    #[serde(default)]
    pub last_error: String,
    #[serde(default)]
    pub next_retry_at: Option<String>,
}

/// 按路径维护的服务端对象身份与同步基线。
#[derive(Clone, Debug, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SyncFileBaseline {
    pub normalized_path: String,
    pub object_id: String,
    pub server_version: u64,
    pub baseline_hash: String,
    pub last_source_device_id: String,
}

/// 同步状态（未启用 / 已启用）。
#[derive(Clone, Debug, Default, Deserialize, Serialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct SyncState {
    pub enabled: bool,
    pub vault_id: String,
    pub cursor: String,
}

/// 同步队列存储（独立 sync.db，与 workstate.db 分离）。
///
/// 位于 `<vault>/.lifescale/sync.db`。应用重启后队列与状态可恢复，不丢变更（RINF210-2）。
pub struct SyncQueueStore {
    db_path: PathBuf,
    root: PathBuf,
}

impl SyncQueueStore {
    /// 打开（或创建）仓库的同步存储。
    pub fn open(root: impl AsRef<Path>) -> Result<Self, CoreError> {
        Self::open_with_name(root, "sync.db")
    }

    /// 按登录账号隔离同步派生库。活动仓库仍是同一份文件真相；这里只隔离
    /// cursor、objectId/baseline 与待上传队列，防止账号切换后跨账号复用。
    pub fn open_scoped(root: impl AsRef<Path>, account_key: &str) -> Result<Self, CoreError> {
        let hash = fnv1a_64_hex(account_key.as_bytes());
        Self::open_with_name(root, &format!("sync-{hash}.db"))
    }

    fn open_with_name(root: impl AsRef<Path>, db_name: &str) -> Result<Self, CoreError> {
        let root = root.as_ref().to_path_buf();
        let state_dir = root.join(".lifescale");
        fs::create_dir_all(&state_dir).map_err(storage)?;
        let db_path = state_dir.join(db_name);
        let store = Self { db_path, root };
        store.migrate()?;
        Ok(store)
    }

    fn connection(&self) -> Result<Connection, CoreError> {
        Connection::open(&self.db_path).map_err(storage)
    }

    /// sync.db 的 schema 版本。结构变更时递增；旧 db 版本不匹配时整体重建
    /// （sync.db 是衍生缓存，可重建，符合"衍生数据可从活动仓库重建"的不变量）。
    /// 这避免了 CREATE TABLE IF NOT EXISTS 不更新既有表结构、导致旧 db 卡住的问题。
    const SCHEMA_VERSION: i64 = 2;

    fn migrate(&self) -> Result<(), CoreError> {
        let conn = self.connection()?;
        // 读取 user_version；旧 db（无版本或结构不匹配）整体重建。
        let current_version: i64 = conn
            .query_row("PRAGMA user_version", [], |r| r.get(0))
            .unwrap_or(0);
        if current_version == 1 {
            // v1 → v2 原位升级，保留尚未确认的上传队列与同步游标。
            conn.execute_batch(
                "ALTER TABLE sync_queue ADD COLUMN object_id TEXT NOT NULL DEFAULT '';
                 ALTER TABLE sync_queue ADD COLUMN base_version INTEGER NOT NULL DEFAULT 0;
                 ALTER TABLE sync_queue ADD COLUMN baseline_hash TEXT NOT NULL DEFAULT '';
                 ALTER TABLE sync_queue ADD COLUMN retry_count INTEGER NOT NULL DEFAULT 0;
                 ALTER TABLE sync_queue ADD COLUMN last_error TEXT NOT NULL DEFAULT '';
                 ALTER TABLE sync_queue ADD COLUMN next_retry_at TEXT NULL;
                 CREATE TABLE IF NOT EXISTS sync_file_baseline (
                     normalized_path      TEXT PRIMARY KEY,
                     object_id            TEXT NOT NULL,
                     server_version       INTEGER NOT NULL,
                     baseline_hash        TEXT NOT NULL,
                     last_source_device_id TEXT NOT NULL DEFAULT '',
                     updated_at           TEXT NOT NULL DEFAULT (datetime('now'))
                 );
                 CREATE UNIQUE INDEX IF NOT EXISTS uk_sync_baseline_object
                     ON sync_file_baseline(object_id);
                 PRAGMA user_version = 2;",
            )
            .map_err(storage)?;
        } else if current_version != Self::SCHEMA_VERSION {
            // 既有表全部丢弃后按新结构重建。sync_queue / sync_state 仅存衍生数据
            // （待上传变更/同步状态），重建不影响活动仓库文件这一唯一真相。
            conn.execute_batch(
                "DROP TABLE IF EXISTS sync_queue;
                 DROP TABLE IF EXISTS sync_state;
                 DROP TABLE IF EXISTS sync_file_baseline;
                 CREATE TABLE sync_queue (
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
                     next_retry_at TEXT NULL,
                     created_at   TEXT NOT NULL DEFAULT (datetime('now'))
                 );
                 CREATE TABLE sync_state (
                     id       INTEGER PRIMARY KEY CHECK (id = 1),
                     enabled  INTEGER NOT NULL DEFAULT 0,
                     vault_id TEXT NOT NULL DEFAULT '',
                     cursor   TEXT NOT NULL DEFAULT ''
                 );
                 INSERT OR IGNORE INTO sync_state (id, enabled, vault_id, cursor) VALUES (1, 0, '', '');
                 CREATE TABLE sync_file_baseline (
                     normalized_path      TEXT PRIMARY KEY,
                     object_id            TEXT NOT NULL,
                     server_version       INTEGER NOT NULL,
                     baseline_hash        TEXT NOT NULL,
                     last_source_device_id TEXT NOT NULL DEFAULT '',
                     updated_at           TEXT NOT NULL DEFAULT (datetime('now'))
                 );
                 CREATE UNIQUE INDEX uk_sync_baseline_object ON sync_file_baseline(object_id);
                 PRAGMA user_version = 2;
                 ",
            )
            .map_err(storage)?;
        }
        Ok(())
    }

    /// 读取当前同步状态。
    pub fn load_state(&self) -> Result<SyncState, CoreError> {
        let conn = self.connection()?;
        let row = conn
            .query_row(
                "SELECT enabled, vault_id, cursor FROM sync_state WHERE id = 1",
                [],
                |r| {
                    Ok(SyncState {
                        enabled: r.get::<_, i64>(0)? != 0,
                        vault_id: r.get::<_, String>(1)?,
                        cursor: r.get::<_, String>(2)?,
                    })
                },
            )
            .optional()
            .map_err(storage)?;
        Ok(row.unwrap_or_default())
    }

    /// 更新同步状态（启用/禁用、仓库标识、游标）。
    pub fn save_state(&self, state: &SyncState) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "UPDATE sync_state SET enabled = ?, vault_id = ?, cursor = ? WHERE id = 1",
            params![
                if state.enabled { 1 } else { 0 },
                state.vault_id,
                state.cursor
            ],
        )
        .map_err(storage)?;
        Ok(())
    }

    /// 变更入队（稳定读取后调用，持久化 mutationId/路径/指纹）。RINF210-3/4。
    ///
    /// 同路径合并为待上传最新版（R145-2）：同 path 已有 PENDING 项时更新为新 mutationId/hash，
    /// 队列不无限增长；已 CONFIRMED 的项保持（在途旧版本保留确认边界），
    /// 新变更以新 mutationId 插入（避免覆盖已确认的版本）。
    pub fn enqueue(&self, entry: &SyncQueueEntry) -> Result<(), CoreError> {
        let conn = self.connection()?;
        // 1. 同 path 已有 PENDING 项 → 合并为最新版
        let updated = conn.execute(
            "UPDATE sync_queue SET mutation_id = ?, content_hash = ?, size = ?, operation = ?, status = 'PENDING',
                 object_id = ?, base_version = ?, baseline_hash = ?, retry_count = 0, last_error = '', next_retry_at = NULL
             WHERE path = ? AND status = 'PENDING'",
            params![
                entry.mutation_id,
                entry.content_hash,
                entry.size as i64,
                entry.operation,
                entry.object_id,
                entry.base_version as i64,
                entry.baseline_hash,
                entry.path,
            ],
        )
        .map_err(storage)?;
        if updated > 0 {
            return Ok(());
        }
        // 2. 无 PENDING 同 path 项 → 插入新项（同 mutationId 已存在则跳过，幂等）
        conn.execute(
            "INSERT OR IGNORE INTO sync_queue
             (mutation_id, path, operation, content_hash, size, status, object_id, base_version,
              baseline_hash, retry_count, last_error, next_retry_at)
             VALUES (?, ?, ?, ?, ?, 'PENDING', ?, ?, ?, ?, ?, ?)",
            params![
                entry.mutation_id,
                entry.path,
                entry.operation,
                entry.content_hash,
                entry.size as i64,
                entry.object_id,
                entry.base_version as i64,
                entry.baseline_hash,
                entry.retry_count as i64,
                entry.last_error,
                entry.next_retry_at,
            ],
        )
        .map_err(storage)?;
        Ok(())
    }

    /// 读取全部待处理变更（首次分析时上传本地文件用）。
    pub fn load_pending(&self) -> Result<Vec<SyncQueueEntry>, CoreError> {
        let conn = self.connection()?;
        let mut stmt = conn
            .prepare(
                "SELECT mutation_id, path, operation, content_hash, size, status,
                        object_id, base_version, baseline_hash, retry_count, last_error, next_retry_at
                 FROM sync_queue ORDER BY created_at ASC",
            )
            .map_err(storage)?;
        let rows = stmt
            .query_map([], |r| {
                Ok(SyncQueueEntry {
                    mutation_id: r.get(0)?,
                    path: r.get(1)?,
                    operation: r.get(2)?,
                    content_hash: r.get(3)?,
                    size: r.get::<_, i64>(4)? as u64,
                    status: r.get(5)?,
                    object_id: r.get(6)?,
                    base_version: r.get::<_, i64>(7)? as u64,
                    baseline_hash: r.get(8)?,
                    retry_count: r.get::<_, i64>(9)? as u32,
                    last_error: r.get(10)?,
                    next_retry_at: r.get(11)?,
                })
            })
            .map_err(storage)?;
        let mut out = Vec::new();
        for row in rows {
            out.push(row.map_err(storage)?);
        }
        Ok(out)
    }

    /// 标记某条变更为已确认（基线建立后调用）。
    pub fn mark_confirmed(&self, mutation_id: &str) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "UPDATE sync_queue SET status = 'CONFIRMED' WHERE mutation_id = ?",
            params![mutation_id],
        )
        .map_err(storage)?;
        Ok(())
    }

    /// 标记冲突；该文件停止自动上传，其他条目仍可继续。
    pub fn mark_conflict(&self, mutation_id: &str, message: &str) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "UPDATE sync_queue SET status = 'CONFLICT', last_error = ?, next_retry_at = NULL WHERE mutation_id = ?",
            params![message, mutation_id],
        )
        .map_err(storage)?;
        Ok(())
    }

    /// 记录可重试失败与下一次唤醒时间。
    pub fn mark_retry(
        &self,
        mutation_id: &str,
        message: &str,
        next_retry_at: &str,
    ) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "UPDATE sync_queue SET status = 'PENDING', retry_count = retry_count + 1,
             last_error = ?, next_retry_at = ? WHERE mutation_id = ?",
            params![message, next_retry_at, mutation_id],
        )
        .map_err(storage)?;
        Ok(())
    }

    pub fn get_baseline(&self, path: &str) -> Result<Option<SyncFileBaseline>, CoreError> {
        let conn = self.connection()?;
        conn.query_row(
            "SELECT normalized_path, object_id, server_version, baseline_hash, last_source_device_id
             FROM sync_file_baseline WHERE normalized_path = ?",
            params![path],
            |r| Ok(SyncFileBaseline {
                normalized_path: r.get(0)?,
                object_id: r.get(1)?,
                server_version: r.get::<_, i64>(2)? as u64,
                baseline_hash: r.get(3)?,
                last_source_device_id: r.get(4)?,
            }),
        ).optional().map_err(storage)
    }

    pub fn list_baselines(&self) -> Result<Vec<SyncFileBaseline>, CoreError> {
        let conn = self.connection()?;
        let mut statement = conn
            .prepare(
                "SELECT normalized_path, object_id, server_version, baseline_hash, last_source_device_id
                 FROM sync_file_baseline ORDER BY normalized_path ASC",
            )
            .map_err(storage)?;
        let rows = statement
            .query_map([], |r| {
                Ok(SyncFileBaseline {
                    normalized_path: r.get(0)?,
                    object_id: r.get(1)?,
                    server_version: r.get::<_, i64>(2)? as u64,
                    baseline_hash: r.get(3)?,
                    last_source_device_id: r.get(4)?,
                })
            })
            .map_err(storage)?;
        rows.collect::<Result<Vec<_>, _>>().map_err(storage)
    }

    pub fn upsert_baseline(&self, baseline: &SyncFileBaseline) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "INSERT INTO sync_file_baseline
             (normalized_path, object_id, server_version, baseline_hash, last_source_device_id)
             VALUES (?, ?, ?, ?, ?)
             ON CONFLICT(normalized_path) DO UPDATE SET
               object_id=excluded.object_id, server_version=excluded.server_version,
               baseline_hash=excluded.baseline_hash, last_source_device_id=excluded.last_source_device_id,
               updated_at=datetime('now')",
            params![baseline.normalized_path, baseline.object_id, baseline.server_version as i64,
                    baseline.baseline_hash, baseline.last_source_device_id],
        ).map_err(storage)?;
        Ok(())
    }

    pub fn move_baseline(&self, previous_path: &str, path: &str) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "UPDATE sync_file_baseline SET normalized_path = ?, updated_at=datetime('now') WHERE normalized_path = ?",
            params![path, previous_path],
        ).map_err(storage)?;
        Ok(())
    }

    pub fn remove_baseline(&self, path: &str) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute(
            "DELETE FROM sync_file_baseline WHERE normalized_path = ?",
            params![path],
        )
        .map_err(storage)?;
        Ok(())
    }

    /// 清空队列（基线建立后重置，避免无限增长）。RINF210-4。
    pub fn clear(&self) -> Result<(), CoreError> {
        let conn = self.connection()?;
        conn.execute("DELETE FROM sync_queue", [])
            .map_err(storage)?;
        Ok(())
    }

    /// 扫描活动仓库生成本地清单（首次分析用）。R-INF-210 / R-144。
    ///
    /// 排除规则（技术文档 §1.4 决策 2）：
    /// - `.lifescale/`（衍生缓存/状态/同步队列）
    /// - 搜索索引、锁文件、临时文件
    /// - 设备专属配置
    pub fn scan_local_manifest(&self) -> Result<Vec<LocalManifestEntry>, CoreError> {
        let mut entries = Vec::new();
        walk_vault(&self.root, &self.root, &mut entries)?;
        // 稳定排序，便于跨端比对
        entries.sort_by(|a, b| a.path.cmp(&b.path));
        Ok(entries)
    }

    /// 扫描活动仓库中的空目录（V9 完全同步）。
    ///
    /// 返回空目录相对路径（以 "/" 结尾），排除 .lifescale/.obsidian 等内部目录。
    /// "空目录" = 无任何子文件/子目录的目录；含子内容的目录由文件路径隐含，不在此列。
    pub fn scan_empty_dirs(&self) -> Result<Vec<String>, CoreError> {
        let mut dirs = Vec::new();
        walk_empty_dirs(&self.root, &self.root, &mut dirs)?;
        dirs.sort();
        Ok(dirs)
    }
}

/// 递归遍历仓库，收集空目录相对路径（V9 完全同步）。
///
/// "空目录" = 无任何子文件/子目录的目录。排除 .lifescale/.obsidian/隐藏目录。
/// 输出路径以 "/" 结尾。
fn walk_empty_dirs(root: &Path, dir: &Path, out: &mut Vec<String>) -> Result<(), CoreError> {
    let entries = match fs::read_dir(dir) {
        Ok(e) => e,
        Err(e) => {
            eprintln!(
                "[sync] 跳过无法枚举的目录: dir={}, err={}",
                dir.display(),
                e
            );
            return Ok(());
        }
    };
    let mut has_children = false;
    let mut has_file_child = false;
    let mut child_dirs = Vec::new();
    for entry in entries {
        let entry = match entry {
            Ok(e) => e,
            Err(_) => continue,
        };
        let path = entry.path();
        let name = entry.file_name();
        let name = name.to_string_lossy();
        // 排除内部目录
        if name == ".lifescale" || name == ".git" || name == ".obsidian" {
            continue;
        }
        if name.starts_with('.') {
            continue;
        }
        has_children = true;
        if path.is_dir() {
            child_dirs.push(path);
        } else {
            has_file_child = true;
        }
    }
    if !has_children {
        // 当前目录本身是空目录（相对 root 有路径且非 root 本身）
        if dir != root {
            let rel = match dir.strip_prefix(root) {
                Ok(r) => r.to_string_lossy().replace('\\', "/"),
                Err(_) => return Ok(()),
            };
            if !rel.is_empty() {
                out.push(format!("{}/", rel));
            }
        }
        return Ok(());
    }
    // 含子文件或子目录：递归子目录找空目录
    for child in child_dirs {
        let _ = walk_empty_dirs(root, &child, out);
    }
    // 仅含子目录（无文件）的目录不算空，但需标记 has_file_child 已用
    let _ = has_file_child;
    Ok(())
}

/// 递归遍历仓库，收集文件指纹。
fn walk_vault(root: &Path, dir: &Path, out: &mut Vec<LocalManifestEntry>) -> Result<(), CoreError> {
    // 目录读取失败（无权限/已删除）时记录并返回，由上层决定是否中止。
    // 子目录遍历与文件读取在循环内各自容错跳过。
    let entries = fs::read_dir(dir).map_err(storage)?;
    for entry in entries {
        let entry = match entry {
            Ok(e) => e,
            Err(e) => {
                eprintln!(
                    "[sync] 跳过无法枚举的目录项: dir={}, err={}",
                    dir.display(),
                    e
                );
                continue;
            }
        };
        let path = entry.path();
        let file_name = entry.file_name();
        let name = file_name.to_string_lossy();
        // 排除同步/缓存/索引/锁/临时与隐藏目录
        if path.is_dir() {
            if name == ".lifescale" || name == ".git" || name == ".obsidian" {
                continue;
            }
            if name.starts_with('.') && name != "." && name != ".." {
                continue;
            }
            // 子目录遍历失败不阻断整体（记录后继续下一个兄弟项）
            if let Err(e) = walk_vault(root, &path, out) {
                eprintln!(
                    "[sync] 跳过无法访问的子目录: dir={}, err={}",
                    path.display(),
                    e
                );
            }
            continue;
        }
        if !path.is_file() {
            continue;
        }
        // 排除临时/锁文件
        if name.ends_with(".tmp")
            || name.ends_with(".lock")
            || name.ends_with(".swp")
            || name.starts_with("~$")
            || name.ends_with(".lck")
        {
            continue;
        }
        let rel = match path.strip_prefix(root) {
            Ok(r) => r.to_string_lossy().replace('\\', "/"),
            Err(_) => continue,
        };
        if rel.is_empty() {
            continue;
        }
        // 单个文件读取失败（被占用/权限/竞态删除）不应阻断整个清单扫描：
        // 记录到 stderr 便于诊断，跳过该文件继续。这对首次分析的完整性影响
        // 极小（受影响文件会在下次同步周期重新纳入），但避免了"一个文件读不了
        // 就整个同步入口打不开"的脆弱性。
        let content = match fs::read(&path) {
            Ok(c) => c,
            Err(e) => {
                eprintln!(
                    "[sync] 跳过无法读取的文件: path={}, err={}",
                    path.display(),
                    e
                );
                continue;
            }
        };
        let size = content.len() as u64;
        let hash = fnv1a_64_hex(&content);
        out.push(LocalManifestEntry {
            path: rel,
            content_hash: hash,
            size,
            media_type: guess_media_type(&name),
            deleted: false,
        });
    }
    Ok(())
}

/// FNV-1a 64-bit 哈希（与 src-tauri/file_fingerprint.rs 及移动端逐字节一致）。
pub fn fnv1a_64_hex(bytes: &[u8]) -> String {
    let mut hash = 0xcbf29ce484222325_u64;
    for byte in bytes {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}

/// 由文件名粗判媒体类型（用于冲突分类，非权威）。
fn guess_media_type(name: &str) -> String {
    let lower = name.to_ascii_lowercase();
    if lower.ends_with(".md") || lower.ends_with(".markdown") {
        "text/markdown".to_string()
    } else if lower.ends_with(".txt") {
        "text/plain".to_string()
    } else if lower.ends_with(".png") {
        "image/png".to_string()
    } else if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "image/jpeg".to_string()
    } else if lower.ends_with(".json") {
        "application/json".to_string()
    } else {
        "application/octet-stream".to_string()
    }
}

fn storage<E: std::fmt::Display>(e: E) -> CoreError {
    CoreError::Storage(e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use tempfile::TempDir;

    fn make_vault() -> TempDir {
        let dir = TempDir::new().expect("tempdir");
        // 模拟活动仓库结构
        let root = dir.path();
        fs::create_dir_all(root.join("我的记录/每日卡片")).unwrap();
        fs::create_dir_all(root.join(".lifescale")).unwrap();
        fs::write(root.join("我的记录/每日卡片/2026-08-09.md"), "# 内容").unwrap();
        fs::write(root.join("notes.md"), "笔记正文").unwrap();
        // 应被排除的文件
        fs::write(root.join(".lifescale/workstate.db"), b"cache").unwrap();
        fs::write(root.join("draft.tmp"), b"temp").unwrap();
        fs::write(root.join("notes.lock"), b"lock").unwrap();
        dir
    }

    #[test]
    fn state_default_is_disabled() {
        let s = SyncState::default();
        assert!(!s.enabled);
        assert!(s.vault_id.is_empty());
    }

    #[test]
    fn save_and_load_state_roundtrips() {
        let dir = make_vault();
        let store = SyncQueueStore::open(dir.path()).unwrap();
        let state = SyncState {
            enabled: true,
            vault_id: "vlt_test".to_string(),
            cursor: "base-1".to_string(),
        };
        store.save_state(&state).unwrap();
        let loaded = store.load_state().unwrap();
        assert!(loaded.enabled);
        assert_eq!(loaded.vault_id, "vlt_test");
        assert_eq!(loaded.cursor, "base-1");
    }

    #[test]
    fn account_scoped_stores_keep_state_and_queue_isolated() {
        let dir = make_vault();
        let account_a = SyncQueueStore::open_scoped(dir.path(), "user-code:A").unwrap();
        account_a
            .save_state(&SyncState {
                enabled: true,
                vault_id: "vault-a".to_string(),
                cursor: "17".to_string(),
            })
            .unwrap();
        account_a
            .enqueue(&SyncQueueEntry {
                mutation_id: "mutation-a".to_string(),
                path: "notes/a.md".to_string(),
                operation: "UPLOAD".to_string(),
                content_hash: "aaaaaaaaaaaaaaaa".to_string(),
                size: 1,
                status: "PENDING".to_string(),
                ..Default::default()
            })
            .unwrap();

        let account_b = SyncQueueStore::open_scoped(dir.path(), "user-code:B").unwrap();
        assert_eq!(account_b.load_state().unwrap(), SyncState::default());
        assert!(account_b.load_pending().unwrap().is_empty());

        let reopened_a = SyncQueueStore::open_scoped(dir.path(), "user-code:A").unwrap();
        assert_eq!(reopened_a.load_state().unwrap().cursor, "17");
        let queue = reopened_a.load_pending().unwrap();
        assert_eq!(queue.len(), 1);
        assert_eq!(queue[0].mutation_id, "mutation-a");
    }

    #[test]
    fn enqueue_is_idempotent_and_load_pending_returns_entries() {
        let dir = make_vault();
        let store = SyncQueueStore::open(dir.path()).unwrap();
        let entry = SyncQueueEntry {
            mutation_id: "mut_1".to_string(),
            path: "notes.md".to_string(),
            operation: "UPLOAD".to_string(),
            content_hash: "abc".to_string(),
            size: 12,
            status: "PENDING".to_string(),
            ..Default::default()
        };
        store.enqueue(&entry).unwrap();
        // 同 mutationId 重复入队应幂等
        store.enqueue(&entry).unwrap();

        let pending = store.load_pending().unwrap();
        assert_eq!(pending.len(), 1);
        assert_eq!(pending[0].mutation_id, "mut_1");
    }

    #[test]
    fn mark_confirmed_updates_status() {
        let dir = make_vault();
        let store = SyncQueueStore::open(dir.path()).unwrap();
        let entry = SyncQueueEntry {
            mutation_id: "mut_2".to_string(),
            path: "a.md".to_string(),
            operation: "UPLOAD".to_string(),
            content_hash: "h".to_string(),
            size: 1,
            status: "PENDING".to_string(),
            ..Default::default()
        };
        store.enqueue(&entry).unwrap();
        store.mark_confirmed("mut_2").unwrap();
        let pending = store.load_pending().unwrap();
        assert_eq!(pending[0].status, "CONFIRMED");
    }

    #[test]
    fn list_baselines_supports_manifest_delete_reconciliation() {
        let dir = make_vault();
        let store = SyncQueueStore::open(dir.path()).unwrap();
        store
            .upsert_baseline(&SyncFileBaseline {
                normalized_path: "attachments/old.bin".to_string(),
                object_id: "object-old".to_string(),
                server_version: 4,
                baseline_hash: "0123456789abcdef".to_string(),
                last_source_device_id: "desktop-a".to_string(),
            })
            .unwrap();

        let baselines = store.list_baselines().unwrap();
        assert_eq!(baselines.len(), 1);
        assert_eq!(baselines[0].normalized_path, "attachments/old.bin");
        assert_eq!(baselines[0].object_id, "object-old");
        assert_eq!(baselines[0].server_version, 4);
    }

    #[test]
    fn clear_removes_all_entries() {
        let dir = make_vault();
        let store = SyncQueueStore::open(dir.path()).unwrap();
        store
            .enqueue(&SyncQueueEntry {
                mutation_id: "m".to_string(),
                path: "p".to_string(),
                operation: "UPLOAD".to_string(),
                content_hash: "h".to_string(),
                size: 1,
                status: "PENDING".to_string(),
                ..Default::default()
            })
            .unwrap();
        store.clear().unwrap();
        assert!(store.load_pending().unwrap().is_empty());
    }

    #[test]
    fn scan_manifest_excludes_hidden_cache_temp_and_lock() {
        let dir = make_vault();
        let store = SyncQueueStore::open(dir.path()).unwrap();
        let manifest = store.scan_local_manifest().unwrap();
        let paths: Vec<&str> = manifest.iter().map(|e| e.path.as_str()).collect();
        // 包含用户文件
        assert!(paths.iter().any(|p| p.ends_with("2026-08-09.md")));
        assert!(paths.contains(&"notes.md"));
        // 排除 .lifescale / tmp / lock
        assert!(!manifest.iter().any(|e| e.path.contains(".lifescale")));
        assert!(!manifest.iter().any(|e| e.path.ends_with(".tmp")));
        assert!(!manifest.iter().any(|e| e.path.ends_with(".lock")));
    }

    #[test]
    fn fnv1a64_is_stable_and_matches_known_vector() {
        // 与 src-tauri/file_fingerprint.rs 及移动端逐字节一致
        // 空输入应得 FNV-1a offset basis
        assert_eq!(fnv1a_64_hex(b""), "cbf29ce484222325");
        // 相同输入稳定
        assert_eq!(fnv1a_64_hex(b"hello"), fnv1a_64_hex(b"hello"));
        // 已知向量："a" 的 FNV-1a 64
        assert_eq!(fnv1a_64_hex(b"a"), "af63dc4c8601ec8c");
    }
}
