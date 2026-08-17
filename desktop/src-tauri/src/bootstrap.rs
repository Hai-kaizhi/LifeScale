//! Bootstrap adapter: implements `BootstrapPort.inspect`.
//!
//! Routes the app to `setup` / `workspace` / `blocked`. Performs the RINF005-3
//! work-state recovery probe and surfaces a recovery notice when SQLite was
//! restored from backup.

use crate::error::{CapabilityError, CommandResult};
use crate::store_probe;
use crate::vault::{VaultAvailability, VaultState};
use serde::Serialize;
use std::fs;
use tauri::State;

/// TS `StartupDestination` discriminated union, serialised with a `kind` tag.
#[derive(Clone, Debug, Serialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum StartupDestination {
    Setup {
        notice: Option<CapabilityError>,
    },
    Workspace {
        vault: VaultInfo,
        recovery_notice: Option<String>,
    },
    Blocked {
        error: CapabilityError,
    },
}

#[derive(Clone, Debug, Serialize)]
pub struct VaultInfo {
    pub id: String,
    pub name: String,
    pub path: String,
}

/// Determine the startup route. The recovery notice is produced by probing the
/// SQLite work-state; a recoverable corruption is surfaced but does not block.
#[tauri::command]
pub fn inspect_startup(state: State<'_, VaultState>) -> CommandResult<StartupDestination> {
    let current = match state.current_vault_info() {
        Ok(Some(vault)) => vault,
        Ok(None) => return Ok(StartupDestination::Setup { notice: None }),
        Err(_) => return Err(CapabilityError::corrupt_config()),
    };
    // Probe availability of the current vault's directory.
    let root = std::path::PathBuf::from(&current.path);
    let availability = probe_availability(&root);
    match availability {
        VaultAvailability::Missing => Ok(StartupDestination::Setup {
            notice: Some(missing_notice()),
        }),
        VaultAvailability::Unreadable => Ok(StartupDestination::Setup {
            notice: Some(unreadable_notice()),
        }),
        VaultAvailability::Available => {
            // Probe the SQLite work-state; a recoverable corruption yields a
            // recovery notice but still routes to the workspace.
            let recovery_notice = match store_probe::open_store(&root) {
                Ok(opened) => opened.recovery_notice,
                Err(_) => {
                    // Unrecoverable storage blocks startup.
                    return Ok(StartupDestination::Blocked {
                        error: CapabilityError::storage_unrecoverable(),
                    });
                }
            };
            Ok(StartupDestination::Workspace {
                vault: VaultInfo {
                    id: current.id,
                    name: current.name,
                    path: current.path,
                },
                recovery_notice,
            })
        }
    }
}

fn probe_availability(root: &std::path::Path) -> VaultAvailability {
    if !root.exists() {
        return VaultAvailability::Missing;
    }
    if !root.is_dir() || fs::read_dir(root).is_err() {
        return VaultAvailability::Unreadable;
    }
    VaultAvailability::Available
}

fn missing_notice() -> CapabilityError {
    CapabilityError::new(
        "vault_missing",
        "原文档库未找到",
        "上次使用的文档库可能已被移动或删除。",
        "请重新选择本地仓库。",
        false,
    )
}

fn unreadable_notice() -> CapabilityError {
    CapabilityError::new(
        "vault_unreadable",
        "暂时无法读取文档库",
        "LifeScale 无法读取上次使用的文档库目录。",
        "请检查目录权限后重试。",
        true,
    )
}
