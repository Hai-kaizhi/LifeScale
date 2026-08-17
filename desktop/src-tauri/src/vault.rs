use crate::{
    error::{CapabilityError, CommandResult},
    runtime,
    search::SearchState,
    watch::WatchState,
};
use serde::{Deserialize, Serialize};
use std::{
    cmp::Reverse,
    collections::{HashMap, HashSet},
    fs::{self, OpenOptions},
    io::Write,
    path::{Path, PathBuf},
    sync::Mutex,
    time::{SystemTime, UNIX_EPOCH},
};
use tauri::{AppHandle, Manager, State};
use tauri_plugin_dialog::DialogExt;
use uuid::Uuid;

const REGISTRY_FILE: &str = "lifescale-vaults.json";
const REGISTRY_SCHEMA_VERSION: u8 = 2;
/// Install-level device identity file (R-101). Lives in the app config dir —
/// NOT inside a vault — so copying a vault to another machine does not share
/// device identity (which would break `change_log`'s UNIQUE(device_id, device_seq)).
const DEVICE_ID_FILE: &str = "lifescale-device.txt";

/// Read or create the install-level device id. Stored as a plain text file in
/// the app config directory. On any read/write failure an ephemeral random id
/// is returned so startup is never blocked (per the R-101 exception path: a
/// read-only / unwritable config dir degrades to a non-persistent id).
pub fn resolve_install_device_id(config_dir: &Path) -> String {
    let path = config_dir.join(DEVICE_ID_FILE);
    if let Ok(id) = fs::read_to_string(&path) {
        let trimmed = id.trim();
        if !trimmed.is_empty() {
            return trimmed.to_owned();
        }
    }
    let new_id = Uuid::new_v4().to_string();
    // Best-effort persist; ignore errors (ephemeral fallback).
    let _ = fs::write(&path, &new_id);
    new_id
}

/// Standard subdirectories required by PRD R001-2. `create_vault`/`open_vault`
/// only create missing ones and never overwrite existing content. v0.1.5:
/// generated docs (daily cards / weekly / monthly reports) live under the
/// 「我的记录」 grouped directory. There is no fixed knowledge root — users may
/// create folders anywhere under the vault.
const STANDARD_SUBDIRS: &[&str] = &["我的记录/每日卡片", "我的记录/周报", "我的记录/月报"];

#[derive(Clone, Debug, Deserialize, PartialEq)]
#[serde(rename_all = "kebab-case")]
pub enum DirectoryPurpose {
    CreateParent,
    OpenExisting,
}

#[derive(Clone, Debug)]
struct SelectedDirectory {
    purpose: DirectoryPurpose,
    path: PathBuf,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FolderSelection {
    path: String,
    token: String,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateVaultInput {
    name: String,
    selection_token: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Vault {
    id: String,
    name: String,
    path: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
struct VaultRecord {
    #[serde(flatten)]
    vault: Vault,
    last_opened_at: u64,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum VaultAvailability {
    Available,
    Missing,
    Unreadable,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct VaultHistoryItem {
    id: String,
    name: String,
    path: String,
    last_opened_at: u64,
    availability: VaultAvailability,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
struct VaultRegistry {
    schema_version: u8,
    current_vault_id: Option<String>,
    #[serde(default, alias = "recentVaults")]
    history_vaults: Vec<VaultRecord>,
}

impl Default for VaultRegistry {
    fn default() -> Self {
        Self {
            schema_version: REGISTRY_SCHEMA_VERSION,
            current_vault_id: None,
            history_vaults: Vec::new(),
        }
    }
}

pub struct VaultState {
    selections: Mutex<HashMap<String, SelectedDirectory>>,
    registry: Mutex<VaultRegistry>,
    registry_path: PathBuf,
    install_device_id: String,
}

impl VaultState {
    pub fn load(app: &AppHandle) -> Result<Self, Box<dyn std::error::Error>> {
        let config_dir = app.path().app_config_dir()?;
        fs::create_dir_all(&config_dir)?;
        let registry_path = config_dir.join(REGISTRY_FILE);
        let mut registry = load_registry(&registry_path).unwrap_or_default();
        if migrate_registry(&mut registry) {
            persist_registry(&registry_path, &registry)?;
        }
        let install_device_id = resolve_install_device_id(&config_dir);
        Ok(Self {
            selections: Mutex::new(HashMap::new()),
            registry: Mutex::new(registry),
            registry_path,
            install_device_id,
        })
    }

    /// Install-level device identity (R-101). Stable across vaults on this
    /// install; never copied with a vault DB file.
    pub fn install_device_id(&self) -> &str {
        &self.install_device_id
    }

    #[cfg(test)]
    fn for_test(registry_path: PathBuf) -> Self {
        Self {
            selections: Mutex::new(HashMap::new()),
            registry: Mutex::new(VaultRegistry::default()),
            registry_path,
            install_device_id: Uuid::new_v4().to_string(),
        }
    }

    /// Test helper: register a single vault rooted at `root` as current, with
    /// the given id, so cross-module logic tests can resolve `root_for`.
    #[cfg(test)]
    pub fn for_test_with_current(registry_path: PathBuf, vault_id: &str, root: &Path) -> Self {
        let registry = VaultRegistry {
            schema_version: REGISTRY_SCHEMA_VERSION,
            current_vault_id: Some(vault_id.to_owned()),
            history_vaults: vec![VaultRecord {
                vault: Vault {
                    id: vault_id.to_owned(),
                    name: "TestVault".to_owned(),
                    path: root.to_string_lossy().to_string(),
                },
                last_opened_at: 1,
            }],
        };
        Self {
            selections: Mutex::new(HashMap::new()),
            registry: Mutex::new(registry),
            registry_path,
            install_device_id: Uuid::new_v4().to_string(),
        }
    }
}

pub struct VaultFsService;

impl VaultFsService {
    fn validate_name(value: &str) -> CommandResult<String> {
        let name = value.trim();
        let invalid_character = name
            .chars()
            .any(|character| character <= '\u{1f}' || r#"<>:"/\|?*"#.contains(character));
        let stem = name
            .split('.')
            .next()
            .unwrap_or_default()
            .to_ascii_uppercase();
        let reserved = matches!(stem.as_str(), "CON" | "PRN" | "AUX" | "NUL")
            || (stem.len() == 4
                && (stem.starts_with("COM") || stem.starts_with("LPT"))
                && stem[3..]
                    .parse::<u8>()
                    .is_ok_and(|number| (1..=9).contains(&number)));
        if name.is_empty()
            || name.chars().count() > 64
            || name == "."
            || name == ".."
            || invalid_character
            || name.ends_with('.')
            || name.ends_with(' ')
            || reserved
        {
            return Err(CapabilityError::new(
                "vault_name_invalid",
                "仓库名称不可用",
                "仓库名称不符合 Windows 文件夹命名规则。",
                "请修改仓库名称后重试。",
                false,
            ));
        }
        Ok(name.to_owned())
    }

    fn create(parent: &Path, name: &str) -> CommandResult<PathBuf> {
        let name = Self::validate_name(name)?;
        if !parent.is_dir() {
            return Err(CapabilityError::new(
                "vault_missing",
                "仓库位置不存在",
                "所选父目录可能已被移动或删除。",
                "请重新选择仓库位置。",
                false,
            ));
        }
        let root = parent.join(name);
        if root.exists() {
            return Err(CapabilityError::new(
                "vault_target_exists",
                "同名文件夹已经存在",
                "LifeScale 不会覆盖或接管现有的同名文件夹。",
                "请更换仓库名称，或使用“打开本地仓库”。",
                false,
            ));
        }
        fs::create_dir(&root).map_err(|_| {
            CapabilityError::new(
                "vault_not_writable",
                "无法创建仓库文件夹",
                "所选位置不可写，新的仓库文件夹没有创建。",
                "请检查目录权限，或选择其他位置。",
                false,
            )
        })?;
        // R001-2: create the standard subdirectories for a brand-new library.
        // Any failure here rolls back everything we just created.
        if let Err(error) = ensure_standard_subdirs(&root) {
            rollback_empty_directories(std::slice::from_ref(&root));
            return Err(error);
        }
        if let Err(error) = probe_writable(&root) {
            rollback_empty_directories(std::slice::from_ref(&root));
            return Err(error);
        }
        Ok(root)
    }

    fn open(root: &Path) -> CommandResult<()> {
        if !root.exists() {
            return Err(CapabilityError::new(
                "vault_missing",
                "原仓库位置不可用",
                "该文件夹可能已被移动或删除。",
                "请重新选择本地仓库。",
                false,
            ));
        }
        if !root.is_dir() || fs::read_dir(root).is_err() {
            return Err(CapabilityError::new(
                "vault_unreadable",
                "暂时无法读取本地仓库",
                "LifeScale 无法读取所选文件夹。",
                "请检查目录权限后重试。",
                true,
            ));
        }
        // R001-2/009: only create missing standard subdirs; never touch
        // existing files or directories.
        ensure_standard_subdirs(root)?;
        probe_writable(root)?;
        Ok(())
    }
}

fn rollback_empty_directories(created: &[PathBuf]) {
    for path in created.iter().rev() {
        let _ = fs::remove_dir(path);
    }
}

fn probe_writable(root: &Path) -> CommandResult<()> {
    let probe = root.join(format!(".lifescale-write-test-{}.tmp", Uuid::new_v4()));
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&probe)
        .map_err(|_| {
            CapabilityError::new(
                "vault_not_writable",
                "无法写入本地仓库",
                "所选文件夹没有可用的写入权限。",
                "请检查目录权限，或选择其他文件夹。",
                false,
            )
        })?;
    let result = file.write_all(b"LifeScale write probe");
    drop(file);
    let removed = fs::remove_file(&probe);
    if result.is_err() || removed.is_err() {
        return Err(CapabilityError::new(
            "vault_not_writable",
            "无法安全写入本地仓库",
            "写入权限检查未能完整完成。",
            "请检查目录权限，或选择其他文件夹。",
            false,
        ));
    }
    Ok(())
}

fn now_millis() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .try_into()
        .unwrap_or(u64::MAX)
}

/// R001-2/009: ensure every standard subdirectory exists. Only missing
/// directories are created; existing files/directories are left untouched.
fn ensure_standard_subdirs(root: &Path) -> CommandResult<()> {
    for relative in STANDARD_SUBDIRS {
        let path = root.join(relative);
        if path.exists() {
            continue;
        }
        // create_dir_all is idempotent and only errors if creation fails.
        if fs::create_dir_all(&path).is_err() {
            return Err(CapabilityError::new(
                "vault_init_failed",
                "文档库初始化失败",
                "LifeScale 无法创建标准子目录。",
                "请检查目录权限或处理同名文件后重试。",
                true,
            ));
        }
    }
    Ok(())
}

impl VaultState {
    /// Resolve the canonical root path of the currently active vault.
    /// Returns `vault_missing` if no vault is active or its directory is gone.
    pub fn current_root(&self) -> CommandResult<PathBuf> {
        let registry = self
            .registry
            .lock()
            .map_err(|_| CapabilityError::registry_failed())?;
        let id = registry
            .current_vault_id
            .as_deref()
            .ok_or_else(CapabilityError::vault_missing_internal)?;
        let record = registry
            .history_vaults
            .iter()
            .find(|record| record.vault.id == id)
            .ok_or_else(CapabilityError::vault_missing_internal)?;
        let root = PathBuf::from(&record.vault.path);
        if !root.is_dir() {
            return Err(CapabilityError::vault_missing_internal());
        }
        Ok(root)
    }

    /// Resolve the root path of an arbitrary vault id from the registry.
    pub fn root_for(&self, vault_id: &str) -> CommandResult<PathBuf> {
        let registry = self
            .registry
            .lock()
            .map_err(|_| CapabilityError::registry_failed())?;
        let record = registry
            .history_vaults
            .iter()
            .find(|record| record.vault.id == vault_id)
            .ok_or_else(CapabilityError::vault_missing_internal)?;
        let root = PathBuf::from(&record.vault.path);
        if !root.is_dir() {
            return Err(CapabilityError::vault_missing_internal());
        }
        Ok(root)
    }

    /// Snapshot of the currently active vault (id/name/path), or None when no
    /// vault is selected.
    pub fn current_vault_info(&self) -> Result<Option<CurrentVault>, ()> {
        let registry = self.registry.lock().map_err(|_| ())?;
        let Some(id) = registry.current_vault_id.as_deref() else {
            return Ok(None);
        };
        let record = registry
            .history_vaults
            .iter()
            .find(|record| record.vault.id == id);
        Ok(record.map(|record| CurrentVault {
            id: record.vault.id.clone(),
            name: record.vault.name.clone(),
            path: record.vault.path.clone(),
        }))
    }
}

/// Lightweight view of the currently active vault for bootstrap routing.
#[derive(Clone, Debug)]
pub struct CurrentVault {
    pub id: String,
    pub name: String,
    pub path: String,
}

fn normalize_windows_path(path: &str) -> String {
    if let Some(unc_path) = path.strip_prefix(r"\\?\UNC\") {
        return format!(r"\\{unc_path}");
    }
    path.strip_prefix(r"\\?\").unwrap_or(path).to_owned()
}

fn normalized_path(path: &Path) -> String {
    normalize_windows_path(&path.to_string_lossy())
}

fn path_key(path: &str) -> String {
    let path = normalize_windows_path(path);
    if cfg!(windows) {
        path.to_lowercase()
    } else {
        path
    }
}

fn migrate_registry(registry: &mut VaultRegistry) -> bool {
    let previous = registry.clone();
    let current_path_key = registry.current_vault_id.as_deref().and_then(|current_id| {
        registry
            .history_vaults
            .iter()
            .find(|record| record.vault.id == current_id)
            .map(|record| path_key(&record.vault.path))
    });

    for record in &mut registry.history_vaults {
        record.vault.path = normalize_windows_path(&record.vault.path);
    }
    registry
        .history_vaults
        .sort_by_key(|record| Reverse(record.last_opened_at));
    let mut seen = HashSet::new();
    registry
        .history_vaults
        .retain(|record| seen.insert(path_key(&record.vault.path)));
    registry.current_vault_id = current_path_key.and_then(|current_key| {
        registry
            .history_vaults
            .iter()
            .find(|record| path_key(&record.vault.path) == current_key)
            .map(|record| record.vault.id.clone())
    });
    registry.schema_version = REGISTRY_SCHEMA_VERSION;
    *registry != previous
}

fn display_name(path: &Path) -> String {
    path.file_name()
        .and_then(|name| name.to_str())
        .filter(|name| !name.is_empty())
        .unwrap_or("LifeScale")
        .to_owned()
}

fn register_vault(
    state: &VaultState,
    path: &Path,
    preferred_name: Option<String>,
) -> CommandResult<Vault> {
    let canonical = fs::canonicalize(path).map_err(|_| {
        CapabilityError::new(
            "vault_unreadable",
            "无法确认仓库位置",
            "LifeScale 无法解析所选文件夹的真实路径。",
            "请重新选择本地仓库。",
            true,
        )
    })?;
    let path = normalized_path(&canonical);
    let mut registry = state
        .registry
        .lock()
        .map_err(|_| CapabilityError::registry_failed())?;
    let previous = registry.clone();
    let existing = registry
        .history_vaults
        .iter()
        .find(|record| path_key(&record.vault.path) == path_key(&path))
        .map(|record| record.vault.clone());
    let vault = existing.unwrap_or_else(|| Vault {
        id: Uuid::new_v4().to_string(),
        name: preferred_name.unwrap_or_else(|| display_name(&canonical)),
        path: path.clone(),
    });
    registry
        .history_vaults
        .retain(|record| path_key(&record.vault.path) != path_key(&path));
    let newest_timestamp = registry
        .history_vaults
        .iter()
        .map(|record| record.last_opened_at)
        .max()
        .unwrap_or_default()
        .saturating_add(1)
        .max(now_millis());
    registry.history_vaults.push(VaultRecord {
        vault: vault.clone(),
        last_opened_at: newest_timestamp,
    });
    registry
        .history_vaults
        .sort_by_key(|record| Reverse(record.last_opened_at));
    registry.current_vault_id = Some(vault.id.clone());
    if persist_registry(&state.registry_path, &registry).is_err() {
        *registry = previous;
        return Err(CapabilityError::registry_failed());
    }
    Ok(vault)
}

fn persist_registry(path: &Path, registry: &VaultRegistry) -> std::io::Result<()> {
    let contents = serde_json::to_vec_pretty(registry)?;
    let temporary = path.with_extension("json.tmp");
    let backup = path.with_extension("json.bak");
    fs::write(&temporary, contents)?;
    let _: VaultRegistry =
        serde_json::from_slice(&fs::read(&temporary)?).map_err(std::io::Error::other)?;
    if path.exists() {
        fs::copy(path, &backup)?;
        fs::remove_file(path)?;
    }
    if let Err(error) = fs::rename(&temporary, path) {
        if backup.exists() {
            let _ = fs::copy(&backup, path);
        }
        return Err(error);
    }
    Ok(())
}

fn load_registry(path: &Path) -> std::io::Result<VaultRegistry> {
    if !path.exists() {
        return Ok(VaultRegistry::default());
    }
    let primary = fs::read(path)
        .and_then(|value| serde_json::from_slice(&value).map_err(std::io::Error::other));
    if primary.is_ok() {
        return primary;
    }
    let backup = path.with_extension("json.bak");
    fs::read(backup).and_then(|value| serde_json::from_slice(&value).map_err(std::io::Error::other))
}

fn selected_directory(
    state: &VaultState,
    token: &str,
    purpose: DirectoryPurpose,
) -> CommandResult<PathBuf> {
    let selections = state
        .selections
        .lock()
        .map_err(|_| CapabilityError::selection_expired())?;
    let selected = selections
        .get(token)
        .filter(|selection| selection.purpose == purpose)
        .ok_or_else(CapabilityError::selection_expired)?;
    Ok(selected.path.clone())
}

fn consume_selection(state: &VaultState, token: &str) {
    if let Ok(mut selections) = state.selections.lock() {
        selections.remove(token);
    }
}

fn remove_history_record(registry: &mut VaultRegistry, id: &str) {
    registry
        .history_vaults
        .retain(|record| record.vault.id != id);
    if registry.current_vault_id.as_deref() == Some(id) {
        registry.current_vault_id = None;
    }
}

#[tauri::command]
pub fn get_install_device_id(state: State<'_, VaultState>) -> String {
    state.install_device_id().to_owned()
}

#[tauri::command]
pub async fn select_vault_directory(
    app: AppHandle,
    state: State<'_, VaultState>,
    purpose: DirectoryPurpose,
) -> CommandResult<Option<FolderSelection>> {
    let title = if purpose == DirectoryPurpose::CreateParent {
        "选择新仓库的存放位置"
    } else {
        "选择已有 LifeScale 仓库"
    };
    let selected = app.dialog().file().set_title(title).blocking_pick_folder();
    let Some(selected) = selected else {
        return Ok(None);
    };
    let path = selected.into_path().map_err(|_| {
        CapabilityError::new(
            "vault_unreadable",
            "无法读取所选位置",
            "Windows 返回了无法识别的目录位置。",
            "请重新选择目录。",
            true,
        )
    })?;
    let canonical = fs::canonicalize(path).map_err(|_| {
        CapabilityError::new(
            "vault_unreadable",
            "无法读取所选位置",
            "所选目录可能已被移动或没有读取权限。",
            "请重新选择目录。",
            true,
        )
    })?;
    let token = Uuid::new_v4().to_string();
    state
        .selections
        .lock()
        .map_err(|_| CapabilityError::selection_expired())?
        .insert(
            token.clone(),
            SelectedDirectory {
                purpose,
                path: canonical.clone(),
            },
        );
    Ok(Some(FolderSelection {
        path: normalized_path(&canonical),
        token,
    }))
}

#[tauri::command]
pub fn create_vault(
    app: AppHandle,
    state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    search_state: State<'_, SearchState>,
    input: CreateVaultInput,
) -> CommandResult<Vault> {
    let parent = selected_directory(
        &state,
        &input.selection_token,
        DirectoryPurpose::CreateParent,
    )?;
    let root = VaultFsService::create(&parent, &input.name)?;
    match register_vault(&state, &root, Some(input.name.trim().to_owned())) {
        Ok(vault) => {
            consume_selection(&state, &input.selection_token);
            runtime::activate_vault_runtime(
                &app,
                state.inner(),
                watch_state.inner(),
                search_state.inner(),
            )?;
            Ok(vault)
        }
        Err(error) => {
            rollback_empty_directories(std::slice::from_ref(&root));
            Err(error)
        }
    }
}

#[tauri::command]
pub fn open_vault(
    app: AppHandle,
    state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    search_state: State<'_, SearchState>,
    selection_token: String,
) -> CommandResult<Vault> {
    let root = selected_directory(&state, &selection_token, DirectoryPurpose::OpenExisting)?;
    VaultFsService::open(&root)?;
    let vault = register_vault(&state, &root, None)?;
    consume_selection(&state, &selection_token);
    runtime::activate_vault_runtime(
        &app,
        state.inner(),
        watch_state.inner(),
        search_state.inner(),
    )?;
    Ok(vault)
}

#[tauri::command]
pub fn list_vault_history(state: State<'_, VaultState>) -> CommandResult<Vec<VaultHistoryItem>> {
    let registry = state
        .registry
        .lock()
        .map_err(|_| CapabilityError::registry_failed())?;
    Ok(registry
        .history_vaults
        .iter()
        .map(|record| {
            let root = Path::new(&record.vault.path);
            let availability = if !root.exists() {
                VaultAvailability::Missing
            } else if !root.is_dir() || fs::read_dir(root).is_err() {
                VaultAvailability::Unreadable
            } else {
                VaultAvailability::Available
            };
            VaultHistoryItem {
                id: record.vault.id.clone(),
                name: record.vault.name.clone(),
                path: record.vault.path.clone(),
                last_opened_at: record.last_opened_at,
                availability,
            }
        })
        .collect())
}

#[tauri::command]
pub fn activate_vault_history(
    app: AppHandle,
    state: State<'_, VaultState>,
    watch_state: State<'_, WatchState>,
    search_state: State<'_, SearchState>,
    id: String,
) -> CommandResult<Vault> {
    let path = {
        let registry = state
            .registry
            .lock()
            .map_err(|_| CapabilityError::registry_failed())?;
        registry
            .history_vaults
            .iter()
            .find(|record| record.vault.id == id)
            .map(|record| PathBuf::from(&record.vault.path))
            .ok_or_else(|| {
                CapabilityError::new(
                    "vault_missing",
                    "历史仓库记录不存在",
                    "该仓库可能已经从历史记录中移除。",
                    "请重新选择本地仓库。",
                    false,
                )
            })?
    };
    VaultFsService::open(&path)?;
    let vault = register_vault(&state, &path, None)?;
    runtime::activate_vault_runtime(
        &app,
        state.inner(),
        watch_state.inner(),
        search_state.inner(),
    )?;
    Ok(vault)
}

#[tauri::command]
pub fn remove_vault_history(state: State<'_, VaultState>, id: String) -> CommandResult<()> {
    let mut registry = state
        .registry
        .lock()
        .map_err(|_| CapabilityError::registry_failed())?;
    let previous = registry.clone();
    remove_history_record(&mut registry, &id);
    if persist_registry(&state.registry_path, &registry).is_err() {
        *registry = previous;
        return Err(CapabilityError::registry_failed());
    }
    Ok(())
}

#[tauri::command]
pub fn get_current_vault(state: State<'_, VaultState>) -> CommandResult<Option<Vault>> {
    let registry = state
        .registry
        .lock()
        .map_err(|_| CapabilityError::registry_failed())?;
    let Some(id) = registry.current_vault_id.as_deref() else {
        return Ok(None);
    };
    Ok(registry
        .history_vaults
        .iter()
        .find(|record| record.vault.id == id)
        .map(|record| record.vault.clone()))
}

#[cfg(test)]
mod tests {
    use super::*;
    use tempfile::tempdir;

    #[test]
    fn validates_windows_names() {
        assert_eq!(
            VaultFsService::validate_name("  我的 LifeScale  ").unwrap(),
            "我的 LifeScale"
        );
        for invalid in ["", "CON", "LPT9.txt", "notes?", "name.", ".."] {
            assert!(VaultFsService::validate_name(invalid).is_err(), "{invalid}");
        }
    }

    #[test]
    fn creates_root_with_standard_subdirectories() {
        let parent = tempdir().unwrap();
        let root = VaultFsService::create(parent.path(), "MyLife").unwrap();
        assert_eq!(root, parent.path().join("MyLife"));
        // R001-2: a brand-new library must contain the generated-doc parent dir.
        let mut entries: Vec<String> = fs::read_dir(&root)
            .unwrap()
            .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
            .collect();
        entries.sort();
        assert_eq!(entries, vec!["我的记录"]);
        for subdir in ["我的记录/每日卡片", "我的记录/周报", "我的记录/月报"] {
            assert!(root.join(subdir).is_dir(), "missing {subdir}");
        }
    }

    #[test]
    fn refuses_to_replace_same_name_directory() {
        let parent = tempdir().unwrap();
        fs::create_dir(parent.path().join("MyLife")).unwrap();
        let result = VaultFsService::create(parent.path(), "MyLife");
        assert_eq!(result.unwrap_err().code, "vault_target_exists");
    }

    #[test]
    fn opens_existing_directory_without_overwriting_content() {
        let root = tempdir().unwrap();
        fs::write(root.path().join("keep.md"), "keep me").unwrap();
        VaultFsService::open(root.path()).unwrap();
        assert_eq!(
            fs::read_to_string(root.path().join("keep.md")).unwrap(),
            "keep me"
        );
        // R001-2/009: opening an existing library only *adds* missing standard
        // subdirs; the pre-existing file is preserved.
        assert!(root.path().join("keep.md").exists());
        assert!(root.path().join("我的记录/每日卡片").is_dir());
    }

    #[test]
    fn normalizes_windows_drive_and_unc_paths() {
        assert_eq!(normalize_windows_path(r"\\?\H:\MyLife"), r"H:\MyLife");
        assert_eq!(
            normalize_windows_path(r"\\?\UNC\server\share\LifeScale"),
            r"\\server\share\LifeScale"
        );
        assert_eq!(normalize_windows_path(r"H:\MyLife"), r"H:\MyLife");
    }

    #[test]
    fn migrates_legacy_registry_paths_and_deduplicates_case_insensitively() {
        let mut registry: VaultRegistry = serde_json::from_value(serde_json::json!({
            "schemaVersion": 1,
            "currentVaultId": "vault-newer",
            "recentVaults": [
                {
                    "id": "vault-older",
                    "name": "MyLife old",
                    "path": "\\\\?\\H:\\MyLife",
                    "lastOpenedAt": 10
                },
                {
                    "id": "vault-newer",
                    "name": "MyLife",
                    "path": "h:\\mylife",
                    "lastOpenedAt": 20
                }
            ]
        }))
        .unwrap();

        assert!(migrate_registry(&mut registry));
        assert_eq!(registry.schema_version, REGISTRY_SCHEMA_VERSION);
        assert_eq!(registry.history_vaults.len(), 1);
        assert_eq!(registry.history_vaults[0].vault.path, r"h:\mylife");
        assert_eq!(registry.current_vault_id.as_deref(), Some("vault-newer"));
    }

    #[test]
    fn registry_deduplicates_paths_and_keeps_all_history_items() {
        let config = tempdir().unwrap();
        let state = VaultState::for_test(config.path().join(REGISTRY_FILE));
        let roots = tempdir().unwrap();
        for index in 0..6 {
            let path = roots.path().join(format!("vault-{index}"));
            fs::create_dir(&path).unwrap();
            register_vault(&state, &path, None).unwrap();
        }
        let registry = state.registry.lock().unwrap();
        assert_eq!(registry.history_vaults.len(), 6);
        assert_eq!(
            registry.current_vault_id.as_deref(),
            registry
                .history_vaults
                .first()
                .map(|item| item.vault.id.as_str())
        );
    }

    #[test]
    fn removing_history_does_not_delete_the_directory() {
        let root = tempdir().unwrap();
        let kept_file = root.path().join("keep.md");
        fs::write(&kept_file, "keep me").unwrap();
        let mut registry = VaultRegistry {
            schema_version: REGISTRY_SCHEMA_VERSION,
            current_vault_id: Some("vault-1".to_owned()),
            history_vaults: vec![VaultRecord {
                vault: Vault {
                    id: "vault-1".to_owned(),
                    name: "MyLife".to_owned(),
                    path: root.path().to_string_lossy().to_string(),
                },
                last_opened_at: 1,
            }],
        };

        remove_history_record(&mut registry, "vault-1");

        assert!(registry.history_vaults.is_empty());
        assert!(registry.current_vault_id.is_none());
        assert_eq!(fs::read_to_string(kept_file).unwrap(), "keep me");
    }
}
