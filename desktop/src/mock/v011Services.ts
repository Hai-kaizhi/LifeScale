import { err, ok, type CapabilityErrorCode, type Result } from "../domain/errors";
import type {
  CalendarReviewPort,
  KnowledgePort,
  MarkdownDocumentPort,
} from "../domain/ports";
import {
  REVIEW_CATEGORY_LABELS,
  type CategoryStat,
  type DocumentRef,
  type DailyWorkspace,
  type FormalDailyCard,
  type GenerateReportOutcome,
  type KnowledgeNode,
  type KnowledgeNodeKind,
  type KnowledgeTreeSnapshot,
  type MarkdownDocument,
  type OccupancyPattern,
  type ReportKind,
  type ReviewCategory,
  type ReviewConflict,
  type ReviewDayState,
  type ReviewRange,
  type SaveDocumentOutcome,
  type TrashedKnowledgeItem,
} from "../domain/model";
import { mockError } from "./errors";
import type { MockScenarioDefinition, MockScenarioId } from "./scenarios";

const STORAGE_PREFIX = "lifescale.mock.v011.v1";
const LATENCY_MS = 120;
/**
 * Vault root. In v0.1.5 the knowledge tree mirrors the whole vault, so there
 * is no fixed knowledge root; the empty string denotes the vault root for
 * `parentPath` / `targetFolderPath` arguments.
 */
const VAULT_ROOT = "";

interface StoredTrashItem extends TrashedKnowledgeItem {
  node: KnowledgeNode;
  documents: Record<string, MarkdownDocument>;
  viewParentId: string | null;
  viewIndex: number;
}

interface V011State {
  version: 3;
  scenarioId: MockScenarioId;
  treeRevision: number;
  layoutRevision: number;
  nextNodeId: number;
  nodes: KnowledgeNode[];
  trash: StoredTrashItem[];
  documents: Record<string, MarkdownDocument>;
  formalCards: Record<string, FormalDailyCard>;
  pendingByDate: Record<string, "draft" | "pending_update">;
  unreadableDates: string[];
  faults: CapabilityErrorCode[];
}

export interface V011Ports {
  knowledge: KnowledgePort;
  documents: MarkdownDocumentPort;
  calendarReview: CalendarReviewPort;
}

function delay(): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, LATENCY_MS);
  });
}

function clone<T>(value: T): T {
  return structuredClone(value);
}

function titleFromPath(path: string): string {
  const name = path.split("/").at(-1) ?? path;
  return name.replace(/\.md$/i, "");
}

/**
 * Join a parent folder path with a child name. An empty parent denotes the
 * vault root, so it produces `name` without a leading slash.
 */
function joinPath(parent: string, name: string): string {
  return parent === VAULT_ROOT ? name : `${parent}/${name}`;
}

function modePolicyFor(source: string): {
  modePolicy: MarkdownDocument["modePolicy"];
  protectedSourceCount: number;
} {
  const protectedPatterns = [
    /^:::[\s\S]*?^:::/gm,
    /%%[\s\S]*?%%/g,
    /\{\{[^}]+\}\}/g,
    /<script\b[\s\S]*?<\/script>/gi,
  ];
  const protectedSourceCount = protectedPatterns.reduce(
    (count, pattern) => count + (source.match(pattern)?.length ?? 0),
    0,
  );
  return {
    modePolicy:
      protectedSourceCount > 0 ? "source_required" : "wysiwyg_allowed",
    protectedSourceCount,
  };
}

function makeDocument(
  path: string,
  kind: DocumentRef["kind"],
  source: string,
  revision = 1,
): MarkdownDocument {
  return {
    ref: { path, kind },
    title: titleFromPath(path),
    source,
    revision,
    ...modePolicyFor(source),
    writable: true,
  };
}

function note(
  name: string,
  path: string,
  source: string,
  documents: Record<string, MarkdownDocument>,
): KnowledgeNode {
  documents[path] = makeDocument(path, "knowledge_note", source);
  return { id: `seed:${path}`, kind: "note", name, path, children: [] };
}

function folder(
  name: string,
  path: string,
  children: KnowledgeNode[] = [],
): KnowledgeNode {
  return { id: `seed:${path}`, kind: "folder", name, path, children };
}

function schedule(
  id: string,
  content: string,
  start: string,
  end: string,
  category: "work" | "study" | "life",
  isFocus = false,
) {
  return {
    id,
    content,
    time: {
      mode: "range" as const,
      start,
      end,
      endsAtDayBoundary: false,
    },
    category,
    kind: "task" as const,
    completed: false,
    isFocus,
  };
}

function formalCard(
  date: string,
  schedules: FormalDailyCard["schedules"],
  priority: string,
): FormalDailyCard {
  return {
    date,
    ref: {
      path: `我的记录/每日卡片/${date.slice(0, 4)}/${date.slice(5, 7)}/${date}.md`,
      kind: "daily_card",
    },
    priorities: [priority],
    schedules,
    quickNotes: [`${date} 的一条正式快速记录。`],
    review: [`完成 ${date} 的回顾，并记录了下一步。`],
  };
}

function serializeDailyCard(card: FormalDailyCard): string {
  const scheduleLines = card.schedules.map((item) => {
    const time =
      item.time.mode === "range"
        ? `${item.time.start}-${item.time.end}`
        : item.time.mode === "point"
          ? item.time.at
          : "";
    return `- ${time ? `${time} ` : ""}${item.content}`;
  });
  return [
    `# ${card.date}`,
    "",
    "## 今日重点",
    ...card.priorities.map((item) => `- ${item}`),
    "",
    "## 今日日程",
    ...scheduleLines,
    "",
    "## 快速记录",
    ...card.quickNotes.map((item) => `- ${item}`),
    "",
    "## 今日复盘",
    ...card.review.map((item) => `- ${item}`),
    "",
  ].join("\n");
}

function seedState(definition: MockScenarioDefinition): V011State {
  const documents: Record<string, MarkdownDocument> = {};
  const isV011 = definition.id.startsWith("v011-");
  const isEmpty = !isV011 || definition.id === "v011-empty";
  const guarded = definition.id === "v011-markdown-guard";
  const nodes = isEmpty
    ? []
    : [
        folder("阅读", "notes/reading", [
          note(
            "本地优先.md",
            "notes/reading/本地优先.md",
            "# 本地优先\n\n- 正式文档归用户\n- 草稿不会冒充正式记录",
            documents,
          ),
        ]),
      ];

  if (guarded) {
    nodes.push(
      note(
        "扩展语法保护.md",
        "notes/扩展语法保护.md",
        "# 扩展语法保护\n\n::: custom-block\n不能识别的源码必须保留。\n:::\n\n{{unknown:inline}}\n\n<script>alert('blocked')</script>",
        documents,
      ),
    );
  }

  const formalCards: Record<string, FormalDailyCard> = {};
  if (!isEmpty) {
    const cards = [
      formalCard(
        "2026-07-21",
        [schedule("pattern-21", "上午专注工作", "09:00", "10:00", "work")],
        "完成知识库契约",
      ),
      formalCard(
        "2026-07-22",
        [schedule("pattern-22", "上午专注工作", "09:00", "10:00", "work")],
        "整理 Markdown 语料",
      ),
      formalCard(
        "2026-07-23",
        [schedule("pattern-23", "上午专注工作", "09:00", "10:00", "work")],
        "验证连续占用规律",
      ),
      formalCard(
        "2026-07-24",
        [
          schedule("conflict-a", "评审知识库交互", "14:00", "15:00", "work", true),
          schedule("conflict-b", "整理测试矩阵", "14:00", "15:30", "study"),
        ],
        "处理同时段安排",
      ),
      formalCard(
        "2026-07-25",
        [
          schedule("today-a", "检查每日工作台交互", "09:30", "11:00", "work", true),
          schedule("today-b", "阅读 30 分钟", "19:00", "19:30", "study"),
        ],
        "完成 v0.1.1 前端闭环",
      ),
    ];
    for (const card of cards) {
      formalCards[card.date] = card;
      documents[card.ref.path] = makeDocument(
        card.ref.path,
        "daily_card",
        serializeDailyCard(card),
      );
    }
  }

  if (definition.id === "v011-conflict") {
    documents["我的记录/周报/周报-W30-2026.md"] = makeDocument(
      "我的记录/周报/周报-W30-2026.md",
      "weekly_report",
      "# 周报 W30 · 2026\n\n这是一份已人工编辑的周报，重新生成前必须确认。",
    );
  }

  const faults = definition.faults.filter((code) =>
    [
      "knowledge_read_failed",
      "knowledge_write_failed",
      "document_write_failed",
      "document_external_conflict",
      "document_roundtrip_unsafe",
      "report_write_failed",
    ].includes(code),
  );
  if (definition.id === "v011-failure") {
    faults.unshift("knowledge_read_failed");
  }

  return {
    version: 3,
    scenarioId: definition.id,
    treeRevision: 1,
    layoutRevision: 1,
    nextNodeId: 1,
    nodes,
    trash: [],
    documents,
    formalCards,
    pendingByDate: isEmpty
      ? { "2026-07-23": "pending_update", "2026-07-24": "draft" }
      : { "2026-07-19": "draft", "2026-07-20": "pending_update" },
    unreadableDates:
      definition.id === "v011-failure" ? ["2026-07-22"] : [],
    faults,
  };
}

type LegacyKnowledgeNode = Omit<KnowledgeNode, "id" | "children"> & {
  id?: string;
  children: LegacyKnowledgeNode[];
};

type LegacyStoredTrashItem = Omit<
  StoredTrashItem,
  "node" | "viewParentId" | "viewIndex"
> & {
  node: LegacyKnowledgeNode;
  viewParentId?: string | null;
  viewIndex?: number;
};

type StoredV011State = Omit<
  V011State,
  "version" | "layoutRevision" | "nextNodeId" | "nodes" | "trash"
> & {
  version: number;
  layoutRevision?: number;
  nextNodeId?: number;
  nodes: LegacyKnowledgeNode[];
  trash: LegacyStoredTrashItem[];
  insights?: unknown;
};

function normalizeStoredV011State(value: StoredV011State): V011State {
  const state = { ...value };
  delete state.insights;
  let nextNodeId = state.nextNodeId ?? 1;
  const migrateNodes = (nodes: LegacyKnowledgeNode[]): KnowledgeNode[] =>
    nodes.map((node) => ({
      ...node,
      id: node.id ?? `mock-node-${nextNodeId++}`,
      children: migrateNodes(node.children),
    }));
  const migratedTrash = state.trash.map((item) => {
    const migratedNode = migrateNodes([item.node])[0];
    if (migratedNode === undefined) {
      throw new Error("invalid stored knowledge trash item");
    }
    return {
      ...item,
      node: migratedNode,
      viewParentId: item.viewParentId ?? null,
      viewIndex: item.viewIndex ?? 0,
    };
  });
  return {
    ...state,
    version: 3,
    layoutRevision: state.layoutRevision ?? 1,
    nextNodeId,
    nodes: migrateNodes(state.nodes),
    trash: migratedTrash,
    documents: Object.fromEntries(
      Object.entries(state.documents).map(([path, document]) => [
        path,
        document.ref.kind === ("insight_note" as DocumentRef["kind"])
          ? {
              ...document,
              ref: { ...document.ref, kind: "knowledge_note" as const },
            }
          : document,
      ]),
    ),
    faults: state.faults.filter(
      (fault) => !fault.startsWith("insight_"),
    ),
  };
}

class V011Repository {
  private state: V011State;
  private readonly storageKey: string;

  constructor(
    readonly definition: MockScenarioDefinition,
    reset: boolean,
  ) {
    this.storageKey = `${STORAGE_PREFIX}.${definition.id}`;
    if (reset) {
      localStorage.removeItem(this.storageKey);
    }
    const stored = localStorage.getItem(this.storageKey);
    this.state =
      stored === null
        ? seedState(definition)
        : normalizeStoredV011State(
            JSON.parse(stored) as StoredV011State,
          );
    this.persist();
  }

  read(): V011State {
    return clone(this.state);
  }

  update(mutator: (draft: V011State) => void): V011State {
    const draft = clone(this.state);
    mutator(draft);
    this.state = draft;
    this.persist();
    return clone(this.state);
  }

  consumeFault(...codes: CapabilityErrorCode[]): CapabilityErrorCode | null {
    const index = this.state.faults.findIndex((item) => codes.includes(item));
    if (index < 0) {
      return null;
    }
    const [fault] = this.state.faults.splice(index, 1);
    this.persist();
    return fault ?? null;
  }

  private persist(): void {
    localStorage.setItem(this.storageKey, JSON.stringify(this.state));
  }
}

function treeSnapshot(state: V011State): KnowledgeTreeSnapshot {
  return {
    revision: state.treeRevision,
    layoutRevision: state.layoutRevision,
    nodes: clone(state.nodes),
    trashCount: state.trash.length,
    warnings: [],
  };
}

function normalizeKnowledgeName(
  kind: KnowledgeNodeKind,
  input: string,
): string | null {
  const trimmed = input.trim();
  if (
    trimmed.length === 0 ||
    /[<>:"/\\|?*]/.test(trimmed) ||
    Array.from(trimmed).some((character) => character.charCodeAt(0) < 32) ||
    trimmed === "." ||
    trimmed === ".."
  ) {
    return null;
  }
  if (kind === "note") {
    if (/\.[^.]+$/i.test(trimmed) && !/\.md$/i.test(trimmed)) {
      return null;
    }
    return /\.md$/i.test(trimmed) ? trimmed : `${trimmed}.md`;
  }
  return trimmed;
}

function validKnowledgePath(path: string): boolean {
  // The knowledge tree mirrors the vault root, so any path is a valid
  // knowledge location. The empty string denotes the vault root and is a
  // legal parent/target folder. We only reject paths under the
  // generated/internal areas (`我的记录/` is the projection's read-only
  // output; `.lifescale/` is internal state).
  const normalized = path.replaceAll("\\", "/").toLowerCase();
  return (
    !normalized.startsWith(".lifescale/") &&
    !normalized.startsWith("我的记录/")
  );
}

function findNode(nodes: KnowledgeNode[], path: string): KnowledgeNode | null {
  for (const node of nodes) {
    if (node.path === path) {
      return node;
    }
    const nested = findNode(node.children, path);
    if (nested !== null) {
      return nested;
    }
  }
  return null;
}

function findNodeById(nodes: KnowledgeNode[], id: string): KnowledgeNode | null {
  for (const node of nodes) {
    if (node.id === id) {
      return node;
    }
    const nested = findNodeById(node.children, id);
    if (nested !== null) {
      return nested;
    }
  }
  return null;
}

function findChildrenById(
  nodes: KnowledgeNode[],
  parentId: string | null,
): KnowledgeNode[] | null {
  if (parentId === null) {
    return nodes;
  }
  const parent = findNodeById(nodes, parentId);
  return parent?.kind === "folder" ? parent.children : null;
}

function findNodeLocation(
  nodes: KnowledgeNode[],
  id: string,
  parentId: string | null = null,
): { parentId: string | null; index: number } | null {
  const index = nodes.findIndex((node) => node.id === id);
  if (index >= 0) {
    return { parentId, index };
  }
  for (const node of nodes) {
    const nested = findNodeLocation(node.children, id, node.id);
    if (nested !== null) {
      return nested;
    }
  }
  return null;
}

function findChildren(
  nodes: KnowledgeNode[],
  folderPath: string,
): KnowledgeNode[] | null {
  if (folderPath === VAULT_ROOT) {
    return nodes;
  }
  const folderNode = findNode(nodes, folderPath);
  return folderNode?.kind === "folder" ? folderNode.children : null;
}

function removeNode(
  nodes: KnowledgeNode[],
  path: string,
): KnowledgeNode | null {
  const index = nodes.findIndex((node) => node.path === path);
  if (index >= 0) {
    return nodes.splice(index, 1)[0] ?? null;
  }
  for (const node of nodes) {
    const removed = removeNode(node.children, path);
    if (removed !== null) {
      return removed;
    }
  }
  return null;
}

function removeNodeById(
  nodes: KnowledgeNode[],
  id: string,
): KnowledgeNode | null {
  const index = nodes.findIndex((node) => node.id === id);
  if (index >= 0) {
    return nodes.splice(index, 1)[0] ?? null;
  }
  for (const node of nodes) {
    const removed = removeNodeById(node.children, id);
    if (removed !== null) {
      return removed;
    }
  }
  return null;
}

function containsNodeId(node: KnowledgeNode, id: string): boolean {
  return node.id === id || node.children.some((child) => containsNodeId(child, id));
}

function rewriteNodePaths(node: KnowledgeNode, oldPath: string, newPath: string) {
  node.path = `${newPath}${node.path.slice(oldPath.length)}`;
  for (const child of node.children) {
    rewriteNodePaths(child, oldPath, newPath);
  }
}

function rewriteDocumentPaths(
  documents: Record<string, MarkdownDocument>,
  oldPath: string,
  newPath: string,
): void {
  for (const [path, document] of Object.entries(documents)) {
    if (path === oldPath || path.startsWith(`${oldPath}/`)) {
      const nextPath = `${newPath}${path.slice(oldPath.length)}`;
      Reflect.deleteProperty(documents, path);
      documents[nextPath] = {
        ...document,
        ref: { ...document.ref, path: nextPath },
        title: titleFromPath(nextPath),
      };
    }
  }
}

function collectDocumentsForPath(
  documents: Record<string, MarkdownDocument>,
  path: string,
): Record<string, MarkdownDocument> {
  return Object.fromEntries(
    Object.entries(documents)
      .filter(([documentPath]) =>
        documentPath === path || documentPath.startsWith(`${path}/`),
      )
      .map(([documentPath, document]) => [documentPath, clone(document)]),
  );
}

class MockKnowledgePort implements KnowledgePort {
  constructor(private readonly repository: V011Repository) {}

  async loadTree(): Promise<Result<KnowledgeTreeSnapshot>> {
    await delay();
    const fault = this.repository.consumeFault("knowledge_read_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    return ok(treeSnapshot(this.repository.read()));
  }

  async create(
    input: Parameters<KnowledgePort["create"]>[0],
  ): Promise<
    Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>
  > {
    await delay();
    const invalid = this.validateMutation(input.expectedRevision);
    if (invalid !== null) {
      return invalid;
    }
    const name = normalizeKnowledgeName(input.kind, input.name);
    if (
      name === null ||
      !validKnowledgePath(input.parentPath)
    ) {
      return err(mockError("knowledge_path_invalid"));
    }
    const state = this.repository.read();
    const children = findChildren(state.nodes, input.parentPath);
    if (children === null) {
      return err(mockError("knowledge_path_invalid"));
    }
    if (children.some((item) => item.name.toLocaleLowerCase() === name.toLocaleLowerCase())) {
      return err(mockError("knowledge_name_conflict"));
    }
    const fault = this.repository.consumeFault("knowledge_write_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    const selectedPath = joinPath(input.parentPath, name);
    const next = this.repository.update((draft) => {
      const target = findChildren(draft.nodes, input.parentPath);
      target?.push({
        id: `mock-node-${draft.nextNodeId++}`,
        kind: input.kind,
        name,
        path: selectedPath,
        children: [],
      });
      if (input.kind === "note") {
        draft.documents[selectedPath] = makeDocument(
          selectedPath,
          "knowledge_note",
          `# ${titleFromPath(selectedPath)}\n`,
        );
      }
      draft.treeRevision += 1;
    });
    return ok({ tree: treeSnapshot(next), selectedPath });
  }

  async rename(
    input: Parameters<KnowledgePort["rename"]>[0],
  ): Promise<
    Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>
  > {
    await delay();
    const invalid = this.validateMutation(input.expectedRevision);
    if (invalid !== null) {
      return invalid;
    }
    const state = this.repository.read();
    const target = findNode(state.nodes, input.path);
    if (target === null) {
      return err(mockError("knowledge_path_invalid"));
    }
    const name = normalizeKnowledgeName(target.kind, input.name);
    const parentPath = input.path.split("/").slice(0, -1).join("/");
    const siblings = findChildren(state.nodes, parentPath);
    if (name === null || siblings === null) {
      return err(mockError("knowledge_path_invalid"));
    }
    if (
      siblings.some(
        (item) =>
          item.path !== input.path &&
          item.name.toLocaleLowerCase() === name.toLocaleLowerCase(),
      )
    ) {
      return err(mockError("knowledge_name_conflict"));
    }
    const fault = this.repository.consumeFault("knowledge_write_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    const selectedPath = joinPath(parentPath, name);
    const next = this.repository.update((draft) => {
      const node = findNode(draft.nodes, input.path);
      if (node !== null) {
        node.name = name;
        rewriteNodePaths(node, input.path, selectedPath);
        rewriteDocumentPaths(draft.documents, input.path, selectedPath);
        draft.treeRevision += 1;
      }
    });
    return ok({ tree: treeSnapshot(next), selectedPath });
  }

  async placeNode(
    input: Parameters<KnowledgePort["placeNode"]>[0],
  ): Promise<Result<KnowledgeTreeSnapshot>> {
    await delay();
    const state = this.repository.read();
    if (state.layoutRevision !== input.expectedLayoutRevision) {
      return err(mockError("stale_entity"));
    }
    const node = findNodeById(state.nodes, input.nodeId);
    const target = findChildrenById(state.nodes, input.targetParentId);
    if (
      node === null ||
      target === null ||
      input.targetIndex < 0 ||
      input.targetIndex > target.length ||
      (input.targetParentId !== null &&
        containsNodeId(node, input.targetParentId))
    ) {
      return err(mockError("knowledge_path_invalid"));
    }
    const fault = this.repository.consumeFault("knowledge_layout_write_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    const next = this.repository.update((draft) => {
      const location = findNodeLocation(draft.nodes, input.nodeId);
      if (location === null) {
        return;
      }
      const removed = removeNodeById(draft.nodes, input.nodeId);
      const destination = findChildrenById(draft.nodes, input.targetParentId);
      if (removed === null || destination === null) {
        return;
      }
      const adjustedIndex =
        location.parentId === input.targetParentId &&
        location.index < input.targetIndex
          ? input.targetIndex - 1
          : input.targetIndex;
      destination.splice(
        Math.max(0, Math.min(adjustedIndex, destination.length)),
        0,
        removed,
      );
      draft.layoutRevision += 1;
    });
    return ok(treeSnapshot(next));
  }

  async softDelete(
    input: Parameters<KnowledgePort["softDelete"]>[0],
  ): Promise<Result<KnowledgeTreeSnapshot>> {
    await delay();
    const invalid = this.validateMutation(input.expectedRevision);
    if (invalid !== null) {
      return invalid;
    }
    const state = this.repository.read();
    const node = findNode(state.nodes, input.path);
    if (node === null) {
      return err(mockError("knowledge_path_invalid"));
    }
    const fault = this.repository.consumeFault("knowledge_write_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    const now = new Date().toISOString();
    const next = this.repository.update((draft) => {
      const location = findNodeLocation(draft.nodes, node.id);
      const removed = removeNode(draft.nodes, input.path);
      if (removed !== null && location !== null) {
        const itemDocuments = collectDocumentsForPath(
          draft.documents,
          input.path,
        );
        for (const path of Object.keys(itemDocuments)) {
          Reflect.deleteProperty(draft.documents, path);
        }
        draft.trash.push({
          id: `trash-${draft.treeRevision}-${removed.path}`,
          kind: removed.kind,
          name: removed.name,
          originalPath: removed.path,
          trashedAt: now,
          node: removed,
          documents: itemDocuments,
          viewParentId: location.parentId,
          viewIndex: location.index,
        });
        draft.treeRevision += 1;
        draft.layoutRevision += 1;
      }
    });
    return ok(treeSnapshot(next));
  }

  async listTrash(): Promise<Result<TrashedKnowledgeItem[]>> {
    await delay();
    return ok(
      this.repository.read().trash.map((item) => ({
        id: item.id,
        kind: item.kind,
        name: item.name,
        originalPath: item.originalPath,
        trashedAt: item.trashedAt,
      })),
    );
  }

  async restore(
    input: Parameters<KnowledgePort["restore"]>[0],
  ): Promise<
    Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>
  > {
    await delay();
    const invalid = this.validateMutation(input.expectedRevision);
    if (invalid !== null) {
      return invalid;
    }
    const state = this.repository.read();
    const item = state.trash.find((candidate) => candidate.id === input.trashId);
    const destination = findChildren(state.nodes, input.targetFolderPath);
    if (
      item === undefined ||
      destination === null ||
      !validKnowledgePath(input.targetFolderPath)
    ) {
      return err(mockError("knowledge_path_invalid"));
    }
    const name = normalizeKnowledgeName(item.kind, input.name);
    if (name === null) {
      return err(mockError("knowledge_path_invalid"));
    }
    if (
      destination.some(
        (candidate) =>
          candidate.name.toLocaleLowerCase() === name.toLocaleLowerCase(),
      )
    ) {
      return err(mockError("knowledge_name_conflict"));
    }
    const fault = this.repository.consumeFault("knowledge_write_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    const selectedPath = joinPath(input.targetFolderPath, name);
    const next = this.repository.update((draft) => {
      const index = draft.trash.findIndex(
        (candidate) => candidate.id === input.trashId,
      );
      const restored = index >= 0 ? draft.trash.splice(index, 1)[0] : undefined;
      if (restored !== undefined) {
        const oldPath = restored.node.path;
        restored.node.name = name;
        rewriteNodePaths(restored.node, oldPath, selectedPath);
        const originalParent = findChildrenById(
          draft.nodes,
          restored.viewParentId,
        );
        const physicalParent = findNode(draft.nodes, input.targetFolderPath);
        const fallbackParentId =
          physicalParent?.kind === "folder" ? physicalParent.id : null;
        const target =
          originalParent ??
          findChildrenById(draft.nodes, fallbackParentId) ??
          draft.nodes;
        const index =
          originalParent === null
            ? target.length
            : Math.min(restored.viewIndex, target.length);
        target.splice(index, 0, restored.node);
        for (const [path, document] of Object.entries(restored.documents)) {
          const nextPath = `${selectedPath}${path.slice(oldPath.length)}`;
          draft.documents[nextPath] = {
            ...document,
            ref: { ...document.ref, path: nextPath },
            title: titleFromPath(nextPath),
          };
        }
        draft.treeRevision += 1;
        draft.layoutRevision += 1;
      }
    });
    return ok({ tree: treeSnapshot(next), selectedPath });
  }

  async resolveLink(
    input: Parameters<KnowledgePort["resolveLink"]>[0],
  ): Promise<Result<DocumentRef>> {
    await delay();
    if (
      !validKnowledgePath(input.sourcePath) ||
      /^[a-z][a-z\d+.-]*:/i.test(input.href) ||
      !/\.md(?:[#?].*)?$/i.test(input.href)
    ) {
      return err(mockError("knowledge_path_invalid"));
    }
    const hrefPath = input.href.split(/[?#]/, 1)[0] ?? "";
    const sourceDirectory = input.sourcePath.split("/").slice(0, -1);
    const segments = [...sourceDirectory, ...hrefPath.split("/")];
    const normalized: string[] = [];
    for (const segment of segments) {
      if (segment === "" || segment === ".") {
        continue;
      }
      if (segment === "..") {
        normalized.pop();
      } else {
        normalized.push(segment);
      }
    }
    const targetPath = normalized.join("/");
    const document = this.repository.read().documents[targetPath];
    if (
      !validKnowledgePath(targetPath) ||
      document === undefined ||
      document.ref.kind !== "knowledge_note"
    ) {
      return err(mockError("document_read_failed"));
    }
    return ok(document.ref);
  }

  async purgeTrashItem(
    input: Parameters<KnowledgePort["purgeTrashItem"]>[0],
  ): Promise<Result<KnowledgeTreeSnapshot>> {
    await delay();
    const next = this.repository.update((draft) => {
      draft.trash = draft.trash.filter((item) => item.id !== input.trashId);
      draft.treeRevision += 1;
    });
    return ok(treeSnapshot(next));
  }

  private validateMutation(
    expectedRevision: number,
  ): Result<never> | null {
    const state = this.repository.read();
    if (state.treeRevision !== expectedRevision) {
      return err<never>(mockError("stale_entity"));
    }
    return null;
  }
}

class MockMarkdownDocumentPort implements MarkdownDocumentPort {
  constructor(private readonly repository: V011Repository) {}

  async open(
    _vaultId: string,
    ref: DocumentRef,
  ): Promise<Result<MarkdownDocument>> {
    await delay();
    const document = this.repository.read().documents[ref.path];
    if (document === undefined) {
      return err(mockError("document_read_failed"));
    }
    return ok(clone(document));
  }

  async save(
    input: Parameters<MarkdownDocumentPort["save"]>[0],
  ): Promise<Result<SaveDocumentOutcome>> {
    await delay();
    const state = this.repository.read();
    const current = state.documents[input.ref.path];
    if (current === undefined) {
      return err(mockError("document_read_failed"));
    }
    const writeFault = this.repository.consumeFault("document_write_failed");
    if (writeFault !== null) {
      return err(mockError(writeFault));
    }
    const conflictFault = this.repository.consumeFault(
      "document_external_conflict",
    );
    if (conflictFault !== null || current.revision !== input.expectedRevision) {
      return ok({
        kind: "external_conflict",
        diskDocument: clone(current),
        attemptedSource: input.source,
      });
    }
    const unsafeFault = this.repository.consumeFault(
      "document_roundtrip_unsafe",
    );
    if (unsafeFault !== null) {
      return ok({
        kind: "unsafe_roundtrip",
        attemptedSource: input.source,
      });
    }
    let saved = current;
    this.repository.update((draft) => {
      const next = {
        ...draft.documents[input.ref.path],
        source: input.source,
        revision: current.revision + 1,
        ...modePolicyFor(input.source),
      } as MarkdownDocument;
      draft.documents[input.ref.path] = next;
      saved = next;
    });
    return ok({ kind: "saved", document: clone(saved) });
  }
}

function parseDate(value: string): Date {
  return new Date(`${value}T12:00:00`);
}

function toDateKey(value: Date): string {
  const year = value.getFullYear();
  const month = String(value.getMonth() + 1).padStart(2, "0");
  const day = String(value.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function addDays(value: string, amount: number): string {
  const date = parseDate(value);
  date.setDate(date.getDate() + amount);
  return toDateKey(date);
}

function datesBetween(startDate: string, endDate: string): string[] {
  const dates: string[] = [];
  for (
    let current = startDate;
    current <= endDate;
    current = addDays(current, 1)
  ) {
    dates.push(current);
  }
  return dates;
}

function scheduleStart(item: FormalDailyCard["schedules"][number]) {
  if (item.time.mode === "range") {
    return item.time.start;
  }
  if (item.time.mode === "point") {
    return item.time.at;
  }
  return null;
}

function reviewCategory(
  item: FormalDailyCard["schedules"][number],
): ReviewCategory {
  if (item.isFocus) {
    return "important";
  }
  if (["work", "study", "life"].includes(item.category)) {
    return item.category;
  }
  return "inspiration";
}

function categoryStats(cards: FormalDailyCard[]): CategoryStat[] {
  const counts = new Map<ReviewCategory, number>();
  for (const card of cards) {
    for (const item of card.schedules) {
      const category = reviewCategory(item);
      counts.set(category, (counts.get(category) ?? 0) + 1);
    }
  }
  const categories: ReviewCategory[] = [
    "important",
    "work",
    "study",
    "life",
    "inspiration",
  ];
  const total = [...counts.values()].reduce((sum, count) => sum + count, 0);
  return categories.map((category) => {
    const count = counts.get(category) ?? 0;
    return {
      category,
      count,
      percentage: total === 0 ? null : Math.round((count / total) * 100),
    };
  });
}

function detectConflicts(cards: FormalDailyCard[]): ReviewConflict[] {
  const groups = new Map<
    string,
    Array<{ id: string; content: string; date: string; time: string }>
  >();
  for (const card of cards) {
    for (const item of card.schedules) {
      const time = scheduleStart(item);
      if (time === null || item.content.trim().length === 0) {
        continue;
      }
      const key = `${card.date}::${time}`;
      const current = groups.get(key) ?? [];
      current.push({ id: item.id, content: item.content, date: card.date, time });
      groups.set(key, current);
    }
  }
  return [...groups.entries()].flatMap(([key, items]) => {
    const first = items[0];
    if (items.length < 2 || first === undefined) {
      return [];
    }
    return [
      {
        id: `conflict-${key}`,
        date: first.date,
        time: first.time,
        schedules: items.map(({ id, content }) => ({ id, content })),
      },
    ];
  });
}

function detectPatterns(cards: FormalDailyCard[]): OccupancyPattern[] {
  const groups = new Map<
    string,
    Array<{ date: string; content: string; time: string; category: ReviewCategory }>
  >();
  for (const card of cards) {
    for (const item of card.schedules) {
      const time = scheduleStart(item);
      if (time === null) {
        continue;
      }
      const category = reviewCategory(item);
      const key = `${time}::${category}`;
      const current = groups.get(key) ?? [];
      current.push({ date: card.date, content: item.content, time, category });
      groups.set(key, current);
    }
  }
  const patterns: OccupancyPattern[] = [];
  for (const [key, values] of groups) {
    const sorted = [...values].sort((left, right) =>
      left.date.localeCompare(right.date),
    );
    let sequence: typeof sorted = [];
    const flush = () => {
      const first = sequence[0];
      const last = sequence.at(-1);
      if (sequence.length >= 3 && first !== undefined && last !== undefined) {
        patterns.push({
          id: `pattern-${key}-${first.date}`,
          time: first.time,
          category: first.category,
          startDate: first.date,
          endDate: last.date,
          dates: sequence.map((item) => item.date),
          schedules: sequence.map(({ date, content }) => ({ date, content })),
        });
      }
      sequence = [];
    };
    for (const value of sorted) {
      const previous = sequence.at(-1);
      if (previous !== undefined && addDays(previous.date, 1) !== value.date) {
        flush();
      }
      sequence.push(value);
    }
    flush();
  }
  return patterns;
}

function startOfIsoWeek(value: string): string {
  const date = parseDate(value);
  const day = date.getDay() === 0 ? 7 : date.getDay();
  date.setDate(date.getDate() - day + 1);
  return toDateKey(date);
}

function isoWeek(value: string): { year: number; week: number } {
  const date = parseDate(value);
  date.setHours(0, 0, 0, 0);
  date.setDate(date.getDate() + 4 - (date.getDay() || 7));
  const year = date.getFullYear();
  const yearStart = new Date(year, 0, 1);
  const week = Math.ceil(
    ((date.getTime() - yearStart.getTime()) / 86_400_000 + 1) / 7,
  );
  return { year, week };
}

function monthBounds(value: string): { startDate: string; endDate: string } {
  const date = parseDate(value);
  return {
    startDate: toDateKey(new Date(date.getFullYear(), date.getMonth(), 1, 12)),
    endDate: toDateKey(
      new Date(date.getFullYear(), date.getMonth() + 1, 0, 12),
    ),
  };
}

function reportPath(kind: ReportKind, anchorDate: string): string {
  if (kind === "week") {
    const info = isoWeek(anchorDate);
    return `我的记录/周报/周报-W${String(info.week).padStart(2, "0")}-${info.year}.md`;
  }
  return `我的记录/月报/月度回顾-${anchorDate.slice(0, 7)}.md`;
}

function reportSource(
  kind: ReportKind,
  anchorDate: string,
  cardsByDate: Record<string, FormalDailyCard>,
): string {
  const bounds =
    kind === "week"
      ? {
          startDate: startOfIsoWeek(anchorDate),
          endDate: addDays(startOfIsoWeek(anchorDate), 6),
        }
      : monthBounds(anchorDate);
  const cards = datesBetween(bounds.startDate, bounds.endDate)
    .map((date) => cardsByDate[date])
    .filter((card): card is FormalDailyCard => card !== undefined);
  const stats = categoryStats(cards);
  const title =
    kind === "week"
      ? `周报 W${String(isoWeek(anchorDate).week).padStart(2, "0")} · ${isoWeek(anchorDate).year}`
      : `月度回顾 ${anchorDate.slice(0, 7)}`;
  const daily = datesBetween(bounds.startDate, bounds.endDate).flatMap((date) => {
    const card = cardsByDate[date];
    return card === undefined
      ? [`## ${date}`, "", "本日无记录", ""]
      : [
          `## ${date}`,
          "",
          ...card.priorities.map((item) => `- 重点：${item}`),
          ...card.schedules.map((item) => `- 日程：${item.content}`),
          "",
        ];
  });
  return [
    `# ${title}`,
    "",
    `范围：${bounds.startDate} 至 ${bounds.endDate}`,
    "",
    "## 分类统计",
    "",
    ...stats.map(
      (item) =>
        `- ${REVIEW_CATEGORY_LABELS[item.category]}：${item.count}${
          item.percentage === null ? "" : `（${item.percentage}%）`
        }`,
    ),
    "",
    ...daily,
  ].join("\n");
}

class MockCalendarReviewPort implements CalendarReviewPort {
  constructor(
    private readonly repository: V011Repository,
    private readonly listStructuredRecords: () => DailyWorkspace[],
  ) {}

  async loadRange(input: Parameters<CalendarReviewPort["loadRange"]>[0]) {
    await delay();
    const state = this.repository.read();
    const structuredByDate = new Map(
      this.listStructuredRecords()
        .filter(
          (workspace) =>
            workspace.vaultId === input.vaultId &&
            workspace.date >= input.startDate &&
            workspace.date <= input.endDate,
        )
        .map((workspace) => [workspace.date, workspace]),
    );
    const days: ReviewDayState[] = datesBetween(
      input.startDate,
      input.endDate,
    ).map((date) => {
      if (state.unreadableDates.includes(date)) {
        return {
          kind: "unreadable" as const,
          date,
          path: `我的记录/每日卡片/${date}.md`,
          message: "正式卡片暂时无法读取",
        };
      }
      const workspace = structuredByDate.get(date);
      const card =
        workspace !== undefined && workspace.artifactStatus !== "draft"
          ? formalCardFromWorkspace(workspace)
          : state.formalCards[date];
      if (card !== undefined) {
        return {
          kind: "record" as const,
          date,
          card,
          pendingStatus:
            workspace?.artifactStatus === "pending_update" ||
            state.pendingByDate[date] === "pending_update"
              ? "pending_update"
              : null,
        };
      }
      return {
        kind: "empty" as const,
        date,
        pendingStatus:
          workspace?.artifactStatus === "draft"
            ? "draft"
            : (state.pendingByDate[date] ?? null),
      };
    });
    const cards = days.flatMap((day) =>
      day.kind === "record" ? [day.card] : [],
    );
    const weeklyPath = reportPath("week", input.startDate);
    const monthlyPath = reportPath("month", input.startDate);
    const range: ReviewRange = {
      startDate: input.startDate,
      endDate: input.endDate,
      days,
      stats: categoryStats(cards),
      conflicts: detectConflicts(cards),
      patterns: detectPatterns(cards),
      pendingCount: days.filter(
        (day) =>
          (day.kind === "empty" || day.kind === "record") &&
          day.pendingStatus !== null,
      ).length,
      complete: days.every(
        (day) => day.kind !== "unreadable" && day.kind !== "malformed",
      ),
      weeklyReport: state.documents[weeklyPath]?.ref ?? null,
      monthlyReport: state.documents[monthlyPath]?.ref ?? null,
    };
    return ok(range);
  }

  async generateReport(
    input: Parameters<CalendarReviewPort["generateReport"]>[0],
  ): Promise<Result<GenerateReportOutcome>> {
    await delay();
    const state = this.repository.read();
    const path = reportPath(input.kind, input.anchorDate);
    const existing = state.documents[path];
    if (existing !== undefined && !input.overwrite) {
      return ok({
        kind: "opened_existing",
        report: existing.ref,
        message:
          input.kind === "week"
            ? "本周周报已存在，已打开现有周报"
            : "本月月报已存在，已打开现有月报",
      });
    }
    const bounds =
      input.kind === "week"
        ? {
            startDate: startOfIsoWeek(input.anchorDate),
            endDate: addDays(startOfIsoWeek(input.anchorDate), 6),
          }
        : monthBounds(input.anchorDate);
    const dates = datesBetween(bounds.startDate, bounds.endDate);
    if (dates.some((date) => state.unreadableDates.includes(date))) {
      return err(mockError("review_source_incomplete"));
    }
    if (!dates.some((date) => state.formalCards[date] !== undefined)) {
      return err(mockError("report_no_records"));
    }
    const fault = this.repository.consumeFault("report_write_failed");
    if (fault !== null) {
      return err(mockError(fault));
    }
    let ref: DocumentRef = {
      path,
      kind: input.kind === "week" ? "weekly_report" : "monthly_report",
    };
    this.repository.update((draft) => {
      const document = makeDocument(
        path,
        ref.kind,
        reportSource(input.kind, input.anchorDate, draft.formalCards),
        (draft.documents[path]?.revision ?? 0) + 1,
      );
      draft.documents[path] = document;
      ref = document.ref;
    });
    return ok({
      kind: "created",
      report: ref,
      message: input.kind === "week" ? "周报已生成" : "月报已生成",
    });
  }
}

function formalCardFromWorkspace(workspace: DailyWorkspace): FormalDailyCard {
  return {
    date: workspace.date,
    ref: { path: workspace.artifactPath, kind: "daily_card" },
    priorities: workspace.schedules
      .filter(({ isFocus }) => isFocus)
      .map(({ content }) => content),
    schedules: structuredClone(workspace.schedules),
    quickNotes: workspace.quickNotes.map(
      ({ content, createdAt }) => `${content} (${createdAt})`,
    ),
    review:
      workspace.review.content.trim() === ""
        ? []
        : [workspace.review.content],
  };
}

export function createV011MockPorts(
  definition: MockScenarioDefinition,
  reset: boolean,
  listStructuredRecords: () => DailyWorkspace[] = () => [],
): V011Ports {
  const repository = new V011Repository(definition, reset);
  return {
    knowledge: new MockKnowledgePort(repository),
    documents: new MockMarkdownDocumentPort(repository),
    calendarReview: new MockCalendarReviewPort(
      repository,
      listStructuredRecords,
    ),
  };
}
