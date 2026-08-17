//! Daily-card helpers shared across adapters.
//!
//! Historically this module also owned the full daily-card generate/update/
//! resolve lifecycle over the legacy `workspaces` write channel (R008-7,
//! C1-C9). That channel was removed in R-100 — daily-card generation now flows
//! through `daily_record::formalize_daily_record_cmd` →
//! `lifescale-core::DailyRecordStore::formalize` (the structured file-first
//! path). What remains here are the pure, channel-independent helpers that
//! other adapters still depend on:
//! - the four managed-section model + section parser (`ManagedSection`,
//!   `parse_sections`), used by the calendar-review adapter;
//! - the vault-rooted artifact resolver (`resolve_artifact`), used by the
//!   document adapter;
//! - the `openOriginal` command (open a card in the OS-default editor).
//!
//! The section-parser helpers (`parse_sections`, `ParsedCard`, `atomic_write_verified`)
//! are retained as shared parsing infrastructure; they have no current
//! production caller after R-100.
#![allow(dead_code)]

use crate::error::{CapabilityError, CommandResult};
use crate::vault::VaultState;
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Component, Path, PathBuf},
};
use tauri::State;

/// The four managed-section keys, mirroring the TS `ManagedSection` union.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum ManagedSection {
    Priorities,
    Schedules,
    #[allow(non_camel_case_types)]
    QuickNotes,
    Review,
}

/// Fixed four-section headings (PRD RINF004-1, in fixed order). Exposed so the
/// calendar-review parser can locate sections in real daily-card files.
pub(crate) const SECTION_PRIORITIES: &str = "## 1. 今日重点";
pub(crate) const SECTION_SCHEDULES: &str = "## 2. 今日日程";
pub(crate) const SECTION_QUICK_NOTES: &str = "## 3. 快速记录";
pub(crate) const SECTION_REVIEW: &str = "## 4. 今日复盘";

pub(crate) const ALL_SECTIONS: [ManagedSection; 4] = [
    ManagedSection::Priorities,
    ManagedSection::Schedules,
    ManagedSection::QuickNotes,
    ManagedSection::Review,
];

/// `openOriginal`: open the formal card in the OS-default editor.
pub fn open_original_logic(state: &VaultState, artifact_path: &str) -> CommandResult<String> {
    let root = state.current_root()?;
    let abs = resolve_artifact(&root, artifact_path);
    if !abs.exists() {
        return Err(CapabilityError::card_missing());
    }
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        use std::process::Command;
        let status = Command::new("cmd")
            .args(["/C", "start", ""])
            .arg(&abs)
            .creation_flags(0x08000000) // CREATE_NO_WINDOW
            .status();
        if status.is_err() {
            return Err(CapabilityError::card_read_failed());
        }
    }
    #[cfg(not(target_os = "windows"))]
    {
        let _ = abs;
    }
    Ok(format!("已在系统默认编辑器中打开 {artifact_path}"))
}

/// Resolve a relative `artifactPath` (e.g. `daily/2026/07/2026-07-25.md`) to an
/// absolute path under the vault root, rejecting path traversal.
pub(crate) fn resolve_artifact(root: &Path, artifact_path: &str) -> PathBuf {
    let relative = Path::new(artifact_path);
    // Defend against absolute paths or `..` components escaping the vault.
    let mut safe = PathBuf::new();
    for component in relative.components() {
        match component {
            Component::Normal(part) => safe.push(part),
            Component::CurDir => {}
            _ => {} // drop ParentDir/RootDir to keep inside the vault
        }
    }
    root.join(safe)
}

/// Parsed structure of an on-disk daily card.
#[derive(Debug)]
pub(crate) struct ParsedCard {
    pub(crate) preamble: String,
    /// Section bodies in fixed order; element is the body text (no heading).
    pub(crate) sections: [String; 4],
    /// Content between sections / after the last heading that isn't a managed
    /// section is captured into `tail` for the purposes of unknown preservation.
    #[allow(dead_code)]
    pub(crate) tail: String,
}

impl ParsedCard {
    pub(crate) fn section_text(&self, section: ManagedSection) -> &str {
        self.sections[ALL_SECTIONS.iter().position(|s| *s == section).unwrap()].as_str()
    }
}

/// Parse the four fixed headings. Rejects missing/duplicate/out-of-order as
/// structure errors (RINF004-4). Headings inside code blocks or body text are
/// NOT treated as boundaries (RINF004-3).
pub(crate) fn parse_sections(markdown: &str) -> CommandResult<ParsedCard> {
    let mut found: [Option<usize>; 4] = [None, None, None, None];
    let headings = [
        SECTION_PRIORITIES,
        SECTION_SCHEDULES,
        SECTION_QUICK_NOTES,
        SECTION_REVIEW,
    ];
    let mut in_fence = false;
    for (line_no, line) in markdown.lines().enumerate() {
        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            in_fence = !in_fence;
            continue;
        }
        if in_fence {
            continue;
        }
        for (i, heading) in headings.iter().enumerate() {
            if trimmed == *heading && found[i].is_none() {
                found[i] = Some(line_no);
            }
        }
    }
    // Missing.
    if found.iter().any(Option::is_none) {
        return Err(CapabilityError::card_structure_missing());
    }
    // Duplicate: count occurrences outside code fences; >1 → duplicate.
    for (i, heading) in headings.iter().enumerate() {
        let mut count = 0;
        let mut in_fence = false;
        for line in markdown.lines() {
            let trimmed = line.trim_start();
            if trimmed.starts_with("```") {
                in_fence = !in_fence;
                continue;
            }
            if !in_fence && trimmed == *heading {
                count += 1;
            }
        }
        if count > 1 {
            let _ = i;
            return Err(CapabilityError::card_structure_duplicate());
        }
    }
    // Order (manual check; slice::is_sorted needs Rust 1.82 > our MSRV 1.77).
    let positions: Vec<usize> = found.iter().filter_map(|o| *o).collect();
    let mut ordered = true;
    for window in positions.windows(2) {
        if window[0] >= window[1] {
            ordered = false;
            break;
        }
    }
    if !ordered {
        return Err(CapabilityError::card_structure_order());
    }

    let lines: Vec<&str> = markdown.lines().collect();
    let preamble: String = lines[..positions[0]].join("\n");
    let mut sections = [String::new(), String::new(), String::new(), String::new()];
    let mut tail = String::new();
    for i in 0..4 {
        let start = positions[i] + 1;
        let end = if i + 1 < 4 {
            positions[i + 1]
        } else {
            lines.len()
        };
        sections[i] = lines[start..end]
            .join("\n")
            .trim_end_matches('\n')
            .to_owned();
    }
    // For the last (review) section, split off "unknown" trailing content so it
    // can be preserved without surfacing a managed-section conflict (R008-7).
    // A line that is an HTML comment, a thematic break, or a non-managed
    // atx-heading marks the start of the unknown tail.
    split_unknown_tail(&mut sections[3], &mut tail);
    Ok(ParsedCard {
        preamble,
        sections,
        tail,
    })
}

/// Move unknown trailing content out of the review body into `tail`. The first
/// unknown-marker line and everything after it becomes the tail.
fn split_unknown_tail(review: &mut String, tail: &mut String) {
    let lines: Vec<&str> = review.lines().collect();
    let split_at = lines.iter().position(|line| {
        let trimmed = line.trim_start();
        trimmed.starts_with("<!--")
            || trimmed == "---"
            || trimmed == "***"
            || trimmed == "___"
            || trimmed.starts_with("## ")
            || trimmed.starts_with("# ")
    });
    let Some(idx) = split_at else {
        return;
    };
    *tail = lines[idx..].join("\n").trim_end_matches('\n').to_owned();
    *review = lines[..idx].join("\n").trim_end_matches('\n').to_owned();
}

/// Atomic write with read-back verification (RINF002-4). On verify mismatch,
/// the original file is left untouched and `card_verify_failed` is returned.
pub(crate) fn atomic_write_verified(target: &Path, contents: &str) -> CommandResult<()> {
    let parent = target.parent().unwrap_or(Path::new("."));
    let tmp = parent.join(format!(".lifescale-write-{}.md.tmp", uuid::Uuid::new_v4()));
    if fs::write(&tmp, contents).is_err() {
        let _ = fs::remove_file(&tmp);
        return Err(CapabilityError::card_write_denied());
    }
    let read_back = fs::read_to_string(&tmp).map_err(|_| {
        let _ = fs::remove_file(&tmp);
        CapabilityError::card_verify_failed()
    })?;
    if read_back != contents {
        let _ = fs::remove_file(&tmp);
        return Err(CapabilityError::card_verify_failed());
    }
    if fs::rename(&tmp, target).is_err() {
        // rename may fail across volumes or if target exists on Windows; fall
        // back to copy+remove.
        if fs::copy(&tmp, target).is_err() {
            let _ = fs::remove_file(&tmp);
            return Err(CapabilityError::card_write_denied());
        }
        let _ = fs::remove_file(&tmp);
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Tauri command
// ---------------------------------------------------------------------------

#[tauri::command]
pub fn open_original_cmd(
    state: State<'_, VaultState>,
    artifact_path: String,
) -> CommandResult<String> {
    open_original_logic(state.inner(), &artifact_path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parse_rejects_missing_section() {
        let md = "## 1. 今日重点\na\n## 2. 今日日程\nb\n## 3. 快速记录\nc\n";
        let err = parse_sections(md).unwrap_err();
        assert_eq!(err.code, "card_structure_missing");
    }

    #[test]
    fn parse_rejects_duplicate_section() {
        let md = format!(
            "{SECTION_PRIORITIES}\na\n{SECTION_SCHEDULES}\nb\n{SECTION_PRIORITIES}\nc\n{SECTION_QUICK_NOTES}\nd\n{SECTION_REVIEW}\ne\n"
        );
        let err = parse_sections(&md).unwrap_err();
        assert_eq!(err.code, "card_structure_duplicate");
    }

    #[test]
    fn parse_rejects_out_of_order() {
        let md = format!(
            "{SECTION_SCHEDULES}\nb\n{SECTION_PRIORITIES}\na\n{SECTION_QUICK_NOTES}\nd\n{SECTION_REVIEW}\ne\n"
        );
        let err = parse_sections(&md).unwrap_err();
        assert_eq!(err.code, "card_structure_order");
    }

    #[test]
    fn parse_ignores_headings_inside_code_fence() {
        let md = format!(
            "{SECTION_PRIORITIES}\na\n```\n{SECTION_SCHEDULES}\n```\n{SECTION_SCHEDULES}\nb\n{SECTION_QUICK_NOTES}\nd\n{SECTION_REVIEW}\ne\n"
        );
        let parsed = parse_sections(&md).unwrap();
        assert_eq!(parsed.sections[1], "b");
    }
}
