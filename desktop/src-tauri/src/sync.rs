//! 同步引擎 Tauri 命令（R-INF-210 / v0.4.1 R-145/R-147）：本地队列、清单扫描、
//! 远端变更应用（增量同步闭环）的桥接。
//!
//! 这些命令负责本地侧能力：队列持久化、状态存取、活动仓库清单扫描、
//! 以及把远端拉取的变更应用到本地仓库（写文件 + 登记写回执防 watcher 二次入队）。
//! 真正的云端 HTTP 交互由前端 HttpSyncPort 经 fetch 调用后端，避免在 Rust
//! 内引入 HTTP 客户端与异步运行时（骨架级边界，RINF210-4）。

use crate::{
    error::{CapabilityError, CommandResult},
    file_fingerprint::{content_hash, fingerprint_for_bytes},
    vault::VaultState,
    watch::{register_internal_write, WatchState},
};
use lifescale_core::{
    LocalManifestEntry, SyncFileBaseline, SyncQueueEntry, SyncQueueStore, SyncState,
};
use serde::{Deserialize, Serialize};
use std::{
    path::{Component, Path, PathBuf},
    process::Command,
    sync::{Mutex, OnceLock},
    time::UNIX_EPOCH,
};
use tauri::State;

static ACTIVE_SYNC_ACCOUNT: OnceLock<Mutex<String>> = OnceLock::new();

fn account_scope() -> &'static Mutex<String> {
    ACTIVE_SYNC_ACCOUNT.get_or_init(|| Mutex::new(String::new()))
}

fn store(vault_state: &VaultState, vault_id: &str) -> CommandResult<SyncQueueStore> {
    let root = vault_state.root_for(vault_id)?;
    let account_key = account_scope()
        .lock()
        .map_err(|_| CapabilityError::sync_engine_failed())?
        .clone();
    if account_key.is_empty() {
        SyncQueueStore::open(root).map_err(map_core_error)
    } else {
        SyncQueueStore::open_scoped(root, &account_key).map_err(map_core_error)
    }
}

fn map_core_error(error: lifescale_core::CoreError) -> CapabilityError {
    // 真实错误细节打到 stderr 便于开发者诊断（tauri dev 终端可见），
    // 前端只接收静态脱敏文案（CapabilityError.message 为 &'static str）。
    eprintln!("[sync] 引擎错误: {:?}", error);
    CapabilityError::sync_engine_failed()
}

/// 在任何同步读写前绑定登录账号。切换账号只切换派生数据库，不删除活动仓库，
/// 旧账号队列也保留在自己的 scoped sync.db 中。
#[tauri::command]
pub fn sync_set_account_scope_cmd(account_key: String) -> CommandResult<()> {
    let mut current = account_scope()
        .lock()
        .map_err(|_| CapabilityError::sync_engine_failed())?;
    *current = account_key.trim().to_string();
    Ok(())
}

/// 读取当前同步状态（未启用/已启用、仓库标识、游标）。
#[tauri::command]
pub fn sync_get_state_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<SyncState> {
    store(vault_state.inner(), &vault_id)?
        .load_state()
        .map_err(map_core_error)
}

/// 更新同步状态（启用/关闭同步、保存仓库标识与基线游标）。RINF210-6。
#[tauri::command]
pub fn sync_set_state_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    state: SyncState,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .save_state(&state)
        .map_err(map_core_error)
}

/// 扫描活动仓库生成本地清单（首次分析用）。R-INF-210 / R-144。
#[tauri::command]
pub fn sync_scan_local_manifest_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<Vec<LocalManifestEntry>> {
    store(vault_state.inner(), &vault_id)?
        .scan_local_manifest()
        .map_err(map_core_error)
}

/// 扫描活动仓库中的空目录（V9 完全同步）。返回空目录相对路径（以 / 结尾）。
#[tauri::command]
pub fn sync_scan_empty_dirs_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<Vec<String>> {
    store(vault_state.inner(), &vault_id)?
        .scan_empty_dirs()
        .map_err(map_core_error)
}

/// 变更入队持久化（稳定读取后调用）。RINF210-3/4。
#[tauri::command]
pub fn sync_enqueue_change_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    entry: SyncQueueEntry,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .enqueue(&entry)
        .map_err(map_core_error)
}

/// 读取全部待处理变更（首次上传/排障用）。
#[tauri::command]
pub fn sync_get_pending_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<Vec<SyncQueueEntry>> {
    store(vault_state.inner(), &vault_id)?
        .load_pending()
        .map_err(map_core_error)
}

/// 清空队列（基线建立后重置）。
#[tauri::command]
pub fn sync_clear_queue_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .clear()
        .map_err(map_core_error)
}

/// 读取仓库内指定相对路径的文件字节（供上传到对象存储）。
#[tauri::command]
pub fn sync_read_file_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    relative_path: String,
) -> CommandResult<Vec<u8>> {
    let root = vault_state.root_for(&vault_id)?;
    let path = safe_vault_file(&root, &relative_path)?;
    std::fs::read(&path).map_err(|_| {
        eprintln!("[sync] 读取文件失败: path={}", path.display());
        CapabilityError::sync_engine_failed()
    })
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LocalFileInfo {
    size: u64,
    modified_at: u64,
}

#[tauri::command]
pub fn sync_get_file_info_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    relative_path: String,
) -> CommandResult<LocalFileInfo> {
    let root = vault_state.root_for(&vault_id)?;
    let path = safe_vault_file(&root, &relative_path)?;
    let metadata = std::fs::metadata(&path).map_err(|_| CapabilityError::sync_engine_failed())?;
    let modified_at = metadata
        .modified()
        .ok()
        .and_then(|value| value.duration_since(UNIX_EPOCH).ok())
        .map(|value| value.as_millis() as u64)
        .unwrap_or(0);
    Ok(LocalFileInfo {
        size: metadata.len(),
        modified_at,
    })
}

#[tauri::command]
pub fn sync_open_file_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    relative_path: String,
) -> CommandResult<()> {
    let root = vault_state.root_for(&vault_id)?;
    let path = safe_vault_file(&root, &relative_path)?;
    if !path.is_file() {
        return Err(CapabilityError::sync_engine_failed());
    }
    #[cfg(target_os = "windows")]
    let result = Command::new("explorer.exe").arg(&path).spawn();
    #[cfg(target_os = "macos")]
    let result = Command::new("open").arg(&path).spawn();
    #[cfg(all(unix, not(target_os = "macos")))]
    let result = Command::new("xdg-open").arg(&path).spawn();
    result
        .map(|_| ())
        .map_err(|_| CapabilityError::sync_engine_failed())
}

fn safe_vault_file(root: &Path, relative_path: &str) -> CommandResult<PathBuf> {
    let relative = Path::new(relative_path);
    if relative.as_os_str().is_empty()
        || relative.is_absolute()
        || relative
            .components()
            .any(|part| !matches!(part, Component::Normal(_)))
    {
        return Err(CapabilityError::sync_engine_failed());
    }
    Ok(root.join(relative))
}

/// 标记某条队列为已确认（v0.4.1 R-145 增量上传成功后调用）。
#[tauri::command]
pub fn sync_mark_confirmed_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    mutation_id: String,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .mark_confirmed(&mutation_id)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_mark_conflict_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    mutation_id: String,
    message: String,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .mark_conflict(&mutation_id, &message)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_mark_retry_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    mutation_id: String,
    message: String,
    next_retry_at: String,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .mark_retry(&mutation_id, &message, &next_retry_at)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_get_baseline_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    path: String,
) -> CommandResult<Option<SyncFileBaseline>> {
    store(vault_state.inner(), &vault_id)?
        .get_baseline(&path)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_list_baselines_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<Vec<SyncFileBaseline>> {
    store(vault_state.inner(), &vault_id)?
        .list_baselines()
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_upsert_baseline_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    baseline: SyncFileBaseline,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .upsert_baseline(&baseline)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_move_baseline_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    previous_path: String,
    path: String,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .move_baseline(&previous_path, &path)
        .map_err(map_core_error)
}

#[tauri::command]
pub fn sync_remove_baseline_cmd(
    vault_state: State<'_, VaultState>,
    vault_id: String,
    path: String,
) -> CommandResult<()> {
    store(vault_state.inner(), &vault_id)?
        .remove_baseline(&path)
        .map_err(map_core_error)
}

/// 远端变更应用到本地仓库（v0.4.1 R-147 关键命令）。
///
/// - UPSERT：原子写入文件字节 → 算指纹 → 登记 watch 写回执（防 watcher 把回写当 external 二次入队）→ 校验 hash。
/// - DELETE：把文件移入本地回收站（<vault>/.lifescale/trash/），保留 30 天可恢复。
///
/// 返回写入后的内容指纹（UPSERT），DELETE 返回空 path。
#[tauri::command]
pub fn sync_apply_remote_change_cmd(
    vault_state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    vault_id: String,
    change: RemoteChange,
) -> CommandResult<ApplyResult> {
    let root = vault_state.root_for(&vault_id)?;
    match change.kind.as_str() {
        "UPSERT" => {
            let bytes = change.content_bytes.unwrap_or_default();
            // 校验内容 hash（若远端提供）
            if let Some(expected_hash) = &change.content_hash {
                let actual = content_hash(&bytes);
                if actual != *expected_hash {
                    eprintln!(
                        "[sync] 应用远端变更 hash 不符: path={}, expected={}, actual={}",
                        change.path, expected_hash, actual
                    );
                    return Err(CapabilityError::sync_engine_failed());
                }
            }
            let rel = change.path.replace('\\', "/");
            let target = root.join(&rel);
            if let Some(parent) = target.parent() {
                if std::fs::create_dir_all(parent).is_err() {
                    eprintln!("[sync] 创建目录失败: path={}", parent.display());
                    return Err(CapabilityError::sync_engine_failed());
                }
            }
            // 原子写：tmp + rename（与 document::atomic_write_text 同策略，但写 bytes）
            atomic_write_bytes(&target, &bytes)?;
            // 算指纹并登记写回执（防 watcher 二次入队）
            let fingerprint = fingerprint_for_bytes(&target, &bytes)
                .map_err(|_| CapabilityError::sync_engine_failed())?;
            register_internal_write(
                watch_state.inner(),
                &rel,
                fingerprint.clone(),
                Some(change.mutation_id.clone()),
            );
            Ok(ApplyResult {
                path: rel.clone(),
                content_hash: Some(fingerprint.content_hash),
            })
        }
        "DELETE" => {
            let rel = change.path.replace('\\', "/");
            let target = root.join(&rel);
            if target.exists() {
                let trash_dir = root.join(".lifescale").join("trash");
                let _ = std::fs::create_dir_all(&trash_dir);
                // 回收站命名：<原文件名>.<timestamp>.bak，避免覆盖
                let stamp = std::time::SystemTime::now()
                    .duration_since(std::time::UNIX_EPOCH)
                    .unwrap_or_default()
                    .as_millis();
                let file_name = target
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_else(|| "deleted".to_string());
                let trash_path = trash_dir.join(format!("{}.{}.bak", file_name, stamp));
                if std::fs::rename(&target, &trash_path).is_err() {
                    // rename 失败（跨盘符等）退化为 copy + remove
                    let _ = std::fs::copy(&target, &trash_path);
                    let _ = std::fs::remove_file(&target);
                }
            }
            Ok(ApplyResult {
                path: String::new(),
                content_hash: None,
            })
        }
        "DIR_UPSERT" => {
            // 创建空目录（V9 完全同步）
            let rel = change.path.replace('\\', "/");
            let target = root.join(&rel);
            if std::fs::create_dir_all(&target).is_err() {
                eprintln!("[sync] 创建目录失败: path={}", target.display());
                return Err(CapabilityError::sync_engine_failed());
            }
            Ok(ApplyResult {
                path: rel,
                content_hash: None,
            })
        }
        "DIR_DELETE" => {
            // 删除空目录（仅删除空目录；若非空则跳过，文件删除逻辑负责子内容）
            let rel = change.path.replace('\\', "/");
            let target = root.join(&rel);
            if target.is_dir() {
                let _ = std::fs::remove_dir(&target);
            }
            Ok(ApplyResult {
                path: String::new(),
                content_hash: None,
            })
        }
        "MOVE" => {
            let previous = change.previous_path.unwrap_or_default().replace('\\', "/");
            let next = change.path.replace('\\', "/");
            if previous.is_empty() || next.is_empty() {
                return Err(CapabilityError::sync_engine_failed());
            }
            let source = root.join(&previous);
            let target = root.join(&next);
            if target.exists() {
                // 永不覆盖占用目标，由上层保持游标并进入冲突处理。
                return Err(CapabilityError::sync_engine_failed());
            }
            if let Some(parent) = target.parent() {
                std::fs::create_dir_all(parent)
                    .map_err(|_| CapabilityError::sync_engine_failed())?;
            }
            std::fs::rename(&source, &target).map_err(|_| CapabilityError::sync_engine_failed())?;
            Ok(ApplyResult {
                path: next,
                content_hash: change.content_hash,
            })
        }
        other => {
            eprintln!("[sync] 未知变更类型: {}", other);
            Err(CapabilityError::sync_engine_failed())
        }
    }
}

/// 远端变更载荷（前端 JSON camelCase 传入）。
#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RemoteChange {
    pub kind: String,
    pub path: String,
    pub previous_path: Option<String>,
    pub content_bytes: Option<Vec<u8>>,
    pub content_hash: Option<String>,
    pub mutation_id: String,
}

/// 应用结果（camelCase 返回前端）。
#[derive(Debug, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ApplyResult {
    pub path: String,
    pub content_hash: Option<String>,
}

/// 原子写字节（tmp + read-back + rename），失败保留原文件。
fn atomic_write_bytes(target: &std::path::Path, bytes: &[u8]) -> CommandResult<()> {
    let parent = target.parent().unwrap_or(std::path::Path::new("."));
    let tmp = parent.join(format!(".lifescale-sync-{}.tmp", uuid::Uuid::new_v4()));
    if std::fs::write(&tmp, bytes).is_err() {
        let _ = std::fs::remove_file(&tmp);
        return Err(CapabilityError::sync_engine_failed());
    }
    // read-back 校验
    let read_back = std::fs::read(&tmp).map_err(|_| {
        let _ = std::fs::remove_file(&tmp);
        CapabilityError::sync_engine_failed()
    })?;
    if read_back.as_slice() != bytes {
        let _ = std::fs::remove_file(&tmp);
        return Err(CapabilityError::sync_engine_failed());
    }
    if std::fs::rename(&tmp, target).is_err() {
        if std::fs::copy(&tmp, target).is_err() {
            let _ = std::fs::remove_file(&tmp);
            return Err(CapabilityError::sync_engine_failed());
        }
        let _ = std::fs::remove_file(&tmp);
    }
    Ok(())
}

#[allow(dead_code)]
fn unused_pathbuf_marker(_: PathBuf) {}
