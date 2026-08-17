//! Local-first full-text search index for LifeScale desktop (R-023 / R-024).
//!
//! This crate is deliberately free of any Tauri/UI dependency. It owns the
//! Tantivy index under `<vault>/.lifescale/search-index/` and exposes the
//! primitive operations the desktop shell wires into Tauri commands:
//! open-or-build, upsert, delete, move, query, status.
//!
//! The index is **derivative data** (R-INF-005 / architecture research §7.1):
//! rebuildable from the formal Markdown, isolated under `.lifescale/`, and
//! never part of multi-device sync. No operation in this crate writes to a
//! source `.md` file (R-023-8 / G-5).

pub mod index;
pub mod schema;
pub mod scope;
pub mod state;

pub use index::{BuildReport, IndexError, SearchHit, SearchIndex};
pub use schema::SnippetFragment;
pub use scope::ContentType;
pub use state::{IndexPhase, IndexStatus, StatusHolder};
