//! Application-level runtime coordination.
//!
//! Vault registration remains independent from file watching and search. Tauri
//! command adapters call this coordinator after a successful activation so
//! runtime services consistently follow the active vault.

use crate::{
    error::CommandResult,
    search::{self, SearchState},
    vault::VaultState,
    watch::{self, WatchState},
};
use chrono::Local;
use lifescale_core::DailyRecordStore;
use tauri::AppHandle;

pub fn activate_vault_runtime(
    app: &AppHandle,
    vault_state: &VaultState,
    watch_state: &WatchState,
    search_state: &SearchState,
) -> CommandResult<()> {
    let _ = search::retarget(app, vault_state, search_state);
    watch::retarget(app, vault_state, watch_state)
}

/// Verify daily-file derivative cache entries that were not marked clean at
/// the previous shutdown. The file is always read as truth; failures never
/// block startup. Returns the successful verification count.
pub fn recover_pending_projections(vault_state: &VaultState) -> usize {
    let Some(vault) = (match vault_state.current_vault_info() {
        Ok(Some(info)) => Some(info),
        _ => None,
    }) else {
        return 0;
    };
    let root = std::path::PathBuf::from(&vault.path);
    let today = Local::now().format("%Y-%m-%d").to_string();
    let store = match DailyRecordStore::open_for_vault(
        &root,
        Some(&vault.id),
        Some(vault_state.install_device_id()),
    ) {
        Ok(store) => store,
        Err(_) => return 0,
    };
    let pending = match store.list_pending(&vault.id, &today) {
        Ok(items) => items,
        Err(_) => return 0,
    };
    let mut recovered = 0usize;
    for item in pending {
        // Best-effort: a record still failing stays `failed` and is retried
        // again next startup (R101-4).
        if store.retry_projection(&vault.id, &item.date).is_ok() {
            recovered += 1;
        }
    }
    recovered
}
