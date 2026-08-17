//! Index status model (R-023-12).
//!
//! The status distinguishes five user-facing states. Query behaviour depends
//! on it (R-024-13/14/15): `Building` with no prior index blocks queries,
//! `Unavailable` blocks queries and offers a rebuild, `Partial` allows queries
//! with an incompleteness notice, `Rebuilding` allows queries against the
//! previous index with a staleness notice, `Ready` is the normal path.

use serde::{Deserialize, Serialize};
use std::sync::Mutex;

/// The five index lifecycle states (R-023-12).
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum IndexPhase {
    /// First-time build or rebuild in progress and no usable prior index yet.
    Building,
    /// A usable index is serving queries.
    Ready,
    /// A usable index exists but some files failed to enter it.
    Partial,
    /// A rebuild is in progress but a prior index is still serving queries.
    Rebuilding,
    /// No usable index at all (corrupted, missing, or build failed).
    #[default]
    Unavailable,
}

/// Snapshot of index health surfaced to the UI.
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct IndexStatus {
    pub phase: IndexPhase,
    /// Files that entered the index.
    pub total_count: u64,
    /// Files that failed during the current/last build and were skipped
    /// (R-023-9). Surfaced as "部分文件未能加入搜索索引".
    pub failed_count: u64,
    /// Free-form human-readable detail (e.g. failure summary).
    pub message: Option<String>,
}

impl Default for IndexStatus {
    fn default() -> Self {
        Self {
            phase: IndexPhase::Unavailable,
            total_count: 0,
            failed_count: 0,
            message: None,
        }
    }
}

impl IndexStatus {
    /// True iff a query may be served from this index (R-024-13): `Building`
    /// without a prior index is NOT queryable.
    pub fn is_queryable(&self) -> bool {
        matches!(
            self.phase,
            IndexPhase::Ready | IndexPhase::Partial | IndexPhase::Rebuilding
        )
    }
}

/// Thread-safe holder so the worker thread and the synchronous command path can
/// both read/update status without owning the index handle.
#[derive(Default)]
pub struct StatusHolder {
    inner: Mutex<IndexStatus>,
}

impl StatusHolder {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn get(&self) -> IndexStatus {
        self.inner.lock().expect("status mutex poisoned").clone()
    }

    pub fn set(&self, status: IndexStatus) {
        *self.inner.lock().expect("status mutex poisoned") = status;
    }

    /// Mutate the status under the lock.
    pub fn update(&self, f: impl FnOnce(&mut IndexStatus)) {
        let mut guard = self.inner.lock().expect("status mutex poisoned");
        f(&mut guard);
    }
}
