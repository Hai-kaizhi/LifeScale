//! Markdown document adapter: implements `MarkdownDocumentPort` over the
//! local filesystem. Daily cards are opened here but their saves pass through
//! the structured daily-record command so template validation and file-first
//! mutation stay atomic. Knowledge notes and generated reports save directly:
//! the user's source is written verbatim, so unknown Markdown
//! extensions and active content survive a save unchanged (R-026).
//!
//! Data truth source: the `.md` file itself. The document `revision` is the
//! file mtime remains a compatibility revision, while `{mtime, contentHash}`
//! is the authoritative optimistic-concurrency fingerprint.

use crate::card::resolve_artifact;
use crate::error::{CapabilityError, CommandResult};
use crate::file_fingerprint::{fingerprint_for_bytes, fingerprint_for_path, FileFingerprint};
use crate::vault::VaultState;
use crate::watch::{register_internal_write, WatchState};
use serde::{Deserialize, Serialize};
use std::{fs, path::Path};
use tauri::State;

// -- Domain types mirroring `src/domain/model.ts` ----------------------------

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentRef {
    pub path: String,
    pub kind: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum MarkdownModePolicy {
    WysiwygAllowed,
    SourceRequired,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MarkdownDocument {
    pub r#ref: DocumentRef,
    pub title: String,
    pub source: String,
    pub revision: u64,
    pub fingerprint: FileFingerprint,
    pub mode_policy: MarkdownModePolicy,
    pub protected_source_count: u32,
    pub writable: bool,
}

/// `SaveDocumentOutcome` — a three-way union. `external_conflict` and
/// `unsafe_roundtrip` are returned as `Ok` variants (contract-critical: the
/// UI dispatches on `kind` rather than treating them as errors).
///
/// `UnsafeRoundtrip` is part of the contract (the UI must handle it and serde
/// must round-trip it) but is not produced by this adapter: we write the
/// editor's source verbatim with no AST transformation, so a save can never
/// destroy protected content. The variant is retained for contract fidelity.
#[derive(Clone, Debug, Serialize)]
#[serde(
    tag = "kind",
    rename_all = "snake_case",
    rename_all_fields = "camelCase"
)]
pub enum SaveDocumentOutcome {
    Saved {
        document: MarkdownDocument,
        mutation_id: Option<String>,
    },
    ExternalConflict {
        disk_document: MarkdownDocument,
        attempted_source: String,
    },
    #[allow(dead_code)]
    UnsafeRoundtrip { attempted_source: String },
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct OpenInput {
    pub vault_id: String,
    pub r#ref: DocumentRef,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveInput {
    pub vault_id: String,
    pub r#ref: DocumentRef,
    pub source: String,
    pub expected_revision: u64,
    pub expected_fingerprint: Option<FileFingerprint>,
    pub mutation_id: Option<String>,
}

// =========================================================================
// open
// =========================================================================

pub fn open_document_logic(
    state: &VaultState,
    input: &OpenInput,
) -> CommandResult<MarkdownDocument> {
    let root = state.root_for(&input.vault_id)?;
    let abs = resolve_artifact(&root, &input.r#ref.path);
    let source = fs::read_to_string(&abs).map_err(|_| CapabilityError::document_read_failed())?;
    let fingerprint =
        fingerprint_for_path(&abs).map_err(|_| CapabilityError::document_read_failed())?;
    let revision = fingerprint.mtime_millis;
    let (mode_policy, protected) = mode_policy_for(&source);
    Ok(MarkdownDocument {
        r#ref: clone_ref(&input.r#ref),
        title: title_from_path(&input.r#ref.path),
        source,
        revision,
        fingerprint,
        mode_policy,
        protected_source_count: protected,
        writable: is_writable(&abs),
    })
}

// =========================================================================
// save
// =========================================================================

pub fn save_document_logic(
    state: &VaultState,
    input: &SaveInput,
) -> CommandResult<SaveDocumentOutcome> {
    // Daily cards use the structured file-first writer. Reports are ordinary
    // user-owned Markdown after generation and remain directly editable.
    if input.r#ref.kind == "daily_card" {
        return Ok(SaveDocumentOutcome::UnsafeRoundtrip {
            attempted_source: input.source.clone(),
        });
    }
    let root = state.root_for(&input.vault_id)?;
    let abs = resolve_artifact(&root, &input.r#ref.path);
    // Ensure the parent directory exists (e.g. a brand-new note path).
    if let Some(parent) = abs.parent() {
        fs::create_dir_all(parent).map_err(|_| CapabilityError::document_write_failed())?;
    }
    let disk_source = if abs.exists() {
        Some(fs::read_to_string(&abs).map_err(|_| CapabilityError::document_read_failed())?)
    } else {
        None
    };
    // 指纹基于刚读入内存的内容计算，避免对同一文件重复读盘。
    let disk_fingerprint = match disk_source.as_deref() {
        Some(disk) => fingerprint_for_bytes(&abs, disk.as_bytes()).ok(),
        None => None,
    };
    let disk_revision = disk_fingerprint
        .as_ref()
        .map_or(0, |fingerprint| fingerprint.mtime_millis);

    // G8: external edit detected → do NOT overwrite. Surface the disk version
    // so the UI can show a compare/refresh state.
    let disk_changed = input
        .expected_fingerprint
        .as_ref()
        .zip(disk_fingerprint.as_ref())
        .map_or(
            disk_revision != input.expected_revision,
            |(expected, actual)| expected.content_hash != actual.content_hash,
        );
    if disk_changed && disk_source.is_some() {
        let disk_doc = build_document(
            &input.r#ref,
            disk_source.as_deref().unwrap_or(""),
            disk_fingerprint.expect("existing file has a fingerprint"),
        )?;
        return Ok(SaveDocumentOutcome::ExternalConflict {
            disk_document: disk_doc,
            attempted_source: input.source.clone(),
        });
    }

    // Atomic write with read-back verify (G4: a write failure must not
    // overwrite the original with a partial result).
    atomic_write_text(&abs, &input.source)?;

    // 刚写入的内容就是 input.source，直接用内存字节算指纹，不再回读文件。
    let fingerprint = fingerprint_for_bytes(&abs, input.source.as_bytes())
        .map_err(|_| CapabilityError::document_read_failed())?;
    let document = build_document(&input.r#ref, &input.source, fingerprint)?;
    Ok(SaveDocumentOutcome::Saved {
        document,
        mutation_id: input.mutation_id.clone(),
    })
}

fn build_document(
    reference: &DocumentRef,
    source: &str,
    fingerprint: FileFingerprint,
) -> CommandResult<MarkdownDocument> {
    let (mode_policy, protected) = mode_policy_for(source);
    Ok(MarkdownDocument {
        r#ref: clone_ref(reference),
        title: title_from_path(&reference.path),
        source: source.to_owned(),
        revision: fingerprint.mtime_millis,
        fingerprint,
        mode_policy,
        protected_source_count: protected,
        writable: true,
    })
}

// =========================================================================
// helpers
// =========================================================================

/// Detect protected/unknown source that the WYSIWYG editor cannot safely
/// round-trip. Mirrors the Mock `modePolicyFor` (v011Services.ts:72). When
/// any protected pattern is present the editor must stay in source mode.
fn mode_policy_for(source: &str) -> (MarkdownModePolicy, u32) {
    // Count fenced `:::` admonition blocks (paired open/close).
    let mut protected = 0u32;
    protected += count_admonition_blocks(source);
    protected += count_pair(source, "%%");
    protected += count_pattern(source, "{{", "}}");
    protected += count_pattern_ci(source, "<script", "</script>");
    let policy = if protected > 0 {
        MarkdownModePolicy::SourceRequired
    } else {
        MarkdownModePolicy::WysiwygAllowed
    };
    (policy, protected)
}

fn count_admonition_blocks(source: &str) -> u32 {
    // A `:::` fence opens/closes an admonition. Count balanced pairs at the
    // start of a line (mirrors the Mock multiline pattern `^:::`).
    let mut opens = 0u32;
    let mut closes = 0u32;
    for line in source.lines() {
        let trimmed = line.trim_start();
        if trimmed.starts_with(":::") && !trimmed.starts_with("::::") {
            // `::: title` opens; `:::` alone closes.
            let rest = trimmed.trim_start_matches(':').trim_start();
            if rest.is_empty() {
                closes += 1;
            } else {
                opens += 1;
            }
        }
    }
    opens.min(closes)
}

fn count_pair(source: &str, delim: &str) -> u32 {
    let total = source.matches(delim).count() as u32;
    total / 2
}

fn count_pattern(source: &str, open: &str, close: &str) -> u32 {
    let opens = source.matches(open).count() as u32;
    let closes = source.matches(close).count() as u32;
    opens.min(closes)
}

fn count_pattern_ci(source: &str, open: &str, close: &str) -> u32 {
    let lower = source.to_lowercase();
    let opens = lower.matches(&open.to_lowercase()).count() as u32;
    let closes = lower.matches(&close.to_lowercase()).count() as u32;
    opens.min(closes)
}

fn title_from_path(path: &str) -> String {
    let name = path.rsplit('/').next().unwrap_or(path);
    if name.to_lowercase().ends_with(".md") {
        name[..name.len() - 3].to_owned()
    } else {
        name.to_owned()
    }
}

fn clone_ref(reference: &DocumentRef) -> DocumentRef {
    DocumentRef {
        path: reference.path.clone(),
        kind: reference.kind.clone(),
    }
}

fn is_writable(path: &Path) -> bool {
    let parent = path.parent().unwrap_or(Path::new("."));
    if !parent.is_dir() {
        return false;
    }
    let probe = parent.join(format!(".lifescale-probe-{}.tmp", uuid::Uuid::new_v4()));
    let ok = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&probe)
        .is_ok();
    if ok {
        let _ = fs::remove_file(&probe);
    }
    ok
}

/// Atomic write with read-back verification. On any failure the original file
/// is left untouched (G4). Mirrors `card::atomic_write_verified` but for
/// generic text files (used by knowledge notes and reports too).
fn atomic_write_text(target: &Path, contents: &str) -> CommandResult<()> {
    let parent = target.parent().unwrap_or(Path::new("."));
    let tmp = parent.join(format!(".lifescale-write-{}.tmp", uuid::Uuid::new_v4()));
    if fs::write(&tmp, contents).is_err() {
        let _ = fs::remove_file(&tmp);
        return Err(CapabilityError::document_write_failed());
    }
    let read_back = fs::read_to_string(&tmp).map_err(|_| {
        let _ = fs::remove_file(&tmp);
        CapabilityError::document_write_failed()
    })?;
    if read_back != contents {
        let _ = fs::remove_file(&tmp);
        return Err(CapabilityError::document_write_failed());
    }
    if fs::rename(&tmp, target).is_err() {
        if fs::copy(&tmp, target).is_err() {
            let _ = fs::remove_file(&tmp);
            return Err(CapabilityError::document_write_failed());
        }
        let _ = fs::remove_file(&tmp);
    }
    Ok(())
}

// =========================================================================
// Tauri commands
// =========================================================================

#[tauri::command]
pub fn open_document_cmd(
    state: State<'_, VaultState>,
    input: OpenInput,
) -> CommandResult<MarkdownDocument> {
    open_document_logic(state.inner(), &input)
}

#[tauri::command]
pub fn save_document_cmd(
    state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    input: SaveInput,
) -> CommandResult<SaveDocumentOutcome> {
    let outcome = save_document_logic(state.inner(), &input)?;
    if let SaveDocumentOutcome::Saved {
        document,
        mutation_id,
    } = &outcome
    {
        register_internal_write(
            watch_state.inner(),
            &document.r#ref.path,
            document.fingerprint.clone(),
            mutation_id.clone(),
        );
    }
    Ok(outcome)
}

// =========================================================================
// tests
// =========================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vault::VaultState;
    use std::thread;
    use std::time::Duration;
    use tempfile::tempdir;

    fn make_state(root: &Path) -> VaultState {
        let reg = root.join(".lifescale").join("registry-test.json");
        VaultState::for_test_with_current(reg, "vault-1", root)
    }

    fn seed_note(root: &Path, path: &str, source: &str) {
        let abs = root.join(path);
        if let Some(parent) = abs.parent() {
            fs::create_dir_all(parent).unwrap();
        }
        fs::write(&abs, source).unwrap();
    }

    fn ref_of(path: &str) -> DocumentRef {
        DocumentRef {
            path: path.to_owned(),
            kind: "knowledge_note".to_owned(),
        }
    }

    #[test]
    fn open_returns_source_and_wysiwyg_policy_for_plain_markdown() {
        let root = tempdir().unwrap();
        seed_note(root.path(), "notes/plain.md", "# 标题\n\n正文。\n");
        let state = make_state(root.path());
        let doc = open_document_logic(
            &state,
            &OpenInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/plain.md"),
            },
        )
        .unwrap();
        assert_eq!(doc.title, "plain");
        assert_eq!(doc.mode_policy, MarkdownModePolicy::WysiwygAllowed);
        assert_eq!(doc.protected_source_count, 0);
        assert!(doc.source.contains("正文"));
    }

    #[test]
    fn open_marks_source_required_when_protected_directives_present() {
        let root = tempdir().unwrap();
        seed_note(
            root.path(),
            "notes/guarded.md",
            "::: custom\n内容\n:::\n\n{{unknown}}\n",
        );
        let state = make_state(root.path());
        let doc = open_document_logic(
            &state,
            &OpenInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/guarded.md"),
            },
        )
        .unwrap();
        assert_eq!(doc.mode_policy, MarkdownModePolicy::SourceRequired);
        assert!(doc.protected_source_count >= 1);
    }

    #[test]
    fn generic_save_rejects_managed_daily_documents() {
        let root = tempdir().unwrap();
        seed_note(root.path(), "daily/2026/07/2026-07-29.md", "# 每日卡片\n");
        let state = make_state(root.path());
        let outcome = save_document_logic(
            &state,
            &SaveInput {
                vault_id: "vault-1".into(),
                r#ref: DocumentRef {
                    path: "daily/2026/07/2026-07-29.md".into(),
                    kind: "daily_card".into(),
                },
                source: "# 被直接覆盖\n".into(),
                expected_revision: 0,
                expected_fingerprint: None,
                mutation_id: None,
            },
        )
        .unwrap();
        assert!(matches!(
            outcome,
            SaveDocumentOutcome::UnsafeRoundtrip { .. }
        ));
        assert_eq!(
            fs::read_to_string(root.path().join("daily/2026/07/2026-07-29.md")).unwrap(),
            "# 每日卡片\n"
        );
    }

    #[test]
    fn save_writes_source_and_bumps_revision() {
        let root = tempdir().unwrap();
        seed_note(root.path(), "notes/note.md", "# 旧\n");
        let state = make_state(root.path());
        let opened = open_document_logic(
            &state,
            &OpenInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/note.md"),
            },
        )
        .unwrap();
        // Ensure the mtime ticks forward so the new revision differs.
        thread::sleep(Duration::from_millis(20));
        let outcome = save_document_logic(
            &state,
            &SaveInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/note.md"),
                source: "# 新\n".to_owned(),
                expected_revision: opened.revision,
                expected_fingerprint: Some(opened.fingerprint.clone()),
                mutation_id: Some("test-save".into()),
            },
        )
        .unwrap();
        match outcome {
            SaveDocumentOutcome::Saved { document, .. } => {
                assert!(document.revision > opened.revision);
                assert_eq!(
                    fs::read_to_string(root.path().join("notes/note.md")).unwrap(),
                    "# 新\n"
                );
            }
            _ => panic!("expected saved"),
        }
    }

    #[test]
    fn save_blocks_when_file_changed_externally() {
        let root = tempdir().unwrap();
        seed_note(root.path(), "notes/note.md", "# 旧\n");
        let state = make_state(root.path());
        let opened = open_document_logic(
            &state,
            &OpenInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/note.md"),
            },
        )
        .unwrap();
        // External editor changes the file (mtime advances).
        thread::sleep(Duration::from_millis(20));
        fs::write(root.path().join("notes/note.md"), "# 外部编辑\n").unwrap();
        let outcome = save_document_logic(
            &state,
            &SaveInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/note.md"),
                source: "# 我的编辑\n".to_owned(),
                expected_revision: opened.revision, // stale
                expected_fingerprint: Some(opened.fingerprint.clone()),
                mutation_id: None,
            },
        )
        .unwrap();
        match outcome {
            SaveDocumentOutcome::ExternalConflict {
                disk_document,
                attempted_source,
            } => {
                assert!(disk_document.source.contains("外部编辑"));
                assert_eq!(attempted_source, "# 我的编辑\n");
                // Original (externally-edited) file preserved.
                assert!(fs::read_to_string(root.path().join("notes/note.md"))
                    .unwrap()
                    .contains("外部编辑"));
            }
            _ => panic!("expected external_conflict"),
        }
    }

    #[test]
    fn save_creates_new_file_when_missing() {
        let root = tempdir().unwrap();
        fs::create_dir_all(root.path().join("notes")).unwrap();
        let state = make_state(root.path());
        let outcome = save_document_logic(
            &state,
            &SaveInput {
                vault_id: "vault-1".into(),
                r#ref: ref_of("notes/brand-new.md"),
                source: "# 全新\n".to_owned(),
                expected_revision: 0,
                expected_fingerprint: None,
                mutation_id: None,
            },
        )
        .unwrap();
        assert!(matches!(outcome, SaveDocumentOutcome::Saved { .. }));
        assert!(root.path().join("notes/brand-new.md").is_file());
    }

    #[test]
    fn open_rejects_path_traversal() {
        let root = tempdir().unwrap();
        seed_note(root.path(), "notes/note.md", "# x\n");
        let state = make_state(root.path());
        // `resolve_artifact` strips `..` so the path is anchored under root.
        let err = open_document_logic(
            &state,
            &OpenInput {
                vault_id: "vault-1".into(),
                r#ref: DocumentRef {
                    path: "../escape.md".into(),
                    kind: "knowledge_note".into(),
                },
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "document_read_failed");
    }
}
