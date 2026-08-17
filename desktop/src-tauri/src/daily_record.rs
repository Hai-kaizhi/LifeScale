//! Thin Tauri adapter over the shared `lifescale-core` daily-record use cases.

use crate::{
    error::{CapabilityError, CommandResult},
    file_fingerprint::fingerprint_for_path,
    vault::VaultState,
    watch::{register_internal_write, WatchState},
};
use lifescale_core::{ApplyRecordInput, CoreError, DailyRecord, DailyRecordStore, PendingRecord};
use tauri::State;

fn store(vault_state: &VaultState, vault_id: &str) -> CommandResult<DailyRecordStore> {
    let root = vault_state.root_for(vault_id)?;
    DailyRecordStore::open_for_vault(root, Some(vault_id), Some(vault_state.install_device_id()))
        .map_err(map_core_error)
}

fn map_core_error(error: CoreError) -> CapabilityError {
    match error {
        CoreError::Stale => CapabilityError::new(
            "stale_entity",
            "内容已发生变化",
            "当前日期已被更新，旧版本不能覆盖新内容。",
            "请重新载入后再试。",
            true,
        ),
        CoreError::Invalid(_) => CapabilityError::new(
            "record_invalid",
            "历史记录内容无效",
            "当前请求不符合每日记录的数据规则。",
            "请检查输入后重试。",
            false,
        ),
        CoreError::Storage(_) => CapabilityError::new(
            "record_write_failed",
            "历史记录保存失败",
            "Markdown 文件或本地缓存未能安全完成写入。",
            "结构化数据未被部分覆盖，请检查文档库权限后重试。",
            true,
        ),
    }
}

#[tauri::command]
pub fn load_daily_record_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    date: String,
) -> CommandResult<DailyRecord> {
    store(vault_state.inner(), &vault_id)?
        .load(&vault_id, &date)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn list_daily_records_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    start_date: String,
    end_date: String,
) -> CommandResult<Vec<DailyRecord>> {
    store(vault_state.inner(), &vault_id)?
        .list_in_range(&vault_id, &start_date, &end_date)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn apply_daily_record_cmd(
    vault_state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    input: ApplyRecordInput,
) -> CommandResult<DailyRecord> {
    let record = store(vault_state.inner(), &input.vault_id)?
        .apply(input)
        .map_err(map_core_error)?;
    register_record_write(vault_state.inner(), watch_state.inner(), &record);
    Ok(record)
}

#[tauri::command]
pub fn apply_daily_record_batch_cmd(
    vault_state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    inputs: Vec<ApplyRecordInput>,
) -> CommandResult<Vec<DailyRecord>> {
    let vault_id = inputs
        .first()
        .map(|input| input.vault_id.clone())
        .ok_or_else(|| {
            CapabilityError::new(
                "record_invalid",
                "没有可保存的历史记录",
                "批量保存请求为空。",
                "请重新执行操作。",
                false,
            )
        })?;
    if inputs.iter().any(|input| input.vault_id != vault_id) {
        return Err(CapabilityError::new(
            "record_invalid",
            "批量保存跨越了不同文档库",
            "一次事务只能修改同一个本地文档库。",
            "请重新执行操作。",
            false,
        ));
    }
    let records = store(vault_state.inner(), &vault_id)?
        .apply_batch(inputs)
        .map_err(map_core_error)?;
    for record in &records {
        register_record_write(vault_state.inner(), watch_state.inner(), record);
    }
    Ok(records)
}

#[tauri::command]
pub fn formalize_daily_record_cmd(
    vault_state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    vault_id: String,
    date: String,
    expected_revision: i64,
) -> CommandResult<DailyRecord> {
    let record = store(vault_state.inner(), &vault_id)?
        .formalize(&vault_id, &date, expected_revision)
        .map_err(map_core_error)?;
    register_record_write(vault_state.inner(), watch_state.inner(), &record);
    Ok(record)
}

fn register_record_write(vault_state: &VaultState, watch_state: &WatchState, record: &DailyRecord) {
    let Ok(root) = vault_state.root_for(&record.vault_id) else {
        return;
    };
    let path = root.join(&record.artifact_path);
    let Ok(fingerprint) = fingerprint_for_path(&path) else {
        return;
    };
    register_internal_write(
        watch_state,
        &record.artifact_path,
        fingerprint.clone(),
        Some(format!(
            "daily:{}:{}",
            record.date, fingerprint.content_hash
        )),
    );
}

#[tauri::command]
pub fn retry_daily_projection_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    date: String,
) -> CommandResult<DailyRecord> {
    store(vault_state.inner(), &vault_id)?
        .retry_projection(&vault_id, &date)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn list_daily_record_pending_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    before_date: String,
) -> CommandResult<Vec<PendingRecord>> {
    store(vault_state.inner(), &vault_id)?
        .list_pending(&vault_id, &before_date)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn list_formalized_records_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    start_date: String,
    end_date: String,
) -> CommandResult<Vec<DailyRecord>> {
    store(vault_state.inner(), &vault_id)?
        .list_formalized(&vault_id, &start_date, &end_date)
        .map_err(map_core_error)
}
