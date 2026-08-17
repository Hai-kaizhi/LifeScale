//! SQLite work-state recovery probe.
//!
//! Provides the RINF005-3 work-state recovery path used at startup: open the
//! per-vault SQLite file at `<vault-root>/.lifescale/workstate.db`, run an
//! integrity check, and when the primary file is corrupt preserve it and
//! restore from the `.bak` backup. This module owns only the recovery probe;
//! business schema (daily_records, projection_state, change_log, …) is created
//! by `lifescale-core::store`.
//!
//! The legacy `workspaces` table (old write channel, removed in R-100) is no
//! longer created here. Legacy vaults that still carry `workspaces` data are
//! migrated by `lifescale-core::store::migrate_legacy_workspaces`, which is
//! independent of this probe.

use crate::error::{CapabilityError, CommandResult};
use rusqlite::{Connection, OptionalExtension};
use std::{
    fs,
    path::{Path, PathBuf},
};

const WORKSTATE_DIR: &str = ".lifescale";
const WORKSTATE_DB: &str = "workstate.db";

/// Outcome of opening (and recovering if needed) a vault's work-state DB.
pub struct OpenedStore {
    /// Opened SQLite connection. The startup probe only reads `recovery_notice`,
    /// but the connection is kept so callers (e.g. integrity re-checks) can use it.
    #[allow(dead_code)]
    pub connection: Connection,
    pub recovery_notice: Option<String>,
}

/// Locate the SQLite file for a vault root.
pub fn db_path_for(root: &Path) -> PathBuf {
    root.join(WORKSTATE_DIR).join(WORKSTATE_DB)
}

/// Open the per-vault work-state DB, running the RINF005-3 recovery path when
/// the primary file is corrupt (preserve corrupt file, restore from `.bak`).
/// Returns a recovery notice when recovery happened.
pub fn open_store(root: &Path) -> CommandResult<OpenedStore> {
    let dir = root.join(WORKSTATE_DIR);
    // The hidden .lifescale dir is created lazily on first open.
    if fs::create_dir_all(&dir).is_err() {
        return Err(CapabilityError::new(
            "storage_init_failed",
            "本地草稿存储不可用",
            "LifeScale 无法初始化本地草稿目录。",
            "请检查文档库目录权限后重试。",
            true,
        ));
    }
    let db_path = db_path_for(root);
    let recovery_notice = try_open_or_recover(&db_path)?;
    let connection = Connection::open(&db_path).map_err(|_| {
        CapabilityError::new(
            "storage_init_failed",
            "本地草稿存储不可用",
            "LifeScale 无法打开本地草稿数据库。",
            "请检查文档库目录权限后重试。",
            true,
        )
    })?;
    Ok(OpenedStore {
        connection,
        recovery_notice,
    })
}

/// Returns `Ok(())` when the primary file opened fine, `Ok(notice)` when
/// recovery from backup succeeded, `Err(code)` when unrecoverable.
fn try_open_or_recover(db_path: &Path) -> Result<Option<String>, CapabilityError> {
    // First attempt: open the primary file and integrity-check it.
    if integrity_of(db_path).is_ok() {
        return Ok(None);
    }
    // Fall through to recovery.
    // Preserve the corrupt file (RINF005-3) before attempting backup restore.
    let corrupt_path = db_path.with_extension(format!(
        "db.corrupt-{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_secs()
    ));
    let _ = fs::rename(db_path, &corrupt_path);
    let backup = backup_path(db_path);
    if backup.exists() && integrity_of(&backup).is_ok() && fs::copy(&backup, db_path).is_ok() {
        return Ok(Some(
            "已从最近备份恢复本地草稿，请检查最近内容。".to_owned(),
        ));
    }
    Err(CapabilityError::storage_unrecoverable())
}

fn backup_path(db_path: &Path) -> PathBuf {
    db_path.with_extension("db.bak")
}

/// `Ok(())` if the file opens and passes `PRAGMA integrity_check`; `Err(())`
/// otherwise (missing file is treated as Ok — a fresh DB will be created).
fn integrity_of(db_path: &Path) -> Result<(), ()> {
    if !db_path.exists() {
        return Ok(());
    }
    let conn = Connection::open(db_path).map_err(|_| ())?;
    let ok: Option<String> = conn
        .query_row("PRAGMA integrity_check", [], |row| row.get(0))
        .optional()
        .map_err(|_| ())?;
    match ok.as_deref() {
        Some("ok") => Ok(()),
        _ => Err(()),
    }
}
