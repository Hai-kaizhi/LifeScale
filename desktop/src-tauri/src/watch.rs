//! Native change detection for vault files.
//!
//! `notify` is intentionally only an infrastructure adapter. Events are
//! coalesced and stabilized here, then re-emitted as generic
//! `lifescale://file-change` events. React owns all business decisions
//! (reload from the .md source of truth, refresh the tree, etc.).

use crate::error::{CapabilityError, CommandResult};
use crate::file_fingerprint::{fingerprint_for_bytes, FileFingerprint};
use crate::search::SearchState;
use crate::vault::VaultState;
use lifescale_core::{paths as core_paths, DailyRecordStore};
use notify::{
    event::{EventKind, ModifyKind},
    Config, Event, RecommendedWatcher, RecursiveMode, Watcher,
};
use serde::Serialize;
use std::{
    collections::HashMap,
    fs,
    path::{Path, PathBuf},
    sync::{
        atomic::{AtomicU64, Ordering},
        mpsc, Arc, Mutex,
    },
    thread,
    time::{Duration, Instant},
};
use tauri::{AppHandle, Emitter, Manager, State};

const QUIET_WINDOW: Duration = Duration::from_millis(150);
const STABLE_READ_GAP: Duration = Duration::from_millis(30);
const WRITE_RECEIPT_TTL: Duration = Duration::from_secs(10);

/// Generated-area directories ensured on retarget and seed-scanned for startup
/// reconciliation. v0.1.5: the watcher itself observes the whole vault root
/// (recursive) so user-created notes anywhere are picked up; internal state
/// under `.lifescale/` is filtered out in the worker.
const WATCH_ROOTS: &[&str] = &["我的记录/每日卡片", "我的记录/周报", "我的记录/月报"];

type WatchHealth = String;

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WatchStatus {
    pub health: WatchHealth,
    pub message: Option<String>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FileChange {
    pub path: String,
    pub kind: String,
    pub occurred_at: String,
    pub fingerprint: Option<FileFingerprint>,
    pub origin: String,
    pub mutation_id: Option<String>,
}

#[derive(Clone, Debug)]
struct WriteReceipt {
    fingerprint: FileFingerprint,
    mutation_id: Option<String>,
    registered_at: Instant,
}

#[derive(Clone, Debug)]
struct QueuedChange {
    path: PathBuf,
    kind: String,
}

pub struct WatchState {
    watcher: Mutex<Option<RecommendedWatcher>>,
    health: Mutex<WatchHealth>,
    message: Mutex<Option<String>>,
    generation: Arc<AtomicU64>,
    write_receipts: Mutex<HashMap<String, WriteReceipt>>,
}

impl WatchState {
    pub fn new() -> Self {
        Self {
            watcher: Mutex::new(None),
            health: Mutex::new("healthy".to_owned()),
            message: Mutex::new(None),
            generation: Arc::new(AtomicU64::new(0)),
            write_receipts: Mutex::new(HashMap::new()),
        }
    }
}

pub fn register_internal_write(
    state: &WatchState,
    relative_path: &str,
    fingerprint: FileFingerprint,
    mutation_id: Option<String>,
) {
    let path = relative_path.replace('\\', "/");
    state.write_receipts.lock().unwrap().insert(
        path,
        WriteReceipt {
            fingerprint,
            mutation_id,
            registered_at: Instant::now(),
        },
    );
}

fn classify_origin(
    state: &WatchState,
    path: &str,
    fingerprint: Option<&FileFingerprint>,
) -> (String, Option<String>) {
    let mut receipts = state.write_receipts.lock().unwrap();
    receipts.retain(|_, receipt| receipt.registered_at.elapsed() <= WRITE_RECEIPT_TTL);
    let Some(fingerprint) = fingerprint else {
        return ("unknown".into(), None);
    };
    let matches = receipts
        .get(path)
        .is_some_and(|receipt| receipt.fingerprint.content_hash == fingerprint.content_hash);
    if !matches {
        return ("external".into(), None);
    }
    let receipt = receipts.remove(path).expect("matching receipt exists");
    ("lifescale".into(), receipt.mutation_id)
}

impl Default for WatchState {
    fn default() -> Self {
        Self::new()
    }
}

pub fn retarget(
    app: &AppHandle,
    state: &VaultState,
    watch_state: &WatchState,
) -> CommandResult<()> {
    let generation = watch_state.generation.fetch_add(1, Ordering::SeqCst) + 1;
    let Some(vault) = state.current_vault_info().map_err(|_| {
        CapabilityError::new(
            "vault_registry_failed",
            "仓库状态读取失败",
            "无法确定当前文档库。",
            "请重新打开文档库。",
            true,
        )
    })?
    else {
        *watch_state.watcher.lock().unwrap() = None;
        set_healthy(watch_state);
        return Ok(());
    };
    let root = PathBuf::from(&vault.path);
    let daily_store =
        DailyRecordStore::open_for_vault(&root, Some(&vault.id), Some(state.install_device_id()))
            .ok();
    let active_vault_id = vault.id.clone();
    // Ensure all managed roots exist (created lazily; missing ones are skipped).
    for sub in WATCH_ROOTS {
        let _ = fs::create_dir_all(root.join(sub));
    }
    // File changes use one generic event contract. Daily files are parsed into
    // the derivative cache before publication; the frontend then decides
    // whether a clean editor can absorb the version or needs conflict UI.
    let (tx, rx) = mpsc::channel::<notify::Result<Event>>();
    let mut watcher = RecommendedWatcher::new(
        move |result| {
            let _ = tx.send(result);
        },
        Config::default(),
    )
    .map_err(|_| CapabilityError::watch_interrupted())?;
    let mut any_watched = false;
    // Watch the whole vault root recursively so user-created notes (anywhere
    // under the vault, not just a fixed knowledge dir) are picked up, alongside
    // the generated docs. `.lifescale/` noise is filtered in the worker.
    if watcher.watch(&root, RecursiveMode::Recursive).is_ok() {
        any_watched = true;
    }
    if !any_watched {
        set_degraded(
            watch_state,
            "permission_denied",
            CapabilityError::watch_permission_denied(),
        );
        return Ok(());
    }
    let app_handle = app.clone();
    let app_for_origin = app.clone();
    let active_generation = Arc::clone(&watch_state.generation);
    // The worker accesses the search index through the `AppHandle`'s managed
    // state (`SearchState` is `'static`), so no borrowed reference escapes the
    // function and the thread is `Send`.
    let app_for_search = app.clone();
    thread::spawn(move || {
        let mut pending: HashMap<PathBuf, (String, Instant)> = HashMap::new();
        // Seed an initial scan so a re-target verifies drift since the last run.
        for sub in WATCH_ROOTS {
            enqueue_scan(&root.join(sub), &root, &mut pending);
        }
        loop {
            if active_generation.load(Ordering::SeqCst) != generation {
                break;
            }
            match rx.recv_timeout(Duration::from_millis(50)) {
                Ok(Ok(event)) => {
                    for change in translate(&event, &root) {
                        // Drop internal-state churn (workstate.db writes, search
                        // index, backups) — only user-visible docs are tracked.
                        let relative = slash_path(&change.path);
                        if !is_syncable_relative(&relative) {
                            continue;
                        }
                        pending.insert(change.path, (change.kind, Instant::now()));
                    }
                }
                Ok(Err(_)) => {
                    emit_watch_interrupted(&app_handle);
                    break;
                }
                Err(mpsc::RecvTimeoutError::Disconnected) => break,
                Err(mpsc::RecvTimeoutError::Timeout) => {}
            }
            let ready = pending
                .iter()
                .filter(|(_, (_, seen))| seen.elapsed() >= QUIET_WINDOW)
                .map(|(path, _)| path.clone())
                .collect::<Vec<_>>();
            for path in ready {
                let Some((kind, _)) = pending.remove(&path) else {
                    continue;
                };
                if active_generation.load(Ordering::SeqCst) != generation {
                    return;
                }
                let relative = slash_path(&path);
                let absolute = root.join(&path);
                let fingerprint = if kind == "deleted" || absolute.is_dir() {
                    None
                } else {
                    match stable_fingerprint(&absolute) {
                        Some(fingerprint) => Some(fingerprint),
                        None => {
                            pending.insert(path, (kind, Instant::now()));
                            continue;
                        }
                    }
                };
                let (origin, mutation_id) = app_for_origin
                    .try_state::<WatchState>()
                    .map(|state| classify_origin(state.inner(), &relative, fingerprint.as_ref()))
                    .unwrap_or_else(|| ("unknown".into(), None));
                // The event is published only after the changed daily file has
                // been parsed into its derivative cache. Consumers therefore
                // never observe a new fingerprint paired with stale SQLite.
                if origin == "external" && kind != "deleted" {
                    refresh_daily_cache(
                        daily_store.as_ref(),
                        &active_vault_id,
                        &relative,
                        fingerprint.as_ref(),
                    );
                }
                let raw = FileChange {
                    path: relative.clone(),
                    kind: kind.clone(),
                    occurred_at: chrono::Local::now().to_rfc3339(),
                    fingerprint,
                    origin,
                    mutation_id,
                };
                let _ = app_handle.emit("lifescale://file-change", raw);
                // Search incremental update (R-023-5/6): route every in-scope
                // change to the search index regardless of directory.
                if let Some(search) = app_for_search.try_state::<SearchState>() {
                    apply_search_change(search.inner(), &root, &relative, &kind);
                }
            }
        }
    });
    *watch_state.watcher.lock().unwrap() = Some(watcher);
    set_healthy(watch_state);
    Ok(())
}

fn refresh_daily_cache(
    store: Option<&DailyRecordStore>,
    vault_id: &str,
    relative: &str,
    fingerprint: Option<&FileFingerprint>,
) {
    let Some(store) = store else {
        return;
    };
    let normalized = relative.replace('\\', "/");
    let prefix = format!("{}/", core_paths::DAILY_DIR.trim_end_matches('/'));
    if !normalized.starts_with(&prefix) || !normalized.ends_with(".md") {
        return;
    }
    let Some(date) = Path::new(&normalized)
        .file_stem()
        .and_then(|value| value.to_str())
    else {
        return;
    };
    if let Some(fingerprint) = fingerprint {
        let _ = store.refresh_cache_from_file_with_fingerprint(
            vault_id,
            date,
            fingerprint.mtime_millis,
            &fingerprint.content_hash,
        );
    } else {
        let _ = store.refresh_cache_from_file(vault_id, date);
    }
}

/// Apply a single stabilized file change to the search index (R-023-5/6).
/// No-op if the path is out of scope or the index is not loaded; never fails
/// the watcher (R-023-9 isolation).
fn apply_search_change(state: &SearchState, root: &Path, relative: &str, kind: &str) {
    let Ok(guard) = state.inner_ref().lock() else {
        return;
    };
    let Some(index) = guard.as_ref() else {
        return;
    };
    // watcher 会发布全部业务文件；搜索索引仍只接受自身支持的文本范围。
    if lifescale_search::scope::classify(relative).is_none() && kind != "deleted" {
        return;
    }
    match kind {
        "deleted" => {
            let _ = index.delete(relative);
        }
        _ => {
            let _ = index.upsert(root, relative);
        }
    }
}

fn enqueue_scan(
    subdir: &Path,
    vault_root: &Path,
    pending: &mut HashMap<PathBuf, (String, Instant)>,
) {
    fn visit(base: &Path, directory: &Path, pending: &mut HashMap<PathBuf, (String, Instant)>) {
        let Ok(entries) = fs::read_dir(directory) else {
            return;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                visit(base, &path, pending);
            } else if is_markdown(&path) {
                if let Ok(relative) = path.strip_prefix(base) {
                    pending.insert(
                        relative.to_path_buf(),
                        ("modified".into(), Instant::now() - QUIET_WINDOW),
                    );
                }
            }
        }
    }
    if subdir.is_dir() {
        visit(vault_root, subdir, pending);
    }
}

fn translate(event: &Event, root: &Path) -> Vec<QueuedChange> {
    let kinds = match event.kind {
        EventKind::Create(_) => vec!["created"; event.paths.len()],
        EventKind::Remove(_) => vec!["deleted"; event.paths.len()],
        EventKind::Modify(ModifyKind::Name(_)) if event.paths.len() >= 2 => {
            vec!["deleted", "created"]
        }
        EventKind::Modify(_) => vec!["modified"; event.paths.len()],
        _ => return Vec::new(),
    };
    event
        .paths
        .iter()
        .zip(kinds)
        // Decide what to keep. The knowledge sidebar mirrors the whole vault
        // tree, so directory events matter too — not just `.md` files.
        //
        // - For "deleted" events the target no longer exists on disk, so we
        //   can't query its type; keep all of them (a removed folder or file
        //   changes the tree, and the frontend reload is idempotent).
        // - For "created"/"modified" events the target exists；目录、图片、附件和
        //   未知二进制都属于活动知识库，必须进入同一事件流。
        .filter(|(path, kind)| *kind == "deleted" || path.is_dir() || path.is_file())
        .filter_map(|(path, kind)| {
            path.strip_prefix(root).ok().map(|relative| QueuedChange {
                path: relative.to_path_buf(),
                kind: kind.into(),
            })
        })
        .collect()
}

fn stable_fingerprint(path: &Path) -> Option<FileFingerprint> {
    // Directories have no byte content to stabilize — their existence is the
    // signal. `fs::read` on a directory errors on Windows, which previously
    // caused folder events to be deferred indefinitely; skip the read-compare.
    for attempt in 0..5 {
        let first = fs::read(path);
        thread::sleep(STABLE_READ_GAP);
        let second = fs::read(path);
        if let (Ok(first), Ok(second)) = (&first, &second) {
            if first == second {
                return fingerprint_for_bytes(path, second).ok();
            }
        }
        thread::sleep(Duration::from_millis(30 * (1 << attempt)));
    }
    None
}

fn is_markdown(path: &Path) -> bool {
    path.extension()
        .and_then(|extension| extension.to_str())
        .is_some_and(|extension| extension.eq_ignore_ascii_case("md"))
}

fn is_syncable_relative(relative: &str) -> bool {
    let normalized = relative.replace('\\', "/");
    if normalized.is_empty() {
        return false;
    }
    let segments = normalized.split('/').collect::<Vec<_>>();
    if segments.iter().any(|segment| {
        segment.is_empty()
            || segment.starts_with('.')
            || matches!(*segment, ".lifescale" | ".git" | ".obsidian")
    }) {
        return false;
    }
    let name = segments.last().copied().unwrap_or_default();
    !(name.ends_with(".tmp")
        || name.ends_with(".lock")
        || name.ends_with(".swp")
        || name.ends_with(".lck")
        || name.starts_with("~$"))
}

fn slash_path(path: &Path) -> String {
    path.to_string_lossy().replace('\\', "/")
}

fn set_healthy(state: &WatchState) {
    *state.health.lock().unwrap() = "healthy".into();
    *state.message.lock().unwrap() = None;
}

fn set_degraded(state: &WatchState, health: &str, error: CapabilityError) {
    *state.watcher.lock().unwrap() = None;
    *state.health.lock().unwrap() = health.into();
    *state.message.lock().unwrap() = Some(format!("{}，{}", error.title, error.message));
}

fn emit_watch_interrupted(app: &AppHandle) {
    let _ = app.emit(
        "lifescale://watch-status",
        WatchStatus {
            health: "interrupted".into(),
            message: Some("文件变更监听已中断".into()),
        },
    );
}

#[tauri::command]
pub fn get_watch_status(state: State<'_, WatchState>) -> CommandResult<WatchStatus> {
    Ok(WatchStatus {
        health: state.health.lock().unwrap().clone(),
        message: state.message.lock().unwrap().clone(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use notify::event::{CreateKind, RenameMode};
    use tempfile::tempdir;

    #[test]
    fn translates_relative_daily_path() {
        let vault = tempdir().unwrap();
        let root = vault.path().to_path_buf();
        let path = root.join("我的记录/每日卡片/2026/07/2026-07-30.md");
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, "# daily").unwrap();
        let mut event = Event::new(EventKind::Create(CreateKind::File));
        event.paths = vec![path];
        let changes = translate(&event, &root);
        assert_eq!(
            slash_path(&changes[0].path),
            "我的记录/每日卡片/2026/07/2026-07-30.md"
        );
    }

    #[test]
    fn rename_keeps_old_and_new_paths() {
        let vault = tempdir().unwrap();
        let root = vault.path().to_path_buf();
        fs::create_dir_all(root.join("我的笔记")).unwrap();
        fs::write(root.join("我的笔记/new.md"), "# new").unwrap();
        let mut event = Event::new(EventKind::Modify(ModifyKind::Name(RenameMode::Both)));
        event.paths = vec![root.join("我的笔记/old.md"), root.join("我的笔记/new.md")];
        let changes = translate(&event, &root);
        assert_eq!(changes.len(), 2);
        assert_eq!(changes[0].kind, "deleted");
        assert_eq!(changes[1].kind, "created");
    }

    #[test]
    fn translates_binary_files_and_directories() {
        let vault = tempdir().unwrap();
        let root = vault.path().to_path_buf();
        let directory = root.join("assets");
        fs::create_dir_all(&directory).unwrap();
        let binary = directory.join("photo.png");
        fs::write(&binary, [0_u8, 1, 2, 3]).unwrap();

        let mut event = Event::new(EventKind::Create(CreateKind::Any));
        event.paths = vec![directory, binary];
        let changes = translate(&event, &root);

        assert_eq!(changes.len(), 2);
        assert_eq!(slash_path(&changes[0].path), "assets");
        assert_eq!(slash_path(&changes[1].path), "assets/photo.png");
    }

    #[test]
    fn syncable_filter_keeps_business_files_and_excludes_runtime_artifacts() {
        assert!(is_syncable_relative("assets/photo.png"));
        assert!(is_syncable_relative("附件/资料.bin"));
        assert!(!is_syncable_relative(".lifescale/sync.db"));
        assert!(!is_syncable_relative(".obsidian/workspace.json"));
        assert!(!is_syncable_relative("notes/draft.tmp"));
        assert!(!is_syncable_relative("notes/~$office.docx"));
    }

    #[test]
    fn write_receipt_matches_hash_and_returns_mutation_id() {
        let state = WatchState::new();
        let fingerprint = FileFingerprint {
            mtime_millis: 42,
            content_hash: "abc".into(),
        };
        register_internal_write(
            &state,
            "notes/a.md",
            fingerprint.clone(),
            Some("mutation-1".into()),
        );
        let classified = classify_origin(&state, "notes/a.md", Some(&fingerprint));
        assert_eq!(classified, ("lifescale".into(), Some("mutation-1".into())));
    }

    #[test]
    fn same_mtime_with_different_hash_is_external() {
        let state = WatchState::new();
        register_internal_write(
            &state,
            "notes/a.md",
            FileFingerprint {
                mtime_millis: 42,
                content_hash: "old".into(),
            },
            None,
        );
        let classified = classify_origin(
            &state,
            "notes/a.md",
            Some(&FileFingerprint {
                mtime_millis: 42,
                content_hash: "new".into(),
            }),
        );
        assert_eq!(classified.0, "external");
    }
}
