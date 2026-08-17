import type { Result } from "../domain/errors";
import type {
  DocumentRef,
  KnowledgeNodeKind,
  KnowledgeTreeSnapshot,
  TrashedKnowledgeItem,
} from "../domain/model";
import type { KnowledgePort } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `KnowledgePort` adapter. Reads and mutates the whole vault
 * directory tree under the current vault root (knowledge tree mirrors the
 * vault; there is no fixed knowledge root). Tree mutations are gated by the
 * `treeRevision` stored in `<vault>/.lifescale/knowledge-meta.json`; soft
 * deletes move content to `<vault>/.lifescale/trash/`. Page call sites are
 * unchanged — every method returns the typed `Result`.
 */
export class TauriKnowledgePort implements KnowledgePort {
  loadTree(vaultId: string): Promise<Result<KnowledgeTreeSnapshot>> {
    return callNative("load_tree_cmd", { vaultId });
  }

  create(input: {
    vaultId: string;
    parentPath: string;
    kind: KnowledgeNodeKind;
    name: string;
    expectedRevision: number;
  }): Promise<Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>> {
    return callNative("knowledge_create_cmd", { input });
  }

  rename(input: {
    vaultId: string;
    path: string;
    name: string;
    expectedRevision: number;
  }): Promise<Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>> {
    return callNative("knowledge_rename_cmd", { input });
  }

  placeNode(input: {
    vaultId: string;
    nodeId: string;
    targetParentId: string | null;
    targetIndex: number;
    expectedLayoutRevision: number;
  }): Promise<Result<KnowledgeTreeSnapshot>> {
    return callNative("knowledge_place_node_cmd", { input });
  }

  softDelete(input: {
    vaultId: string;
    path: string;
    expectedRevision: number;
  }): Promise<Result<KnowledgeTreeSnapshot>> {
    return callNative("knowledge_soft_delete_cmd", { input });
  }

  listTrash(vaultId: string): Promise<Result<TrashedKnowledgeItem[]>> {
    return callNative("list_trash_cmd", { vaultId });
  }

  restore(input: {
    vaultId: string;
    trashId: string;
    targetFolderPath: string;
    name: string;
    expectedRevision: number;
  }): Promise<Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>> {
    return callNative("knowledge_restore_cmd", { input });
  }

  purgeTrashItem(input: {
    vaultId: string;
    trashId: string;
  }): Promise<Result<KnowledgeTreeSnapshot>> {
    return callNative("purge_trash_item_cmd", { input });
  }

  resolveLink(input: {
    vaultId: string;
    sourcePath: string;
    href: string;
  }): Promise<Result<DocumentRef>> {
    return callNative("resolve_link_cmd", { input });
  }
}
