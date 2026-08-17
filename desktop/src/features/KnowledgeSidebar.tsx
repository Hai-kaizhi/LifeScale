import {
  DragDropProvider,
  DragOverlay,
  type DragEndEvent,
  type DragMoveEvent,
  useDroppable,
} from "@dnd-kit/react";
import { useSortable } from "@dnd-kit/react/sortable";
import {
  AutoScroller,
  PointerActivationConstraints,
  PointerSensor,
} from "@dnd-kit/dom";
import { App as AntdApp, theme } from "antd";
import {
  BookOpen,
  ChevronDown,
  ChevronRight,
  Cloud,
  CloudOff,
  FileText,
  Folder,
  GripVertical,
  MoreHorizontal,
  Plus,
  RefreshCw,
  Trash2,
} from "lucide-react";
import {
  memo,
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from "react";
import { useLocation } from "react-router-dom";
import { useServices } from "../app/ServicesContext";
import type { CapabilityError } from "../domain/errors";
import type {
  KnowledgeNode,
  KnowledgeTreeSnapshot,
  TrashedKnowledgeItem,
  Vault,
} from "../domain/model";
import { getAccessToken } from "./account/sessionStore";
import type { AuthMode } from "./account/AccountAuthModal";
import { useSyncRunner } from "./sync/SyncRunnerContext";
import { Button, Modal } from "../shared/ui";
import {
  dropIntentForRow,
  findKnowledgeNodeById,
  flattenVisibleKnowledgeTree,
  placeKnowledgeNode,
  type FlatKnowledgeNode,
  type KnowledgeDropIntent,
  type KnowledgeDropPosition,
  type KnowledgePlacement,
} from "./knowledgeTree";
import styles from "./v011.module.css";

const LEGACY_EXPANDED_KEY = "lifescale.ui.knowledge-expanded.v1";
const EXPANDED_KEY = "lifescale.ui.knowledge-expanded.v2";
const COLLAPSED_KEY = "lifescale.ui.knowledge-collapsed.v1";
const EXTERNAL_REFRESH_DELAY_MS = 150;

type MenuTarget = KnowledgeNode | null;
type ActionKind =
  | "create_note"
  | "create_folder"
  | "rename"
  | "arrange"
  | "delete";

interface ActionState {
  kind: ActionKind;
  node: KnowledgeNode | null;
}

interface ContextState {
  node: MenuTarget;
  x: number;
  y: number;
}

interface KnowledgeSidebarProps {
  active: boolean;
  collapsed: boolean;
  vault: Vault;
  onOpen: (path?: string) => void;
  onRequestGlobalExpand: () => void;
  onOpenAuth: (mode: AuthMode) => void;
  onOpenSyncSettings: () => void;
}

function allFolders(nodes: KnowledgeNode[]): KnowledgeNode[] {
  return nodes.flatMap((node) =>
    node.kind === "folder" ? [node, ...allFolders(node.children)] : [],
  );
}

function parentPath(path: string): string {
  return path.split("/").slice(0, -1).join("/");
}

function isKnowledgePath(path: string): boolean {
  const normalized = path.replaceAll("\\", "/").toLowerCase();
  // The knowledge tree now mirrors the whole vault. Refresh on any change
  // outside the internal `.lifescale/` state directory (generated cards and
  // reports under `我的记录/` are also visible read-only and may refresh).
  // The watcher may emit absolute paths, so match `.lifescale/` as a path
  // segment, not only as a prefix.
  return (
    !normalized.startsWith(".lifescale/") &&
    !normalized.includes("/.lifescale/")
  );
}

/** Mirrors `lifescale_core::paths::is_generated_path`. Only the three fixed
 * sub-directories — `我的记录/每日卡片/`, `我的记录/周报/`, `我的记录/月报/` —
 * are LifeScale's read-only projection output. The parent `我的记录/` itself
 * and any user-created siblings under it (e.g. `我的记录/某项目/`) are freely
 * editable, so they are NOT treated as generated. */
function isGeneratedPath(path: string): boolean {
  const normalized = path.replaceAll("\\", "/");
  return (
    isUnderGenerated(normalized, "我的记录/每日卡片") ||
    isUnderGenerated(normalized, "我的记录/周报") ||
    isUnderGenerated(normalized, "我的记录/月报")
  );
}

function isUnderGenerated(path: string, dir: string): boolean {
  return path === dir || path.startsWith(`${dir}/`);
}


/** Days remaining before a trashed item is auto-purged (clamped to ≥0). */
const TRASH_RETENTION_DAYS = 30;
function trashRemainingDays(trashedAt: string): number {
  const trashed = Date.parse(trashedAt);
  if (Number.isNaN(trashed)) {
    return TRASH_RETENTION_DAYS;
  }
  const elapsedMs = Date.now() - trashed;
  const elapsedDays = Math.floor(elapsedMs / 86_400_000);
  return Math.max(0, TRASH_RETENTION_DAYS - elapsedDays);
}


export function KnowledgeSidebar({
  active,
  collapsed,
  onOpen,
  onRequestGlobalExpand,
  onOpenAuth,
  onOpenSyncSettings,
  vault,
}: KnowledgeSidebarProps): JSX.Element {
  const { knowledge, watch } = useServices();
  const { message, modal } = AntdApp.useApp();
  // 云同步状态（SyncRunnerProvider 内渲染；Provider 外兜底默认值）
  const syncCtx = useSyncRunner();
  const loggedIn = getAccessToken() !== null;
  const syncEnabled = syncCtx?.syncState.enabled === true;
  const syncPhase = syncCtx?.runStatus.phase ?? "idle";
  const syncing = syncPhase === "syncing";
  const syncPending = syncCtx?.runStatus.pendingCount ?? 0;
  const syncConflicts = syncCtx?.runStatus.conflictCount ?? 0;
  const syncError = syncCtx?.runStatus.lastError ?? null;
  // hover 提示：状态 + 最近同步时间 + 待上传/冲突
  const cloudTooltip = ((): string => {
    if (!loggedIn) return "云同步未开启 · 登录后可多端同步";
    if (!syncEnabled) return "云同步未开启 · 点击开启";
    const parts = ["云同步已开启"];
    const lastSyncAt = syncCtx?.runStatus.lastSyncAt;
    if (lastSyncAt) {
      const t = new Date(lastSyncAt);
      const hh = String(t.getHours()).padStart(2, "0");
      const mm = String(t.getMinutes()).padStart(2, "0");
      parts.push(`最近同步 ${hh}:${mm}`);
    }
    if (syncPending > 0) parts.push(`待上传 ${syncPending} 项`);
    if (syncConflicts > 0) parts.push(`冲突 ${syncConflicts} 项`);
    return parts.join(" · ");
  })();
  // 已开启为实心云（项目主题色），未开启/未登录为 CloudOff（云+斜线）
  const cloudColor = loggedIn && syncEnabled ? "var(--orange-700)" : undefined;
  const CloudGlyph = loggedIn && syncEnabled ? Cloud : CloudOff;
  const handleCloudClick = (): void => {
    if (!loggedIn) {
      modal.confirm({
        title: "云同步未开启",
        content: "登录后可在桌面与手机间安全同步你的知识库。",
        okText: "去登录",
        cancelText: "取消",
        onOk: () => onOpenAuth("login"),
      });
      return;
    }
    if (!syncEnabled) {
      modal.confirm({
        title: "云同步未开启",
        content: "开启后知识库会在桌面与手机间安全同步，云端加密存储。",
        okText: "去开启",
        cancelText: "取消",
        onOk: () => onOpenSyncSettings(),
      });
      return;
    }
    if (syncing) return; // 同步中忽略重复点击
    void (async () => {
      const ok = (await syncCtx?.runOnce()) ?? false;
      if (ok) {
        message.success("已同步最新");
      } else if (syncConflicts > 0) {
        message.info(`存在 ${syncConflicts} 项冲突，点击文件可查看`);
      } else {
        message.error(syncError ? `同步失败：${syncError}` : "同步未完成，请稍后重试");
      }
    })();
  };
  const location = useLocation();
  const selectedPath = new URLSearchParams(location.search).get("path");
  const [snapshot, setSnapshot] = useState<KnowledgeTreeSnapshot | null>(null);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<CapabilityError | null>(null);
  const [moduleCollapsed, setModuleCollapsed] = useState(
    () => localStorage.getItem(COLLAPSED_KEY) === "true",
  );
  const [expanded, setExpanded] = useState<Set<string>>(() => {
    try {
      return new Set<string>(
        JSON.parse(localStorage.getItem(EXPANDED_KEY) ?? "[]") as string[],
      );
    } catch {
      return new Set<string>();
    }
  });
  const [context, setContext] = useState<ContextState | null>(null);
  const [action, setAction] = useState<ActionState | null>(null);
  const [value, setValue] = useState("");
  const [targetFolder, setTargetFolder] = useState("");
  const [busy, setBusy] = useState(false);
  const [trashOpen, setTrashOpen] = useState(false);
  const [trash, setTrash] = useState<TrashedKnowledgeItem[]>([]);
  const requestIdRef = useRef(0);
  const confirmedSnapshotRef = useRef<KnowledgeTreeSnapshot | null>(null);
  const placementQueueRef = useRef<KnowledgePlacement[]>([]);
  const placementRunningRef = useRef(false);
  // Marks that the in-progress action failed (validation/stale revision).
  // When the user dismisses the dialog we reload the tree so it reflects the
  // on-disk truth instead of the stale pre-action snapshot.
  const actionFailedRef = useRef(false);
  const selectedPathRef = useRef(selectedPath);
  const onOpenRef = useRef(onOpen);
  selectedPathRef.current = selectedPath;
  onOpenRef.current = onOpen;

  const acceptSnapshot = useCallback((next: KnowledgeTreeSnapshot): void => {
    confirmedSnapshotRef.current = next;
    setSnapshot(next);
  }, []);

  const load = useCallback(async (showInitialLoading = false): Promise<void> => {
    const requestId = requestIdRef.current + 1;
    requestIdRef.current = requestId;
    if (showInitialLoading) {
      setLoading(true);
    }
    if (showInitialLoading) {
      setError(null);
    }
    const result = await knowledge.loadTree(vault.id);
    if (requestIdRef.current !== requestId) {
      return;
    }
    setLoading(false);
    if (!result.ok) {
      if (showInitialLoading) {
        setError(result.error);
      }
      return;
    }
    setError(null);
    if (placementQueueRef.current.length === 0) {
      acceptSnapshot(result.value);
    } else {
      confirmedSnapshotRef.current = result.value;
    }
    const currentSelectedPath = selectedPathRef.current;
    if (
      currentSelectedPath !== null &&
      !containsPath(result.value.nodes, currentSelectedPath)
    ) {
      onOpenRef.current();
    }
  }, [acceptSnapshot, knowledge, vault.id]);

  useEffect(() => {
    confirmedSnapshotRef.current = null;
    placementQueueRef.current = [];
    setSnapshot(null);
    void load(true);
  }, [load]);

  useEffect(() => {
    if (snapshot === null || localStorage.getItem(EXPANDED_KEY) !== null) {
      return;
    }
    try {
      const legacy = new Set(
        JSON.parse(localStorage.getItem(LEGACY_EXPANDED_KEY) ?? "[]") as string[],
      );
      if (legacy.size === 0) {
        return;
      }
      const ids = allFolders(snapshot.nodes)
        .filter((folder) => legacy.has(folder.path))
        .map((folder) => folder.id);
      setExpanded(new Set(ids));
      localStorage.setItem(EXPANDED_KEY, JSON.stringify(ids));
    } catch {
      localStorage.removeItem(LEGACY_EXPANDED_KEY);
    }
  }, [snapshot]);

  useEffect(() => {
    let refreshTimer: ReturnType<typeof setTimeout> | null = null;
    const unsubscribe = watch.subscribe((change) => {
      if (!isKnowledgePath(change.path)) {
        return;
      }
      if (refreshTimer !== null) {
        clearTimeout(refreshTimer);
      }
      refreshTimer = setTimeout(() => {
        refreshTimer = null;
        void load();
      }, EXTERNAL_REFRESH_DELAY_MS);
    });
    return () => {
      if (refreshTimer !== null) {
        clearTimeout(refreshTimer);
      }
      unsubscribe();
    };
  }, [load, watch]);

  useEffect(() => {
    if (context === null) {
      return undefined;
    }
    const close = (): void => { setContext(null); };
    const escape = (event: KeyboardEvent): void => {
      if (event.key === "Escape") {
        close();
      }
    };
    window.addEventListener("pointerdown", close);
    window.addEventListener("keydown", escape);
    return () => {
      window.removeEventListener("pointerdown", close);
      window.removeEventListener("keydown", escape);
    };
  }, [context]);

  const folders = useMemo(
    () => (snapshot === null ? [] : allFolders(snapshot.nodes)),
    [snapshot],
  );

  function toggleFolder(id: string): void {
    setExpanded((current) => {
      const next = new Set(current);
      if (next.has(id)) {
        next.delete(id);
      } else {
        next.add(id);
      }
      localStorage.setItem(EXPANDED_KEY, JSON.stringify([...next]));
      return next;
    });
  }

  const expandFolder = useCallback((id: string): void => {
    setExpanded((current) => {
      if (current.has(id)) {
        return current;
      }
      const next = new Set(current).add(id);
      localStorage.setItem(EXPANDED_KEY, JSON.stringify([...next]));
      return next;
    });
  }, []);

  function openAction(kind: ActionKind, node: KnowledgeNode | null): void {
    setContext(null);
    setError(null);
    actionFailedRef.current = false;
    setAction({ kind, node });
    setTargetFolder(
      kind === "arrange"
        ? ""
        : kind === "create_note" || kind === "create_folder"
        ? node?.path ?? ""
        : node === null
          ? ""
          : parentPath(node.path),
    );
    setValue(kind === "rename" ? node?.name ?? "" : "");
  }

  async function submitAction(): Promise<void> {
    if (snapshot === null || action === null) {
      return;
    }
    if (action.kind === "arrange" && action.node !== null) {
      const targetParentId = targetFolder || null;
      const target =
        targetParentId === null
          ? snapshot.nodes
          : findKnowledgeNodeById(snapshot.nodes, targetParentId)?.children;
      if (target !== undefined) {
        placeInView({
          nodeId: action.node.id,
          targetParentId,
          targetIndex: target.length,
        });
        setAction(null);
      }
      return;
    }
    setBusy(true);
    let result;
    if (action.kind === "create_note" || action.kind === "create_folder") {
      result = await knowledge.create({
        vaultId: vault.id,
        parentPath: targetFolder,
        kind: action.kind === "create_note" ? "note" : "folder",
        name: value,
        expectedRevision: snapshot.revision,
      });
    } else if (action.kind === "rename" && action.node !== null) {
      result = await knowledge.rename({
        vaultId: vault.id,
        path: action.node.path,
        name: value,
        expectedRevision: snapshot.revision,
      });
    } else if (action.kind === "delete" && action.node !== null) {
      const deleted = await knowledge.softDelete({
        vaultId: vault.id,
        path: action.node.path,
        expectedRevision: snapshot.revision,
      });
      setBusy(false);
      if (!deleted.ok) {
        setError(deleted.error);
        actionFailedRef.current = true;
        return;
      }
      acceptSnapshot(deleted.value);
      setAction(null);
      if (
        selectedPath === action.node.path ||
        selectedPath?.startsWith(`${action.node.path}/`) === true
      ) {
        onOpen();
      }
      return;
    } else {
      setBusy(false);
      return;
    }
    setBusy(false);
    if (!result.ok) {
      setError(result.error);
      actionFailedRef.current = true;
      return;
    }
    acceptSnapshot(result.value.tree);
    setAction(null);
    const parent = allFolders(result.value.tree.nodes).find(
      (folder) => folder.path === parentPath(result.value.selectedPath),
    );
    if (parent !== undefined) {
      expandFolder(parent.id);
    }
    if (result.value.selectedPath.endsWith(".md")) {
      onOpen(result.value.selectedPath);
    }
  }

  /** Dismiss the action dialog. If the action had failed, the local snapshot
   * may be stale or the on-disk state may have changed; reload so the tree
   * reflects reality instead of freezing on the pre-action state. */
  function cancelAction(): void {
    if (busy) {
      return;
    }
    const failed = actionFailedRef.current;
    setAction(null);
    setError(null);
    actionFailedRef.current = false;
    if (failed) {
      void load();
    }
  }

  async function openTrash(): Promise<void> {
    setError(null);
    setTrashOpen(true);
    const result = await knowledge.listTrash(vault.id);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    setTrash(result.value);
  }

  async function restore(item: TrashedKnowledgeItem): Promise<void> {
    if (snapshot === null) {
      return;
    }
    setBusy(true);
    const result = await knowledge.restore({
      vaultId: vault.id,
      trashId: item.id,
      targetFolderPath: parentPath(item.originalPath),
      name: item.name,
      expectedRevision: snapshot.revision,
    });
    setBusy(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    acceptSnapshot(result.value.tree);
    setError(null);
    setTrash((current) => current.filter(({ id }) => id !== item.id));
    if (result.value.selectedPath.endsWith(".md")) {
      onOpen(result.value.selectedPath);
      setTrashOpen(false);
    }
  }

  async function purge(item: TrashedKnowledgeItem): Promise<void> {
    if (snapshot === null) {
      return;
    }
    setBusy(true);
    const result = await knowledge.purgeTrashItem({
      vaultId: vault.id,
      trashId: item.id,
    });
    setBusy(false);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    acceptSnapshot(result.value);
    setError(null);
    setTrash((current) => current.filter(({ id }) => id !== item.id));
  }

  const drainPlacements = useCallback(async (): Promise<void> => {
    if (placementRunningRef.current) {
      return;
    }
    placementRunningRef.current = true;
    while (placementQueueRef.current.length > 0) {
      const placement = placementQueueRef.current[0];
      if (placement === undefined) {
        break;
      }
      let base = confirmedSnapshotRef.current;
      if (base === null) {
        placementQueueRef.current = [];
        break;
      }
      let result = await knowledge.placeNode({
        vaultId: vault.id,
        ...placement,
        expectedLayoutRevision: base.layoutRevision,
      });
      if (!result.ok && result.error.code === "stale_entity") {
        const refreshed = await knowledge.loadTree(vault.id);
        if (refreshed.ok) {
          base = refreshed.value;
          confirmedSnapshotRef.current = base;
          result = await knowledge.placeNode({
            vaultId: vault.id,
            ...placement,
            expectedLayoutRevision: base.layoutRevision,
          });
        }
      }
      if (!result.ok) {
        placementQueueRef.current = [];
        setSnapshot(confirmedSnapshotRef.current);
        setError(result.error);
        break;
      }
      confirmedSnapshotRef.current = result.value;
      placementQueueRef.current.shift();
      let projected = result.value.nodes;
      for (const pending of placementQueueRef.current) {
        projected = placeKnowledgeNode(projected, pending) ?? projected;
      }
      setSnapshot({ ...result.value, nodes: projected });
      setError(null);
    }
    placementRunningRef.current = false;
  }, [knowledge, vault.id]);

  const placeInView = useCallback(
    (placement: KnowledgePlacement): void => {
      if (snapshot === null) {
        return;
      }
      const nodes = placeKnowledgeNode(snapshot.nodes, placement);
      if (nodes === null) {
        return;
      }
      placementQueueRef.current.push(placement);
      setSnapshot({ ...snapshot, nodes });
      if (placement.targetParentId !== null) {
        expandFolder(placement.targetParentId);
      }
      void drainPlacements();
    },
    [drainPlacements, expandFolder, snapshot],
  );

  if (collapsed) {
    return (
      <button
        aria-current={active ? "page" : undefined}
        aria-label="打开知识库"
        className={styles.knowledgeCollapsedButton}
        onClick={() => {
          onRequestGlobalExpand();
          onOpen();
        }}
        title="知识库"
        type="button"
      >
        <BookOpen aria-hidden="true" />
      </button>
    );
  }

  return (
    <>
      <section
        aria-label="知识库"
        className={`${styles.knowledgeModule} ${
          moduleCollapsed ? styles.knowledgeModuleCollapsed : styles.knowledgeModuleExpanded
        }`}
        onContextMenu={(event) => {
          event.preventDefault();
          setContext({ node: null, x: event.clientX, y: event.clientY });
        }}
      >
        <header>
          <BookOpen aria-hidden="true" />
          <strong>知识库</strong>
          <button
            aria-label="新建知识内容"
            className={styles.iconButton}
            onClick={(event) => {
              // 弹出新建菜单：新建笔记 / 新建文件夹
              const rect = event.currentTarget.getBoundingClientRect();
              setContext({ node: null, x: rect.right - 150, y: rect.bottom + 4 });
            }}
            title="新建"
            type="button"
          >
            <Plus aria-hidden="true" />
          </button>
          <button
            aria-label="刷新知识库"
            className={styles.iconButton}
            disabled={loading}
            onClick={() => { void load(true); }}
            title="刷新知识库"
            type="button"
          >
            <RefreshCw aria-hidden="true" />
          </button>
          <button
            aria-label={syncEnabled ? "云同步已开启" : "云同步未开启"}
            className={styles.iconButton}
            onClick={handleCloudClick}
            title={cloudTooltip}
            type="button"
          >
            <span className={styles.cloudIconWrap}>
              <CloudGlyph
                aria-hidden="true"
                className={syncing && syncEnabled ? styles.cloudSpin : undefined}
                style={syncEnabled ? { color: cloudColor, fill: "currentColor" } : undefined}
              />
              {syncEnabled && syncConflicts > 0 ? (
                <span className={`${styles.cloudBadge} ${styles.cloudBadgeConflict}`}>
                  !
                </span>
              ) : syncEnabled && syncPhase === "error-retryable" ? (
                <span className={`${styles.cloudBadge} ${styles.cloudBadgeError}`} />
              ) : syncEnabled && syncPending > 0 && !syncing ? (
                <span className={styles.cloudBadge}>{Math.min(syncPending, 99)}</span>
              ) : null}
            </span>
          </button>
          <button
            aria-expanded={!moduleCollapsed}
            aria-label={moduleCollapsed ? "展开知识库" : "折叠知识库"}
            className={styles.iconButton}
            onClick={() => {
              setModuleCollapsed((current) => {
                localStorage.setItem(COLLAPSED_KEY, String(!current));
                return !current;
              });
            }}
            type="button"
          >
            {moduleCollapsed ? <ChevronRight /> : <ChevronDown />}
          </button>
        </header>
        {moduleCollapsed ? null : (
          <>
            <div className={styles.knowledgeTree}>
              {loading ? (
                <div className={styles.knowledgeLoading}>正在读取知识库…</div>
              ) : error !== null && action === null ? (
                <button className={styles.knowledgeEmpty} onClick={() => void load(true)} type="button">
                  {error.title}，点击重试
                </button>
              ) : snapshot?.nodes.length === 0 ? (
                <div className={styles.knowledgeEmpty}>
                  <span>暂无知识内容</span>
                  <small>可在空白处右键新建</small>
                </div>
              ) : (
                <KnowledgeDraggableTree
                  expanded={expanded}
                  nodes={snapshot?.nodes ?? []}
                  onActionMenu={(target, x, y) => {
                    setContext({ node: target, x, y });
                  }}
                  onCreateNote={(parent) => {
                    openAction("create_note", parent);
                  }}
                  onOpen={onOpen}
                  onPlace={placeInView}
                  onToggle={toggleFolder}
                  selectedPath={selectedPath}
                />
              )}
            </div>
            <button className={styles.knowledgeTrashRow} onClick={() => void openTrash()} type="button">
              <Trash2 aria-hidden="true" />
              <span>回收站</span>
              {trash.length > 0 ? <em>{trash.length}</em> : null}
            </button>
          </>
        )}
      </section>

      {context !== null ? (
        <div
          aria-label="知识库操作"
          className={styles.contextMenu}
          onPointerDown={(event) => { event.stopPropagation(); }}
          role="menu"
          style={{ left: context.x, top: context.y }}
        >
          {context.node === null ||
          (context.node.kind === "folder" && !isGeneratedPath(context.node.path)) ? (
            <>
              <button onClick={() => { openAction("create_note", context.node); }} role="menuitem" type="button">
                新建笔记
              </button>
              <button onClick={() => { openAction("create_folder", context.node); }} role="menuitem" type="button">
                新建文件夹
              </button>
            </>
          ) : (
            <button onClick={() => { onOpen(context.node?.path); }} role="menuitem" type="button">
              打开
            </button>
          )}
          {context.node !== null ? (
            <>
              {/* The generated 「我的记录」 fixed sub-directories are read-only:
               * hide file-level mutations (rename / delete) so the menu only
               * offers display-order adjustments for those nodes. */}
              {!isGeneratedPath(context.node.path) ? (
                <>
                  <button onClick={() => { openAction("rename", context.node); }} role="menuitem" type="button">
                    重命名
                  </button>
                  <button className={styles.contextDanger} onClick={() => { openAction("delete", context.node); }} role="menuitem" type="button">
                    删除
                  </button>
                </>
              ) : null}
              <button onClick={() => { openAction("arrange", context.node); }} role="menuitem" type="button">
                调整显示位置…
              </button>
            </>
          ) : null}
        </div>
      ) : null}

      <Modal
        {...(action?.kind === "delete"
          ? {
              description:
                action.node === null
                  ? "内容将被移入回收站。你可以在回收站恢复；超过 30 天未恢复的内容将被永久删除。"
                  : `“${action.node.name.replace(/\.md$/i, "")}” 将被移入回收站。你可以在回收站恢复；超过 30 天未恢复的内容将被永久删除。`,
            }
          : {})}
        onClose={() => { cancelAction(); }}
        open={action !== null}
        title={actionTitle(action?.kind)}
        width="compact"
      >
        {action?.kind === "delete" ? (
          // The delete confirmation has no form fields, but a failed delete
          // (e.g. read-only generated area) must still surface its error here
          // instead of leaking it into the tree area behind the dialog.
          error !== null ? <span className={styles.inlineError}>{error.message}</span> : null
        ) : (
          <div className={styles.formStack}>
            {action?.kind !== "arrange" ? (
              <label>
                名称
                <input
                  autoFocus
                  onChange={(event) => { setValue(event.target.value); }}
                  onKeyDown={(event) => {
                    if (event.key === "Enter") void submitAction();
                  }}
                  value={value}
                />
              </label>
            ) : null}
            {action?.kind === "arrange" ? (
              <label>
                显示分组
                <select
                  onChange={(event) => {
                    setTargetFolder(event.target.value);
                  }}
                  value={targetFolder}
                >
                  <option value="">知识库顶层</option>
                  {folders
                    .filter((folderItem) => folderItem.id !== action.node?.id)
                    .map((folderItem) => (
                      <option key={folderItem.id} value={folderItem.id}>
                        {folderItem.name}
                      </option>
                    ))}
                </select>
              </label>
            ) : null}
            {error !== null ? <span className={styles.inlineError}>{error.message}</span> : null}
          </div>
        )}
        <div className={styles.dialogActions}>
          <Button disabled={busy} onClick={() => { cancelAction(); }} variant="ghost">取消</Button>
          <Button
            loading={busy}
            onClick={() => void submitAction()}
            variant={action?.kind === "delete" ? "danger" : "primary"}
          >
            {action?.kind === "delete" ? "删除" : "保存"}
          </Button>
        </div>
      </Modal>

      <Modal
        onClose={() => {
          // Clear any inline error left by a failed restore/purge so it does
          // not block the tree view after the trash closes.
          setError(null);
          setTrashOpen(false);
        }}
        open={trashOpen}
        title="回收站"
      >
        <div className={styles.trashList}>
          {error !== null ? <span className={styles.inlineError}>{error.message}</span> : null}
          {trash.length === 0 ? (
            <div className={styles.knowledgeEmpty}>回收站为空</div>
          ) : null}
          {trash.map((item) => {
            const remaining = trashRemainingDays(item.trashedAt);
            return (
              <div className={styles.trashItem} key={item.id}>
                <Trash2 aria-hidden="true" />
                <div className={styles.trashItemInfo}>
                  <strong>{item.name}</strong>
                  <small>{item.originalPath}</small>
                  <small className={remaining <= 3 ? styles.trashUrgent : styles.trashRemaining}>
                    {remaining > 0 ? `剩余 ${remaining} 天后永久删除` : "即将永久删除"}
                  </small>
                </div>
                <div className={styles.trashItemActions}>
                  <Button disabled={busy} onClick={() => void restore(item)} variant="secondary">恢复</Button>
                  <Button
                    disabled={busy}
                    loading={busy}
                    onClick={() => {
                      if (window.confirm(`彻底删除“${item.name}”？此操作不可撤销。`)) {
                        void purge(item);
                      }
                    }}
                    variant="danger"
                  >
                    彻底删除
                  </Button>
                </div>
              </div>
            );
          })}
        </div>
      </Modal>
    </>
  );
}

const KNOWLEDGE_POINTER_SENSOR = PointerSensor.configure({
  activationConstraints: [
    new PointerActivationConstraints.Distance({ value: 5 }),
  ],
  preventActivation: (event) =>
    event.target instanceof Element &&
    event.target.closest("[data-no-drag]") !== null,
});

interface KnowledgeTreeProps {
  expanded: Set<string>;
  nodes: KnowledgeNode[];
  onActionMenu: (node: KnowledgeNode, x: number, y: number) => void;
  onCreateNote: (parent: KnowledgeNode) => void;
  onOpen: (path?: string) => void;
  onPlace: (placement: KnowledgePlacement) => void;
  onToggle: (id: string) => void;
  selectedPath: string | null;
}

function KnowledgeDraggableTree(props: KnowledgeTreeProps): JSX.Element {
  const { token } = theme.useToken();
  const { expanded, nodes, onPlace, onToggle } = props;
  const [activeId, setActiveId] = useState<string | null>(null);
  const [intent, setIntent] = useState<KnowledgeDropIntent | null>(null);
  const [invalidTargetId, setInvalidTargetId] = useState<string | null>(null);
  const [previewNodes, setPreviewNodes] = useState<KnowledgeNode[] | null>(null);
  const [announcement, setAnnouncement] = useState("");
  const expandTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);
  const lastIntentKeyRef = useRef("");
  const displayNodes = previewNodes ?? nodes;
  const flat = useMemo(
    () => flattenVisibleKnowledgeTree(displayNodes, expanded),
    [displayNodes, expanded],
  );
  const flatById = useMemo(
    () => new Map(flat.map((item) => [item.node.id, item])),
    [flat],
  );
  const activeNode =
    activeId === null ? null : findKnowledgeNodeById(displayNodes, activeId);

  const clearExpandTimer = useCallback((): void => {
    if (expandTimerRef.current !== null) {
      clearTimeout(expandTimerRef.current);
      expandTimerRef.current = null;
    }
  }, []);

  const updateIntent = useCallback(
    (next: KnowledgeDropIntent | null): void => {
      const key =
        next === null
          ? ""
          : `${next.nodeId}:${next.targetParentId ?? "root"}:${next.targetIndex}:${next.position}`;
      if (key === lastIntentKeyRef.current) {
        return;
      }
      lastIntentKeyRef.current = key;
      clearExpandTimer();
      if (next === null) {
        setIntent(null);
        setPreviewNodes(null);
        setInvalidTargetId(null);
        return;
      }
      const projected = placeKnowledgeNode(nodes, next);
      if (projected === null) {
        setIntent(null);
        setPreviewNodes(null);
        setInvalidTargetId(next.targetId);
        setAnnouncement("不能放入自身或其子级");
        return;
      }
      setInvalidTargetId(null);
      setIntent(next);
      setPreviewNodes(projected);
      const target =
        next.targetId === null
          ? null
          : findKnowledgeNodeById(projected, next.targetId);
      setAnnouncement(
        next.position === "inside"
          ? `将放入${target?.name ?? "文件夹"}`
          : next.position === "root"
            ? "将移动到知识库顶层末尾"
            : `将放在${target?.name ?? "目标"}${next.position === "before" ? "之前" : "之后"}`,
      );
      if (
        next.position === "inside" &&
        next.targetId !== null &&
        !expanded.has(next.targetId)
      ) {
        const targetId = next.targetId;
        expandTimerRef.current = setTimeout(() => {
          expandTimerRef.current = null;
          onToggle(targetId);
        }, 550);
      }
    },
    [clearExpandTimer, expanded, nodes, onToggle],
  );

  const handleDragMove = useCallback(
    (event: DragMoveEvent): void => {
      const sourceId = String(event.operation.source?.id ?? "");
      const target = event.operation.target;
      if (sourceId.length === 0 || target === null) {
        updateIntent(null);
        return;
      }
      if (String(target.id) === "__knowledge-root__") {
        updateIntent({
          nodeId: sourceId,
          targetId: null,
          targetParentId: null,
          targetIndex: nodes.length,
          position: "root",
        });
        return;
      }
      const targetItem = flatById.get(String(target.id));
      const element = target.element;
      if (targetItem === undefined || element === undefined) {
        updateIntent(null);
        return;
      }
      if (targetItem.node.id === sourceId) {
        clearExpandTimer();
        setIntent(null);
        setPreviewNodes(null);
        setInvalidTargetId(sourceId);
        setAnnouncement("不能放到自身");
        return;
      }
      const rect = element.getBoundingClientRect();
      const nativeEvent = event.nativeEvent;
      const sourceItem = flatById.get(sourceId);
      const pointerY =
        nativeEvent instanceof PointerEvent
          ? nativeEvent.clientY
          : rect.top +
            rect.height *
              (sourceItem !== undefined && sourceItem.index > targetItem.index
                ? 0.15
                : 0.85);
      updateIntent(
        dropIntentForRow(
          sourceId,
          targetItem,
          pointerY,
          rect.top,
          rect.height,
        ),
      );
    },
    [clearExpandTimer, flatById, nodes.length, updateIntent],
  );

  const finishDrag = useCallback(
    (event: DragEndEvent): void => {
      clearExpandTimer();
      const completedIntent = intent;
      setActiveId(null);
      setIntent(null);
      setPreviewNodes(null);
      setInvalidTargetId(null);
      lastIntentKeyRef.current = "";
      if (!event.canceled && completedIntent !== null) {
        onPlace(completedIntent);
        setAnnouncement("显示位置已调整");
      } else {
        setAnnouncement("已取消调整显示位置");
      }
    },
    [clearExpandTimer, intent, onPlace],
  );

  return (
    <DragDropProvider
      onDragEnd={finishDrag}
      onDragMove={handleDragMove}
      onDragStart={(event) => {
        const id = String(event.operation.source?.id ?? "");
        setActiveId(id);
        setAnnouncement(`已拾取${findKnowledgeNodeById(nodes, id)?.name ?? "节点"}`);
      }}
      plugins={(defaults) => [
        ...defaults.filter((plugin) => plugin !== AutoScroller),
        AutoScroller.configure({
          acceleration: 28,
          threshold: { x: 0, y: 0.1 },
        }),
      ]}
      sensors={(defaults) => [
        ...defaults.filter((sensor) => sensor !== PointerSensor),
        KNOWLEDGE_POINTER_SENSOR,
      ]}
    >
      <KnowledgeRootDropZone active={activeId !== null}>
        <div aria-label="知识库文件树" role="tree">
          {flat.map((item) => (
            <KnowledgeTreeRow
              {...props}
              flat={item}
              invalid={invalidTargetId === item.node.id}
              key={item.node.id}
              targetPosition={
                intent?.targetId === item.node.id ? intent.position : null
              }
            />
          ))}
        </div>
      </KnowledgeRootDropZone>
      <DragOverlay
        className={styles.knowledgeDragOverlay ?? ""}
        dropAnimation={{ duration: 150, easing: token.motionEaseOut }}
        style={{ zIndex: token.zIndexPopupBase + 1 }}
      >
        {activeNode === null ? null : (
          <div
            className={styles.knowledgeDragPreview}
            style={{
              background: token.colorBgElevated,
              boxShadow: token.boxShadowSecondary,
            }}
          >
            <GripVertical aria-hidden="true" />
            {activeNode.kind === "folder" ? (
              <Folder aria-hidden="true" />
            ) : (
              <FileText aria-hidden="true" />
            )}
            <span>{activeNode.name.replace(/\.md$/i, "")}</span>
          </div>
        )}
      </DragOverlay>
      <span aria-live="polite" className={styles.visuallyHidden}>
        {announcement}
      </span>
    </DragDropProvider>
  );
}

function KnowledgeRootDropZone({
  active,
  children,
}: {
  active: boolean;
  children: React.ReactNode;
}): JSX.Element {
  const { ref, isDropTarget } = useDroppable({
    id: "__knowledge-root__",
    data: { root: true },
  });
  return (
    <div
      className={`${styles.knowledgeTreeRows} ${
        active && isDropTarget ? styles.knowledgeRootDropTarget : ""
      }`}
      ref={ref}
    >
      {children}
    </div>
  );
}

interface KnowledgeTreeRowProps
  extends Omit<KnowledgeTreeProps, "nodes" | "onPlace"> {
  flat: FlatKnowledgeNode;
  invalid: boolean;
  targetPosition: KnowledgeDropPosition | null;
}

const OverflowingKnowledgeName = memo(function OverflowingKnowledgeName({
  name,
}: {
  name: string;
}): JSX.Element {
  const labelRef = useRef<HTMLSpanElement>(null);
  const [truncated, setTruncated] = useState(false);
  return (
    <span
      onMouseEnter={() => {
        const label = labelRef.current;
        setTruncated(
          label !== null && label.scrollWidth > label.clientWidth,
        );
      }}
      ref={labelRef}
      title={truncated ? name : undefined}
    >
      {name}
    </span>
  );
});

const KnowledgeTreeRow = memo(
  function KnowledgeTreeRow({
    expanded,
    flat,
    invalid,
    onActionMenu,
    onCreateNote,
    onOpen,
    onToggle,
    selectedPath,
    targetPosition,
  }: KnowledgeTreeRowProps): JSX.Element {
  const { node, parentId, index, depth } = flat;
  const open = expanded.has(node.id);
  const { ref, isDragging } = useSortable({
    id: node.id,
    index,
    group: parentId ?? "__knowledge-root__",
    data: { nodeId: node.id },
    transition: {
      duration: 180,
      easing: "cubic-bezier(0.2, 0.8, 0.2, 1)",
      idle: true,
    },
  });
  const Chevron = open ? ChevronDown : ChevronRight;
  const rowClass = [
    styles.treeRow,
    node.path === selectedPath ? styles.treeRowActive : "",
    isDragging ? styles.treeDragging : "",
    invalid ? styles.treeDropInvalid : "",
    targetPosition === "inside" ? styles.treeDropInside : "",
    targetPosition === "before" ? styles.treeDropBefore : "",
    targetPosition === "after" ? styles.treeDropAfter : "",
  ]
    .filter(Boolean)
    .join(" ");
  return (
    <div
      aria-expanded={node.kind === "folder" ? open : undefined}
      aria-level={depth + 1}
      className={rowClass}
      onContextMenu={(event) => {
        event.preventDefault();
        event.stopPropagation();
        onActionMenu(node, event.clientX, event.clientY);
      }}
      onDoubleClick={() => {
        if (node.kind === "folder") {
          onToggle(node.id);
        }
      }}
      ref={ref}
      role="treeitem"
      style={{ "--knowledge-depth": depth } as CSSProperties}
      tabIndex={0}
    >
      <span aria-hidden="true" className={styles.treeDragHandle}>
        <GripVertical />
      </span>
      {node.kind === "folder" ? (
        <button
          aria-label={open ? "折叠" : "展开"}
          className={styles.treeChevron}
          data-no-drag
          onClick={() => {
            onToggle(node.id);
          }}
          type="button"
        >
          <Chevron aria-hidden="true" />
        </button>
      ) : (
        <span aria-hidden="true" className={styles.treeLeafIndent} />
      )}
      <button
        className={styles.treeMain}
        onClick={() => {
          if (node.kind === "folder") {
            onToggle(node.id);
          } else {
            onOpen(node.path);
          }
        }}
        type="button"
      >
        {node.kind === "folder" ? (
          <Folder aria-hidden="true" />
        ) : (
          <FileText aria-hidden="true" />
        )}
        <OverflowingKnowledgeName
          name={node.name.replace(/\.md$/i, "")}
        />
      </button>
      <div className={styles.treeRowActions} data-no-drag>
        {node.kind === "folder" ? (
          <button
            aria-label={`在${node.name}中新建笔记`}
            className={styles.iconButton}
            onClick={(event) => {
              event.stopPropagation();
              onCreateNote(node);
            }}
            title="新建笔记"
            type="button"
          >
            <Plus aria-hidden="true" />
          </button>
        ) : null}
        <button
          aria-label={`${node.name}的更多操作`}
          className={styles.iconButton}
          onClick={(event) => {
            const rect = event.currentTarget.getBoundingClientRect();
            onActionMenu(node, rect.right - 150, rect.bottom);
          }}
          type="button"
        >
          <MoreHorizontal aria-hidden="true" />
        </button>
      </div>
    </div>
  );
  },
  (previous, next) =>
    previous.flat.node === next.flat.node &&
    previous.flat.parentId === next.flat.parentId &&
    previous.flat.index === next.flat.index &&
    previous.flat.depth === next.flat.depth &&
    previous.expanded.has(previous.flat.node.id) ===
      next.expanded.has(next.flat.node.id) &&
    (previous.selectedPath === previous.flat.node.path) ===
      (next.selectedPath === next.flat.node.path) &&
    previous.targetPosition === next.targetPosition &&
    previous.invalid === next.invalid &&
    previous.onActionMenu === next.onActionMenu &&
    previous.onCreateNote === next.onCreateNote &&
    previous.onOpen === next.onOpen &&
    previous.onToggle === next.onToggle,
);

function containsPath(nodes: KnowledgeNode[], path: string): boolean {
  return nodes.some(
    (node) => node.path === path || containsPath(node.children, path),
  );
}

function actionTitle(kind: ActionKind | undefined): string {
  const labels: Record<ActionKind, string> = {
    create_note: "新建知识笔记",
    create_folder: "新建文件夹",
    rename: "重命名",
    arrange: "调整显示位置",
    delete: "删除",
  };
  return kind === undefined ? "知识库操作" : labels[kind];
}
