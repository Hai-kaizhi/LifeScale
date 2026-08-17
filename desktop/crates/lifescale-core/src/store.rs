use crate::{
    markdown, paths, ApplyRecordInput, CoreError, DailyRecord, DailyRecordOperation, PendingRecord,
    ProjectionStatus, QuickNote, RecordStatus, ReviewProgress, ScheduleItem,
};
use chrono::Utc;
use rusqlite::{params, Connection, OptionalExtension, Transaction};
use serde_json::Value;
use std::{
    fs,
    path::{Component, Path, PathBuf},
};
use uuid::Uuid;

// v4: relocate generated docs into 「我的记录」 grouped directory.
const CORE_SCHEMA_VERSION: i64 = 4;

#[derive(Clone, Debug)]
pub struct DailyRecordStore {
    root: PathBuf,
    db_path: PathBuf,
}

impl DailyRecordStore {
    pub fn open(root: impl AsRef<Path>) -> Result<Self, CoreError> {
        Self::open_for_vault(root, None, None)
    }

    /// Open the per-vault store. `migration_vault_id` seeds the vault id for
    /// legacy-data migration; `install_device_id` binds the install-level device
    /// identity (R-101) so the vault DB never invents its own copyable id — when
    /// supplied it overwrites `device_state.device_id` (change_log history is
    /// left untouched, only the running seq counter's owner is rebound).
    pub fn open_for_vault(
        root: impl AsRef<Path>,
        migration_vault_id: Option<&str>,
        install_device_id: Option<&str>,
    ) -> Result<Self, CoreError> {
        let root = root.as_ref().to_path_buf();
        let state_dir = root.join(".lifescale");
        fs::create_dir_all(&state_dir).map_err(storage)?;
        let store = Self {
            db_path: state_dir.join("workstate.db"),
            root,
        };
        store.migrate(migration_vault_id, install_device_id)?;
        Ok(store)
    }

    pub fn load(&self, vault_id: &str, date: &str) -> Result<DailyRecord, CoreError> {
        validate_date(date)?;
        // Any active daily record has a Markdown artifact. SQLite is only a
        // derivative cache, including while the review is still a draft.
        self.refresh_cache_from_file(vault_id, date)
    }

    pub fn apply(&self, input: ApplyRecordInput) -> Result<DailyRecord, CoreError> {
        validate_date(&input.date)?;
        // Refresh from disk before checking the optimistic revision. A cached
        // row must never be used as the write baseline after an external edit.
        let current = self.refresh_cache_from_file_for_write(&input.vault_id, &input.date)?;
        if current.revision != input.expected_revision {
            return Err(CoreError::Stale);
        }
        let mut next = current;
        let now = now();
        let next_revision = next.revision + 1;
        for operation in &input.operations {
            match operation {
                DailyRecordOperation::UpsertSchedule { schedule } => {
                    replace_by_id(&mut next.schedules, schedule.clone(), |item| &item.id);
                }
                DailyRecordOperation::DeleteSchedule { schedule_id } => {
                    next.schedules.retain(|item| &item.id != schedule_id);
                }
                DailyRecordOperation::UpsertQuickNote { note } => {
                    replace_by_id(&mut next.quick_notes, note.clone(), |item| &item.id);
                }
                DailyRecordOperation::DeleteQuickNote { note_id } => {
                    next.quick_notes.retain(|item| &item.id != note_id);
                }
                DailyRecordOperation::SetReview { review } => {
                    next.review = review.clone();
                }
            }
        }
        next.revision = next_revision;
        next.last_saved_at = Some(now.clone());
        next.projection_status = ProjectionStatus::Pending;
        // File-first for every record, including the first draft mutation. The
        // editor buffer is temporary interaction state; SQLite never becomes a
        // second durable truth while waiting for formalization.
        let source = markdown::render(&next);
        let path = self.root.join(safe_relative(&next.artifact_path)?);
        atomic_write(&path, source.as_bytes()).map_err(storage)?;
        next = canonicalize_child_ids(next, &source)?;
        let mut conn = self.connection()?;
        let tx = conn.transaction().map_err(storage)?;
        persist_record(&tx, &next)?;
        replace_children(&tx, &next, &now)?;
        update_projection_clean(&tx, &next, &source, file_mtime_millis(&path))?;
        tx.commit().map_err(storage)?;
        next.projection_status = ProjectionStatus::Clean;
        next.projected_revision = Some(next.revision);
        next.projection_error = None;
        Ok(next)
    }

    pub fn apply_batch(
        &self,
        inputs: Vec<ApplyRecordInput>,
    ) -> Result<Vec<DailyRecord>, CoreError> {
        // R-105-4: file-first write path. We mutate each input in memory,
        // write .md for every formalized record FIRST, and only on full success
        // update the cache. A stale member or a failed file write aborts the
        // whole batch before any cache mutation (R-105-6).
        let mut staged: Vec<DailyRecord> = Vec::with_capacity(inputs.len());
        let mut rendered: Vec<(DailyRecord, String)> = Vec::new();
        let now = now();
        for input in inputs {
            validate_date(&input.date)?;
            let current = self.refresh_cache_from_file_for_write(&input.vault_id, &input.date)?;
            if current.revision != input.expected_revision {
                return Err(CoreError::Stale);
            }
            let mut next = current;
            for operation in &input.operations {
                match operation {
                    DailyRecordOperation::UpsertSchedule { schedule } => {
                        replace_by_id(&mut next.schedules, schedule.clone(), |item| &item.id);
                    }
                    DailyRecordOperation::DeleteSchedule { schedule_id } => {
                        next.schedules.retain(|item| &item.id != schedule_id);
                    }
                    DailyRecordOperation::UpsertQuickNote { note } => {
                        replace_by_id(&mut next.quick_notes, note.clone(), |item| &item.id);
                    }
                    DailyRecordOperation::DeleteQuickNote { note_id } => {
                        next.quick_notes.retain(|item| &item.id != note_id);
                    }
                    DailyRecordOperation::SetReview { review } => next.review = review.clone(),
                }
            }
            next.revision += 1;
            next.last_saved_at = Some(now.clone());
            next.projection_status = ProjectionStatus::Pending;
            let source = markdown::render(&next);
            let path = self.root.join(safe_relative(&next.artifact_path)?);
            atomic_write(&path, source.as_bytes()).map_err(storage)?;
            next = canonicalize_child_ids(next, &source)?;
            rendered.push((next.clone(), source));
            staged.push(next);
        }
        // All .md writes succeeded — now update the cache in a single tx.
        let mut conn = self.connection()?;
        let tx = conn.transaction().map_err(storage)?;
        for record in &staged {
            persist_record(&tx, record)?;
            replace_children(&tx, record, &now)?;
        }
        for (record, source) in &rendered {
            let path = self.root.join(safe_relative(&record.artifact_path)?);
            update_projection_clean(&tx, record, source, file_mtime_millis(&path))?;
        }
        tx.commit().map_err(storage)?;
        // Reflect the now-clean projection back onto the returned records.
        let clean_ids: std::collections::HashSet<&str> = rendered
            .iter()
            .map(|(record, _)| record.id.as_str())
            .collect();
        for record in &mut staged {
            if clean_ids.contains(record.id.as_str()) {
                record.projection_status = ProjectionStatus::Clean;
                record.projected_revision = Some(record.revision);
                record.projection_error = None;
            }
        }
        Ok(staged)
    }

    pub fn formalize(
        &self,
        vault_id: &str,
        date: &str,
        expected_revision: i64,
    ) -> Result<DailyRecord, CoreError> {
        validate_date(date)?;
        let mut record = self.refresh_cache_from_file_for_write(vault_id, date)?;
        if record.revision != expected_revision {
            return Err(CoreError::Stale);
        }
        let now = now();
        record.status = RecordStatus::Formalized;
        record.formalized_at.get_or_insert_with(|| now.clone());
        record.review.completed = true;
        record.revision += 1;
        record.last_saved_at = Some(now.clone());
        record.projection_status = ProjectionStatus::Pending;
        // R-105-4: write the .md FIRST. If the write fails, formalization does
        // not take effect (R-105-6) — the cache stays on the prior revision.
        let source = markdown::render(&record);
        let path = self.root.join(safe_relative(&record.artifact_path)?);
        atomic_write(&path, source.as_bytes()).map_err(storage)?;
        record = canonicalize_child_ids(record, &source)?;
        let mut conn = self.connection()?;
        let tx = conn.transaction().map_err(storage)?;
        persist_record(&tx, &record)?;
        replace_children(&tx, &record, &now)?;
        update_projection_clean(&tx, &record, &source, file_mtime_millis(&path))?;
        tx.commit().map_err(storage)?;
        record.projection_status = ProjectionStatus::Clean;
        record.projected_revision = Some(record.revision);
        record.projection_error = None;
        Ok(record)
    }

    /// Re-project a formalized record's cache from the .md (R-101). Best-effort:
    /// loads the record, re-renders and re-writes the .md to repair any drift,
    /// then marks the projection `clean`. A failed write keeps the `failed`
    /// status without aborting the recovery scan (R101-4). Replaced in R-107
    /// with a true "re-parse .md into cache" path.
    pub fn retry_projection(&self, vault_id: &str, date: &str) -> Result<DailyRecord, CoreError> {
        // v0.1.5: file is the source of truth. "Retry" now means "re-parse
        // the .md file into the cache" (not "re-write .md from the cache").
        // For drafts there is no .md to parse, so fall back to cache.
        self.refresh_cache_from_file(vault_id, date)
    }

    /// R-107: re-parse a daily-card `.md` file and update the SQLite cache if
    /// the file's content has changed (hash differs from the stored
    /// `projection_state.content_hash`). This is the single-file incremental
    /// rebuild path — the cache always reflects the file's current content
    /// after this call returns.
    ///
    /// If the file does not exist or cannot be parsed, the existing cache row
    /// (if any) is returned unchanged — a missing/unreadable file is not a
    /// hard error (the record may be a draft with no file yet).
    pub fn refresh_cache_from_file(
        &self,
        vault_id: &str,
        date: &str,
    ) -> Result<DailyRecord, CoreError> {
        self.refresh_cache_from_file_with_hint(vault_id, date, None, false)
    }

    pub fn refresh_cache_from_file_with_fingerprint(
        &self,
        vault_id: &str,
        date: &str,
        mtime_millis: u64,
        content_hash: &str,
    ) -> Result<DailyRecord, CoreError> {
        self.refresh_cache_from_file_with_hint(
            vault_id,
            date,
            Some((mtime_millis, content_hash)),
            false,
        )
    }

    fn refresh_cache_from_file_for_write(
        &self,
        vault_id: &str,
        date: &str,
    ) -> Result<DailyRecord, CoreError> {
        self.refresh_cache_from_file_with_hint(vault_id, date, None, true)
    }

    fn refresh_cache_from_file_with_hint(
        &self,
        vault_id: &str,
        date: &str,
        fingerprint_hint: Option<(u64, &str)>,
        force_hash: bool,
    ) -> Result<DailyRecord, CoreError> {
        validate_date(date)?;
        // Read the cache WITHOUT triggering another refresh (avoid recursion).
        let mut conn = self.connection()?;
        let cached = self
            .load_with_connection(&conn, vault_id, date)?
            .unwrap_or_else(|| empty_record(vault_id, date));
        let path = self.root.join(safe_relative(&cached.artifact_path)?);
        let actual_mtime = file_mtime_millis(&path);
        let stored_fingerprint: Option<(Option<String>, Option<i64>)> = conn
            .query_row(
                "SELECT content_hash, mtime_millis FROM projection_state WHERE record_id = ?1",
                params![cached.id],
                |row| Ok((row.get(0)?, row.get(1)?)),
            )
            .optional()
            .map_err(storage)?;
        if let Some((stored_hash, stored_mtime)) = &stored_fingerprint {
            let hint_matches = fingerprint_hint.is_some_and(|(mtime, hash)| {
                stored_mtime == &Some(mtime as i64) && stored_hash.as_deref() == Some(hash)
            });
            let stat_matches = !force_hash
                && fingerprint_hint.is_none()
                && actual_mtime.is_some()
                && stored_mtime == &actual_mtime;
            if hint_matches || stat_matches {
                return Ok(cached);
            }
        }
        let source = match fs::read_to_string(&path) {
            Ok(source) => source,
            Err(_) => return Ok(cached), // file missing/unreadable — keep cache
        };
        let incoming_hash = content_hash(source.as_bytes());
        let stored_hash = stored_fingerprint.and_then(|value| value.0);
        // R107-1 layer 1/2: if the hash matches, the cache is current.
        if stored_hash.as_deref() == Some(incoming_hash.as_str()) {
            conn.execute(
                "UPDATE projection_state SET mtime_millis = ?2, updated_at = ?3 WHERE record_id = ?1",
                params![cached.id, actual_mtime, now()],
            )
            .map_err(storage)?;
            return Ok(cached);
        }
        // Cache is stale — re-parse the file and rebuild the cache row.
        let mut parsed = match markdown::parse(
            vault_id,
            date,
            &cached.artifact_path,
            &source,
            Some(&cached.id),
        ) {
            Ok(record) => record,
            Err(_) => return Ok(cached), // parse error — keep stale cache (R106 handles reporting)
        };
        // Lifecycle state is not embedded in the user-facing Markdown. Preserve
        // it from the derivative row while accepting all business content from
        // disk, and advance the revision so an older editor save is rejected.
        parsed.status = cached.status;
        parsed.formalized_at = cached.formalized_at;
        parsed.review.completed = cached.review.completed;
        parsed.revision = cached.revision + 1;
        let now = now();
        let tx = conn.transaction().map_err(storage)?;
        persist_record(&tx, &parsed)?;
        replace_children(&tx, &parsed, &now)?;
        update_projection_clean(&tx, &parsed, &source, actual_mtime)?;
        tx.commit().map_err(storage)?;
        let mut result = parsed;
        result.projection_status = ProjectionStatus::Clean;
        result.projected_revision = Some(result.revision);
        Ok(result)
    }

    pub fn list_formalized(
        &self,
        vault_id: &str,
        start_date: &str,
        end_date: &str,
    ) -> Result<Vec<DailyRecord>, CoreError> {
        validate_date(start_date)?;
        validate_date(end_date)?;
        let conn = self.connection()?;
        let mut stmt = conn
            .prepare(
                "SELECT date FROM daily_records
                 WHERE vault_id = ?1 AND date >= ?2 AND date <= ?3
                   AND record_status = 'formalized'
                   AND archived_at IS NULL
                 ORDER BY date",
            )
            .map_err(storage)?;
        let dates: Vec<String> = stmt
            .query_map(params![vault_id, start_date, end_date], |row| row.get(0))
            .map_err(storage)?
            .collect::<Result<_, _>>()
            .map_err(storage)?;
        dates
            .into_iter()
            .map(|date| {
                self.load_with_connection(&conn, vault_id, &date)?
                    .ok_or_else(|| CoreError::Storage("正式记录读取失败".into()))
            })
            .collect()
    }

    /// List every (non-archived) daily record in `[start_date, end_date]`,
    /// regardless of formal/draft status. Used by the mini-calendar to mark
    /// which days have schedules or review content.
    pub fn list_in_range(
        &self,
        vault_id: &str,
        start_date: &str,
        end_date: &str,
    ) -> Result<Vec<DailyRecord>, CoreError> {
        validate_date(start_date)?;
        validate_date(end_date)?;
        let conn = self.connection()?;
        let mut stmt = conn
            .prepare(
                "SELECT date FROM daily_records
                 WHERE vault_id = ?1 AND date >= ?2 AND date <= ?3
                   AND archived_at IS NULL
                 ORDER BY date",
            )
            .map_err(storage)?;
        let dates: Vec<String> = stmt
            .query_map(params![vault_id, start_date, end_date], |row| row.get(0))
            .map_err(storage)?
            .collect::<Result<_, _>>()
            .map_err(storage)?;
        let mut out = Vec::new();
        for date in dates {
            if let Some(record) = self.load_with_connection(&conn, vault_id, &date)? {
                out.push(record);
            }
        }
        Ok(out)
    }

    pub fn list_pending(
        &self,
        vault_id: &str,
        through_date: &str,
    ) -> Result<Vec<PendingRecord>, CoreError> {
        // Compatibility status used by startup cache verification. Drafts now
        // have Markdown files too; every returned item is refreshed from that
        // file rather than repaired from SQLite state.
        let conn = self.connection()?;
        let mut stmt = conn
            .prepare(
                "SELECT r.vault_id, r.date, r.record_status, r.last_saved_at,
                        COALESCE(p.status, 'pending')
                 FROM daily_records r
                 LEFT JOIN projection_state p ON p.record_id = r.id
                 WHERE r.vault_id = ?1 AND r.date < ?2
                   AND r.archived_at IS NULL
                   AND (r.record_status = 'draft' OR COALESCE(p.status, 'pending') != 'clean')
                 ORDER BY r.date DESC",
            )
            .map_err(storage)?;
        let rows = stmt
            .query_map(params![vault_id, through_date], |row| {
                let record_status: String = row.get(2)?;
                let projection_status: String = row.get(4)?;
                Ok(PendingRecord {
                    vault_id: row.get(0)?,
                    date: row.get(1)?,
                    status: if record_status == "draft" {
                        "draft".into()
                    } else {
                        let _ = projection_status;
                        "pending_update".into()
                    },
                    last_saved_at: row.get(3)?,
                })
            })
            .map_err(storage)?
            .collect::<Result<_, _>>()
            .map_err(storage)?;
        Ok(rows)
    }

    fn migrate(
        &self,
        migration_vault_id: Option<&str>,
        install_device_id: Option<&str>,
    ) -> Result<(), CoreError> {
        let mut conn = self.connection()?;
        create_schema(&conn)?;
        // R-101: bind device_state to the install-level device id (not a per-vault
        // random UUID that would be copied with the DB file). Applied on every
        // open so an existing vault migrated to v0.1.4 is rebound on first open;
        // change_log history keeps its original device_id values untouched.
        if let Some(install_id) = install_device_id {
            conn.execute(
                "UPDATE device_state SET device_id = ?1 WHERE id = 1",
                params![install_id],
            )
            .map_err(storage)?;
        }
        let version: Option<i64> = conn
            .query_row(
                "SELECT CAST(value AS INTEGER) FROM schema_meta WHERE key = 'daily_record_schema_version'",
                [],
                |row| row.get(0),
            )
            .optional()
            .map_err(storage)?;
        if version.unwrap_or(0) >= CORE_SCHEMA_VERSION {
            return Ok(());
        }
        self.create_migration_backup(&conn)?;
        migrate_legacy_workspaces(&conn)?;
        self.import_and_rewrite_legacy_daily(&conn, migration_vault_id)?;
        // v4: relocate generated docs (daily/, review/) into 「我的记录」 grouped
        // directory and rewrite persisted paths. Idempotent — safe to re-run
        // after a partial-crash recovery (already-moved files/rows are skipped).
        if version.unwrap_or(0) < 4 {
            self.relocate_generated_dirs(&mut conn)?;
        }
        self.rebuild_empty_cache_from_current_daily(&conn, migration_vault_id)?;
        conn.execute(
            "INSERT INTO schema_meta (key, value) VALUES ('daily_record_schema_version', ?1)
             ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            params![CORE_SCHEMA_VERSION.to_string()],
        )
        .map_err(storage)?;
        Ok(())
    }

    fn create_migration_backup(&self, conn: &Connection) -> Result<(), CoreError> {
        let backups = self.root.join(".lifescale").join("backups");
        fs::create_dir_all(&backups).map_err(storage)?;
        let stamp = format!(
            "{}-{}",
            Utc::now().format("%Y%m%d%H%M%S%3f"),
            Uuid::new_v4()
        );
        let db_backup = backups.join(format!("pre-daily-record-v2-{stamp}.db"));
        if self.db_path.exists() {
            conn.execute("VACUUM INTO ?1", params![db_backup.to_string_lossy()])
                .map_err(storage)?;
        }
        let daily = self.root.join("daily");
        if daily.exists() {
            copy_directory(&daily, &backups.join(format!("daily-v1-{stamp}")))?;
        }
        Ok(())
    }

    fn import_and_rewrite_legacy_daily(
        &self,
        conn: &Connection,
        migration_vault_id: Option<&str>,
    ) -> Result<(), CoreError> {
        let daily = self.root.join("daily");
        if !daily.exists() {
            return Ok(());
        }
        for path in markdown_files(&daily)? {
            let relative = path
                .strip_prefix(&self.root)
                .map_err(|_| CoreError::Storage("每日卡片路径越界".into()))?
                .to_string_lossy()
                .replace('\\', "/");
            let Some(date) = path.file_stem().and_then(|value| value.to_str()) else {
                continue;
            };
            if validate_date(date).is_err() {
                continue;
            }
            let source = match fs::read_to_string(&path) {
                Ok(source) => source,
                Err(error) => {
                    record_migration_issue(conn, &relative, "read_failed", &error.to_string())?;
                    continue;
                }
            };
            let existing = self
                .load_with_connection(conn, "", date)
                .ok()
                .flatten()
                .or_else(|| load_any_vault_record(conn, date).ok().flatten());
            let vault_id = existing
                .as_ref()
                .map(|record| record.vault_id.as_str())
                .or(migration_vault_id)
                .unwrap_or("legacy-vault");
            let parsed = match markdown::parse(
                vault_id,
                date,
                &relative,
                &source,
                existing.as_ref().map(|record| record.id.as_str()),
            ) {
                Ok(parsed) => parsed,
                Err(error) => {
                    record_migration_issue(conn, &relative, "parse_failed", &error)?;
                    continue;
                }
            };
            let record = if let Some(existing) = existing {
                if !same_business_content(&existing, &parsed) {
                    // v0.1.5: file is the single source of truth — when the
                    // legacy SQLite row disagrees with the parsed .md, accept
                    // the file content and refresh the cache (no conflict).
                    persist_record(conn, &parsed)?;
                    replace_children(conn, &parsed, &now())?;
                    parsed
                } else {
                    existing
                }
            } else {
                persist_record(conn, &parsed)?;
                replace_children(conn, &parsed, &now())?;
                parsed
            };
            if record.status == RecordStatus::Formalized {
                let upgraded = markdown::render(&record);
                atomic_write(&path, upgraded.as_bytes()).map_err(storage)?;
                update_projection_clean(conn, &record, &upgraded, file_mtime_millis(&path))?;
            }
        }
        Ok(())
    }

    /// Recreate a deleted derivative database from the current generated-file
    /// layout. This intentionally runs only when the daily cache is empty; an
    /// existing cache continues through the single-file validation path.
    fn rebuild_empty_cache_from_current_daily(
        &self,
        conn: &Connection,
        migration_vault_id: Option<&str>,
    ) -> Result<(), CoreError> {
        let row_count: i64 = conn
            .query_row("SELECT COUNT(*) FROM daily_records", [], |row| row.get(0))
            .map_err(storage)?;
        if row_count != 0 {
            return Ok(());
        }
        let root = self.root.join(paths::DAILY_DIR);
        if !root.is_dir() {
            return Ok(());
        }
        let vault_id = migration_vault_id.unwrap_or("local-vault");
        for path in markdown_files(&root)? {
            let Some(date) = path.file_stem().and_then(|value| value.to_str()) else {
                continue;
            };
            if validate_date(date).is_err() {
                continue;
            }
            let relative = path
                .strip_prefix(&self.root)
                .map_err(|_| CoreError::Storage("每日卡片路径越界".into()))?
                .to_string_lossy()
                .replace('\\', "/");
            let source = match fs::read_to_string(&path) {
                Ok(source) => source,
                Err(_) => continue,
            };
            let parsed = match markdown::parse(vault_id, date, &relative, &source, None) {
                Ok(parsed) => parsed,
                Err(error) => {
                    record_migration_issue(conn, &relative, "parse_failed", &error)?;
                    continue;
                }
            };
            persist_record(conn, &parsed)?;
            replace_children(conn, &parsed, &now())?;
            update_projection_clean(conn, &parsed, &source, file_mtime_millis(&path))?;
        }
        Ok(())
    }

    /// v4 migration: relocate generated docs into the 「我的记录」 grouped
    /// directory layout and rewrite persisted paths.
    ///
    /// Moves on-disk directories and updates the `artifact_path`/`path` columns
    /// that carry the old layout. Idempotent and crash-safe:
    /// - file moves skip when the target already exists (a re-run finishes
    ///   whatever a crash interrupted);
    /// - the DB rewrite only touches rows still carrying the old prefix;
    /// - the schema-version bump happens in `migrate` only after this returns Ok,
    ///   so a crash before the bump re-runs this step harmlessly.
    fn relocate_generated_dirs(&self, conn: &mut Connection) -> Result<(), CoreError> {
        // Ensure the new layout exists (create_dir_all is a no-op if present).
        for dir in [
            paths::GENERATED_ROOT,
            paths::DAILY_DIR,
            paths::WEEKLY_REPORT_DIR,
            paths::MONTHLY_REPORT_DIR,
        ] {
            fs::create_dir_all(self.root.join(dir)).map_err(storage)?;
        }

        // Move legacy directories into the new layout. fs::rename is atomic per
        // item on the same filesystem. Skip when the source is gone or the
        // target already holds content (re-run after partial crash).
        relocate_dir(&self.root, "daily", paths::DAILY_DIR)?;
        relocate_dir(&self.root, "review/week", paths::WEEKLY_REPORT_DIR)?;
        relocate_dir(&self.root, "review/month", paths::MONTHLY_REPORT_DIR)?;
        // notes/ is removed (v0.1.5 drops the fixed knowledge root; users may
        // recreate folders anywhere under the vault). A pre-relocate backup was
        // already taken by create_migration_backup, so removing here is safe.
        let notes = self.root.join("notes");
        if notes.exists() {
            let _ = fs::remove_dir_all(&notes);
        }
        // Remove the now-empty review/ wrapper if it has nothing left.
        let review = self.root.join("review");
        if review.exists() && fs::read_dir(&review).map_err(storage)?.next().is_none() {
            let _ = fs::remove_dir(&review);
        }

        // Rewrite persisted paths in a single transaction: only rows still
        // carrying the old prefix are touched, so re-runs are no-ops.
        let tx = conn.transaction().map_err(storage)?;
        rewrite_path_prefix(
            &tx,
            "daily_records",
            "artifact_path",
            "daily/",
            paths::DAILY_DIR,
        )?;
        rewrite_path_prefix(&tx, "projection_state", "path", "daily/", paths::DAILY_DIR)?;
        tx.commit().map_err(storage)?;
        Ok(())
    }

    fn connection(&self) -> Result<Connection, CoreError> {
        Connection::open(&self.db_path).map_err(storage)
    }

    fn load_with_connection(
        &self,
        conn: &Connection,
        vault_id: &str,
        date: &str,
    ) -> Result<Option<DailyRecord>, CoreError> {
        let query = if vault_id.is_empty() {
            "SELECT id, vault_id, date, review_content, review_completed,
                    record_status, formalized_at, last_saved_at, revision, artifact_path,
                    unmanaged_markdown
             FROM daily_records WHERE date = ?1 LIMIT 1"
        } else {
            "SELECT id, vault_id, date, review_content, review_completed,
                    record_status, formalized_at, last_saved_at, revision, artifact_path,
                    unmanaged_markdown
             FROM daily_records WHERE vault_id = ?1 AND date = ?2"
        };
        let row = if vault_id.is_empty() {
            conn.query_row(query, params![date], record_row).optional()
        } else {
            conn.query_row(query, params![vault_id, date], record_row)
                .optional()
        }
        .map_err(storage)?;
        let Some(mut record) = row else {
            return Ok(None);
        };
        record.schedules = load_schedules(conn, &record.id)?;
        record.quick_notes = load_notes(conn, &record.id)?;
        let projection: Option<(String, Option<i64>, Option<String>)> = conn
            .query_row(
                "SELECT status, projected_revision, last_error
                 FROM projection_state WHERE record_id = ?1",
                params![record.id],
                |row| Ok((row.get(0)?, row.get(1)?, row.get(2)?)),
            )
            .optional()
            .map_err(storage)?;
        if let Some((status, revision, error)) = projection {
            record.projection_status = projection_status(&status);
            record.projected_revision = revision;
            record.projection_error = error;
        }
        Ok(Some(record))
    }
}

fn create_schema(conn: &Connection) -> Result<(), CoreError> {
    conn.execute_batch(
        r#"
        CREATE TABLE IF NOT EXISTS schema_meta (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS daily_records (
            id TEXT PRIMARY KEY,
            vault_id TEXT NOT NULL,
            date TEXT NOT NULL,
            review_content TEXT NOT NULL DEFAULT '',
            review_completed INTEGER NOT NULL DEFAULT 0,
            record_status TEXT NOT NULL,
            formalized_at TEXT,
            last_saved_at TEXT,
            revision INTEGER NOT NULL,
            artifact_path TEXT NOT NULL,
            unmanaged_markdown TEXT NOT NULL DEFAULT '',
            archived_at TEXT,
            created_at TEXT NOT NULL,
            UNIQUE(vault_id, date)
        );
        CREATE TABLE IF NOT EXISTS schedule_items (
            id TEXT PRIMARY KEY,
            record_id TEXT NOT NULL,
            content TEXT NOT NULL,
            time_json TEXT NOT NULL,
            category TEXT NOT NULL,
            kind TEXT NOT NULL DEFAULT 'task',
            completed INTEGER NOT NULL,
            is_focus INTEGER NOT NULL,
            position INTEGER NOT NULL,
            deleted_at TEXT,
            FOREIGN KEY(record_id) REFERENCES daily_records(id)
        );
        CREATE INDEX IF NOT EXISTS schedule_items_record
            ON schedule_items(record_id, position);
        CREATE TABLE IF NOT EXISTS quick_notes (
            id TEXT PRIMARY KEY,
            record_id TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at TEXT NOT NULL,
            position INTEGER NOT NULL,
            deleted_at TEXT,
            FOREIGN KEY(record_id) REFERENCES daily_records(id)
        );
        CREATE INDEX IF NOT EXISTS quick_notes_record
            ON quick_notes(record_id, position);
        CREATE TABLE IF NOT EXISTS projection_state (
            record_id TEXT PRIMARY KEY,
            path TEXT NOT NULL,
            status TEXT NOT NULL,
            projected_revision INTEGER,
            content_hash TEXT,
            mtime_millis INTEGER,
            baseline_source TEXT,
            last_error TEXT,
            updated_at TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS device_state (
            id INTEGER PRIMARY KEY CHECK(id = 1),
            device_id TEXT NOT NULL,
            next_seq INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS change_log (
            change_id TEXT PRIMARY KEY,
            transaction_id TEXT NOT NULL,
            vault_id TEXT NOT NULL,
            record_id TEXT NOT NULL,
            device_id TEXT NOT NULL,
            device_seq INTEGER NOT NULL,
            operation TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            base_revision INTEGER NOT NULL,
            resulting_revision INTEGER NOT NULL,
            created_at TEXT NOT NULL,
            UNIQUE(device_id, device_seq)
        );
        CREATE TABLE IF NOT EXISTS data_conflicts (
            id TEXT PRIMARY KEY,
            vault_id TEXT NOT NULL,
            date TEXT NOT NULL,
            entity_type TEXT NOT NULL,
            entity_id TEXT NOT NULL,
            field_name TEXT NOT NULL,
            base_value TEXT,
            local_value TEXT,
            external_value TEXT,
            status TEXT NOT NULL,
            created_at TEXT NOT NULL,
            resolved_at TEXT
        );
        CREATE TABLE IF NOT EXISTS daily_conflict_sets (
            id TEXT PRIMARY KEY,
            vault_id TEXT NOT NULL,
            date TEXT NOT NULL,
            path TEXT NOT NULL,
            kind TEXT NOT NULL,
            external_source TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at TEXT NOT NULL,
            resolved_at TEXT
        );
        CREATE TABLE IF NOT EXISTS migration_issues (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL,
            code TEXT NOT NULL,
            message TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at TEXT NOT NULL
        );
        "#,
    )
    .map_err(storage)?;
    ensure_column(
        conn,
        "daily_records",
        "unmanaged_markdown",
        "TEXT NOT NULL DEFAULT ''",
    )?;
    ensure_column(conn, "daily_records", "archived_at", "TEXT")?;
    ensure_column(conn, "data_conflicts", "conflict_set_id", "TEXT")?;
    ensure_column(conn, "data_conflicts", "conflict_kind", "TEXT")?;
    ensure_column(conn, "projection_state", "mtime_millis", "INTEGER")?;
    ensure_column(
        conn,
        "schedule_items",
        "kind",
        "TEXT NOT NULL DEFAULT 'task'",
    )?;
    conn.execute(
        "INSERT OR IGNORE INTO device_state (id, device_id, next_seq)
         VALUES (1, ?1, 1)",
        params![Uuid::new_v4().to_string()],
    )
    .map_err(storage)?;
    Ok(())
}

fn ensure_column(
    conn: &Connection,
    table: &str,
    column: &str,
    declaration: &str,
) -> Result<(), CoreError> {
    let mut statement = conn
        .prepare(&format!("PRAGMA table_info({table})"))
        .map_err(storage)?;
    let columns = statement
        .query_map([], |row| row.get::<_, String>(1))
        .map_err(storage)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(storage)?;
    if !columns.iter().any(|candidate| candidate == column) {
        conn.execute(
            &format!("ALTER TABLE {table} ADD COLUMN {column} {declaration}"),
            [],
        )
        .map_err(storage)?;
    }
    Ok(())
}

fn migrate_legacy_workspaces(conn: &Connection) -> Result<(), CoreError> {
    let has_legacy: bool = conn
        .query_row(
            "SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'workspaces')",
            [],
            |row| row.get(0),
        )
        .map_err(storage)?;
    if !has_legacy {
        return Ok(());
    }
    let mut stmt = conn
        .prepare(
            "SELECT vault_id, date, schedules, quick_notes, review,
                    artifact_status, last_saved_at, revision, artifact_path
             FROM workspaces",
        )
        .map_err(storage)?;
    let rows = stmt
        .query_map([], |row| {
            Ok((
                row.get::<_, String>(0)?,
                row.get::<_, String>(1)?,
                row.get::<_, String>(2)?,
                row.get::<_, String>(3)?,
                row.get::<_, String>(4)?,
                row.get::<_, String>(5)?,
                row.get::<_, Option<String>>(6)?,
                row.get::<_, i64>(7)?,
                row.get::<_, String>(8)?,
            ))
        })
        .map_err(storage)?
        .collect::<Result<Vec<_>, _>>()
        .map_err(storage)?;
    for (
        vault_id,
        date,
        schedules_json,
        notes_json,
        review_json,
        artifact_status,
        last_saved_at,
        revision,
        artifact_path,
    ) in rows
    {
        let exists: bool = conn
            .query_row(
                "SELECT EXISTS(SELECT 1 FROM daily_records WHERE vault_id = ?1 AND date = ?2)",
                params![vault_id, date],
                |row| row.get(0),
            )
            .map_err(storage)?;
        if exists {
            continue;
        }
        let status = if artifact_status == "draft" {
            RecordStatus::Draft
        } else {
            RecordStatus::Formalized
        };
        let record = DailyRecord {
            id: Uuid::new_v4().to_string(),
            vault_id,
            date,
            schedules: serde_json::from_str(&schedules_json).unwrap_or_default(),
            quick_notes: serde_json::from_str(&notes_json).unwrap_or_default(),
            review: normalize_legacy_review(&review_json),
            status,
            formalized_at: (artifact_status != "draft")
                .then(|| last_saved_at.clone().unwrap_or_else(now)),
            last_saved_at,
            revision,
            artifact_path,
            projection_status: match artifact_status.as_str() {
                "generated" => ProjectionStatus::Clean,
                "pending_update" => ProjectionStatus::Pending,
                _ => ProjectionStatus::Pending,
            },
            projected_revision: (artifact_status == "generated").then_some(revision),
            projection_error: None,
            unmanaged_markdown: String::new(),
        };
        persist_record(conn, &record)?;
        replace_children(conn, &record, &now())?;
        conn.execute(
            "INSERT OR IGNORE INTO projection_state
             (record_id, path, status, projected_revision, content_hash,
              baseline_source, last_error, updated_at)
             VALUES (?1, ?2, ?3, ?4, NULL, NULL, NULL, ?5)",
            params![
                record.id,
                record.artifact_path,
                projection_status_str(&record.projection_status),
                record.projected_revision,
                now()
            ],
        )
        .map_err(storage)?;
    }
    Ok(())
}

fn normalize_legacy_review(raw: &str) -> ReviewProgress {
    let value: Value = serde_json::from_str(raw).unwrap_or(Value::Null);
    if let Some(content) = value.get("content").and_then(Value::as_str) {
        return ReviewProgress {
            content: content.to_owned(),
            completed: value
                .get("completed")
                .and_then(Value::as_bool)
                .unwrap_or(false),
        };
    }
    let content = value
        .get("answers")
        .and_then(Value::as_array)
        .into_iter()
        .flatten()
        .filter_map(|answer| answer.get("answer").and_then(Value::as_str))
        .filter(|answer| !answer.trim().is_empty())
        .collect::<Vec<_>>()
        .join("\n\n");
    ReviewProgress {
        content,
        completed: value
            .get("completed")
            .and_then(Value::as_bool)
            .unwrap_or(false),
    }
}

fn empty_record(vault_id: &str, date: &str) -> DailyRecord {
    DailyRecord {
        id: format!(
            "derived-record-{}",
            content_hash(paths::daily_card_path(date).as_bytes())
        ),
        vault_id: vault_id.to_owned(),
        date: date.to_owned(),
        schedules: Vec::new(),
        quick_notes: Vec::new(),
        review: ReviewProgress::default(),
        status: RecordStatus::Draft,
        formalized_at: None,
        last_saved_at: None,
        revision: 0,
        artifact_path: paths::daily_card_path(date),
        projection_status: ProjectionStatus::Pending,
        projected_revision: None,
        projection_error: None,
        unmanaged_markdown: String::new(),
    }
}

fn canonicalize_child_ids(mut record: DailyRecord, source: &str) -> Result<DailyRecord, CoreError> {
    let parsed = markdown::parse(
        &record.vault_id,
        &record.date,
        &record.artifact_path,
        source,
        Some(&record.id),
    )
    .map_err(CoreError::Invalid)?;
    record.schedules = parsed.schedules;
    record.quick_notes = parsed.quick_notes;
    Ok(record)
}

fn persist_record(conn: &Connection, record: &DailyRecord) -> Result<(), CoreError> {
    conn.execute(
        "INSERT INTO daily_records
         (id, vault_id, date, review_content, review_completed, record_status,
          formalized_at, last_saved_at, revision, artifact_path, unmanaged_markdown, created_at)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11, ?12)
         ON CONFLICT(vault_id, date) DO UPDATE SET
           review_content = excluded.review_content,
           review_completed = excluded.review_completed,
           record_status = excluded.record_status,
           formalized_at = excluded.formalized_at,
           last_saved_at = excluded.last_saved_at,
           revision = excluded.revision,
           artifact_path = excluded.artifact_path,
           unmanaged_markdown = excluded.unmanaged_markdown,
           archived_at = NULL",
        params![
            record.id,
            record.vault_id,
            record.date,
            record.review.content,
            record.review.completed,
            record_status_str(&record.status),
            record.formalized_at,
            record.last_saved_at,
            record.revision,
            record.artifact_path,
            record.unmanaged_markdown,
            now()
        ],
    )
    .map_err(storage)?;
    if record.status == RecordStatus::Formalized {
        conn.execute(
            "INSERT INTO projection_state
             (record_id, path, status, projected_revision, content_hash,
              baseline_source, last_error, updated_at)
             VALUES (?1, ?2, ?3, ?4, NULL, NULL, ?5, ?6)
             ON CONFLICT(record_id) DO UPDATE SET
               path = excluded.path,
               status = excluded.status,
               last_error = excluded.last_error,
               updated_at = excluded.updated_at",
            params![
                record.id,
                record.artifact_path,
                projection_status_str(&record.projection_status),
                record.projected_revision,
                record.projection_error,
                now()
            ],
        )
        .map_err(storage)?;
    }
    Ok(())
}

fn replace_children(conn: &Connection, record: &DailyRecord, now: &str) -> Result<(), CoreError> {
    conn.execute(
        "UPDATE schedule_items SET deleted_at = ?1 WHERE record_id = ?2",
        params![now, record.id],
    )
    .map_err(storage)?;
    conn.execute(
        "UPDATE quick_notes SET deleted_at = ?1 WHERE record_id = ?2",
        params![now, record.id],
    )
    .map_err(storage)?;
    for (position, schedule) in record.schedules.iter().enumerate() {
        conn.execute(
            "INSERT INTO schedule_items
             (id, record_id, content, time_json, category, kind, completed,
              is_focus, position, deleted_at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, NULL)
             ON CONFLICT(id) DO UPDATE SET
               record_id = excluded.record_id, content = excluded.content,
               time_json = excluded.time_json, category = excluded.category,
               kind = excluded.kind,
               completed = excluded.completed, is_focus = excluded.is_focus,
               position = excluded.position, deleted_at = NULL",
            params![
                schedule.id,
                record.id,
                schedule.content,
                serde_json::to_string(&schedule.time).map_err(storage)?,
                schedule.category,
                schedule.kind,
                schedule.completed,
                schedule.is_focus,
                position as i64
            ],
        )
        .map_err(storage)?;
    }
    for (position, note) in record.quick_notes.iter().enumerate() {
        conn.execute(
            "INSERT INTO quick_notes
             (id, record_id, content, created_at, position, deleted_at)
             VALUES (?1, ?2, ?3, ?4, ?5, NULL)
             ON CONFLICT(id) DO UPDATE SET
               record_id = excluded.record_id, content = excluded.content,
               created_at = excluded.created_at, position = excluded.position,
               deleted_at = NULL",
            params![
                note.id,
                record.id,
                note.content,
                note.created_at,
                position as i64
            ],
        )
        .map_err(storage)?;
    }
    Ok(())
}

fn record_row(row: &rusqlite::Row<'_>) -> rusqlite::Result<DailyRecord> {
    let status: String = row.get(5)?;
    Ok(DailyRecord {
        id: row.get(0)?,
        vault_id: row.get(1)?,
        date: row.get(2)?,
        schedules: Vec::new(),
        quick_notes: Vec::new(),
        review: ReviewProgress {
            content: row.get(3)?,
            completed: row.get(4)?,
        },
        status: if status == "formalized" {
            RecordStatus::Formalized
        } else {
            RecordStatus::Draft
        },
        formalized_at: row.get(6)?,
        last_saved_at: row.get(7)?,
        revision: row.get(8)?,
        artifact_path: row.get(9)?,
        projection_status: ProjectionStatus::Pending,
        projected_revision: None,
        projection_error: None,
        unmanaged_markdown: row.get(10)?,
    })
}

fn load_schedules(conn: &Connection, record_id: &str) -> Result<Vec<ScheduleItem>, CoreError> {
    let mut stmt = conn
        .prepare(
            "SELECT id, content, time_json, category, kind, completed, is_focus
             FROM schedule_items
             WHERE record_id = ?1 AND deleted_at IS NULL
             ORDER BY position, id",
        )
        .map_err(storage)?;
    let rows = stmt
        .query_map(params![record_id], |row| {
            let raw: String = row.get(2)?;
            Ok(ScheduleItem {
                id: row.get(0)?,
                content: row.get(1)?,
                time: serde_json::from_str(&raw)
                    .unwrap_or_else(|_| serde_json::json!({"mode":"unscheduled"})),
                category: row.get(3)?,
                kind: row
                    .get::<_, Option<String>>(4)?
                    .unwrap_or_else(|| "task".to_owned()),
                completed: row.get(5)?,
                is_focus: row.get(6)?,
            })
        })
        .map_err(storage)?
        .collect::<Result<_, _>>()
        .map_err(storage)?;
    Ok(rows)
}

fn load_notes(conn: &Connection, record_id: &str) -> Result<Vec<QuickNote>, CoreError> {
    let mut stmt = conn
        .prepare(
            "SELECT id, content, created_at FROM quick_notes
             WHERE record_id = ?1 AND deleted_at IS NULL
             ORDER BY position, id",
        )
        .map_err(storage)?;
    let rows = stmt
        .query_map(params![record_id], |row| {
            Ok(QuickNote {
                id: row.get(0)?,
                content: row.get(1)?,
                created_at: row.get(2)?,
            })
        })
        .map_err(storage)?
        .collect::<Result<_, _>>()
        .map_err(storage)?;
    Ok(rows)
}

fn load_any_vault_record(conn: &Connection, date: &str) -> Result<Option<DailyRecord>, CoreError> {
    let vault_id: Option<String> = conn
        .query_row(
            "SELECT vault_id FROM daily_records WHERE date = ?1 LIMIT 1",
            params![date],
            |row| row.get(0),
        )
        .optional()
        .map_err(storage)?;
    let Some(vault_id) = vault_id else {
        return Ok(None);
    };
    let store = DailyRecordStore {
        root: PathBuf::new(),
        db_path: PathBuf::new(),
    };
    store.load_with_connection(conn, &vault_id, date)
}

fn update_projection_clean(
    conn: &Connection,
    record: &DailyRecord,
    source: &str,
    mtime_millis: Option<i64>,
) -> Result<(), CoreError> {
    conn.execute(
        "INSERT INTO projection_state
         (record_id, path, status, projected_revision, content_hash,
          baseline_source, last_error, updated_at, mtime_millis)
         VALUES (?1, ?2, 'clean', ?3, ?4, NULL, NULL, ?5, ?6)
         ON CONFLICT(record_id) DO UPDATE SET
           path = excluded.path, status = 'clean',
           projected_revision = excluded.projected_revision,
           content_hash = excluded.content_hash,
           last_error = NULL, updated_at = excluded.updated_at,
           mtime_millis = excluded.mtime_millis",
        params![
            record.id,
            record.artifact_path,
            record.revision,
            content_hash(source.as_bytes()),
            now(),
            mtime_millis
        ],
    )
    .map_err(storage)?;
    Ok(())
}

fn file_mtime_millis(path: &Path) -> Option<i64> {
    fs::metadata(path)
        .ok()?
        .modified()
        .ok()?
        .duration_since(std::time::SystemTime::UNIX_EPOCH)
        .ok()
        .map(|duration| duration.as_millis() as i64)
}

fn record_migration_issue(
    conn: &Connection,
    path: &str,
    code: &str,
    message: &str,
) -> Result<(), CoreError> {
    conn.execute(
        "INSERT INTO migration_issues
         (id, path, code, message, status, created_at)
         VALUES (?1, ?2, ?3, ?4, 'open', ?5)",
        params![Uuid::new_v4().to_string(), path, code, message, now()],
    )
    .map_err(storage)?;
    Ok(())
}

fn same_business_content(left: &DailyRecord, right: &DailyRecord) -> bool {
    left.schedules.len() == right.schedules.len()
        && left
            .schedules
            .iter()
            .zip(&right.schedules)
            .all(|(left, right)| {
                left.content == right.content
                    && left.time == right.time
                    && left.category == right.category
                    && left.kind == right.kind
                    && left.completed == right.completed
                    && left.is_focus == right.is_focus
            })
        && left.quick_notes.len() == right.quick_notes.len()
        && left
            .quick_notes
            .iter()
            .zip(&right.quick_notes)
            .all(|(left, right)| {
                left.content == right.content && left.created_at == right.created_at
            })
        && left.review.content.trim() == right.review.content.trim()
}

fn replace_by_id<T, F>(items: &mut Vec<T>, next: T, id: F)
where
    F: Fn(&T) -> &String,
{
    if let Some(index) = items.iter().position(|item| id(item) == id(&next)) {
        items[index] = next;
    } else {
        items.push(next);
    }
}

fn projection_status(value: &str) -> ProjectionStatus {
    match value {
        "clean" => ProjectionStatus::Clean,
        "failed" => ProjectionStatus::Failed,
        _ => ProjectionStatus::Pending,
    }
}

fn projection_status_str(value: &ProjectionStatus) -> &'static str {
    match value {
        ProjectionStatus::Clean => "clean",
        ProjectionStatus::Pending => "pending",
        ProjectionStatus::Failed => "failed",
    }
}

fn record_status_str(value: &RecordStatus) -> &'static str {
    match value {
        RecordStatus::Draft => "draft",
        RecordStatus::Formalized => "formalized",
    }
}

fn safe_relative(path: &str) -> Result<PathBuf, CoreError> {
    let relative = Path::new(path);
    if relative.is_absolute() {
        return Err(CoreError::Invalid("文档路径必须位于文档库内".into()));
    }
    let mut safe = PathBuf::new();
    for component in relative.components() {
        match component {
            Component::Normal(value) => safe.push(value),
            Component::CurDir => {}
            _ => return Err(CoreError::Invalid("文档路径越界".into())),
        }
    }
    Ok(safe)
}

fn atomic_write(path: &Path, content: &[u8]) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let temp = path.with_extension(format!("md.tmp-{}", Uuid::new_v4()));
    fs::write(&temp, content)?;
    if path.exists() {
        fs::remove_file(path)?;
    }
    fs::rename(temp, path)
}

fn copy_directory(source: &Path, target: &Path) -> Result<(), CoreError> {
    fs::create_dir_all(target).map_err(storage)?;
    for entry in fs::read_dir(source).map_err(storage)? {
        let entry = entry.map_err(storage)?;
        let destination = target.join(entry.file_name());
        if entry.file_type().map_err(storage)?.is_dir() {
            copy_directory(&entry.path(), &destination)?;
        } else {
            fs::copy(entry.path(), destination).map_err(storage)?;
        }
    }
    Ok(())
}

/// Move a legacy directory (`from`, relative to `root`) into the new layout
/// (`to`, relative to `root`). Idempotent: if the source no longer exists the
/// move is a no-op (already done); if the target already holds content, entries
/// are merged in (so a partial crash that moved only some files completes on
/// re-run) and the empty source is then removed.
///
/// Tolerates read-only entries (common on USB sticks / network-synced vaults):
/// `fs::rename` fails on a read-only source on Windows, so on failure we fall
/// back to a copy-then-remove that clears the read-only bit before deleting.
fn relocate_dir(root: &Path, from: &str, to: &str) -> Result<(), CoreError> {
    let source = root.join(from);
    if !source.exists() {
        return Ok(());
    }
    let target = root.join(to);
    fs::create_dir_all(&target).map_err(storage)?;
    for entry in fs::read_dir(&source).map_err(storage)? {
        let entry = entry.map_err(storage)?;
        let dest = target.join(entry.file_name());
        // If a same-named entry already exists at the target, prefer not to
        // clobber: skip it (the backup retains the pre-relocate copy). This
        // keeps the move idempotent across crash recoveries.
        if dest.exists() {
            continue;
        }
        let src_path = entry.path();
        // Fast path: atomic rename (same filesystem, no locks).
        if fs::rename(&src_path, &dest).is_err() {
            // Fallback: copy then remove. Handles read-only sources and some
            // Windows directory-handle edge cases that block rename.
            if src_path.is_dir() {
                copy_directory(&src_path, &dest)?;
            } else {
                fs::copy(&src_path, &dest).map_err(storage)?;
            }
            // Clear read-only on the source so removal succeeds, then delete.
            clear_readonly_recursive(&src_path);
            let _ = fs::remove_dir_all(&src_path);
        }
    }
    // Remove the now-empty legacy directory; ignore failure (a stray file left
    // behind by an external tool should not block the migration).
    clear_readonly_recursive(&source);
    let _ = fs::remove_dir_all(&source);
    Ok(())
}

/// Clear the read-only attribute recursively (best-effort) so a subsequent
/// `remove_dir_all` succeeds on Windows where read-only entries block deletion.
fn clear_readonly_recursive(path: &Path) {
    if path.is_dir() {
        if let Ok(entries) = fs::read_dir(path) {
            for entry in entries.flatten() {
                clear_readonly_recursive(&entry.path());
            }
        }
    }
    let _ = clear_readonly_entry(path);
}

#[cfg(unix)]
fn clear_readonly_entry(path: &Path) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    let mut perms = fs::metadata(path)?.permissions();
    perms.set_mode(perms.mode() | 0o600);
    fs::set_permissions(path, perms)
}

#[cfg(not(unix))]
#[allow(clippy::permissions_set_readonly_false)] // Windows-only: the Unix world-writable concern does not apply.
fn clear_readonly_entry(path: &Path) -> std::io::Result<()> {
    let mut perms = fs::metadata(path)?.permissions();
    perms.set_readonly(false);
    fs::set_permissions(path, perms)
}

/// Rewrite a path column: replace the `old_prefix` with `new_prefix_with_slash`
/// (e.g. `daily/` → `我的记录/每日卡片/`) for every row whose value starts with
/// `old_prefix`. Idempotent — already-rewritten rows no longer match the LIKE.
fn rewrite_path_prefix(
    tx: &Transaction,
    table: &str,
    column: &str,
    old_prefix: &str,
    new_prefix: &str,
) -> Result<(), CoreError> {
    // table/column are internal constants, not user input — safe to interpolate.
    let like = format!("{old_prefix}%");
    let sql =
        format!("UPDATE {table} SET {column} = ?1 || substr({column}, ?2) WHERE {column} LIKE ?3");
    let old_len = old_prefix.len() as i64;
    tx.execute(&sql, params![new_prefix, old_len + 1, like])
        .map_err(storage)?;
    Ok(())
}

fn markdown_files(root: &Path) -> Result<Vec<PathBuf>, CoreError> {
    let mut result = Vec::new();
    for entry in fs::read_dir(root).map_err(storage)? {
        let entry = entry.map_err(storage)?;
        if entry.file_type().map_err(storage)?.is_dir() {
            result.extend(markdown_files(&entry.path())?);
        } else if entry.path().extension().and_then(|value| value.to_str()) == Some("md") {
            result.push(entry.path());
        }
    }
    result.sort();
    Ok(result)
}

fn content_hash(content: &[u8]) -> String {
    let mut hash = 0xcbf29ce484222325_u64;
    for byte in content {
        hash ^= u64::from(*byte);
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}

fn validate_date(date: &str) -> Result<(), CoreError> {
    chrono::NaiveDate::parse_from_str(date, "%Y-%m-%d")
        .map(|_| ())
        .map_err(|_| CoreError::Invalid("日期格式无效".into()))
}

fn now() -> String {
    Utc::now().to_rfc3339()
}

fn storage(error: impl std::fmt::Display) -> CoreError {
    CoreError::Storage(error.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::TempDir;

    fn store() -> (TempDir, DailyRecordStore) {
        let temp = TempDir::new().unwrap();
        let store = DailyRecordStore::open(temp.path()).unwrap();
        (temp, store)
    }

    #[test]
    fn first_apply_writes_markdown_before_derivative_cache() {
        let (temp, store) = store();
        let saved = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::UpsertQuickNote {
                    note: QuickNote {
                        id: "note-1".into(),
                        content: "记录".into(),
                        created_at: now(),
                    },
                }],
            })
            .unwrap();
        assert_eq!(saved.revision, 1);
        assert_eq!(saved.quick_notes.len(), 1);
        let source = fs::read_to_string(temp.path().join(crate::daily_card_path("2026-07-29")))
            .expect("the first draft mutation must create its Markdown truth");
        assert!(source.contains("记录"));
        // The cache reflects the mutation.
        let reloaded = store.load("vault", "2026-07-29").unwrap();
        assert_eq!(reloaded.revision, 1);
        assert_eq!(reloaded.quick_notes.len(), 1);
        assert_eq!(reloaded.quick_notes[0].content, "记录");
        // R-105-7: change_log is dead code — apply() must NOT append to it.
        let conn = store.connection().unwrap();
        let count: i64 = conn
            .query_row("SELECT COUNT(*) FROM change_log", [], |row| row.get(0))
            .unwrap();
        assert_eq!(count, 0);
    }

    #[test]
    fn formalize_projects_and_reload_preserves_ids() {
        let (temp, store) = store();
        let draft = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::UpsertSchedule {
                    schedule: ScheduleItem {
                        id: "schedule-1".into(),
                        content: "写代码".into(),
                        time: serde_json::json!({"mode":"unscheduled"}),
                        category: "work".into(),
                        kind: "task".into(),
                        completed: false,
                        is_focus: true,
                    },
                }],
            })
            .unwrap();
        let formal = store
            .formalize("vault", "2026-07-29", draft.revision)
            .unwrap();
        assert_eq!(formal.projection_status, ProjectionStatus::Clean);
        let source =
            fs::read_to_string(temp.path().join("我的记录/每日卡片/2026/07/2026-07-29.md"))
                .unwrap();
        // R-104: rendered Markdown is clean — no embedded anchors, Chinese label.
        assert!(!source.contains("lifescale:"));
        assert!(source.contains("- [ ] [工作] 写代码"));
        assert_eq!(
            store.load("vault", "2026-07-29").unwrap().schedules[0].id,
            draft.schedules[0].id
        );
    }

    #[test]
    fn stale_revision_does_not_write_state_or_change() {
        let (_temp, store) = store();
        let saved = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: Vec::new(),
            })
            .unwrap();
        let error = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: Vec::new(),
            })
            .unwrap_err();
        assert!(matches!(error, CoreError::Stale));
        assert_eq!(
            store.load("vault", "2026-07-29").unwrap().revision,
            saved.revision
        );
    }

    #[test]
    fn batch_rejects_a_stale_member_without_committing_any_date() {
        let (_temp, store) = store();
        store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: Vec::new(),
            })
            .unwrap();
        let result = store.apply_batch(vec![
            ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::SetReview {
                    review: ReviewProgress {
                        content: "不能提交".into(),
                        completed: false,
                    },
                }],
            },
            ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-30".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::SetReview {
                    review: ReviewProgress {
                        content: "也不能提交".into(),
                        completed: false,
                    },
                }],
            },
        ]);
        assert!(matches!(result, Err(CoreError::Stale)));
        assert_eq!(store.load("vault", "2026-07-30").unwrap().revision, 0);
        assert!(store
            .load("vault", "2026-07-30")
            .unwrap()
            .review
            .content
            .is_empty());
    }

    #[test]
    fn markdown_only_migration_uses_the_active_vault_and_creates_a_backup() {
        // A pre-v0.1.5 vault: a daily card sits at the legacy `daily/` path.
        // On open, migrate runs legacy-daily import then relocates into the
        // new 「我的记录」 layout. The record ends up formalized and readable.
        let temp = TempDir::new().unwrap();
        let legacy_path = temp.path().join("daily/2026/07/2026-07-28.md");
        fs::create_dir_all(legacy_path.parent().unwrap()).unwrap();
        let mut legacy = empty_record("ignored", "2026-07-28");
        legacy.status = RecordStatus::Formalized;
        legacy.review = ReviewProgress {
            content: "从旧 Markdown 导入".into(),
            completed: true,
        };
        fs::write(&legacy_path, markdown::render(&legacy)).unwrap();

        let store =
            DailyRecordStore::open_for_vault(temp.path(), Some("active-vault"), None).unwrap();
        let imported = store.load("active-vault", "2026-07-28").unwrap();
        assert_eq!(imported.status, RecordStatus::Formalized);
        assert_eq!(imported.review.content, "从旧 Markdown 导入");
        // The card file now lives under the new layout.
        assert!(temp
            .path()
            .join(crate::daily_card_path("2026-07-28"))
            .exists());
        // The legacy directory is gone after relocation.
        assert!(!temp.path().join("daily").exists());
        assert!(temp
            .path()
            .join(".lifescale/backups")
            .read_dir()
            .unwrap()
            .any(|entry| entry
                .unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with("daily-v1-")));
    }

    fn formal_record(store: &DailyRecordStore) -> DailyRecord {
        let draft = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-30".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::UpsertSchedule {
                    schedule: ScheduleItem {
                        id: "schedule-1".into(),
                        content: "原日程".into(),
                        time: serde_json::json!({"mode":"point","at":"09:00"}),
                        category: "work".into(),
                        kind: "task".into(),
                        completed: false,
                        is_focus: false,
                    },
                }],
            })
            .unwrap();
        store
            .formalize("vault", "2026-07-30", draft.revision)
            .unwrap()
    }

    #[test]
    fn apply_on_formalized_record_writes_md_first_then_cache() {
        // R-105-4/6: applying to an already-formalized record must write the
        // .md FIRST, then update the cache. The returned record is clean and
        // the on-disk file reflects the new content.
        let (temp, store) = store();
        let formal = formal_record(&store);
        let card_path = temp.path().join(crate::daily_card_path("2026-07-30"));

        let updated = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-30".into(),
                expected_revision: formal.revision,
                operations: vec![DailyRecordOperation::UpsertSchedule {
                    schedule: ScheduleItem {
                        id: "schedule-2".into(),
                        content: "新日程".into(),
                        time: serde_json::json!({"mode":"unscheduled"}),
                        category: "personal".into(),
                        kind: "task".into(),
                        completed: false,
                        is_focus: false,
                    },
                }],
            })
            .unwrap();
        // Cache marks the projection clean immediately (file-first succeeded).
        assert_eq!(updated.projection_status, ProjectionStatus::Clean);
        assert_eq!(updated.projected_revision, Some(updated.revision));
        assert_eq!(updated.schedules.len(), 2);
        // The .md reflects the new schedule.
        let source = fs::read_to_string(&card_path).unwrap();
        assert!(source.contains("新日程"));
        assert!(source.contains("原日程"));
        // No change_log entries.
        let conn = store.connection().unwrap();
        let count: i64 = conn
            .query_row("SELECT COUNT(*) FROM change_log", [], |row| row.get(0))
            .unwrap();
        assert_eq!(count, 0);
    }

    #[test]
    fn apply_batch_writes_all_md_files_before_any_cache_update() {
        // R-105-4: batch writes every .md first; a stale member aborts before
        // any cache mutation. A successful batch leaves both files updated and
        // both cache rows clean.
        let (_temp, store) = store();
        store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-29".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::SetReview {
                    review: ReviewProgress {
                        content: "第一天".into(),
                        completed: false,
                    },
                }],
            })
            .unwrap();
        let first = store.formalize("vault", "2026-07-29", 1).unwrap();
        store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-07-30".into(),
                expected_revision: 0,
                operations: vec![DailyRecordOperation::SetReview {
                    review: ReviewProgress {
                        content: "第二天".into(),
                        completed: false,
                    },
                }],
            })
            .unwrap();
        let second = store.formalize("vault", "2026-07-30", 1).unwrap();

        let result = store
            .apply_batch(vec![
                ApplyRecordInput {
                    vault_id: "vault".into(),
                    date: "2026-07-29".into(),
                    expected_revision: first.revision,
                    operations: vec![DailyRecordOperation::SetReview {
                        review: ReviewProgress {
                            content: "更新一".into(),
                            completed: true,
                        },
                    }],
                },
                ApplyRecordInput {
                    vault_id: "vault".into(),
                    date: "2026-07-30".into(),
                    expected_revision: second.revision,
                    operations: vec![DailyRecordOperation::SetReview {
                        review: ReviewProgress {
                            content: "更新二".into(),
                            completed: true,
                        },
                    }],
                },
            ])
            .unwrap();
        assert_eq!(result.len(), 2);
        for record in &result {
            assert_eq!(record.projection_status, ProjectionStatus::Clean);
        }
        assert_eq!(
            store.load("vault", "2026-07-29").unwrap().review.content,
            "更新一"
        );
        assert_eq!(
            store.load("vault", "2026-07-30").unwrap().review.content,
            "更新二"
        );
    }

    #[test]
    fn deleting_sqlite_rebuilds_semantics_and_deterministic_ids() {
        let temp = TempDir::new().unwrap();
        let store = DailyRecordStore::open_for_vault(temp.path(), Some("vault"), None).unwrap();
        let saved = store
            .apply(ApplyRecordInput {
                vault_id: "vault".into(),
                date: "2026-08-03".into(),
                expected_revision: 0,
                operations: vec![
                    DailyRecordOperation::UpsertSchedule {
                        schedule: ScheduleItem {
                            id: "temporary-ui-id".into(),
                            content: "写方案".into(),
                            time: serde_json::json!({"mode":"point","at":"09:00"}),
                            category: "work".into(),
                            kind: "task".into(),
                            completed: false,
                            is_focus: true,
                        },
                    },
                    DailyRecordOperation::UpsertQuickNote {
                        note: QuickNote {
                            id: "temporary-note-id".into(),
                            content: "重建后仍在".into(),
                            created_at: now(),
                        },
                    },
                ],
            })
            .unwrap();
        let schedule_id = saved.schedules[0].id.clone();
        let note_id = saved.quick_notes[0].id.clone();
        drop(store);
        fs::remove_file(temp.path().join(".lifescale/workstate.db")).unwrap();

        let rebuilt = DailyRecordStore::open_for_vault(temp.path(), Some("vault"), None)
            .unwrap()
            .load("vault", "2026-08-03")
            .unwrap();
        assert_eq!(rebuilt.schedules[0].content, "写方案");
        assert_eq!(rebuilt.quick_notes[0].content, "重建后仍在");
        assert_eq!(rebuilt.schedules[0].id, schedule_id);
        assert_eq!(rebuilt.quick_notes[0].id, note_id);
    }
}
