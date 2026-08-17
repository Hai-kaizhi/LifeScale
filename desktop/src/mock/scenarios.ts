import type { CapabilityErrorCode } from "../domain/errors";
import type {
  ArtifactStatus,
  DailyWorkspace,
  ReviewProgress,
  Vault,
  WatchHealth,
} from "../domain/model";

export type MockScenarioId =
  | "first-run"
  | "ready-empty"
  | "draft-populated"
  | "generated"
  | "pending-update"
  | "cross-day"
  | "startup-recovered"
  | "startup-unrecoverable"
  | "invalid-vault"
  | "history-many"
  | "watch-degraded"
  | "malformed-card"
  | "save-failure"
  | "generate-failure"
  | "missing-card"
  | "update-failure"
  | "verify-failure"
  | "managed-conflict"
  | "v011-complete"
  | "v011-empty"
  | "v011-failure"
  | "v011-conflict"
  | "v011-markdown-guard";

export interface MockScenarioDefinition {
  id: MockScenarioId;
  label: string;
  today: string;
  currentVault: boolean;
  startupError: CapabilityErrorCode | null;
  recoveryNotice: string | null;
  workspaceStatus: ArtifactStatus;
  populated: boolean;
  includePendingDays: boolean;
  watchHealth: WatchHealth;
  faults: CapabilityErrorCode[];
}

const BASE_DATE = "2026-07-25";

export const MOCK_SCENARIOS: Record<
  MockScenarioId,
  MockScenarioDefinition
> = {
  "first-run": {
    id: "first-run",
    label: "首次启动",
    today: BASE_DATE,
    currentVault: false,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: false,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "ready-empty": {
    id: "ready-empty",
    label: "已有库·空工作台",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: false,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "draft-populated": {
    id: "draft-populated",
    label: "已有草稿",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  generated: {
    id: "generated",
    label: "每日卡片已生成",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "generated",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "pending-update": {
    id: "pending-update",
    label: "有新修改待更新",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "cross-day": {
    id: "cross-day",
    label: "跨日待处理",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: false,
    includePendingDays: true,
    watchHealth: "healthy",
    faults: [],
  },
  "startup-recovered": {
    id: "startup-recovered",
    label: "备份恢复成功",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: "已从最近备份恢复本地草稿，请检查最近内容",
    workspaceStatus: "draft",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "startup-unrecoverable": {
    id: "startup-unrecoverable",
    label: "草稿无法恢复",
    today: BASE_DATE,
    currentVault: true,
    startupError: "storage_unrecoverable",
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "invalid-vault": {
    id: "invalid-vault",
    label: "文档库失效",
    today: BASE_DATE,
    currentVault: false,
    startupError: "vault_missing",
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: false,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "history-many": {
    id: "history-many",
    label: "完整仓库历史",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: false,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: [],
  },
  "watch-degraded": {
    id: "watch-degraded",
    label: "监听降级",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: true,
    includePendingDays: false,
    watchHealth: "interrupted",
    faults: [],
  },
  "malformed-card": {
    id: "malformed-card",
    label: "每日卡片结构异常",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["card_structure_missing"],
  },
  "save-failure": {
    id: "save-failure",
    label: "下次草稿保存失败",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["save_failed"],
  },
  "generate-failure": {
    id: "generate-failure",
    label: "下次生成失败",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["card_generate_failed"],
  },
  "missing-card": {
    id: "missing-card",
    label: "每日卡片被移动或删除",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["card_missing"],
  },
  "update-failure": {
    id: "update-failure",
    label: "下次更新写入失败",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["card_write_denied"],
  },
  "verify-failure": {
    id: "verify-failure",
    label: "下次更新验证失败",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["card_verify_failed"],
  },
  "managed-conflict": {
    id: "managed-conflict",
    label: "管理段外部冲突",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["card_conflict"],
  },
  "v011-complete": {
    id: "v011-complete",
    label: "v0.1.1 完整业务闭环",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "generated",
    populated: true,
    includePendingDays: true,
    watchHealth: "healthy",
    faults: [],
  },
  "v011-empty": {
    id: "v011-empty",
    label: "v0.1.1 空知识库与空回看",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "draft",
    populated: false,
    includePendingDays: true,
    watchHealth: "healthy",
    faults: [],
  },
  "v011-failure": {
    id: "v011-failure",
    label: "v0.1.1 一次性失败与恢复",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "generated",
    populated: true,
    includePendingDays: true,
    watchHealth: "healthy",
    faults: [
      "knowledge_write_failed",
      "document_write_failed",
      "report_write_failed",
    ],
  },
  "v011-conflict": {
    id: "v011-conflict",
    label: "v0.1.1 文件与报告冲突",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "pending_update",
    populated: true,
    includePendingDays: true,
    watchHealth: "healthy",
    faults: ["document_external_conflict"],
  },
  "v011-markdown-guard": {
    id: "v011-markdown-guard",
    label: "v0.1.1 Markdown 源码保护",
    today: BASE_DATE,
    currentVault: true,
    startupError: null,
    recoveryNotice: null,
    workspaceStatus: "generated",
    populated: true,
    includePendingDays: false,
    watchHealth: "healthy",
    faults: ["document_roundtrip_unsafe"],
  },
};

const DEFAULT_VAULT: Vault = {
  id: "vault-lifescale",
  name: "我的 LifeScale",
  path: "C:\\Users\\Demo\\Documents\\LifeScale",
};

function emptyReview(): ReviewProgress {
  return {
    content: "",
    completed: false,
  };
}

export function createWorkspace(
  date: string,
  status: ArtifactStatus,
  populated: boolean,
): DailyWorkspace {
  return {
    vaultId: DEFAULT_VAULT.id,
    date,
    schedules: populated
      ? [
          {
            id: "schedule-1",
            content: "检查每日工作台交互",
            time: {
              mode: "range",
              start: "09:30",
              end: "11:00",
              endsAtDayBoundary: false,
            },
            category: "work",
            kind: "task",
            completed: true,
            isFocus: true,
          },
          {
            id: "schedule-2",
            content: "阅读 30 分钟",
            time: {
              mode: "range",
              start: "19:00",
              end: "19:30",
              endsAtDayBoundary: false,
            },
            category: "study",
            kind: "task",
            completed: false,
            isFocus: false,
          },
        ]
      : [],
    quickNotes: populated
      ? [
          {
            id: "note-2",
            content: "保存、生成和更新需要显示为不同状态。",
            createdAt: `${date}T15:42:00+08:00`,
          },
          {
            id: "note-1",
            content: "快速记录应当在列表最前显示。",
            createdAt: `${date}T13:16:00+08:00`,
          },
        ]
      : [],
    review: emptyReview(),
    artifactStatus: status,
    lastSavedAt: populated ? `${date}T15:42:00+08:00` : null,
    revision: populated ? 1 : 0,
    artifactPath: `我的记录/每日卡片/${date.slice(0, 4)}/${date.slice(5, 7)}/${date}.md`,
  };
}

export function defaultVault(): Vault {
  return { ...DEFAULT_VAULT };
}

export function previousDate(date: string, days: number): string {
  const value = new Date(`${date}T12:00:00+08:00`);
  value.setDate(value.getDate() - days);
  return value.toISOString().slice(0, 10);
}

export function isMockScenarioId(value: string): value is MockScenarioId {
  return Object.hasOwn(MOCK_SCENARIOS, value);
}
