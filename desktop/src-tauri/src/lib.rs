// The error module holds the full 32-code catalog so every adapter returns a
// bridge-validated variant. Some constructors are reserved for completeness
// and tests until the matching code path wires them.
mod bootstrap;
mod card;
mod daily_record;
mod document;
#[allow(dead_code)]
mod error;
mod file_fingerprint;
mod knowledge;
mod plan;
mod review;
mod runtime;
mod search;
mod store_probe;
mod sync;
mod vault;
mod watch;

use tauri::Manager;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let application = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .setup(|app| {
            app.manage(vault::VaultState::load(app.handle())?);
            app.manage(watch::WatchState::new());
            app.manage(search::SearchState::new());
            // Re-target the file watcher at the current vault on startup.
            let vault_state = app.state::<vault::VaultState>();
            let watch_state = app.state::<watch::WatchState>();
            let search_state = app.state::<search::SearchState>();
            let _ = runtime::activate_vault_runtime(
                app.handle(),
                vault_state.inner(),
                watch_state.inner(),
                search_state.inner(),
            );
            // Recover any daily-card projections that didn't finish (R-101).
            // Non-blocking: failures keep `failed` status and don't stop startup.
            let _ = runtime::recover_pending_projections(vault_state.inner());
            // Purge recycle-bin items older than the retention window (best-effort;
            // never blocks startup).
            knowledge::purge_expired_trash(vault_state.inner());
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![
            // Vault
            vault::select_vault_directory,
            vault::create_vault,
            vault::open_vault,
            vault::list_vault_history,
            vault::activate_vault_history,
            vault::remove_vault_history,
            vault::get_current_vault,
            vault::get_install_device_id,
            // Bootstrap
            bootstrap::inspect_startup,
            // Unified structured daily records (R-100: the legacy workspace
            // channel was removed; daily_record is the only write path).
            // R-105d: the reconcile-specific commands (import/resolve/scan/
            // conflict-list/conflict-set/restore/archive) were removed — the
            // .md file is the single source of truth and external edits are
            // handled via the generic `lifescale://file-change` event.
            daily_record::load_daily_record_cmd,
            daily_record::list_daily_records_cmd,
            daily_record::apply_daily_record_cmd,
            daily_record::apply_daily_record_batch_cmd,
            daily_record::formalize_daily_record_cmd,
            daily_record::retry_daily_projection_cmd,
            daily_record::list_daily_record_pending_cmd,
            daily_record::list_formalized_records_cmd,
            // Card (R-100: the legacy generate/update/resolve commands were
            // removed with the workspace channel; only openOriginal remains.)
            card::open_original_cmd,
            // Watch
            watch::get_watch_status,
            // Knowledge (v0.1.1)
            knowledge::load_tree_cmd,
            knowledge::knowledge_create_cmd,
            knowledge::knowledge_rename_cmd,
            knowledge::knowledge_place_node_cmd,
            knowledge::knowledge_soft_delete_cmd,
            knowledge::list_trash_cmd,
            knowledge::knowledge_restore_cmd,
            knowledge::resolve_link_cmd,
            knowledge::purge_trash_item_cmd,
            // Markdown document (v0.1.1)
            document::open_document_cmd,
            document::save_document_cmd,
            // Period plans (v0.5.0)
            plan::load_plan_cmd,
            plan::save_plan_cmd,
            plan::load_week_execution_cmd,
            plan::load_year_overview_cmd,
            plan::load_plan_range_summary_cmd,
            plan::preview_rollover_cmd,
            plan::commit_rollover_cmd,
            // Calendar review (v0.1.1)
            review::load_range_cmd,
            review::generate_report_cmd,
            // Local full-text search (v0.1.2)
            search::search_get_status_cmd,
            search::search_query_cmd,
            search::search_rebuild_cmd,
            search::search_open_original_cmd,
            // Sync engine skeleton (v0.4.0 R-INF-210): local queue + manifest scan.
            // Cloud HTTP traffic is handled by the frontend HttpSyncPort.
            sync::sync_get_state_cmd,
            sync::sync_set_account_scope_cmd,
            sync::sync_set_state_cmd,
            sync::sync_scan_local_manifest_cmd,
            sync::sync_scan_empty_dirs_cmd,
            sync::sync_enqueue_change_cmd,
            sync::sync_get_pending_cmd,
            sync::sync_clear_queue_cmd,
            sync::sync_read_file_cmd,
            sync::sync_get_file_info_cmd,
            sync::sync_open_file_cmd,
            // v0.4.1 增量同步闭环（R-145/R-147）：标记确认 + 应用远端变更到本地仓库。
            sync::sync_mark_confirmed_cmd,
            sync::sync_mark_conflict_cmd,
            sync::sync_mark_retry_cmd,
            sync::sync_get_baseline_cmd,
            sync::sync_list_baselines_cmd,
            sync::sync_upsert_baseline_cmd,
            sync::sync_move_baseline_cmd,
            sync::sync_remove_baseline_cmd,
            sync::sync_apply_remote_change_cmd
        ]);
    if let Err(error) = application.run(tauri::generate_context!()) {
        eprintln!("LifeScale desktop shell failed to start: {error}");
        std::process::exit(1);
    }
}
