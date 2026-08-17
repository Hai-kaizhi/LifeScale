import { err, ok, type CapabilityErrorCode, type Result } from "../domain/errors";
import type {
  AppServices,
  BootstrapPort,
  ClockPort,
  DailyCardPort,
  DailyRecordPort,
  DirectoryPurpose,
  FileWatchPort,
  FolderSelection,
  SearchPort,
  StartupDestination,
  VaultPort,
} from "../domain/ports";
import {
  normalizeDailyWorkspace,
  normalizeDailyRecord,
  SEARCH_CONTENT_TYPE_LABELS,
  type DailyRecord,
  type DailyRecordOperation,
  type DailyWorkspace,
  type FileChange,
  type OpenOriginalOutcome,
  type PendingItem,
  type ScheduleTime,
  type SearchContentType,
  type SearchHit,
  type SearchIndexPhase,
  type SearchIndexStatus,
  type SearchSnippetFragment,
  type SearchStatusEvent,
  type Vault,
  type VaultAvailability,
  type VaultHistoryItem,
  type WatchStatus,
} from "../domain/model";
import { mockError } from "./errors";
import { MockAccountPort } from "./mockAccountPort";
import { MockPlanPort } from "./MockPlanPort";
import {
  createWorkspace,
  defaultVault,
  isMockScenarioId,
  MOCK_SCENARIOS,
  previousDate,
  type MockScenarioDefinition,
  type MockScenarioId,
} from "./scenarios";
import { createV011MockPorts } from "./v011Services";

const SCHEMA_VERSION = 7;
const STORAGE_PREFIX = "lifescale.mock.v7";
const LEGACY_STORAGE_PREFIX = "lifescale.mock.v6";
const OLDEST_STORAGE_PREFIX = "lifescale.mock.v5";
const MOCK_LATENCY_MS = 180;

interface MockRecordChange {
  id: string;
  vaultId: string;
  date: string;
  baseRevision: number;
  resultingRevision: number;
  operation: "apply" | "apply_batch" | "formalize" | "import_markdown";
  createdAt: string;
}

interface MockState {
  schemaVersion: 7;
  scenarioId: MockScenarioId;
  currentVaultId: string | null;
  vaults: Record<string, Vault>;
  recentOpenedAt: Record<string, number>;
  availabilityByVaultId: Record<string, VaultAvailability>;
  workspaces: Record<string, DailyWorkspace>;
  recordChanges: MockRecordChange[];
  faults: CapabilityErrorCode[];
}

interface StoredMockState extends Omit<MockState, "schemaVersion"> {
  schemaVersion: number;
}

function delay(): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, MOCK_LATENCY_MS);
  });
}

function workspaceKey(vaultId: string, date: string): string {
  return `${vaultId}::${date}`;
}

function clone<T>(value: T): T {
  return structuredClone(value);
}

function normalizeStoredScheduleTime(value: unknown): ScheduleTime {
  if (
    typeof value === "object" &&
    value !== null &&
    "mode" in value &&
    value.mode === "unscheduled"
  ) {
    return { mode: "unscheduled" };
  }
  if (
    typeof value === "object" &&
    value !== null &&
    "mode" in value &&
    value.mode === "point" &&
    "at" in value &&
    typeof value.at === "string"
  ) {
    return { mode: "point", at: value.at };
  }
  if (
    typeof value === "object" &&
    value !== null &&
    "start" in value &&
    typeof value.start === "string" &&
    "end" in value &&
    typeof value.end === "string"
  ) {
    return {
      mode: "range",
      start: value.start,
      end: value.end,
      endsAtDayBoundary:
        "endsAtDayBoundary" in value && value.endsAtDayBoundary === true,
    };
  }
  return { mode: "unscheduled" };
}

function normalizeStoredState(state: StoredMockState): MockState {
  return {
    ...state,
    schemaVersion: SCHEMA_VERSION,
    recordChanges: Array.isArray(state.recordChanges)
      ? state.recordChanges
      : [],
    faults: state.faults.filter(
      (fault) => !fault.startsWith("insight_"),
    ),
    workspaces: Object.fromEntries(
      Object.entries(state.workspaces).map(([key, workspace]) => [
        key,
        normalizeDailyWorkspace({
          ...workspace,
          schedules: workspace.schedules.map((schedule) => ({
            ...schedule,
            time: normalizeStoredScheduleTime(schedule.time),
          })),
        }),
      ]),
    ),
  };
}

function seedState(definition: MockScenarioDefinition): MockState {
  const vault = defaultVault();
  const vaults: Record<string, Vault> = { [vault.id]: vault };
  const workspaces: Record<string, DailyWorkspace> = {};
  if (definition.currentVault) {
    workspaces[workspaceKey(vault.id, definition.today)] = createWorkspace(
      definition.today,
      definition.workspaceStatus,
      definition.populated,
    );
  }
  if (definition.currentVault && definition.populated) {
    for (const daysAgo of [1, 2, 4, 5, 7, 9, 12, 16, 20]) {
      const historyDate = previousDate(definition.today, daysAgo);
      const historical = createWorkspace(historyDate, "generated", true);
      historical.review.completed = daysAgo % 4 !== 0;
      historical.review.content = historical.review.completed
        ? `完成 ${historyDate} 的核心工作并整理了关键进展。`
        : "";
      workspaces[workspaceKey(vault.id, historyDate)] = historical;
    }
  }
  if (definition.includePendingDays) {
    const draftDate = previousDate(definition.today, 1);
    const pendingDate = previousDate(definition.today, 2);
    workspaces[workspaceKey(vault.id, draftDate)] = createWorkspace(
      draftDate,
      "draft",
      true,
    );
    workspaces[workspaceKey(vault.id, pendingDate)] = createWorkspace(
      pendingDate,
      "pending_update",
      true,
    );
  }
  const hasHistory =
    definition.currentVault || definition.id === "invalid-vault";
  const recentOpenedAt: Record<string, number> = hasHistory
    ? { [vault.id]: Date.parse(`${definition.today}T08:00:00+08:00`) }
    : {};
  if (definition.id === "history-many") {
    for (let index = 1; index <= 6; index += 1) {
      const id = `vault-history-${index}`;
      vaults[id] = {
        id,
        name: `历史仓库 ${index}`,
        path: `D:\\LifeScale\\History-${index}`,
      };
      recentOpenedAt[id] =
        Date.parse(`${definition.today}T08:00:00+08:00`) + index * 60_000;
    }
  }
  return {
    schemaVersion: SCHEMA_VERSION,
    scenarioId: definition.id,
    currentVaultId: definition.currentVault ? vault.id : null,
    vaults,
    recentOpenedAt,
    availabilityByVaultId:
      definition.id === "invalid-vault"
        ? { [vault.id]: "missing" }
        : { [vault.id]: "available" },
    workspaces,
    recordChanges: [],
    faults: [...definition.faults],
  };
}

class MockRepository {
  readonly definition: MockScenarioDefinition;
  private state: MockState;
  private readonly storageKey: string;
  private readonly legacyStorageKey: string;
  private readonly oldestStorageKey: string;

  constructor(scenarioId: MockScenarioId, reset: boolean) {
    this.definition = MOCK_SCENARIOS[scenarioId];
    this.storageKey = `${STORAGE_PREFIX}.${scenarioId}`;
    this.legacyStorageKey = `${LEGACY_STORAGE_PREFIX}.${scenarioId}`;
    this.oldestStorageKey = `${OLDEST_STORAGE_PREFIX}.${scenarioId}`;
    if (reset) {
      localStorage.removeItem(this.storageKey);
      localStorage.removeItem(this.legacyStorageKey);
      localStorage.removeItem(this.oldestStorageKey);
    }
    this.state = this.load() ?? seedState(this.definition);
    this.persist();
    localStorage.removeItem(this.legacyStorageKey);
    localStorage.removeItem(this.oldestStorageKey);
  }

  snapshot(): MockState {
    return clone(this.state);
  }

  currentVault(): Vault | null {
    const id = this.state.currentVaultId;
    return id === null ? null : clone(this.state.vaults[id] ?? null);
  }

  setCurrentVault(vault: Vault): void {
    this.state.vaults[vault.id] = clone(vault);
    this.state.currentVaultId = vault.id;
    this.state.availabilityByVaultId[vault.id] = "available";
    const timestamps = Object.values(this.state.recentOpenedAt);
    this.state.recentOpenedAt[vault.id] =
      (timestamps.length === 0 ? 0 : Math.max(...timestamps)) + 1;
    this.persist();
  }

  getVault(id: string): Vault | null {
    return clone(this.state.vaults[id] ?? null);
  }

  listHistory(): VaultHistoryItem[] {
    return Object.entries(this.state.recentOpenedAt)
      .flatMap(([id, lastOpenedAt]) => {
        const vault = this.state.vaults[id];
        return vault === undefined
          ? []
          : [
              {
                ...clone(vault),
                lastOpenedAt,
                availability:
                  this.state.availabilityByVaultId[id] ?? "available",
              },
            ];
      })
      .sort((left, right) => right.lastOpenedAt - left.lastOpenedAt);
  }

  removeHistory(id: string): void {
    this.state.recentOpenedAt = Object.fromEntries(
      Object.entries(this.state.recentOpenedAt).filter(
        ([vaultId]) => vaultId !== id,
      ),
    );
    if (this.state.currentVaultId === id) {
      this.state.currentVaultId = null;
    }
    this.state.availabilityByVaultId = Object.fromEntries(
      Object.entries(this.state.availabilityByVaultId).filter(
        ([vaultId]) => vaultId !== id,
      ),
    );
    this.persist();
  }

  getWorkspace(vaultId: string, date: string): DailyWorkspace | null {
    return clone(this.state.workspaces[workspaceKey(vaultId, date)] ?? null);
  }

  setWorkspace(workspace: DailyWorkspace): void {
    this.state.workspaces[workspaceKey(workspace.vaultId, workspace.date)] =
      clone(workspace);
    this.persist();
  }

  setWorkspaces(workspaces: readonly DailyWorkspace[]): void {
    for (const workspace of workspaces) {
      this.state.workspaces[workspaceKey(workspace.vaultId, workspace.date)] =
        clone(workspace);
    }
    this.persist();
  }

  appendRecordChange(change: Omit<MockRecordChange, "id">): void {
    this.state.recordChanges.push({
      ...change,
      id: crypto.randomUUID(),
    });
    this.persist();
  }

  listWorkspaces(): DailyWorkspace[] {
    return Object.values(this.state.workspaces).map(clone);
  }

  consumeFault(...codes: CapabilityErrorCode[]): CapabilityErrorCode | null {
    const index = this.state.faults.findIndex((fault) => codes.includes(fault));
    if (index < 0) {
      return null;
    }
    const [fault] = this.state.faults.splice(index, 1);
    this.persist();
    return fault ?? null;
  }

  private load(): MockState | null {
    const serialized =
      localStorage.getItem(this.storageKey) ??
      localStorage.getItem(this.legacyStorageKey) ??
      localStorage.getItem(this.oldestStorageKey);
    if (serialized === null) {
      return null;
    }
    try {
      const parsed: unknown = JSON.parse(serialized);
      if (
        typeof parsed === "object" &&
        parsed !== null &&
        "schemaVersion" in parsed &&
        (parsed.schemaVersion === SCHEMA_VERSION ||
          parsed.schemaVersion === 6 ||
          parsed.schemaVersion === 5)
      ) {
        return normalizeStoredState(parsed as StoredMockState);
      }
      return null;
    } catch {
      return null;
    }
  }

  private persist(): void {
    localStorage.setItem(this.storageKey, JSON.stringify(this.state));
  }
}

class MockClock implements ClockPort {
  constructor(private readonly definition: MockScenarioDefinition) {}

  today(): string {
    return this.definition.today;
  }

  now(): string {
    return `${this.definition.today}T16:08:00+08:00`;
  }
}

class MockBootstrapPort implements BootstrapPort {
  constructor(private readonly repository: MockRepository) {}

  async inspect(): Promise<Result<StartupDestination>> {
    await delay();
    const definition = this.repository.definition;
    if (definition.startupError !== null) {
      const error = mockError(definition.startupError);
      if (
        definition.startupError === "vault_missing" ||
        definition.startupError === "corrupt_config" ||
        definition.startupError === "vault_unreadable"
      ) {
        return ok({ kind: "setup", notice: error });
      }
      return ok({ kind: "blocked", error });
    }
    const vault = this.repository.currentVault();
    if (vault === null) {
      return ok({ kind: "setup", notice: null });
    }
    return ok({
      kind: "workspace",
      vault,
      recoveryNotice: definition.recoveryNotice,
    });
  }
}

class MockVaultPort implements VaultPort {
  private readonly selections = new Map<string, FolderSelection>();

  constructor(private readonly repository: MockRepository) {}

  async selectDirectory(
    purpose: DirectoryPurpose,
  ): Promise<Result<FolderSelection | null>> {
    await delay();
    const token = `mock-selection-${purpose}`;
    const selection = {
      token,
      path:
        purpose === "create-parent"
          ? "C:\\Users\\Demo\\Documents"
          : "C:\\Users\\Demo\\Documents\\ExistingLifeScale",
    };
    this.selections.set(token, selection);
    return ok(selection);
  }

  async create(input: {
    name: string;
    selectionToken: string;
  }): Promise<Result<Vault>> {
    await delay();
    const selection = this.selections.get(input.selectionToken);
    if (selection === undefined) {
      return err(mockError("vault_selection_expired"));
    }
    const code = this.repository.consumeFault(
      "vault_not_writable",
      "vault_init_failed",
      "vault_target_exists",
    );
    if (code !== null) {
      return err(mockError(code));
    }
    const vault: Vault = {
      id: `vault-${input.name.toLowerCase().replaceAll(" ", "-")}`,
      name: input.name.trim(),
      path: `${selection.path}\\${input.name.trim()}`,
    };
    this.repository.setCurrentVault(vault);
    this.selections.delete(input.selectionToken);
    return ok(vault);
  }

  async open(selectionToken: string): Promise<Result<Vault>> {
    await delay();
    const selection = this.selections.get(selectionToken);
    if (selection === undefined) {
      return err(mockError("vault_selection_expired"));
    }
    const code = this.repository.consumeFault(
      "vault_not_writable",
      "vault_unreadable",
    );
    if (code !== null) {
      return err(mockError(code));
    }
    const name = selection.path.split("\\").at(-1) ?? "LifeScale";
    const vault = {
      id: `vault-${name.toLowerCase().replaceAll(" ", "-")}`,
      name,
      path: selection.path,
    };
    this.repository.setCurrentVault(vault);
    this.selections.delete(selectionToken);
    return ok(vault);
  }

  async listHistory(): Promise<Result<VaultHistoryItem[]>> {
    await delay();
    return ok(this.repository.listHistory());
  }

  async activateHistory(id: string): Promise<Result<Vault>> {
    await delay();
    const historyItem = this.repository
      .listHistory()
      .find((item) => item.id === id);
    if (historyItem?.availability === "missing") {
      return err(mockError("vault_missing"));
    }
    if (historyItem?.availability === "unreadable") {
      return err(mockError("vault_unreadable"));
    }
    const vault = this.repository.getVault(id);
    if (vault === null) {
      return err(mockError("vault_missing"));
    }
    this.repository.setCurrentVault(vault);
    return ok(vault);
  }

  async removeHistory(id: string): Promise<Result<void>> {
    await delay();
    this.repository.removeHistory(id);
    return ok(undefined);
  }

  async getCurrent(): Promise<Result<Vault | null>> {
    await delay();
    return ok(this.repository.currentVault());
  }
}

function mockRecord(workspace: DailyWorkspace): DailyRecord {
  const status =
    workspace.artifactStatus === "draft" ? "draft" : "formalized";
  const projectionStatus =
    workspace.artifactStatus === "generated" ? "clean" : "pending";
  return normalizeDailyRecord({
    ...workspace,
    id: `record-${workspace.vaultId}-${workspace.date}`,
    status,
    formalizedAt:
      status === "formalized"
        ? (workspace.lastSavedAt ?? `${workspace.date}T23:59:00+08:00`)
        : null,
    projectionStatus,
    projectedRevision:
      projectionStatus === "clean" ? workspace.revision : null,
    projectionError: null,
    unmanagedMarkdown: "",
  });
}

function applyMockOperations(
  workspace: DailyWorkspace,
  operations: readonly DailyRecordOperation[],
): DailyWorkspace {
  const next = clone(workspace);
  for (const operation of operations) {
    switch (operation.kind) {
      case "upsert_schedule": {
        const index = next.schedules.findIndex(
          ({ id }) => id === operation.schedule.id,
        );
        if (index < 0) {
          next.schedules.push(clone(operation.schedule));
        } else {
          next.schedules[index] = clone(operation.schedule);
        }
        break;
      }
      case "delete_schedule":
        next.schedules = next.schedules.filter(
          ({ id }) => id !== operation.scheduleId,
        );
        break;
      case "upsert_quick_note": {
        const index = next.quickNotes.findIndex(
          ({ id }) => id === operation.note.id,
        );
        if (index < 0) {
          next.quickNotes.push(clone(operation.note));
        } else {
          next.quickNotes[index] = clone(operation.note);
        }
        break;
      }
      case "delete_quick_note":
        next.quickNotes = next.quickNotes.filter(
          ({ id }) => id !== operation.noteId,
        );
        break;
      case "set_review":
        next.review = clone(operation.review);
        break;
    }
  }
  return next;
}

class MockDailyRecordPort implements DailyRecordPort {

  constructor(
    private readonly repository: MockRepository,
    private readonly clock: ClockPort,
  ) {}

  async load(vaultId: string, date: string): Promise<Result<DailyRecord>> {
    await delay();
    const existing = this.repository.getWorkspace(vaultId, date);
    const workspace = existing ?? {
      ...createWorkspace(date, "draft", false),
      vaultId,
    };
    return ok(mockRecord(workspace));
  }

  async listRange(
    vaultId: string,
    startDate: string,
    endDate: string,
  ): Promise<Result<DailyRecord[]>> {
    await delay();
    const records: DailyRecord[] = [];
    for (
      let cursor = new Date(`${startDate}T12:00:00`);
      cursor <= new Date(`${endDate}T12:00:00`);
      cursor.setDate(cursor.getDate() + 1)
    ) {
      const date = [
        cursor.getFullYear(),
        String(cursor.getMonth() + 1).padStart(2, "0"),
        String(cursor.getDate()).padStart(2, "0"),
      ].join("-");
      const existing = this.repository.getWorkspace(vaultId, date);
      if (existing !== null) {
        records.push(mockRecord(existing));
      }
    }
    return ok(records);
  }

  async apply(
    input: Parameters<DailyRecordPort["apply"]>[0],
  ): Promise<Result<DailyRecord>> {
    await delay();
    const fault = this.repository.consumeFault(
      "save_failed",
      "record_write_failed",
      "stale_entity",
    );
    if (fault !== null) {
      return err(mockError(fault));
    }
    const existing =
      this.repository.getWorkspace(input.vaultId, input.date) ??
      ({
        ...createWorkspace(input.date, "draft", false),
        vaultId: input.vaultId,
      } satisfies DailyWorkspace);
    if (existing.revision !== input.expectedRevision) {
      return err(mockError("stale_entity"));
    }
    const saved = applyMockOperations(existing, input.operations);
    saved.revision += 1;
    saved.lastSavedAt = this.clock.now();
    if (saved.artifactStatus !== "draft") {
      saved.artifactStatus = "generated";
    }
    this.repository.setWorkspace(saved);
    this.repository.appendRecordChange({
      vaultId: input.vaultId,
      date: input.date,
      baseRevision: input.expectedRevision,
      resultingRevision: saved.revision,
      operation: "apply",
      createdAt: this.clock.now(),
    });
    return ok(mockRecord(saved));
  }

  async applyBatch(
    inputs: Parameters<DailyRecordPort["applyBatch"]>[0],
  ): Promise<Result<DailyRecord[]>> {
    await delay();
    const current = inputs.map((input) => ({
      input,
      workspace:
        this.repository.getWorkspace(input.vaultId, input.date) ??
        ({
          ...createWorkspace(input.date, "draft", false),
          vaultId: input.vaultId,
        } satisfies DailyWorkspace),
    }));
    if (
      current.some(
        ({ input, workspace }) => workspace.revision !== input.expectedRevision,
      )
    ) {
      return err(mockError("stale_entity"));
    }
    const saved = current.map(({ input, workspace }) => {
      const next = applyMockOperations(workspace, input.operations);
      next.revision += 1;
      next.lastSavedAt = this.clock.now();
      if (next.artifactStatus !== "draft") {
        next.artifactStatus = "generated";
      }
      return next;
    });
    this.repository.setWorkspaces(saved);
    saved.forEach((workspace, index) => {
      const input = inputs[index];
      if (input === undefined) {
        return;
      }
      this.repository.appendRecordChange({
        vaultId: input.vaultId,
        date: input.date,
        baseRevision: input.expectedRevision,
        resultingRevision: workspace.revision,
        operation: "apply_batch",
        createdAt: this.clock.now(),
      });
    });
    return ok(saved.map(mockRecord));
  }

  async formalize(
    input: Parameters<DailyRecordPort["formalize"]>[0],
  ): Promise<Result<DailyRecord>> {
    await delay();
    const current =
      this.repository.getWorkspace(input.vaultId, input.date) ??
      ({
        ...createWorkspace(input.date, "draft", false),
        vaultId: input.vaultId,
      } satisfies DailyWorkspace);
    if (current.revision !== input.expectedRevision) {
      return err(mockError("stale_entity"));
    }
    const saved = clone(current);
    saved.review.completed = true;
    saved.artifactStatus = "generated";
    saved.revision += 1;
    saved.lastSavedAt = this.clock.now();
    this.repository.setWorkspace(saved);
    this.repository.appendRecordChange({
      vaultId: input.vaultId,
      date: input.date,
      baseRevision: input.expectedRevision,
      resultingRevision: saved.revision,
      operation: "formalize",
      createdAt: this.clock.now(),
    });
    return ok(mockRecord(saved));
  }

  async retryProjection(
    vaultId: string,
    date: string,
  ): Promise<Result<DailyRecord>> {
    await delay();
    const current = this.repository.getWorkspace(vaultId, date);
    if (current === null || current.artifactStatus === "draft") {
      return err(mockError("record_invalid"));
    }
    current.artifactStatus = "generated";
    this.repository.setWorkspace(current);
    return ok(mockRecord(current));
  }

  async listPending(
    vaultId: string,
    beforeDate: string,
  ): Promise<Result<PendingItem[]>> {
    await delay();
    return ok(
      this.repository
        .listWorkspaces()
        .filter(
          (workspace) =>
            workspace.vaultId === vaultId &&
            workspace.date < beforeDate &&
            workspace.artifactStatus !== "generated",
        )
        .map((workspace) => ({
          vaultId,
          date: workspace.date,
          status:
            workspace.artifactStatus === "draft"
              ? ("draft" as const)
              : ("pending_update" as const),
          lastSavedAt: workspace.lastSavedAt,
        })),
    );
  }
}

class MockDailyCardPort implements DailyCardPort {
  async openOriginal(artifactPath: string): Promise<Result<string>> {
    await delay();
    return ok(`原文件位于 ${artifactPath}`);
  }
}

class MockFileWatchPort implements FileWatchPort {
  constructor(private readonly repository: MockRepository) {}

  async getStatus(): Promise<Result<WatchStatus>> {
    await delay();
    const health = this.repository.definition.watchHealth;
    if (health === "healthy") {
      return ok({ health, message: null });
    }
    const error = mockError(
      health === "permission_denied"
        ? "watch_permission_denied"
        : "watch_interrupted",
    );
    return ok({ health, message: `${error.title}，${error.message}` });
  }

  subscribe(listener: (change: FileChange) => void): () => void {
    void listener;
    return () => undefined;
  }
}

/**
 * Mock `SearchPort`. Serves a small fixed corpus so the search palette works
 * in browser dev / `?mockScenario=` demos without touching the disk. Search is
 * a plain substring match (case-insensitive) with hand-built snippets — enough
 * to exercise the UI; the real ngram engine lives in the Rust crate.
 */
class MockSearchPort implements SearchPort {
  private readonly corpus: ReadonlyArray<{
    relativePath: string;
    title: string;
    fileName: string;
    contentType: SearchContentType;
    mtimeMillis: number;
    body: string;
  }>;
  private phase: SearchIndexPhase = "ready";
  private readonly listeners = new Set<
    (event: SearchStatusEvent) => void
  >();

  constructor(today: string) {
    this.corpus = [
      {
        relativePath: `我的记录/每日卡片/2026/07/${today}.md`,
        title: "今日卡片",
        fileName: today,
        contentType: "daily_card",
        mtimeMillis: Date.parse(`${today}T09:30:00+08:00`),
        body: `# 今日卡片\n\n今日重点：完成搜索功能的设计与联调。日程包括撰写 PRD 与编写单元测试。快速记录：参考 Obsidian 命令面板。复盘：交互流畅。`,
      },
      {
        relativePath: "notes/search-design.md",
        title: "搜索功能设计",
        fileName: "search-design",
        contentType: "knowledge_note",
        mtimeMillis: Date.parse(`${today}T14:00:00+08:00`),
        body: `# 搜索功能设计\n\n采用本地全文搜索，关键词匹配跨每日卡片、知识库笔记、周报与月报。分词使用 ngram。`,
      },
      {
        relativePath: `我的记录/周报/周报-W31-2026.md`,
        title: "周报 W31",
        fileName: "周报-W31-2026",
        contentType: "weekly_report",
        mtimeMillis: Date.parse(`${today}T18:00:00+08:00`),
        body: `# 周报\n\n本周重点回顾：搜索功能进入联调。进度稳定。`,
      },
      {
        relativePath: `我的记录/月报/月度回顾-2026-07.md`,
        title: "月度回顾 2026-07",
        fileName: "月度回顾-2026-07",
        contentType: "monthly_report",
        mtimeMillis: Date.parse(`${today}T20:00:00+08:00`),
        body: `# 月度回顾\n\n七月重点：本地优先架构落地，搜索能力补齐。`,
      },
    ];
  }

  async getStatus(): Promise<Result<SearchIndexStatus>> {
    await delay();
    return ok({
      phase: this.phase,
      totalCount: this.corpus.length,
      failedCount: 0,
      message: null,
    });
  }

  async search(input: {
    vaultId: string;
    keyword: string;
    limit?: number;
  }): Promise<Result<SearchHit[]>> {
    await delay();
    void input.vaultId;
    const keyword = input.keyword.trim();
    if (keyword.length === 0) {
      return ok([]);
    }
    if (this.phase === "building" || this.phase === "unavailable") {
      return err(mockError(this.phase === "building" ? "search_index_building" : "search_index_unavailable"));
    }
    const lower = keyword.toLowerCase();
    const limit = input.limit ?? 50;
    const hits: SearchHit[] = [];
    for (const doc of this.corpus) {
      const inTitle = doc.title.toLowerCase().includes(lower);
      const inBody = doc.body.toLowerCase().includes(lower);
      const inName = doc.fileName.toLowerCase().includes(lower);
      if (!inTitle && !inBody && !inName) {
        continue;
      }
      hits.push({
        relativePath: doc.relativePath,
        title: doc.title,
        fileName: doc.fileName,
        contentType: doc.contentType,
        contentTypeLabel: SEARCH_CONTENT_TYPE_LABELS[doc.contentType],
        mtimeMillis: doc.mtimeMillis,
        snippet: mockSnippet(doc.body, keyword),
        sourceLabel:
          doc.contentType === "daily_card"
            ? doc.fileName
            : doc.relativePath,
      });
    }
    hits.sort((a, b) => b.mtimeMillis - a.mtimeMillis);
    return ok(hits.slice(0, limit));
  }

  async rebuildIndex(): Promise<Result<SearchIndexStatus>> {
    await delay();
    this.phase = "rebuilding";
    this.emit();
    await delay();
    this.phase = "ready";
    this.emit();
    return ok({
      phase: this.phase,
      totalCount: this.corpus.length,
      failedCount: 0,
      message: null,
    });
  }

  async openOriginal(input: {
    vaultId: string;
    relativePath: string;
    matchSnippet?: string;
  }): Promise<Result<OpenOriginalOutcome>> {
    await delay();
    const doc = this.corpus.find(
      (entry) => entry.relativePath === input.relativePath,
    );
    if (doc === undefined) {
      return ok({ kind: "missing" });
    }
    const match = input.matchSnippet ?? "";
    if (match.length > 0 && doc.body.includes(match)) {
      return ok({
        kind: "opened",
        relativePath: doc.relativePath,
        contentType: doc.contentType,
        matchText: match,
      });
    }
    return ok({
      kind: "updated",
      relativePath: doc.relativePath,
      contentType: doc.contentType,
    });
  }

  subscribe(listener: (event: SearchStatusEvent) => void): () => void {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  }

  private emit(): void {
    const status: SearchIndexStatus = {
      phase: this.phase,
      totalCount: this.corpus.length,
      failedCount: 0,
      message: null,
    };
    for (const listener of this.listeners) {
      listener(status);
    }
  }
}

/** Build a simple highlighted snippet around the first match of `keyword`. */
function mockSnippet(body: string, keyword: string): SearchSnippetFragment[] {
  const lower = body.toLowerCase();
  const index = lower.indexOf(keyword.toLowerCase());
  if (index < 0) {
    return [{ text: body.slice(0, 60), highlighted: false }];
  }
  const start = Math.max(0, index - 20);
  const end = Math.min(body.length, index + keyword.length + 40);
  const fragments: SearchSnippetFragment[] = [];
  if (start > 0) {
    fragments.push({ text: body.slice(start, index), highlighted: false });
  } else if (index > 0) {
    fragments.push({ text: body.slice(0, index), highlighted: false });
  }
  fragments.push({
    text: body.slice(index, index + keyword.length),
    highlighted: true,
  });
  if (end > index + keyword.length) {
    fragments.push({
      text: body.slice(index + keyword.length, end),
      highlighted: false,
    });
  }
  return fragments;
}

function readScenarioFromUrl(): { id: MockScenarioId; reset: boolean } {
  const parameters = new URLSearchParams(window.location.search);
  const requested = parameters.get("mockScenario") ?? "";
  const id = isMockScenarioId(requested) ? requested : "first-run";
  const reset = parameters.get("mockReset") === "1";
  if (reset) {
    parameters.delete("mockReset");
    const query = parameters.size > 0 ? `?${parameters.toString()}` : "";
    window.history.replaceState(
      null,
      "",
      `${window.location.pathname}${query}${window.location.hash}`,
    );
  }
  return { id, reset };
}

export function createMockServices(
  scenarioOverride?: MockScenarioId,
  resetOverride = false,
): AppServices {
  const selection =
    scenarioOverride === undefined
      ? readScenarioFromUrl()
      : { id: scenarioOverride, reset: resetOverride };
  const repository = new MockRepository(selection.id, selection.reset);
  const clock = new MockClock(repository.definition);
  const dailyRecords = new MockDailyRecordPort(repository, clock);
  const v011Ports = createV011MockPorts(
    repository.definition,
    selection.reset,
    () => repository.listWorkspaces(),
  );
  return {
    bootstrap: new MockBootstrapPort(repository),
    vault: new MockVaultPort(repository),
    card: new MockDailyCardPort(),
    dailyRecords,
    watch: new MockFileWatchPort(repository),
    clock,
    search: new MockSearchPort(repository.definition.today),
    plan: new MockPlanPort(selection.reset),
    account: new MockAccountPort(),
    ...v011Ports,
  };
}

export function getActiveMockScenario(): MockScenarioId {
  const requested = new URLSearchParams(window.location.search).get(
    "mockScenario",
  );
  return requested !== null && isMockScenarioId(requested)
    ? requested
    : "first-run";
}
