//! Unified index-scope classification (R-023-1 / G-3).
//!
//! `classify` is the single source of truth for "which formal Markdown enters
//! the search index". Full scan, incremental update and query all route a
//! relative path through it, so the three paths can never disagree (G-3).
//!
//! Scope rules (v0.1.5 layout):
//! - `.md` files under the generated area (`我的记录/每日卡片/`,
//!   `我的记录/周报/`, `我的记录/月报/`) are indexed as their content type.
//! - Any other `.md` under the vault (user-created notes/folders anywhere)
//!   is indexed as a knowledge note — there is no longer a fixed `notes/` root.
//! - Anything under the derivative dir (`.lifescale/`) or the recycle bin is
//!   excluded. SQLite work-state never has a path here, so ungenerated drafts
//!   cannot leak into the index (G-4 / R-023-2).
//!
//! Path prefixes mirror `lifescale_core::paths` (single source of truth for the
//! vault layout). Keep them in sync when the layout changes.

use serde::{Deserialize, Serialize};
use std::path::Path;

/// Generated-area prefixes (mirror `lifescale_core::paths`).
const DAILY_PREFIX: &str = "我的记录/每日卡片/";
const WEEKLY_PREFIX: &str = "我的记录/周报/";
const MONTHLY_PREFIX: &str = "我的记录/月报/";

/// The four user-facing content types. Serialized as snake_case to mirror the
/// frontend `SearchContentType` union and the `DocumentRef.kind` field.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ContentType {
    DailyCard,
    KnowledgeNote,
    WeeklyReport,
    MonthlyReport,
}

impl ContentType {
    /// User-facing Chinese label (R-024-7). Never exposes the internal module
    /// name to the UI.
    pub fn label(self) -> &'static str {
        match self {
            ContentType::DailyCard => "每日卡片",
            ContentType::KnowledgeNote => "知识库笔记",
            ContentType::WeeklyReport => "周报",
            ContentType::MonthlyReport => "月报",
        }
    }
}

/// Normalize a relative path to forward slashes. Search paths are always
/// stored slash-normalized so they are stable across Windows/macOS/Linux
/// (PRD non-functional "跨平台" row).
pub fn normalize_relative(path: &str) -> String {
    path.replace('\\', "/")
}

/// True iff `path` is a Markdown file (case-insensitive `.md`).
pub fn is_markdown(path: &Path) -> bool {
    path.extension()
        .and_then(|ext| ext.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("md"))
}

/// Classify a slash-normalized relative path.
///
/// Returns `None` for any path that must not enter the index:
/// non-`.md`, under `.lifescale/`, or under the recycle bin. Generated-area
/// files map to their content type; any other `.md` (user-created notes living
/// anywhere under the vault) maps to a knowledge note — v0.1.5 dropped the fixed
/// `notes/` root, so the whole vault (minus internal state) is searchable.
pub fn classify(relative_path: &str) -> Option<ContentType> {
    let normalized = normalize_relative(relative_path);
    // Reject anything under the derivative storage directory (R-023-1 excludes
    // "衍生索引文件"); the index must never index itself.
    if normalized.starts_with(".lifescale/") {
        return None;
    }
    // Reject recycle-bin / trash content (R-023-1 excludes "回收站或废弃区内容").
    if normalized.starts_with(".trash/")
        || normalized.starts_with(".lifescale/trash/")
        || normalized.contains("/.trash/")
    {
        return None;
    }
    // Only `.md` files are indexable.
    if !is_markdown(Path::new(&normalized)) {
        return None;
    }
    if normalized.starts_with(DAILY_PREFIX) {
        Some(ContentType::DailyCard)
    } else if normalized.starts_with(WEEKLY_PREFIX) {
        Some(ContentType::WeeklyReport)
    } else if normalized.starts_with(MONTHLY_PREFIX) {
        Some(ContentType::MonthlyReport)
    } else {
        // Any other .md under the vault is a user-created knowledge note.
        Some(ContentType::KnowledgeNote)
    }
}

/// Roots scanned during a full index build. A single recursive walk from the
/// vault root (`""`) covers both generated docs and user-created notes
/// anywhere; `classify` decides what enters the index.
pub const SCOPE_ROOTS: &[&str] = &[""];

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn classifies_generated_area_by_type() {
        assert_eq!(
            classify("我的记录/每日卡片/2026/07/2026-07-30.md"),
            Some(ContentType::DailyCard)
        );
        assert_eq!(
            classify("我的记录/周报/周报-W31-2026.md"),
            Some(ContentType::WeeklyReport)
        );
        assert_eq!(
            classify("我的记录/月报/月度回顾-2026-07.md"),
            Some(ContentType::MonthlyReport)
        );
    }

    #[test]
    fn user_created_notes_anywhere_classify_as_knowledge() {
        // v0.1.5: no fixed notes/ root — any .md outside the generated area and
        // internal state is a searchable knowledge note.
        assert_eq!(classify("架构设计.md"), Some(ContentType::KnowledgeNote));
        assert_eq!(
            classify("我的笔记/想法.md"),
            Some(ContentType::KnowledgeNote)
        );
        assert_eq!(
            classify("研究/同步/Readme.MD"),
            Some(ContentType::KnowledgeNote)
        );
    }

    #[test]
    fn rejects_non_markdown() {
        assert_eq!(classify("我的记录/每日卡片/2026/image.png"), None);
        assert_eq!(classify("我的笔记/图片.jpg"), None);
    }

    #[test]
    fn rejects_derivative_and_trash() {
        assert_eq!(classify(".lifescale/search-index/meta.json"), None);
        assert_eq!(classify(".lifescale/workstate.db"), None);
        assert_eq!(classify(".trash/deleted.md"), None);
        assert_eq!(classify("我的笔记/.trash/x.md"), None);
    }

    #[test]
    fn normalizes_backslashes() {
        // Windows-style path must classify identically to its forward-slash form.
        assert_eq!(
            classify("我的记录\\每日卡片\\2026\\07\\2026-07-30.md"),
            Some(ContentType::DailyCard)
        );
    }
}
