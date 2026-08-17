//! Knowledge-base adapter: implements `KnowledgePort` over the local
//! filesystem. v0.1.5: there is no fixed knowledge root — the tree mirrors the
//! whole vault (the generated 「我的记录」 area shows read-only; user-created
//! folders/files anywhere else are fully editable).
//!
//! Data truth source: the real vault directory tree (folders + all business files).
//! The `.lifescale/knowledge-meta.json` sidecar is rebuildable derived data
//! holding only the tree revision (optimistic-concurrency token) and the
//! recycle-area manifest (`trash`). Losing the sidecar is recoverable by
//! rescanning the vault and `.lifescale/trash/` (R-009).

use crate::error::{CapabilityError, CommandResult};
use crate::vault::VaultState;
use chrono::Utc;
use lifescale_core::is_generated_path;
use serde::{Deserialize, Serialize};
use std::{
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
};
use tauri::State;

const TRASH_DIR: &str = ".lifescale/trash";
const META_RELATIVE: &str = ".lifescale/knowledge-meta.json";
const META_SCHEMA_VERSION: u16 = 1;
const LAYOUT_RELATIVE: &str = ".lifescale/knowledge-layout.json";
const LAYOUT_SCHEMA_VERSION: u16 = 1;

// -- Domain types mirroring `src/domain/model.ts` ----------------------------

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum KnowledgeNodeKind {
    Folder,
    Note,
    File,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct KnowledgeNode {
    pub id: String,
    pub kind: KnowledgeNodeKind,
    pub name: String,
    pub path: String,
    pub children: Vec<KnowledgeNode>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct KnowledgeTreeSnapshot {
    pub revision: u64,
    pub layout_revision: u64,
    pub nodes: Vec<KnowledgeNode>,
    pub trash_count: usize,
    pub warnings: Vec<String>,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TrashedKnowledgeItem {
    pub id: String,
    pub kind: KnowledgeNodeKind,
    pub name: String,
    pub original_path: String,
    pub trashed_at: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct MutationResult {
    pub tree: KnowledgeTreeSnapshot,
    pub selected_path: String,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CreateInput {
    pub vault_id: String,
    pub parent_path: String,
    pub kind: KnowledgeNodeKind,
    pub name: String,
    pub expected_revision: u64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PathMutationInput {
    pub vault_id: String,
    pub path: String,
    pub expected_revision: u64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RenameInput {
    pub vault_id: String,
    pub path: String,
    pub name: String,
    pub expected_revision: u64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaceNodeInput {
    pub vault_id: String,
    pub node_id: String,
    pub target_parent_id: Option<String>,
    pub target_index: usize,
    pub expected_layout_revision: u64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RestoreInput {
    pub vault_id: String,
    pub trash_id: String,
    pub target_folder_path: String,
    pub name: String,
    pub expected_revision: u64,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ResolveLinkInput {
    pub vault_id: String,
    pub source_path: String,
    pub href: String,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DocumentRef {
    pub path: String,
    pub kind: &'static str,
}

// -- Sidecar metadata --------------------------------------------------------

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct KnowledgeMeta {
    schema_version: u16,
    tree_revision: u64,
    trash: Vec<TrashRecord>,
}

impl Default for KnowledgeMeta {
    fn default() -> Self {
        Self {
            schema_version: META_SCHEMA_VERSION,
            tree_revision: 1,
            trash: Vec::new(),
        }
    }
}

/// A trash entry persisted in the sidecar. `storage_path` is relative to the
/// vault root (under `.lifescale/trash/`).
#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct TrashRecord {
    id: String,
    kind: KnowledgeNodeKind,
    name: String,
    original_path: String,
    trashed_at: String,
    storage_path: String,
    #[serde(default)]
    layout_entries: Vec<KnowledgeLayoutEntry>,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct KnowledgeLayout {
    schema_version: u16,
    revision: u64,
    entries: Vec<KnowledgeLayoutEntry>,
}

impl Default for KnowledgeLayout {
    fn default() -> Self {
        Self {
            schema_version: LAYOUT_SCHEMA_VERSION,
            revision: 1,
            entries: Vec::new(),
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct KnowledgeLayoutEntry {
    id: String,
    path: String,
    parent_id: Option<String>,
    order: usize,
}

// =========================================================================
// load_tree
// =========================================================================

pub fn load_tree_logic(state: &VaultState, vault_id: &str) -> CommandResult<KnowledgeTreeSnapshot> {
    let root = state.root_for(vault_id)?;
    // The tree mirrors the real vault root: it shows `daily/`, `notes/` and
    // `review/` exactly as they are on disk (".lifescale" is skipped by
    // `scan_dir`'s dotfile rule). All folders and files are editable
    // (create/rename/move/delete); only link resolution stays scoped to
    // `notes/` (knowledge links resolve within the knowledge base).
    let nodes = scan_root(&root)?;
    let meta = load_meta(&root)?;
    snapshot(&root, &nodes, &meta)
}

/// Scan the vault root, producing top-level `KnowledgeNode`s whose `path` is
/// the bare folder name (e.g. `daily`, `notes`, `review`). Unlike `scan_dir`,
/// the root scan does not anchor paths under a `notes/` prefix.
fn scan_root(root: &Path) -> CommandResult<Vec<KnowledgeNode>> {
    let entries = match fs::read_dir(root) {
        Ok(e) => e,
        Err(_) => return Err(CapabilityError::knowledge_read_failed()),
    };
    let mut nodes = Vec::new();
    for entry in entries.flatten() {
        let file_type = match entry.file_type() {
            Ok(t) => t,
            Err(_) => continue,
        };
        let name = entry.file_name().to_string_lossy().to_string();
        // Skip dotfiles (covers `.lifescale`).
        if name.starts_with('.') {
            continue;
        }
        if file_type.is_dir() {
            let children = scan_dir(&entry.path(), &name)?;
            nodes.push(KnowledgeNode {
                id: String::new(),
                kind: KnowledgeNodeKind::Folder,
                name: name.clone(),
                path: name,
                children,
            });
        } else if file_type.is_file() {
            nodes.push(KnowledgeNode {
                id: String::new(),
                kind: if name.to_lowercase().ends_with(".md") {
                    KnowledgeNodeKind::Note
                } else {
                    KnowledgeNodeKind::File
                },
                name: name.clone(),
                path: name,
                children: Vec::new(),
            });
        }
    }
    Ok(nodes)
}

#[derive(Clone)]
struct PhysicalNode {
    kind: KnowledgeNodeKind,
    name: String,
    path: String,
    parent_path: Option<String>,
}

fn flatten_physical(
    nodes: &[KnowledgeNode],
    parent_path: Option<&str>,
    output: &mut Vec<PhysicalNode>,
) {
    for node in nodes {
        output.push(PhysicalNode {
            kind: node.kind,
            name: node.name.clone(),
            path: node.path.clone(),
            parent_path: parent_path.map(str::to_owned),
        });
        flatten_physical(&node.children, Some(&node.path), output);
    }
}

fn load_and_reconcile_layout(
    root: &Path,
    nodes: &[KnowledgeNode],
) -> CommandResult<(KnowledgeLayout, Vec<String>)> {
    let path = root.join(LAYOUT_RELATIVE);
    let mut warnings = Vec::new();
    let (mut layout, existed) = match fs::read_to_string(&path) {
        Ok(text) => match serde_json::from_str::<KnowledgeLayout>(&text) {
            Ok(layout) if layout.schema_version == LAYOUT_SCHEMA_VERSION => (layout, true),
            _ => {
                let backup = root.join(format!(
                    ".lifescale/knowledge-layout.corrupt-{}.json",
                    uuid::Uuid::new_v4()
                ));
                let _ = fs::rename(&path, backup);
                warnings.push("知识库显示布局已损坏，已保留备份并按文件树重建。".to_owned());
                (KnowledgeLayout::default(), false)
            }
        },
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            (KnowledgeLayout::default(), false)
        }
        Err(_) => return Err(CapabilityError::knowledge_read_failed()),
    };

    let sorted = sort_nodes(nodes);
    let mut physical = Vec::new();
    flatten_physical(&sorted, None, &mut physical);
    let physical_paths: HashSet<&str> = physical.iter().map(|node| node.path.as_str()).collect();
    let mut seen_paths = HashSet::new();
    let mut seen_ids = HashSet::new();
    let original_len = layout.entries.len();
    layout.entries.retain(|entry| {
        physical_paths.contains(entry.path.as_str())
            && seen_paths.insert(entry.path.clone())
            && seen_ids.insert(entry.id.clone())
    });
    let mut changed = layout.entries.len() != original_len;

    let mut path_to_id: HashMap<String, String> = layout
        .entries
        .iter()
        .map(|entry| (entry.path.clone(), entry.id.clone()))
        .collect();
    for node in &physical {
        if path_to_id.contains_key(&node.path) {
            continue;
        }
        let id = uuid::Uuid::new_v4().to_string();
        let parent_id = node
            .parent_path
            .as_ref()
            .and_then(|parent| path_to_id.get(parent))
            .cloned();
        let order = layout
            .entries
            .iter()
            .filter(|entry| entry.parent_id == parent_id)
            .count();
        layout.entries.push(KnowledgeLayoutEntry {
            id: id.clone(),
            path: node.path.clone(),
            parent_id,
            order,
        });
        path_to_id.insert(node.path.clone(), id);
        changed = true;
    }

    let folder_ids: HashSet<String> = physical
        .iter()
        .filter(|node| node.kind == KnowledgeNodeKind::Folder)
        .filter_map(|node| path_to_id.get(&node.path).cloned())
        .collect();
    let parent_by_id: HashMap<String, Option<String>> = layout
        .entries
        .iter()
        .map(|entry| (entry.id.clone(), entry.parent_id.clone()))
        .collect();
    for entry in &mut layout.entries {
        // Validate/repair the parent: it must exist, not be self, and not form
        // a cycle. (Written without `Option::is_none_or`, which is MSRV 1.82.)
        let valid_parent = match entry.parent_id.as_ref() {
            None => true,
            Some(parent_id) => {
                if !folder_ids.contains(parent_id) || parent_id == &entry.id {
                    false
                } else {
                    let mut current = Some(parent_id.as_str());
                    let mut visited = HashSet::new();
                    let mut ok = true;
                    while let Some(id) = current {
                        if id == entry.id {
                            ok = false;
                            break;
                        }
                        if !visited.insert(id) {
                            ok = false;
                            break;
                        }
                        current = parent_by_id.get(id).and_then(|parent| parent.as_deref());
                    }
                    ok
                }
            }
        };
        if !valid_parent {
            let fallback = physical
                .iter()
                .find(|node| node.path == entry.path)
                .and_then(|node| node.parent_path.as_ref())
                .and_then(|parent| path_to_id.get(parent))
                .cloned();
            if entry.parent_id != fallback {
                entry.parent_id = fallback;
                changed = true;
            }
        }
    }

    let mut groups: HashMap<Option<String>, Vec<usize>> = HashMap::new();
    for (index, entry) in layout.entries.iter().enumerate() {
        groups
            .entry(entry.parent_id.clone())
            .or_default()
            .push(index);
    }
    for indexes in groups.values_mut() {
        indexes.sort_by_key(|index| layout.entries[*index].order);
        for (order, index) in indexes.iter().enumerate() {
            if layout.entries[*index].order != order {
                layout.entries[*index].order = order;
                changed = true;
            }
        }
    }

    if changed && existed {
        layout.revision += 1;
    }
    if changed || !existed {
        save_layout(root, &layout)?;
    }
    Ok((layout, warnings))
}

fn build_visual_tree(nodes: &[KnowledgeNode], layout: &KnowledgeLayout) -> Vec<KnowledgeNode> {
    let sorted = sort_nodes(nodes);
    let mut physical = Vec::new();
    flatten_physical(&sorted, None, &mut physical);
    let physical_by_path: HashMap<String, PhysicalNode> = physical
        .into_iter()
        .map(|node| (node.path.clone(), node))
        .collect();
    let mut children: HashMap<Option<String>, Vec<&KnowledgeLayoutEntry>> = HashMap::new();
    for entry in &layout.entries {
        children
            .entry(entry.parent_id.clone())
            .or_default()
            .push(entry);
    }
    for entries in children.values_mut() {
        entries.sort_by_key(|entry| entry.order);
    }

    fn build(
        parent_id: Option<String>,
        children: &HashMap<Option<String>, Vec<&KnowledgeLayoutEntry>>,
        physical_by_path: &HashMap<String, PhysicalNode>,
    ) -> Vec<KnowledgeNode> {
        children
            .get(&parent_id)
            .into_iter()
            .flatten()
            .filter_map(|entry| {
                let physical = physical_by_path.get(&entry.path)?;
                let child_nodes = if physical.kind == KnowledgeNodeKind::Folder {
                    build(Some(entry.id.clone()), children, physical_by_path)
                } else {
                    Vec::new()
                };
                Some(KnowledgeNode {
                    id: entry.id.clone(),
                    kind: physical.kind,
                    name: physical.name.clone(),
                    path: physical.path.clone(),
                    children: child_nodes,
                })
            })
            .collect()
    }

    build(None, &children, &physical_by_path)
}

fn snapshot(
    root: &Path,
    nodes: &[KnowledgeNode],
    meta: &KnowledgeMeta,
) -> CommandResult<KnowledgeTreeSnapshot> {
    let (layout, warnings) = load_and_reconcile_layout(root, nodes)?;
    Ok(KnowledgeTreeSnapshot {
        revision: meta.tree_revision,
        layout_revision: layout.revision,
        nodes: build_visual_tree(nodes, &layout),
        trash_count: meta.trash.len(),
        warnings,
    })
}

/// Recursively scan `dir`, producing `KnowledgeNode`s with forward-slash
/// relative `path`s anchored at `relative_root`.
fn scan_dir(dir: &Path, relative_root: &str) -> CommandResult<Vec<KnowledgeNode>> {
    let entries = match fs::read_dir(dir) {
        Ok(e) => e,
        Err(_) => return Err(CapabilityError::knowledge_read_failed()),
    };
    let mut nodes = Vec::new();
    for entry in entries.flatten() {
        let file_type = match entry.file_type() {
            Ok(t) => t,
            Err(_) => continue, // skip unreadable entries, keep going
        };
        let name = entry.file_name().to_string_lossy().to_string();
        // Skip dotfiles and the hidden `.lifescale` machinery.
        if name.starts_with('.') {
            continue;
        }
        let path = format!("{relative_root}/{name}");
        if file_type.is_dir() {
            let children = scan_dir(&entry.path(), &path)?;
            nodes.push(KnowledgeNode {
                id: String::new(),
                kind: KnowledgeNodeKind::Folder,
                name,
                path,
                children,
            });
        } else if file_type.is_file() {
            nodes.push(KnowledgeNode {
                id: String::new(),
                kind: if name.to_lowercase().ends_with(".md") {
                    KnowledgeNodeKind::Note
                } else {
                    KnowledgeNodeKind::File
                },
                name,
                path,
                children: Vec::new(),
            });
        }
    }
    Ok(nodes)
}

// =========================================================================
// create
// =========================================================================

pub fn create_logic(state: &VaultState, input: &CreateInput) -> CommandResult<MutationResult> {
    let root = state.root_for(&input.vault_id)?;
    let mut meta = load_meta(&root)?;
    ensure_revision(&meta, input.expected_revision)?;
    ensure_current_layout(&root)?;
    if !is_valid_vault_path(&input.parent_path) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let name = normalize_name(input.kind, &input.name)
        .ok_or_else(CapabilityError::knowledge_path_invalid)?;
    let parent_abs = path_under_root(&root, &input.parent_path)?;
    if !parent_abs.is_dir() {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    if has_sibling_named(&parent_abs, &name) {
        return Err(CapabilityError::knowledge_name_conflict());
    }
    let selected_path = join_path(&input.parent_path, &name);
    let abs = parent_abs.join(&name);
    match input.kind {
        KnowledgeNodeKind::Folder => {
            fs::create_dir_all(&abs).map_err(|_| CapabilityError::knowledge_write_failed())?;
        }
        KnowledgeNodeKind::Note => {
            // Seed an empty note so it exists on disk (R-010 create).
            let title = strip_md_extension(&name);
            let seed = format!("# {title}\n");
            write_atomic(&abs, &seed).map_err(|_| CapabilityError::knowledge_write_failed())?;
        }
        KnowledgeNodeKind::File => return Err(CapabilityError::knowledge_path_invalid()),
    }
    meta.tree_revision += 1;
    save_meta(&root, &meta)?;
    let nodes = scan_root(&root)?;
    Ok(MutationResult {
        tree: snapshot(&root, &nodes, &meta)?,
        selected_path,
    })
}

// =========================================================================
// rename
// =========================================================================

pub fn rename_logic(state: &VaultState, input: &RenameInput) -> CommandResult<MutationResult> {
    let root = state.root_for(&input.vault_id)?;
    let mut meta = load_meta(&root)?;
    ensure_revision(&meta, input.expected_revision)?;
    ensure_current_layout(&root)?;
    if input.path.is_empty() || !is_valid_vault_path(&input.path) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let abs = path_under_root(&root, &input.path)?;
    if !abs.exists() {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let kind = knowledge_kind_for_path(&abs);
    let name =
        normalize_name(kind, &input.name).ok_or_else(CapabilityError::knowledge_path_invalid)?;
    let parent_path = parent_of(&input.path);
    let parent_abs = path_under_root(&root, &parent_path)?;
    if has_sibling_named_other_than(&parent_abs, &name, &abs) {
        return Err(CapabilityError::knowledge_name_conflict());
    }
    let selected_path = join_path(&parent_path, &name);
    let target_abs = parent_abs.join(&name);
    fs::rename(&abs, &target_abs).map_err(|_| CapabilityError::knowledge_write_failed())?;
    rewrite_layout_paths(&root, &input.path, &selected_path)?;
    meta.tree_revision += 1;
    save_meta(&root, &meta)?;
    let nodes = scan_root(&root)?;
    Ok(MutationResult {
        tree: snapshot(&root, &nodes, &meta)?,
        selected_path,
    })
}

// =========================================================================
// place_node (display layout only; never moves a filesystem entry)
// =========================================================================

pub fn place_node_logic(
    state: &VaultState,
    input: &PlaceNodeInput,
) -> CommandResult<KnowledgeTreeSnapshot> {
    let root = state.root_for(&input.vault_id)?;
    let meta = load_meta(&root)?;
    let nodes = scan_root(&root)?;
    let (mut layout, _) = load_and_reconcile_layout(&root, &nodes)?;
    if layout.revision != input.expected_layout_revision {
        return Err(CapabilityError::stale_entity());
    }

    let source_index = layout
        .entries
        .iter()
        .position(|entry| entry.id == input.node_id)
        .ok_or_else(CapabilityError::knowledge_path_invalid)?;
    let source_parent = layout.entries[source_index].parent_id.clone();
    let mut physical = Vec::new();
    flatten_physical(&nodes, None, &mut physical);
    let kind_by_path: HashMap<String, KnowledgeNodeKind> = physical
        .into_iter()
        .map(|node| (node.path, node.kind))
        .collect();
    if let Some(parent_id) = &input.target_parent_id {
        let parent_entry = layout
            .entries
            .iter()
            .find(|entry| &entry.id == parent_id)
            .ok_or_else(CapabilityError::knowledge_path_invalid)?;
        if kind_by_path.get(&parent_entry.path) != Some(&KnowledgeNodeKind::Folder) {
            return Err(CapabilityError::knowledge_path_invalid());
        }
        let parent_by_id: HashMap<&str, Option<&str>> = layout
            .entries
            .iter()
            .map(|entry| (entry.id.as_str(), entry.parent_id.as_deref()))
            .collect();
        let mut current = Some(parent_id.as_str());
        let mut visited = HashSet::new();
        while let Some(id) = current {
            if id == input.node_id {
                return Err(CapabilityError::knowledge_path_invalid());
            }
            if !visited.insert(id) {
                return Err(CapabilityError::knowledge_path_invalid());
            }
            current = parent_by_id.get(id).copied().flatten();
        }
    }

    let mut target_ids: Vec<String> = layout
        .entries
        .iter()
        .filter(|entry| entry.parent_id == input.target_parent_id)
        .map(|entry| entry.id.clone())
        .collect();
    target_ids.sort_by_key(|id| {
        layout
            .entries
            .iter()
            .find(|entry| &entry.id == id)
            .map_or(usize::MAX, |entry| entry.order)
    });
    if input.target_index > target_ids.len() {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let source_target_index = target_ids.iter().position(|id| id == &input.node_id);
    target_ids.retain(|id| id != &input.node_id);
    let adjusted_index = match source_target_index {
        Some(index) if source_parent == input.target_parent_id && index < input.target_index => {
            input.target_index.saturating_sub(1)
        }
        _ => input.target_index,
    }
    .min(target_ids.len());
    target_ids.insert(adjusted_index, input.node_id.clone());
    layout.entries[source_index].parent_id = input.target_parent_id.clone();

    for (order, id) in target_ids.iter().enumerate() {
        if let Some(entry) = layout.entries.iter_mut().find(|entry| &entry.id == id) {
            entry.order = order;
        }
    }
    if source_parent != input.target_parent_id {
        let mut old_ids: Vec<String> = layout
            .entries
            .iter()
            .filter(|entry| entry.parent_id == source_parent)
            .map(|entry| entry.id.clone())
            .collect();
        old_ids.sort_by_key(|id| {
            layout
                .entries
                .iter()
                .find(|entry| &entry.id == id)
                .map_or(usize::MAX, |entry| entry.order)
        });
        for (order, id) in old_ids.iter().enumerate() {
            if let Some(entry) = layout.entries.iter_mut().find(|entry| &entry.id == id) {
                entry.order = order;
            }
        }
    }
    layout.revision += 1;
    save_layout(&root, &layout)?;
    Ok(KnowledgeTreeSnapshot {
        revision: meta.tree_revision,
        layout_revision: layout.revision,
        nodes: build_visual_tree(&nodes, &layout),
        trash_count: meta.trash.len(),
        warnings: Vec::new(),
    })
}

// =========================================================================
// soft_delete
// =========================================================================

pub fn soft_delete_logic(
    state: &VaultState,
    input: &PathMutationInput,
) -> CommandResult<KnowledgeTreeSnapshot> {
    let root = state.root_for(&input.vault_id)?;
    let mut meta = load_meta(&root)?;
    ensure_revision(&meta, input.expected_revision)?;
    ensure_current_layout(&root)?;
    if input.path.is_empty() || !is_valid_vault_path(&input.path) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let src_abs = path_under_root(&root, &input.path)?;
    if !src_abs.exists() {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let kind = knowledge_kind_for_path(&src_abs);
    let name = src_abs
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or("untitled")
        .to_owned();
    let trash_root = root.join(TRASH_DIR);
    fs::create_dir_all(&trash_root).map_err(|_| CapabilityError::knowledge_write_failed())?;
    // Unique storage path under trash so repeated deletes don't collide.
    let id = format!(
        "trash-{}-{}",
        meta.tree_revision,
        sanitize_for_storage(&input.path)
    );
    let storage_rel = format!("{TRASH_DIR}/{id}");
    let storage_abs = root.join(&storage_rel);
    let layout_entries = take_layout_fragment(&root, &input.path)?;
    if move_recursive(&src_abs, &storage_abs).is_err() {
        let _ = restore_layout_fragment(
            &root,
            layout_entries.clone(),
            &input.path,
            &input.path,
            &parent_of(&input.path),
        );
        return Err(CapabilityError::knowledge_write_failed());
    }
    let record = TrashRecord {
        id: id.clone(),
        kind,
        name,
        original_path: input.path.clone(),
        trashed_at: Utc::now().to_rfc3339(),
        storage_path: storage_rel,
        layout_entries,
    };
    meta.trash.push(record);
    meta.tree_revision += 1;
    save_meta(&root, &meta)?;
    let nodes = scan_root(&root)?;
    snapshot(&root, &nodes, &meta)
}

// =========================================================================
// list_trash
// =========================================================================

pub fn list_trash_logic(
    state: &VaultState,
    vault_id: &str,
) -> CommandResult<Vec<TrashedKnowledgeItem>> {
    let root = state.root_for(vault_id)?;
    let meta = load_meta(&root)?;
    Ok(meta
        .trash
        .iter()
        .map(|r| TrashedKnowledgeItem {
            id: r.id.clone(),
            kind: r.kind,
            name: r.name.clone(),
            original_path: r.original_path.clone(),
            trashed_at: r.trashed_at.clone(),
        })
        .collect())
}

/// Trash retention window: items older than this are purged on startup.
const TRASH_RETENTION_DAYS: i64 = 30;

/// Remove every trash item older than `TRASH_RETENTION_DAYS`. Called once on
/// startup so the recycle bin never grows unbounded. Failures to parse a
/// timestamp or delete a storage dir are best-effort: the entry is dropped
/// from the manifest regardless (its backing file is already orphaned).
pub fn purge_expired_trash(state: &VaultState) {
    let Ok(root) = state.current_root() else {
        return;
    };
    let mut meta = match load_meta(&root) {
        Ok(m) => m,
        Err(_) => return,
    };
    let now = Utc::now();
    let cutoff = now - chrono::Duration::days(TRASH_RETENTION_DAYS);
    let mut changed = false;
    meta.trash.retain(|record| {
        let keep = match chrono::DateTime::parse_from_rfc3339(&record.trashed_at) {
            Ok(ts) => ts.with_timezone(&Utc) > cutoff,
            Err(_) => false, // unreadable timestamp → purge
        };
        if !keep {
            let _ = remove_recursive(&root.join(&record.storage_path));
            changed = true;
        }
        keep
    });
    if changed {
        let _ = save_meta(&root, &meta);
    }
}

/// Permanently delete a single trash item (user-initiated "彻底删除").
pub fn purge_trash_item_logic(
    state: &VaultState,
    input: &PurgeTrashInput,
) -> CommandResult<KnowledgeTreeSnapshot> {
    let root = state.root_for(&input.vault_id)?;
    let mut meta = load_meta(&root)?;
    let idx = meta
        .trash
        .iter()
        .position(|r| r.id == input.trash_id)
        .ok_or_else(CapabilityError::knowledge_path_invalid)?;
    let record = meta.trash[idx].clone();
    remove_recursive(&root.join(&record.storage_path))
        .map_err(|_| CapabilityError::knowledge_write_failed())?;
    meta.trash.remove(idx);
    // Purge does not change the live tree, but bumping the revision keeps the
    // optimistic-concurrency token monotonic and lets the UI refresh trashCount.
    meta.tree_revision += 1;
    save_meta(&root, &meta)?;
    let nodes = scan_root(&root)?;
    snapshot(&root, &nodes, &meta)
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PurgeTrashInput {
    pub vault_id: String,
    pub trash_id: String,
}

// =========================================================================
// restore
// =========================================================================

pub fn restore_logic(state: &VaultState, input: &RestoreInput) -> CommandResult<MutationResult> {
    let root = state.root_for(&input.vault_id)?;
    let mut meta = load_meta(&root)?;
    ensure_revision(&meta, input.expected_revision)?;
    ensure_current_layout(&root)?;
    let idx = meta
        .trash
        .iter()
        .position(|r| r.id == input.trash_id)
        .ok_or_else(CapabilityError::knowledge_path_invalid)?;
    let record = meta.trash[idx].clone();
    if !is_valid_vault_path(&input.target_folder_path) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let name = normalize_name(record.kind, &input.name)
        .ok_or_else(CapabilityError::knowledge_path_invalid)?;
    let dest_folder_abs = path_under_root(&root, &input.target_folder_path)?;
    if !dest_folder_abs.is_dir() {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    if has_sibling_named(&dest_folder_abs, &name) {
        return Err(CapabilityError::knowledge_name_conflict());
    }
    let selected_path = join_path(&input.target_folder_path, &name);
    let target_abs = dest_folder_abs.join(&name);
    let storage_abs = root.join(&record.storage_path);
    move_recursive(&storage_abs, &target_abs)
        .map_err(|_| CapabilityError::knowledge_write_failed())?;
    restore_layout_fragment(
        &root,
        record.layout_entries.clone(),
        &record.original_path,
        &selected_path,
        &input.target_folder_path,
    )?;
    meta.trash.remove(idx);
    meta.tree_revision += 1;
    save_meta(&root, &meta)?;
    let nodes = scan_root(&root)?;
    Ok(MutationResult {
        tree: snapshot(&root, &nodes, &meta)?,
        selected_path,
    })
}

// =========================================================================
// resolve_link
// =========================================================================

pub fn resolve_link_logic(
    state: &VaultState,
    input: &ResolveLinkInput,
) -> CommandResult<DocumentRef> {
    if !is_valid_knowledge_path(&input.source_path) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    // Absolute URLs (http:, https:, mailto:, …) are not in-library links.
    // Matches the Mock regex `/^[a-z][a-z\d+.-]*:/i`.
    if is_absolute_scheme(input.href.trim_start()) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    // Target must end in `.md` (optional fragment/query tolerated).
    let href_path = input.href.split(['#', '?']).next().unwrap_or("");
    if !href_path.to_lowercase().ends_with(".md") {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let root = state.root_for(&input.vault_id)?;
    let normalized = resolve_relative(&input.source_path, href_path);
    if !is_valid_knowledge_path(&normalized) {
        return Err(CapabilityError::knowledge_path_invalid());
    }
    let abs = path_under_root(&root, &normalized)?;
    if !abs.is_file() {
        return Err(CapabilityError::document_read_failed());
    }
    Ok(DocumentRef {
        path: normalized,
        kind: "knowledge_note",
    })
}

/// Resolve a Markdown relative link against the source document's directory,
/// collapsing `.` and `..`. Mirrors the Mock `resolveLink` semantics.
fn resolve_relative(source_path: &str, href_path: &str) -> String {
    let source_dir = parent_of(source_path);
    let mut normalized: Vec<&str> = if source_dir.is_empty() {
        Vec::new()
    } else {
        source_dir.split('/').collect()
    };
    for segment in href_path.split('/') {
        match segment {
            "" | "." => {}
            ".." => {
                normalized.pop();
            }
            other => normalized.push(other),
        }
    }
    normalized.join("/")
}

fn parent_of(path: &str) -> String {
    match path.rfind('/') {
        Some(idx) => path[..idx].to_owned(),
        None => String::new(),
    }
}

/// Join a parent directory (possibly empty = vault root) with a single child
/// segment. Unlike `format!("{parent}/{child}")`, this never produces a
/// leading slash: the vault root is represented as the empty string, so
/// `join_path("", "x")` → `"x"` rather than `"/x"`.
fn join_path(parent: &str, child: &str) -> String {
    if parent.is_empty() {
        child.to_owned()
    } else {
        format!("{parent}/{child}")
    }
}

/// Matches the Mock `/^[a-z][a-z\d+.-]*:/i` — true when the href begins with
/// a URL scheme (e.g. `https:`, `mailto:`), marking it as out-of-library.
fn is_absolute_scheme(href: &str) -> bool {
    let bytes = href.as_bytes();
    if bytes.is_empty() || !bytes[0].is_ascii_alphabetic() {
        return false;
    }
    let mut i = 1;
    while i < bytes.len() {
        let b = bytes[i];
        if b == b':' {
            return true;
        }
        if !(b.is_ascii_alphanumeric() || matches!(b, b'+' | b'-' | b'.')) {
            return false;
        }
        i += 1;
    }
    false
}

// =========================================================================
// helpers: validation, name normalization, paths, metadata I/O
// =========================================================================

/// A path that is a valid target for knowledge-base link resolution. v0.1.5:
/// any non-generated, non-internal path under the vault (there is no fixed
/// `notes/` root). Generated docs (`我的记录/`) and internal state (`.lifescale/`)
/// are excluded so links stay within user content.
fn is_valid_knowledge_path(path: &str) -> bool {
    if path.is_empty() || is_generated_path(path) || path.starts_with(".lifescale") {
        return false;
    }
    for segment in path.split('/') {
        if segment.is_empty() || segment.starts_with('.') || segment == ".." {
            return false;
        }
    }
    true
}

/// A path anywhere under the vault root that is safe to use as a *parent*
/// location for create/move/restore, or as the *target object* for
/// rename/delete. The empty string denotes the vault root itself, which is a
/// valid **parent** (creating a folder at the top level) but never a valid
/// **target object** (you cannot rename or delete the root) — callers that
/// require a non-root target must additionally check `!path.is_empty()`.
///
/// Non-empty paths must not be hidden (`.lifescale` is rejected by the
/// leading-dot rule), must not contain `..` traversal, and must NOT be inside
/// the generated 「我的记录」 area (read-only protection — users cannot delete or
/// move LifeScale-managed daily cards / reports from the knowledge tree).
fn is_valid_vault_path(path: &str) -> bool {
    if is_generated_path(path) {
        return false;
    }
    // The empty string is the vault root: a valid parent, rejected as a target
    // by the explicit `!path.is_empty()` checks at each target-object call site.
    if path.is_empty() {
        return true;
    }
    // Reject hidden top-level segments (covers `.lifescale`).
    for segment in path.split('/') {
        if segment.is_empty() || segment.starts_with('.') || segment == ".." {
            return false;
        }
    }
    true
}

/// Normalize a node name. Returns `None` if invalid. Auto-appends `.md` for
/// notes (R-010-1), rejects non-`.md` extensions and Windows-forbidden chars.
fn normalize_name(kind: KnowledgeNodeKind, input: &str) -> Option<String> {
    let trimmed = input.trim();
    if trimmed.is_empty() {
        return None;
    }
    // Windows-forbidden characters plus control chars.
    const FORBIDDEN: &[char] = &['<', '>', ':', '"', '/', '\\', '|', '?', '*'];
    if trimmed
        .chars()
        .any(|c| c < '\u{20}' || FORBIDDEN.contains(&c))
    {
        return None;
    }
    if trimmed == "." || trimmed == ".." {
        return None;
    }
    match kind {
        KnowledgeNodeKind::Folder => Some(trimmed.to_owned()),
        KnowledgeNodeKind::Note => {
            let has_extension = trimmed
                .rfind('.')
                .is_some_and(|i| i > 0 && i < trimmed.len() - 1);
            if has_extension && !trimmed.to_lowercase().ends_with(".md") {
                return None;
            }
            if trimmed.to_lowercase().ends_with(".md") {
                Some(trimmed.to_owned())
            } else {
                Some(format!("{trimmed}.md"))
            }
        }
        KnowledgeNodeKind::File => Some(trimmed.to_owned()),
    }
}

fn knowledge_kind_for_path(path: &Path) -> KnowledgeNodeKind {
    if path.is_dir() {
        KnowledgeNodeKind::Folder
    } else if path
        .extension()
        .and_then(|extension| extension.to_str())
        .is_some_and(|extension| extension.eq_ignore_ascii_case("md"))
    {
        KnowledgeNodeKind::Note
    } else {
        KnowledgeNodeKind::File
    }
}

fn strip_md_extension(name: &str) -> &str {
    if name.to_lowercase().ends_with(".md") {
        &name[..name.len() - 3]
    } else {
        name
    }
}

/// Sanitize a path into a filesystem-safe single segment for trash storage.
fn sanitize_for_storage(path: &str) -> String {
    path.replace('/', "_")
        .replace([':', '*', '?', '"', '<', '>', '|'], "_")
}

/// Resolve a forward-slash relative path under the vault root, rejecting path
/// traversal (any `..` or absolute component). Returns the absolute path.
fn path_under_root(root: &Path, relative: &str) -> CommandResult<PathBuf> {
    if relative.is_empty() {
        return Ok(root.to_path_buf());
    }
    let mut safe = PathBuf::new();
    for component in Path::new(relative).components() {
        match component {
            std::path::Component::Normal(part) => safe.push(part),
            std::path::Component::CurDir => {}
            _ => return Err(CapabilityError::knowledge_path_invalid()),
        }
    }
    Ok(root.join(safe))
}

fn has_sibling_named(folder: &Path, name: &str) -> bool {
    let Ok(entries) = fs::read_dir(folder) else {
        return false;
    };
    let lower = name.to_lowercase();
    entries
        .flatten()
        .any(|e| e.file_name().to_string_lossy().to_lowercase() == lower)
}

/// Like `has_sibling_named` but ignores `self_abs` (used by rename where the
/// node is still present at its old location).
fn has_sibling_named_other_than(folder: &Path, name: &str, self_abs: &Path) -> bool {
    let Ok(entries) = fs::read_dir(folder) else {
        return false;
    };
    let lower = name.to_lowercase();
    let self_path = self_abs.to_path_buf();
    entries.flatten().any(|e| {
        if e.path() == self_path {
            return false;
        }
        e.file_name().to_string_lossy().to_lowercase() == lower
    })
}

fn ensure_revision(meta: &KnowledgeMeta, expected: u64) -> CommandResult<()> {
    if meta.tree_revision == expected {
        Ok(())
    } else {
        Err(CapabilityError::stale_entity())
    }
}

fn load_meta(root: &Path) -> CommandResult<KnowledgeMeta> {
    let path = root.join(META_RELATIVE);
    match fs::read_to_string(&path) {
        Ok(text) => {
            match serde_json::from_str::<KnowledgeMeta>(&text) {
                Ok(meta) => Ok(meta),
                Err(_) => {
                    // Corrupt sidecar: rebuild from default rather than blocking
                    // the whole knowledge base. The truth lives in `notes/`.
                    let meta = KnowledgeMeta::default();
                    let _ = save_meta(root, &meta);
                    Ok(meta)
                }
            }
        }
        Err(_) => {
            // First use: create lazily so subsequent mutations can bump the
            // revision atomically.
            let meta = KnowledgeMeta::default();
            let _ = save_meta(root, &meta);
            Ok(meta)
        }
    }
}

fn save_meta(root: &Path, meta: &KnowledgeMeta) -> CommandResult<()> {
    let path = root.join(META_RELATIVE);
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|_| CapabilityError::knowledge_write_failed())?;
    }
    let json = serde_json::to_string_pretty(meta)
        .map_err(|_| CapabilityError::knowledge_write_failed())?;
    write_atomic(&path, &json).map_err(|_| CapabilityError::knowledge_write_failed())
}

fn save_layout(root: &Path, layout: &KnowledgeLayout) -> CommandResult<()> {
    let path = root.join(LAYOUT_RELATIVE);
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|_| CapabilityError::knowledge_layout_write_failed())?;
    }
    let json = serde_json::to_string_pretty(layout)
        .map_err(|_| CapabilityError::knowledge_layout_write_failed())?;
    write_atomic(&path, &json).map_err(|_| CapabilityError::knowledge_layout_write_failed())
}

fn rewrite_layout_paths(root: &Path, old_path: &str, new_path: &str) -> CommandResult<()> {
    let text = fs::read_to_string(root.join(LAYOUT_RELATIVE))
        .map_err(|_| CapabilityError::knowledge_read_failed())?;
    let mut layout: KnowledgeLayout =
        serde_json::from_str(&text).map_err(|_| CapabilityError::knowledge_read_failed())?;
    let mut changed = false;
    for entry in &mut layout.entries {
        if entry.path == old_path || entry.path.starts_with(&format!("{old_path}/")) {
            entry.path = format!("{new_path}{}", &entry.path[old_path.len()..]);
            changed = true;
        }
    }
    if changed {
        layout.revision += 1;
        save_layout(root, &layout)?;
    }
    Ok(())
}

fn ensure_current_layout(root: &Path) -> CommandResult<()> {
    let nodes = scan_root(root)?;
    let _ = load_and_reconcile_layout(root, &nodes)?;
    Ok(())
}

fn read_layout(root: &Path) -> CommandResult<KnowledgeLayout> {
    let text = fs::read_to_string(root.join(LAYOUT_RELATIVE))
        .map_err(|_| CapabilityError::knowledge_read_failed())?;
    serde_json::from_str(&text).map_err(|_| CapabilityError::knowledge_read_failed())
}

fn normalize_layout_orders(layout: &mut KnowledgeLayout) {
    let mut groups: HashMap<Option<String>, Vec<usize>> = HashMap::new();
    for (index, entry) in layout.entries.iter().enumerate() {
        groups
            .entry(entry.parent_id.clone())
            .or_default()
            .push(index);
    }
    for indexes in groups.values_mut() {
        indexes.sort_by_key(|index| layout.entries[*index].order);
        for (order, index) in indexes.iter().enumerate() {
            layout.entries[*index].order = order;
        }
    }
}

fn take_layout_fragment(root: &Path, path: &str) -> CommandResult<Vec<KnowledgeLayoutEntry>> {
    let mut layout = read_layout(root)?;
    let mut removed = Vec::new();
    layout.entries.retain(|entry| {
        let matches = entry.path == path || entry.path.starts_with(&format!("{path}/"));
        if matches {
            removed.push(entry.clone());
        }
        !matches
    });
    if !removed.is_empty() {
        normalize_layout_orders(&mut layout);
        layout.revision += 1;
        save_layout(root, &layout)?;
    }
    Ok(removed)
}

fn restore_layout_fragment(
    root: &Path,
    mut fragment: Vec<KnowledgeLayoutEntry>,
    old_path: &str,
    new_path: &str,
    target_folder_path: &str,
) -> CommandResult<()> {
    let mut layout = read_layout(root)?;
    let existing_ids: HashSet<String> = layout
        .entries
        .iter()
        .map(|entry| entry.id.clone())
        .collect();
    let fragment_ids: HashSet<String> = fragment.iter().map(|entry| entry.id.clone()).collect();
    let fallback_parent = layout
        .entries
        .iter()
        .find(|entry| entry.path == target_folder_path)
        .map(|entry| entry.id.clone());
    for entry in &mut fragment {
        entry.path = format!("{new_path}{}", &entry.path[old_path.len()..]);
        let parent_available = entry
            .parent_id
            .as_ref()
            .is_some_and(|parent| existing_ids.contains(parent) || fragment_ids.contains(parent));
        if !parent_available {
            entry.parent_id = fallback_parent.clone();
            entry.order = layout
                .entries
                .iter()
                .filter(|candidate| candidate.parent_id == entry.parent_id)
                .count();
        }
    }
    layout.entries.extend(fragment);
    normalize_layout_orders(&mut layout);
    layout.revision += 1;
    save_layout(root, &layout)
}

/// Atomic write: write to a sibling temp file then rename. On Windows, rename
/// over an existing file succeeds, replacing it atomically from the reader's
/// perspective. Falls back to copy+remove if rename fails.
fn write_atomic(target: &Path, contents: &str) -> std::io::Result<()> {
    let parent = target.parent().unwrap_or(Path::new("."));
    let tmp = parent.join(format!(".lifescale-write-{}.tmp", uuid::Uuid::new_v4()));
    if let Err(e) = fs::write(&tmp, contents) {
        let _ = fs::remove_file(&tmp);
        return Err(e);
    }
    if fs::rename(&tmp, target).is_err() {
        if fs::copy(&tmp, target).is_err() {
            let _ = fs::remove_file(&tmp);
            return Err(std::io::Error::other("rename and copy both failed"));
        }
        let _ = fs::remove_file(&tmp);
    }
    Ok(())
}

/// Move a file or directory tree. Uses `fs::rename` first (fast, atomic on
/// same volume), falling back to recursive copy+remove for cross-device moves.
fn move_recursive(src: &Path, dest: &Path) -> std::io::Result<()> {
    if let Some(parent) = dest.parent() {
        fs::create_dir_all(parent)?;
    }
    match fs::rename(src, dest) {
        Ok(()) => Ok(()),
        Err(_) => {
            copy_recursive(src, dest)?;
            remove_recursive(src)?;
            Ok(())
        }
    }
}

fn copy_recursive(src: &Path, dest: &Path) -> std::io::Result<()> {
    if src.is_dir() {
        fs::create_dir_all(dest)?;
        for entry in fs::read_dir(src)? {
            let entry = entry?;
            let name = entry.file_name();
            copy_recursive(&entry.path(), &dest.join(name))?;
        }
        Ok(())
    } else {
        fs::copy(src, dest).map(|_| ())
    }
}

fn remove_recursive(path: &Path) -> std::io::Result<()> {
    if path.is_dir() {
        fs::remove_dir_all(path)
    } else {
        fs::remove_file(path)
    }
}

/// Stable sort: folders first, then names with `zh-CN` numeric-aware
/// collation (mirrors the Mock `sortNodes`).
fn sort_nodes(nodes: &[KnowledgeNode]) -> Vec<KnowledgeNode> {
    let mut sorted: Vec<KnowledgeNode> = nodes
        .iter()
        .map(|n| {
            let mut clone = n.clone();
            clone.children = sort_nodes(&n.children);
            clone
        })
        .collect();
    sorted.sort_by(|a, b| {
        if a.kind != b.kind {
            // Folders before notes.
            return if a.kind == KnowledgeNodeKind::Folder {
                std::cmp::Ordering::Less
            } else {
                std::cmp::Ordering::Greater
            };
        }
        // Lexicographic by Unicode scalar (numeric-aware comparison is approximated
        // by comparing byte-by-byte; for CJK this matches the browser default well
        // enough for stable, deterministic ordering).
        a.name.cmp(&b.name)
    });
    sorted
}

// =========================================================================
// Tauri commands
// =========================================================================

#[tauri::command]
pub fn load_tree_cmd(
    state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<KnowledgeTreeSnapshot> {
    load_tree_logic(state.inner(), &vault_id)
}

#[tauri::command]
pub fn knowledge_create_cmd(
    state: State<'_, VaultState>,
    input: CreateInput,
) -> CommandResult<MutationResult> {
    create_logic(state.inner(), &input)
}

#[tauri::command]
pub fn knowledge_rename_cmd(
    state: State<'_, VaultState>,
    input: RenameInput,
) -> CommandResult<MutationResult> {
    rename_logic(state.inner(), &input)
}

#[tauri::command]
pub fn knowledge_place_node_cmd(
    state: State<'_, VaultState>,
    input: PlaceNodeInput,
) -> CommandResult<KnowledgeTreeSnapshot> {
    place_node_logic(state.inner(), &input)
}

#[tauri::command]
pub fn knowledge_soft_delete_cmd(
    state: State<'_, VaultState>,
    input: PathMutationInput,
) -> CommandResult<KnowledgeTreeSnapshot> {
    soft_delete_logic(state.inner(), &input)
}

#[tauri::command]
pub fn list_trash_cmd(
    state: State<'_, VaultState>,
    vault_id: String,
) -> CommandResult<Vec<TrashedKnowledgeItem>> {
    list_trash_logic(state.inner(), &vault_id)
}

#[tauri::command]
pub fn knowledge_restore_cmd(
    state: State<'_, VaultState>,
    input: RestoreInput,
) -> CommandResult<MutationResult> {
    restore_logic(state.inner(), &input)
}

#[tauri::command]
pub fn resolve_link_cmd(
    state: State<'_, VaultState>,
    input: ResolveLinkInput,
) -> CommandResult<DocumentRef> {
    resolve_link_logic(state.inner(), &input)
}

#[tauri::command]
pub fn purge_trash_item_cmd(
    state: State<'_, VaultState>,
    input: PurgeTrashInput,
) -> CommandResult<KnowledgeTreeSnapshot> {
    purge_trash_item_logic(state.inner(), &input)
}

// =========================================================================
// tests
// =========================================================================

#[cfg(test)]
mod tests {
    use super::*;
    use crate::vault::VaultState;
    use tempfile::tempdir;

    fn make_state(root: &Path) -> VaultState {
        let reg = root.join(".lifescale").join("registry-test.json");
        VaultState::for_test_with_current(reg, "vault-1", root)
    }

    fn seed_notes(root: &Path) {
        fs::create_dir_all(root.join("notes/reading")).unwrap();
        fs::write(
            root.join("notes/reading/本地优先.md"),
            "# 本地优先\n\n- 正文归用户\n",
        )
        .unwrap();
        fs::write(root.join("notes/索引.md"), "# 索引\n").unwrap();
    }

    fn find_node<'a>(nodes: &'a [KnowledgeNode], path: &str) -> &'a KnowledgeNode {
        for node in nodes {
            if node.path == path {
                return node;
            }
            if let Some(found) = node
                .children
                .iter()
                .find_map(|child| find_node_optional(child, path))
            {
                return found;
            }
        }
        panic!("node not found: {path}");
    }

    fn find_node_optional<'a>(node: &'a KnowledgeNode, path: &str) -> Option<&'a KnowledgeNode> {
        if node.path == path {
            return Some(node);
        }
        node.children
            .iter()
            .find_map(|child| find_node_optional(child, path))
    }

    #[test]
    fn load_tree_mirrors_vault_root() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        fs::create_dir_all(root.path().join("assets")).unwrap();
        fs::write(root.path().join("assets/photo.png"), [0_u8, 1, 2, 3]).unwrap();
        // A daily card lives outside notes/ — it must still appear in the tree.
        fs::create_dir_all(root.path().join("daily/2026/07")).unwrap();
        fs::write(
            root.path().join("daily/2026/07/2026-07-27.md"),
            "## 1. 今日重点\n## 2. 今日日程\n## 3. 快速记录\n## 4. 今日复盘\n",
        )
        .unwrap();
        let state = make_state(root.path());
        let snap = load_tree_logic(&state, "vault-1").unwrap();
        assert!(snap.revision >= 1);
        let names: Vec<&str> = snap.nodes.iter().map(|n| n.name.as_str()).collect();
        // Top-level folders are the real vault folders (daily + notes), sorted
        // with folders first. `.lifescale` is skipped by the dotfile rule.
        assert!(names.contains(&"daily"), "daily must appear: {names:?}");
        assert!(names.contains(&"notes"), "notes must appear: {names:?}");
        assert!(!names.contains(&".lifescale"), ".lifescale must be hidden");
        let notes_folder = snap
            .nodes
            .iter()
            .find(|n| n.name == "notes")
            .expect("notes folder present");
        // The notes subtree still resolves down to its files.
        let reading = notes_folder
            .children
            .iter()
            .find(|c| c.name == "reading")
            .expect("reading subfolder present");
        assert_eq!(reading.children[0].name, "本地优先.md");
        // The daily card is reachable through the daily/ subtree.
        let daily_folder = snap
            .nodes
            .iter()
            .find(|n| n.name == "daily")
            .expect("daily folder present");
        assert!(daily_folder.children.iter().any(|c| c.name == "2026"));
        let attachment = find_node(&snap.nodes, "assets/photo.png");
        assert_eq!(attachment.kind, KnowledgeNodeKind::File);
        assert_eq!(attachment.name, "photo.png");
    }

    #[test]
    fn placing_node_changes_only_persisted_view_layout() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let initial = load_tree_logic(&state, "vault-1").unwrap();
        let note_id = find_node(&initial.nodes, "notes/索引.md").id.clone();
        let folder_id = find_node(&initial.nodes, "notes/reading").id.clone();
        let placed = place_node_logic(
            &state,
            &PlaceNodeInput {
                vault_id: "vault-1".into(),
                node_id: note_id.clone(),
                target_parent_id: Some(folder_id),
                target_index: 1,
                expected_layout_revision: initial.layout_revision,
            },
        )
        .unwrap();
        assert!(placed.layout_revision > initial.layout_revision);
        let visually_nested = find_node(&placed.nodes, "notes/索引.md");
        assert_eq!(visually_nested.id, note_id);
        assert!(
            root.path().join("notes/索引.md").is_file(),
            "view placement must not move the real file"
        );
        assert!(!root.path().join("notes/reading/索引.md").exists());
        let reloaded = load_tree_logic(&state, "vault-1").unwrap();
        assert_eq!(find_node(&reloaded.nodes, "notes/索引.md").id, note_id);
    }

    #[test]
    fn placing_node_rejects_stale_layout_revision() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let initial = load_tree_logic(&state, "vault-1").unwrap();
        let note_id = find_node(&initial.nodes, "notes/索引.md").id.clone();
        let error = place_node_logic(
            &state,
            &PlaceNodeInput {
                vault_id: "vault-1".into(),
                node_id: note_id,
                target_parent_id: None,
                target_index: 0,
                expected_layout_revision: initial.layout_revision + 1,
            },
        )
        .unwrap_err();
        assert_eq!(error.code, "stale_entity");
    }

    #[test]
    fn rename_preserves_stable_layout_id() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let initial = load_tree_logic(&state, "vault-1").unwrap();
        let id = find_node(&initial.nodes, "notes/索引.md").id.clone();
        let renamed = rename_logic(
            &state,
            &RenameInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                name: "目录".into(),
                expected_revision: initial.revision,
            },
        )
        .unwrap();
        assert_eq!(find_node(&renamed.tree.nodes, "notes/目录.md").id, id);
    }

    #[test]
    fn corrupt_layout_is_backed_up_and_rebuilt() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        load_tree_logic(&state, "vault-1").unwrap();
        fs::write(root.path().join(LAYOUT_RELATIVE), "{not-json").unwrap();

        let rebuilt = load_tree_logic(&state, "vault-1").unwrap();
        assert!(!rebuilt.nodes.is_empty());
        assert!(!rebuilt.warnings.is_empty());
        let backups: Vec<_> = fs::read_dir(root.path().join(".lifescale"))
            .unwrap()
            .filter_map(Result::ok)
            .filter(|entry| {
                entry
                    .file_name()
                    .to_string_lossy()
                    .starts_with("knowledge-layout.corrupt-")
            })
            .collect();
        assert_eq!(backups.len(), 1);
        assert_eq!(fs::read_to_string(backups[0].path()).unwrap(), "{not-json");
    }

    #[test]
    fn create_note_auto_appends_md() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let result = create_logic(
            &state,
            &CreateInput {
                vault_id: "vault-1".into(),
                parent_path: "notes".into(),
                kind: KnowledgeNodeKind::Note,
                name: "新建笔记".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        assert_eq!(result.selected_path, "notes/新建笔记.md");
        assert!(root.path().join("notes/新建笔记.md").is_file());
    }

    #[test]
    fn create_rejects_invalid_name() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let err = create_logic(
            &state,
            &CreateInput {
                vault_id: "vault-1".into(),
                parent_path: "notes".into(),
                kind: KnowledgeNodeKind::Note,
                name: "bad/name".into(),
                expected_revision: expected,
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "knowledge_path_invalid");
    }

    /// Regression: creating a folder at the vault root (`parent_path == ""`)
    /// must succeed. v0.1.5 directory reorg dropped the fixed `notes/` root,
    /// so the empty string now means "vault root" and must be accepted as a
    /// parent. Previously `is_valid_vault_path("")` rejected it, surfacing
    /// "目标路径不在知识库范围内或名称不符合要求" on right-click → 新建文件夹.
    #[test]
    fn create_folder_at_vault_root_uses_empty_parent_path() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let result = create_logic(
            &state,
            &CreateInput {
                vault_id: "vault-1".into(),
                parent_path: String::new(),
                kind: KnowledgeNodeKind::Folder,
                name: "顶层笔记库".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        assert_eq!(result.selected_path, "顶层笔记库");
        assert!(root.path().join("顶层笔记库").is_dir());
    }

    /// The empty string is the vault root — a valid *parent*, but never a
    /// valid *target object*. Renaming / deleting / moving the root itself
    /// must be rejected.
    #[test]
    fn target_object_path_must_be_non_empty() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;

        let rename_err = rename_logic(
            &state,
            &RenameInput {
                vault_id: "vault-1".into(),
                path: String::new(),
                name: "whatever".into(),
                expected_revision: expected,
            },
        )
        .unwrap_err();
        assert_eq!(rename_err.code, "knowledge_path_invalid");

        let delete_err = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: String::new(),
                expected_revision: expected,
            },
        )
        .unwrap_err();
        assert_eq!(delete_err.code, "knowledge_path_invalid");
    }

    #[test]
    fn create_rejects_duplicate_name() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let err = create_logic(
            &state,
            &CreateInput {
                vault_id: "vault-1".into(),
                parent_path: "notes".into(),
                kind: KnowledgeNodeKind::Note,
                name: "索引".into(), // already exists as 索引.md
                expected_revision: expected,
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "knowledge_name_conflict");
    }

    #[test]
    fn rename_moves_file_and_updates_paths() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let result = rename_logic(
            &state,
            &RenameInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                name: "目录".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        assert_eq!(result.selected_path, "notes/目录.md");
        assert!(!root.path().join("notes/索引.md").exists());
        assert!(root.path().join("notes/目录.md").is_file());
    }

    #[test]
    fn soft_delete_and_restore_roundtrip() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let snap = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        assert_eq!(snap.trash_count, 1);
        assert!(!root.path().join("notes/索引.md").exists());
        let trash = list_trash_logic(&state, "vault-1").unwrap();
        let id = trash[0].id.clone();
        let restored = restore_logic(
            &state,
            &RestoreInput {
                vault_id: "vault-1".into(),
                trash_id: id,
                target_folder_path: "notes".into(),
                name: "索引".into(),
                expected_revision: snap.revision,
            },
        )
        .unwrap();
        assert_eq!(restored.selected_path, "notes/索引.md");
        assert!(root.path().join("notes/索引.md").is_file());
        assert_eq!(load_tree_logic(&state, "vault-1").unwrap().trash_count, 0);
    }

    #[test]
    fn restore_reuses_virtual_parent_and_stable_id() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let initial = load_tree_logic(&state, "vault-1").unwrap();
        let note_id = find_node(&initial.nodes, "notes/索引.md").id.clone();
        let folder_id = find_node(&initial.nodes, "notes/reading").id.clone();
        let placed = place_node_logic(
            &state,
            &PlaceNodeInput {
                vault_id: "vault-1".into(),
                node_id: note_id.clone(),
                target_parent_id: Some(folder_id),
                target_index: 1,
                expected_layout_revision: initial.layout_revision,
            },
        )
        .unwrap();
        let deleted = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                expected_revision: placed.revision,
            },
        )
        .unwrap();
        let trash = list_trash_logic(&state, "vault-1").unwrap();
        let restored = restore_logic(
            &state,
            &RestoreInput {
                vault_id: "vault-1".into(),
                trash_id: trash[0].id.clone(),
                target_folder_path: "notes".into(),
                name: "索引".into(),
                expected_revision: deleted.revision,
            },
        )
        .unwrap();

        let reading = find_node(&restored.tree.nodes, "notes/reading");
        let restored_note = reading
            .children
            .iter()
            .find(|node| node.path == "notes/索引.md")
            .unwrap();
        assert_eq!(restored_note.id, note_id);
    }

    #[test]
    fn resolve_link_relative_to_source_dir() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let result = resolve_link_logic(
            &state,
            &ResolveLinkInput {
                vault_id: "vault-1".into(),
                source_path: "notes/reading/本地优先.md".into(),
                href: "../索引.md".into(),
            },
        )
        .unwrap();
        assert_eq!(result.path, "notes/索引.md");
        assert_eq!(result.kind, "knowledge_note");
    }

    #[test]
    fn resolve_link_rejects_absolute_url() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let err = resolve_link_logic(
            &state,
            &ResolveLinkInput {
                vault_id: "vault-1".into(),
                source_path: "notes/reading/本地优先.md".into(),
                href: "https://example.com/x.md".into(),
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "knowledge_path_invalid");
    }

    #[test]
    fn stale_revision_is_rejected() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let actual = load_tree_logic(&state, "vault-1").unwrap().revision;
        let err = create_logic(
            &state,
            &CreateInput {
                vault_id: "vault-1".into(),
                parent_path: "notes".into(),
                kind: KnowledgeNodeKind::Note,
                name: "新".into(),
                expected_revision: actual + 999,
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "stale_entity");
    }

    #[test]
    fn delete_allows_daily_and_review_paths() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        fs::create_dir_all(root.path().join("daily/2026/07")).unwrap();
        fs::write(
            root.path().join("daily/2026/07/2026-07-27.md"),
            "## 1. 今日重点\n## 2. 今日日程\n## 3. 快速记录\n## 4. 今日复盘\n",
        )
        .unwrap();
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let snap = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "daily/2026/07/2026-07-27.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        // File removed from its original location...
        assert!(!root.path().join("daily/2026/07/2026-07-27.md").exists());
        // ...and the tree (mirroring the whole root) no longer shows it.
        assert_eq!(snap.trash_count, 1);
    }

    #[test]
    fn delete_rejects_hidden_lifescale_path() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let err = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: ".lifescale/knowledge-meta.json".into(),
                expected_revision: expected,
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "knowledge_path_invalid");
    }

    /// The read-only area is exactly the three fixed sub-directories. The
    /// parent `我的记录/` and user-created siblings under it (e.g.
    /// `我的记录/每日卡片2026`) are freely deletable — only
    /// `我的记录/每日卡片`, `我的记录/周报`, `我的记录/月报` are locked.
    #[test]
    fn delete_protects_only_the_three_fixed_subdirectories() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        // Fixed sub-directory (read-only).
        fs::create_dir_all(root.path().join("我的记录/每日卡片/2026/07")).unwrap();
        fs::write(
            root.path().join("我的记录/每日卡片/2026/07/2026-07-27.md"),
            "# x\n",
        )
        .unwrap();
        // User-created sibling under 我的记录/ (editable).
        fs::create_dir_all(root.path().join("我的记录/每日卡片2026")).unwrap();
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;

        // Deleting inside a fixed sub-directory is rejected.
        let err = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "我的记录/每日卡片/2026/07/2026-07-27.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap_err();
        assert_eq!(err.code, "knowledge_path_invalid");

        // Deleting a user-created folder under 我的记录/ (not a fixed dir) is
        // allowed. Reload the revision (the failed call above did not bump it,
        // but be explicit in case future behavior changes).
        let expected2 = load_tree_logic(&state, "vault-1").unwrap().revision;
        soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "我的记录/每日卡片2026".into(),
                expected_revision: expected2,
            },
        )
        .unwrap();
        assert!(!root.path().join("我的记录/每日卡片2026").exists());
    }

    #[test]
    fn restore_returns_item_to_original_daily_location() {
        let root = tempdir().unwrap();
        fs::create_dir_all(root.path().join("daily/2026/07")).unwrap();
        fs::write(
            root.path().join("daily/2026/07/2026-07-27.md"),
            "## 1. 今日重点\n## 2. 今日日程\n## 3. 快速记录\n## 4. 今日复盘\n",
        )
        .unwrap();
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let snap = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "daily/2026/07/2026-07-27.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        let trash = list_trash_logic(&state, "vault-1").unwrap();
        let id = trash[0].id.clone();
        // Restore back to the original daily/ folder (not notes/).
        let restored = restore_logic(
            &state,
            &RestoreInput {
                vault_id: "vault-1".into(),
                trash_id: id,
                target_folder_path: "daily/2026/07".into(),
                name: "2026-07-27.md".into(),
                expected_revision: snap.revision,
            },
        )
        .unwrap();
        assert_eq!(restored.selected_path, "daily/2026/07/2026-07-27.md");
        assert!(root.path().join("daily/2026/07/2026-07-27.md").is_file());
    }

    #[test]
    fn purge_trash_item_permanently_removes_it() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let snap = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        assert_eq!(snap.trash_count, 1);
        let trash = list_trash_logic(&state, "vault-1").unwrap();
        let id = trash[0].id.clone();
        let storage_path = root.path().join(".lifescale/trash").join(&id);
        assert!(storage_path.exists());
        let after = purge_trash_item_logic(
            &state,
            &PurgeTrashInput {
                vault_id: "vault-1".into(),
                trash_id: id,
            },
        )
        .unwrap();
        assert_eq!(after.trash_count, 0);
        assert!(!storage_path.exists());
    }

    #[test]
    fn purge_expired_trash_removes_old_entries() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        // Delete a note, then backdate its trashed_at to 31 days ago.
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let _ = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        let meta_path = root.path().join(META_RELATIVE);
        let mut meta: KnowledgeMeta =
            serde_json::from_str(&fs::read_to_string(&meta_path).unwrap()).unwrap();
        let old = (Utc::now() - chrono::Duration::days(31)).to_rfc3339();
        meta.trash[0].trashed_at = old;
        fs::write(&meta_path, serde_json::to_string_pretty(&meta).unwrap()).unwrap();

        purge_expired_trash(&state);
        let after = list_trash_logic(&state, "vault-1").unwrap();
        assert!(after.is_empty(), "expired item should be purged");
    }

    #[test]
    fn purge_expired_trash_keeps_recent_entries() {
        let root = tempdir().unwrap();
        seed_notes(root.path());
        let state = make_state(root.path());
        let expected = load_tree_logic(&state, "vault-1").unwrap().revision;
        let _ = soft_delete_logic(
            &state,
            &PathMutationInput {
                vault_id: "vault-1".into(),
                path: "notes/索引.md".into(),
                expected_revision: expected,
            },
        )
        .unwrap();
        purge_expired_trash(&state);
        let after = list_trash_logic(&state, "vault-1").unwrap();
        assert_eq!(after.len(), 1, "recent item must survive purge");
    }
}
