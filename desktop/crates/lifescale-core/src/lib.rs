//! Shared local-first data core for LifeScale.
//!
//! The crate deliberately has no Tauri or UI dependency. Desktop commands and
//! the future Flutter bridge call the same use-cases, so schema migrations,
//! revisions, file-first writes, and derivative-cache semantics cannot drift by platform.

pub mod markdown;
pub mod model;
pub mod paths;
pub mod plan;
pub mod store;
pub mod sync;

pub use model::*;
pub use paths::{
    daily_card_path, is_generated_path, DAILY_DIR, GENERATED_ROOT, MONTHLY_REPORT_DIR,
    WEEKLY_REPORT_DIR,
};
pub use plan::*;
pub use store::DailyRecordStore;
pub use sync::{LocalManifestEntry, SyncFileBaseline, SyncQueueEntry, SyncQueueStore, SyncState};
