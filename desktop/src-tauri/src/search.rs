//! Local full-text search adapter (R-023 / R-024).
//!
//! Bridges the platform-agnostic `lifescale_search` crate to Tauri commands.
//! Mirrors the two-layer pattern used by every other adapter: a pure `*_logic`
//! function that takes `&SearchState`/`&VaultState` (unit-testable without
//! Tauri) plus a thin `#[tauri::command]` wrapper.
//!
//! Invariants honoured here (R-023-8 / G-5): no command in this module writes
//! to a source `.md` file. `open_original` reads the file to validate location;
//! `upsert/delete/move` only touch the derivative index under `.lifescale/`.

use crate::error::{CapabilityError, CommandResult};
use crate::vault::VaultState;
use lifescale_search::{ContentType, IndexPhase, IndexStatus, SearchHit, SearchIndex};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};
use tauri::{AppHandle, Emitter, Manager, State};

const SEARCH_STATUS_EVENT: &str = "lifescale://search-status";

/// Thread-safe holder for the current vault's search index. On vault switch
/// the old index is dropped and a new one is opened/built (R-023-13).
pub struct SearchState {
    inner: Mutex<Option<SearchIndex>>,
}

impl SearchState {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(None),
        }
    }

    fn lock(&self) -> CommandResult<MutexGuard<'_, Option<SearchIndex>>> {
        self.inner
            .lock()
            .map_err(|_| CapabilityError::search_query_failed())
    }

    /// Borrow the inner mutex so the file-watcher worker (in `watch.rs`) can
    /// apply incremental updates without going through a Tauri command.
    pub fn inner_ref(&self) -> &Mutex<Option<SearchIndex>> {
        &self.inner
    }

    /// Replace the active index, returning the previous one (dropped by caller).
    pub fn replace(&self, index: SearchIndex) {
        if let Ok(mut guard) = self.inner.lock() {
            *guard = Some(index);
        }
    }

    /// Drop the active index (used when leaving a vault).
    pub fn clear(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            *guard = None;
        }
    }

    /// Emit the current status over the Tauri event bus so the UI reflects
    /// index lifecycle changes (building/ready/partial/rebuilding/unavailable).
    #[allow(dead_code)]
    pub fn emit_status(&self, app: &AppHandle) {
        let status = self
            .lock()
            .ok()
            .and_then(|guard| guard.as_ref().map(SearchIndex::status))
            .unwrap_or_default();
        let _ = app.emit(SEARCH_STATUS_EVENT, status);
    }
}

impl Default for SearchState {
    fn default() -> Self {
        Self::new()
    }
}

// -- Domain types mirroring `src/domain/model.ts` ----------------------------

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SearchHitDto {
    pub relative_path: String,
    pub title: String,
    pub file_name: String,
    pub content_type: String,
    pub content_type_label: String,
    pub mtime_millis: i64,
    pub snippet: Vec<lifescale_search::SnippetFragment>,
    pub source_label: String,
}

impl From<SearchHit> for SearchHitDto {
    fn from(hit: SearchHit) -> Self {
        let label = ct_label(hit.content_type).to_owned();
        let source_label = source_label_for(hit.content_type, &hit.relative_path);
        SearchHitDto {
            relative_path: hit.relative_path,
            title: hit.title,
            file_name: hit.file_name,
            content_type: ct_key(hit.content_type).to_owned(),
            content_type_label: label,
            mtime_millis: hit.mtime_millis,
            snippet: hit.snippet,
            source_label,
        }
    }
}

#[derive(Clone, Debug, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum OpenOriginalOutcome {
    Opened {
        relative_path: String,
        content_type: String,
        match_text: String,
    },
    Updated {
        relative_path: String,
        content_type: String,
    },
    Missing,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct QueryInput {
    // `vault_id` is part of the API contract (the frontend always passes the
    // active vault id) even though the search index is already scoped to the
    // active vault server-side.
    #[allow(dead_code)]
    pub vault_id: String,
    pub keyword: String,
    pub limit: Option<usize>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OpenOriginalInput {
    pub vault_id: String,
    pub relative_path: String,
    pub match_snippet: Option<String>,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RebuildInput {
    pub vault_id: String,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StatusInput {
    #[allow(dead_code)]
    pub vault_id: String,
}

// =========================================================================
// retarget (open-or-build on vault activation; R-023-4 / R-023-13)
// =========================================================================

/// Open the existing index for the current vault, or build one if none exists.
/// Runs synchronously on the calling thread; the UI shows a building status via
/// the event bus while a full rebuild runs in the background (`search_rebuild`).
pub fn retarget(app: &AppHandle, vault: &VaultState, search: &SearchState) -> CommandResult<()> {
    let root = vault.current_root()?;
    match SearchIndex::open_or_build(&root) {
        Ok((index, report)) => {
            let mut status = index.status();
            if report.failed > 0 {
                status.phase = IndexPhase::Partial;
                status.failed_count = report.failed;
                status.message = Some(format!("部分文件未能加入索引：{} 个", report.failed));
            }
            index.set_status(status.clone());
            search.replace(index);
            let _ = app.emit(SEARCH_STATUS_EVENT, status);
        }
        Err(_) => {
            // Could not build an index at all: mark unavailable but never block
            // the rest of the app (R-023-11 — search entry stays visible).
            search.clear();
            let _ = app.emit(SEARCH_STATUS_EVENT, IndexStatus::default());
        }
    }
    Ok(())
}

// =========================================================================
// logic (pure, testable)
// =========================================================================

pub fn search_status_logic(
    search: &SearchState,
    _input: &StatusInput,
) -> CommandResult<IndexStatus> {
    let guard = search.lock()?;
    match guard.as_ref() {
        Some(index) => Ok(index.status()),
        None => Ok(IndexStatus::default()),
    }
}

pub fn search_query_logic(
    search: &SearchState,
    input: &QueryInput,
) -> CommandResult<Vec<SearchHitDto>> {
    let trimmed = input.keyword.trim();
    if trimmed.is_empty() {
        // R-024-3: empty keyword returns no hits; the UI also blocks dispatch.
        return Ok(Vec::new());
    }
    let guard = search.lock()?;
    let Some(index) = guard.as_ref() else {
        return Err(CapabilityError::search_index_unavailable());
    };
    let status = index.status();
    if !status.is_queryable() {
        // R-024-13: building-without-prior-index or unavailable blocks queries.
        if status.phase == IndexPhase::Building {
            return Err(CapabilityError::search_index_building());
        }
        return Err(CapabilityError::search_index_unavailable());
    }
    index
        .query(trimmed, input.limit)
        .map(|hits| hits.into_iter().map(SearchHitDto::from).collect())
        .map_err(|_| CapabilityError::search_query_failed())
}

pub fn search_open_original_logic(
    vault: &VaultState,
    search: &SearchState,
    input: &OpenOriginalInput,
) -> CommandResult<OpenOriginalOutcome> {
    let root = vault.root_for(&input.vault_id)?;
    // Anti-traversal: anchor under the vault root, strip `..`.
    let abs = resolve_within_vault(&root, &input.relative_path);
    if !abs.exists() {
        // R-024-12: the source file is gone → drop the stale index entry.
        if let Ok(guard) = search.lock() {
            if let Some(index) = guard.as_ref() {
                let _ = index.delete(&input.relative_path);
            }
        }
        return Ok(OpenOriginalOutcome::Missing);
    }
    let content_type = lifescale_search::scope::classify(&input.relative_path)
        .map(ct_key)
        .unwrap_or("knowledge_note")
        .to_owned();
    // R-024-10/11: check whether the captured match text still exists.
    let source = std::fs::read_to_string(&abs).unwrap_or_default();
    let match_text = input.match_snippet.clone().unwrap_or_default();
    let still_present = !match_text.is_empty() && source.contains(match_text.as_str());
    if still_present {
        Ok(OpenOriginalOutcome::Opened {
            relative_path: input.relative_path.clone(),
            content_type,
            match_text,
        })
    } else {
        // Position invalid but file exists → open the latest (R-024-11).
        Ok(OpenOriginalOutcome::Updated {
            relative_path: input.relative_path.clone(),
            content_type,
        })
    }
}

// =========================================================================
// helpers
// =========================================================================

fn ct_key(ct: ContentType) -> &'static str {
    match ct {
        ContentType::DailyCard => "daily_card",
        ContentType::KnowledgeNote => "knowledge_note",
        ContentType::WeeklyReport => "weekly_report",
        ContentType::MonthlyReport => "monthly_report",
    }
}

fn ct_label(ct: ContentType) -> &'static str {
    ct.label()
}

fn source_label_for(ct: ContentType, relative_path: &str) -> String {
    match ct {
        ContentType::DailyCard => {
            date_from_daily_path(relative_path).unwrap_or_else(|| relative_path.to_owned())
        }
        _ => relative_path.to_owned(),
    }
}

/// Resolve a vault-relative path, rejecting traversal (mirrors
/// `card::resolve_artifact`). Kept local so the search module stays decoupled
/// from the daily-card module's internals.
fn resolve_within_vault(root: &std::path::Path, relative: &str) -> PathBuf {
    use std::path::{Component, Path};
    let normalized = relative.replace('\\', "/");
    let mut safe = PathBuf::new();
    for component in Path::new(&normalized).components() {
        if let Component::Normal(part) = component {
            safe.push(part);
        }
    }
    root.join(safe)
}

/// Parse a `YYYY/MM/YYYY-MM-DD.md` daily path into a display date.
fn date_from_daily_path(relative: &str) -> Option<String> {
    let name = relative.rsplit('/').next()?;
    for window_start in 0..=name.len().saturating_sub(10) {
        let candidate = &name[window_start..window_start + 10];
        if candidate.len() == 10
            && candidate.as_bytes()[4] == b'-'
            && candidate.as_bytes()[7] == b'-'
            && candidate[0..4].parse::<i32>().is_ok()
        {
            return Some(candidate.to_owned());
        }
    }
    None
}

// =========================================================================
// Tauri commands
// =========================================================================

#[tauri::command]
pub fn search_get_status_cmd(
    state: State<'_, SearchState>,
    input: StatusInput,
) -> CommandResult<IndexStatus> {
    search_status_logic(state.inner(), &input)
}

#[tauri::command]
pub fn search_query_cmd(
    state: State<'_, SearchState>,
    input: QueryInput,
) -> CommandResult<Vec<SearchHitDto>> {
    search_query_logic(state.inner(), &input)
}

#[tauri::command]
pub async fn search_rebuild_cmd(
    app: AppHandle,
    vault_state: State<'_, VaultState>,
    search_state: State<'_, SearchState>,
    input: RebuildInput,
) -> CommandResult<IndexStatus> {
    let root = vault_state.root_for(&input.vault_id)?;
    // Mark rebuilding so the UI shows a stale-results notice (R-024-15); the
    // prior index, if any, keeps serving queries until the swap.
    {
        let guard = search_state.lock()?;
        if let Some(index) = guard.as_ref() {
            if index.status().phase != IndexPhase::Unavailable {
                index.set_phase(IndexPhase::Rebuilding);
            }
        }
    }
    let _ = app.emit(
        SEARCH_STATUS_EVENT,
        rebuilding_or_building_status(search_state.inner()),
    );
    // Snapshot the status to return now (before the rebuild completes).
    let current = search_status_logic(
        search_state.inner(),
        &StatusInput {
            vault_id: input.vault_id.clone(),
        },
    )?;
    // Run the rebuild on a background thread. The thread accesses the shared
    // `SearchState` through the `AppHandle` (Tauri state is `'static`), so no
    // borrowed reference escapes the command. The active index keeps serving
    // until the swap completes.
    let app_for_thread = app.clone();
    std::thread::spawn(move || {
        let search = match app_for_thread.try_state::<SearchState>() {
            Some(s) => s,
            None => return,
        };
        match SearchIndex::build_full_scan(&root) {
            Ok(report) => match SearchIndex::open(&root) {
                Ok(index) => {
                    let mut status = index.status();
                    if report.failed > 0 {
                        status.phase = IndexPhase::Partial;
                        status.failed_count = report.failed;
                        status.message =
                            Some(format!("部分文件未能加入索引：{} 个", report.failed));
                    } else {
                        status.phase = IndexPhase::Ready;
                    }
                    index.set_status(status.clone());
                    search.inner().replace(index);
                    let _ = app_for_thread.emit(SEARCH_STATUS_EVENT, status);
                }
                Err(_) => mark_unavailable(search.inner(), &app_for_thread),
            },
            Err(_) => mark_unavailable(search.inner(), &app_for_thread),
        }
    });
    Ok(current)
}

#[tauri::command]
pub fn search_open_original_cmd(
    vault_state: State<'_, VaultState>,
    search_state: State<'_, SearchState>,
    input: OpenOriginalInput,
) -> CommandResult<OpenOriginalOutcome> {
    search_open_original_logic(vault_state.inner(), search_state.inner(), &input)
}

fn rebuilding_or_building_status(search: &SearchState) -> IndexStatus {
    if let Ok(guard) = search.lock() {
        if let Some(index) = guard.as_ref() {
            return index.status();
        }
    }
    IndexStatus {
        phase: IndexPhase::Building,
        ..IndexStatus::default()
    }
}

fn mark_unavailable(search: &SearchState, app: &AppHandle) {
    search.clear();
    let _ = app.emit(SEARCH_STATUS_EVENT, IndexStatus::default());
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vault::VaultState;
    use lifescale_search::SearchIndex;
    use std::fs;
    use std::path::Path;
    use tempfile::tempdir;

    fn make_vault(root: &Path) -> VaultState {
        let reg = root.join(".lifescale").join("registry-test.json");
        VaultState::for_test_with_current(reg, "vault-1", root)
    }

    #[test]
    fn open_original_outcome_serializes_camel_case_fields() {
        // Regression guard: the frontend reads `relativePath` / `contentType`
        // / `matchText` (camelCase). A `snake_case` rename_all here would
        // silently serialize them as `relative_path` etc., the frontend would
        // read `undefined`, and `open_document_cmd` would be asked to open the
        // literal path "undefined" → document_read_failed.
        let opened = OpenOriginalOutcome::Opened {
            relative_path: "notes/x.md".into(),
            content_type: "knowledge_note".into(),
            match_text: "kw".into(),
        };
        let json = serde_json::to_value(&opened).unwrap();
        assert_eq!(json["kind"], "opened");
        assert_eq!(json["relativePath"], "notes/x.md");
        assert_eq!(json["contentType"], "knowledge_note");
        assert_eq!(json["matchText"], "kw");
        // The snake_case keys must NOT be present.
        assert!(json.get("relative_path").is_none());
        assert!(json.get("content_type").is_none());
        let updated = OpenOriginalOutcome::Updated {
            relative_path: "notes/y.md".into(),
            content_type: "weekly_report".into(),
        };
        let json = serde_json::to_value(&updated).unwrap();
        assert_eq!(json["kind"], "updated");
        assert_eq!(json["relativePath"], "notes/y.md");
        let missing = OpenOriginalOutcome::Missing;
        let json = serde_json::to_value(&missing).unwrap();
        assert_eq!(json["kind"], "missing");
    }

    fn seed(root: &Path, relative: &str, body: &str) {
        let abs = root.join(relative);
        if let Some(parent) = abs.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(abs, body).unwrap();
    }

    fn open_or_build_search(root: &Path) -> SearchIndex {
        let (idx, _) = SearchIndex::open_or_build(root).expect("open_or_build");
        idx
    }

    #[test]
    fn query_returns_dto_with_label_and_source() {
        let root = tempdir().unwrap();
        seed(
            root.path(),
            "我的记录/每日卡片/2026/07/2026-07-30.md",
            "# 今日\n重点内容\n",
        );
        let idx = open_or_build_search(root.path());
        let search = SearchState::new();
        search.replace(idx);
        let out = search_query_logic(
            &search,
            &QueryInput {
                vault_id: "vault-1".into(),
                keyword: "重点".into(),
                limit: None,
            },
        )
        .unwrap();
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].content_type, "daily_card");
        assert_eq!(out[0].content_type_label, "每日卡片");
        assert_eq!(out[0].source_label, "2026-07-30");
    }

    #[test]
    fn empty_keyword_returns_empty_without_error() {
        let root = tempdir().unwrap();
        seed(root.path(), "notes/x.md", "# x\n内容\n");
        let idx = open_or_build_search(root.path());
        let search = SearchState::new();
        search.replace(idx);
        let out = search_query_logic(
            &search,
            &QueryInput {
                vault_id: "vault-1".into(),
                keyword: "   ".into(),
                limit: None,
            },
        )
        .unwrap();
        assert!(out.is_empty());
    }

    #[test]
    fn missing_index_returns_unavailable_error() {
        let search = SearchState::new(); // no index set
        let err = search_query_logic(
            &search,
            &QueryInput {
                vault_id: "vault-1".into(),
                keyword: "任何".into(),
                limit: None,
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "search_index_unavailable");
    }

    #[test]
    fn open_original_returns_missing_when_file_gone() {
        let root = tempdir().unwrap();
        seed(root.path(), "notes/orig.md", "# 原\n原文标记\n");
        let idx = open_or_build_search(root.path());
        let search = SearchState::new();
        search.replace(idx);
        let vault = make_vault(root.path());
        fs::remove_file(root.path().join("notes/orig.md")).unwrap();
        let outcome = search_open_original_logic(
            &vault,
            &search,
            &OpenOriginalInput {
                vault_id: "vault-1".into(),
                relative_path: "notes/orig.md".into(),
                match_snippet: Some("原文标记".into()),
            },
        )
        .unwrap();
        assert!(matches!(outcome, OpenOriginalOutcome::Missing));
        // The stale index entry was cleaned.
        let out = search_query_logic(
            &search,
            &QueryInput {
                vault_id: "vault-1".into(),
                keyword: "原文标记".into(),
                limit: None,
            },
        )
        .unwrap();
        assert!(out.is_empty());
    }

    #[test]
    fn open_original_returns_opened_when_match_present() {
        let root = tempdir().unwrap();
        seed(root.path(), "notes/orig.md", "# 原\n这里有原文标记可定位\n");
        let idx = open_or_build_search(root.path());
        let search = SearchState::new();
        search.replace(idx);
        let vault = make_vault(root.path());
        let outcome = search_open_original_logic(
            &vault,
            &search,
            &OpenOriginalInput {
                vault_id: "vault-1".into(),
                relative_path: "notes/orig.md".into(),
                match_snippet: Some("原文标记".into()),
            },
        )
        .unwrap();
        match outcome {
            OpenOriginalOutcome::Opened { match_text, .. } => {
                assert_eq!(match_text, "原文标记");
            }
            _ => panic!("expected opened"),
        }
    }

    #[test]
    fn open_original_returns_updated_when_match_moved() {
        let root = tempdir().unwrap();
        seed(root.path(), "notes/orig.md", "# 原\n旧位置标记\n");
        let idx = open_or_build_search(root.path());
        let search = SearchState::new();
        search.replace(idx);
        let vault = make_vault(root.path());
        // File still exists but the matched snippet no longer appears.
        fs::write(root.path().join("notes/orig.md"), "# 原\n内容已改写\n").unwrap();
        let outcome = search_open_original_logic(
            &vault,
            &search,
            &OpenOriginalInput {
                vault_id: "vault-1".into(),
                relative_path: "notes/orig.md".into(),
                match_snippet: Some("旧位置标记".into()),
            },
        )
        .unwrap();
        assert!(matches!(outcome, OpenOriginalOutcome::Updated { .. }));
    }

    #[test]
    fn search_path_round_trips_through_document_open() {
        // Reproduces the frontend flow: a search hit's relativePath must be
        // openable by the generic document opener at the exact same path. This
        // guards against any path mangling between index storage and the doc
        // opener (the "文档读取失败" symptom when it breaks).
        let root = tempdir().unwrap();
        seed(
            root.path(),
            "review/week/周报-W31-2026.md",
            "# 周报\n重点回顾内容\n",
        );
        let idx = open_or_build_search(root.path());
        let search = SearchState::new();
        search.replace(idx);
        let vault = make_vault(root.path());
        // 1. Query returns the stored relative path.
        let hits = search_query_logic(
            &search,
            &QueryInput {
                vault_id: "vault-1".into(),
                keyword: "重点".into(),
                limit: None,
            },
        )
        .unwrap();
        assert_eq!(hits.len(), 1);
        let stored_path = hits[0].relative_path.clone();
        // 2. openOriginal confirms the file exists at that path.
        let outcome = search_open_original_logic(
            &vault,
            &search,
            &OpenOriginalInput {
                vault_id: "vault-1".into(),
                relative_path: stored_path.clone(),
                match_snippet: Some("重点".into()),
            },
        )
        .unwrap();
        assert!(matches!(outcome, OpenOriginalOutcome::Opened { .. }));
        // 3. The document opener must read the same path without error. This is
        //    the exact call the frontend DocumentWorkspace makes after navigate.
        let opened = crate::document::open_document_logic(
            &vault,
            &crate::document::OpenInput {
                vault_id: "vault-1".into(),
                r#ref: crate::document::DocumentRef {
                    path: stored_path,
                    kind: "weekly_report".into(),
                },
            },
        );
        assert!(opened.is_ok(), "document open failed: {:?}", opened.err());
        assert!(opened.unwrap().source.contains("重点"));
    }
}
