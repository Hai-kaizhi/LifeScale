export type EntityId = string;

export type ArtifactStatus = "draft" | "generated" | "pending_update";

export type ScheduleCategory = "work" | "study" | "life";

export type ScheduleKind = "task" | "record";

export type ManagedSection =
  | "priorities"
  | "schedules"
  | "quickNotes"
  | "review";

export interface UnscheduledScheduleTime {
  mode: "unscheduled";
}

export interface PointScheduleTime {
  mode: "point";
  at: string;
}

export interface RangeScheduleTime {
  mode: "range";
  start: string;
  end: string;
  endsAtDayBoundary: boolean;
}

export type ScheduleTime =
  | UnscheduledScheduleTime
  | PointScheduleTime
  | RangeScheduleTime;

export interface ScheduleItem {
  id: EntityId;
  content: string;
  time: ScheduleTime;
  category: ScheduleCategory;
  kind: ScheduleKind;
  completed: boolean;
  isFocus: boolean;
}

export interface QuickNote {
  id: EntityId;
  content: string;
  createdAt: string;
}

export interface ReviewProgress {
  content: string;
  completed: boolean;
}

const LEGACY_REVIEW_TITLES: Readonly<Record<string, string>> = {
  value: "今天最有价值的事",
  blocker: "卡点",
  learning: "收获",
  tomorrow: "明天第一件事",
};

export function normalizeReviewProgress(value: unknown): ReviewProgress {
  if (typeof value !== "object" || value === null) {
    return { content: "", completed: false };
  }
  const candidate = value as {
    content?: unknown;
    completed?: unknown;
    answers?: unknown;
  };
  if (typeof candidate.content === "string") {
    return {
      content: candidate.content,
      completed: candidate.completed === true,
    };
  }
  const answers = Array.isArray(candidate.answers) ? candidate.answers : [];
  const content = answers.flatMap((answer) => {
    if (typeof answer !== "object" || answer === null) {
      return [];
    }
    const legacy = answer as { questionId?: unknown; answer?: unknown };
    if (
      typeof legacy.answer !== "string" ||
      legacy.answer.trim().length === 0
    ) {
      return [];
    }
    const title =
      typeof legacy.questionId === "string"
        ? (LEGACY_REVIEW_TITLES[legacy.questionId] ?? "复盘记录")
        : "复盘记录";
    return [`**${title}** ${legacy.answer.trim()}`];
  });
  return {
    content: content.join("\n\n"),
    completed: candidate.completed === true,
  };
}

export interface DailyWorkspace {
  vaultId: string;
  date: string;
  schedules: ScheduleItem[];
  quickNotes: QuickNote[];
  review: ReviewProgress;
  artifactStatus: ArtifactStatus;
  lastSavedAt: string | null;
  revision: number;
  artifactPath: string;
}

export type DailyRecordStatus = "draft" | "formalized";
export type ProjectionStatus = "clean" | "pending" | "failed" | "conflict";

/**
 * Canonical structured daily state. `artifactStatus` is retained as a derived
 * compatibility field while the v0.1 workbench finishes migrating; new code
 * must use `status` and `projectionStatus`, which represent independent state
 * machines.
 */
export interface DailyRecord extends DailyWorkspace {
  id: string;
  status: DailyRecordStatus;
  formalizedAt: string | null;
  projectionStatus: ProjectionStatus;
  projectedRevision: number | null;
  projectionError: string | null;
  unmanagedMarkdown: string;
}

export type DailyRecordOperation =
  | { kind: "upsert_schedule"; schedule: ScheduleItem }
  | { kind: "delete_schedule"; scheduleId: string }
  | { kind: "upsert_quick_note"; note: QuickNote }
  | { kind: "delete_quick_note"; noteId: string }
  | { kind: "set_review"; review: ReviewProgress };

export function normalizeDailyRecord(
  record: Omit<DailyRecord, "artifactStatus" | "unmanagedMarkdown"> & {
    artifactStatus?: ArtifactStatus;
    unmanagedMarkdown?: string;
  },
): DailyRecord {
  const artifactStatus: ArtifactStatus =
    record.status === "draft"
      ? "draft"
      : record.projectionStatus === "clean"
        ? "generated"
        : "pending_update";
  return {
    ...record,
    artifactStatus,
    review: normalizeReviewProgress(record.review),
    unmanagedMarkdown: record.unmanagedMarkdown ?? "",
  };
}

export function normalizeDailyWorkspace(
  workspace: DailyWorkspace,
): DailyWorkspace {
  return {
    ...workspace,
    review: normalizeReviewProgress(workspace.review),
  };
}

export interface Vault {
  id: string;
  name: string;
  path: string;
}

export type VaultAvailability = "available" | "missing" | "unreadable";

export interface VaultHistoryItem extends Vault {
  lastOpenedAt: number;
  availability: VaultAvailability;
}

export interface PendingItem {
  vaultId: string;
  date: string;
  status: Extract<ArtifactStatus, "draft" | "pending_update">;
  lastSavedAt: string | null;
}

export type WatchHealth = "healthy" | "permission_denied" | "interrupted";

export interface WatchStatus {
  health: WatchHealth;
  message: string | null;
}

export type FileChangeKind = "created" | "modified" | "deleted" | "moved";

export interface FileFingerprint {
  mtimeMillis: number;
  contentHash: string;
}

export type FileChangeOrigin = "lifescale" | "external" | "unknown";

export interface FileChange {
  path: string;
  kind: FileChangeKind;
  occurredAt: string;
  fingerprint?: FileFingerprint | null;
  origin?: FileChangeOrigin;
  mutationId?: string | null;
}

export const SCHEDULE_CATEGORY_LABELS: Record<ScheduleCategory, string> = {
  work: "工作",
  study: "学习",
  life: "生活",
};

export const SCHEDULE_KIND_LABELS: Record<ScheduleKind, string> = {
  task: "任务",
  record: "记录",
};

export const MANAGED_SECTION_LABELS: Record<ManagedSection, string> = {
  priorities: "今日重点",
  schedules: "今日日程",
  quickNotes: "快速记录",
  review: "今日复盘",
};

export type KnowledgeNodeKind = "folder" | "note" | "file";

export interface KnowledgeNode {
  id: string;
  kind: KnowledgeNodeKind;
  name: string;
  path: string;
  children: KnowledgeNode[];
}

export interface KnowledgeTreeSnapshot {
  revision: number;
  layoutRevision: number;
  nodes: KnowledgeNode[];
  trashCount: number;
  warnings: string[];
}

export interface TrashedKnowledgeItem {
  id: string;
  kind: KnowledgeNodeKind;
  name: string;
  originalPath: string;
  trashedAt: string;
}

export type MarkdownDocumentKind =
  | "knowledge_note"
  | "daily_card"
  | "weekly_report"
  | "monthly_report"
  | "plan";

export type PlanKind = "day" | "week" | "month" | "year";

export interface PlanPeriod {
  kind: PlanKind;
  key: string;
}

export interface PlanHeading {
  level: 2 | 3;
  text: string;
  lineNumber: number;
}

export interface PlanCheckbox {
  checked: boolean;
  text: string;
  lineNumber: number;
  heading: string | null;
}

export interface PlanLink {
  label: string;
  href: string;
  lineNumber: number;
}

export interface PlanDocument {
  path: string;
  period: PlanPeriod;
  source: string;
  headings: PlanHeading[];
  checkboxes: PlanCheckbox[];
  links: PlanLink[];
}

export interface PlanFile {
  document: PlanDocument;
  fingerprint: FileFingerprint;
  revision: number;
}

export type PlanSaveOutcome =
  | { kind: "saved"; plan: PlanFile; mutationId?: string | null }
  | { kind: "external_conflict"; diskPlan: PlanFile; attemptedSource: string };

export interface ExecutionDay {
  date: string;
  completed: number;
  total: number;
  skipped: boolean;
}

export interface WeekExecution {
  completed: number;
  total: number;
  ratio: number | null;
  days: ExecutionDay[];
  warningDates: string[];
}

export interface YearMonthSummary {
  month: number;
  recordedDays: number;
  completed: number;
  total: number;
  reportExists: boolean;
}

export interface YearOverview {
  year: number;
  months: YearMonthSummary[];
  completed: number;
  total: number;
}

export interface PlanPeriodSummary {
  period: PlanPeriod;
  path: string;
  exists: boolean;
  reviewed: boolean;
}

export interface RolloverPreview {
  targetPeriod: PlanPeriod;
  targetPath: string;
  appended: string[];
  duplicates: string[];
  sourceFingerprint: FileFingerprint;
  targetFingerprint: FileFingerprint | null;
}

export type RolloverOutcome =
  | { kind: "saved"; target: PlanFile; appendedCount: number; duplicateCount: number }
  | { kind: "conflict"; message: string };

export interface DocumentRef {
  path: string;
  kind: MarkdownDocumentKind;
}

export type MarkdownModePolicy = "wysiwyg_allowed" | "source_required";

export interface MarkdownDocument {
  ref: DocumentRef;
  title: string;
  source: string;
  revision: number;
  fingerprint?: FileFingerprint;
  modePolicy: MarkdownModePolicy;
  protectedSourceCount: number;
  writable: boolean;
}

export type SaveDocumentOutcome =
  | { kind: "saved"; document: MarkdownDocument; mutationId?: string | null }
  | {
      kind: "external_conflict";
      diskDocument: MarkdownDocument;
      attemptedSource: string;
    }
  | { kind: "unsafe_roundtrip"; attemptedSource: string };

export type ReviewCategory =
  | "important"
  | "work"
  | "study"
  | "life"
  | "inspiration";

export interface CategoryStat {
  category: ReviewCategory;
  count: number;
  percentage: number | null;
}

export interface FormalDailyCard {
  date: string;
  ref: DocumentRef;
  priorities: string[];
  schedules: ScheduleItem[];
  quickNotes: string[];
  review: string[];
}

export type ReviewDayState =
  | {
      kind: "record";
      date: string;
      card: FormalDailyCard;
      pendingStatus: Extract<ArtifactStatus, "pending_update"> | null;
    }
  | {
      kind: "empty";
      date: string;
      pendingStatus: Extract<ArtifactStatus, "draft" | "pending_update"> | null;
    }
  | {
      kind: "unreadable";
      date: string;
      path: string;
      message: string;
    }
  | {
      kind: "malformed";
      date: string;
      ref: DocumentRef;
      message: string;
    };

export interface ReviewConflict {
  id: string;
  date: string;
  time: string;
  schedules: Array<{ id: string; content: string }>;
}

export interface OccupancyPattern {
  id: string;
  time: string;
  category: ReviewCategory;
  startDate: string;
  endDate: string;
  dates: string[];
  schedules: Array<{ date: string; content: string }>;
}

export interface ReviewRange {
  startDate: string;
  endDate: string;
  days: ReviewDayState[];
  stats: CategoryStat[];
  conflicts: ReviewConflict[];
  patterns: OccupancyPattern[];
  pendingCount: number;
  complete: boolean;
  weeklyReport: DocumentRef | null;
  monthlyReport: DocumentRef | null;
}

export type ReportKind = "week" | "month";

export type GenerateReportOutcome =
  | { kind: "created"; report: DocumentRef; message: string }
  | { kind: "opened_existing"; report: DocumentRef; message: string };

export const REVIEW_CATEGORY_LABELS: Record<ReviewCategory, string> = {
  important: "重要",
  work: "工作",
  study: "学习",
  life: "生活",
  inspiration: "灵感/待办",
};

// -- v0.1.2 local full-text search (R-023 / R-024) -------------------------

/** The four indexed content types (R-024-7). Never exposes internal module names. */
export type SearchContentType =
  | "daily_card"
  | "knowledge_note"
  | "weekly_report"
  | "monthly_report";

/** User-facing label for each content type (R-024-7). */
export const SEARCH_CONTENT_TYPE_LABELS: Record<SearchContentType, string> = {
  daily_card: "每日卡片",
  knowledge_note: "知识库笔记",
  weekly_report: "周报",
  monthly_report: "月报",
};

/** One fragment of a result snippet; `highlighted` spans render as `<mark>`. */
export interface SearchSnippetFragment {
  text: string;
  highlighted: boolean;
}

/** Index lifecycle phase (R-023-12). Drives query gating (R-024-13/14/15). */
export type SearchIndexPhase =
  | "building"
  | "ready"
  | "partial"
  | "rebuilding"
  | "unavailable";

/** Snapshot of index health surfaced to the UI (R-023-12). */
export interface SearchIndexStatus {
  phase: SearchIndexPhase;
  totalCount: number;
  failedCount: number;
  message: string | null;
}

/** A single search hit (R-024-6). */
export interface SearchHit {
  relativePath: string;
  title: string;
  fileName: string;
  contentType: SearchContentType;
  contentTypeLabel: string;
  mtimeMillis: number;
  snippet: SearchSnippetFragment[];
  sourceLabel: string;
}

/** Outcome of opening a result's original file (R-024-10/11/12). */
export type OpenOriginalOutcome =
  | { kind: "opened"; relativePath: string; contentType: SearchContentType; matchText: string }
  | { kind: "updated"; relativePath: string; contentType: SearchContentType }
  | { kind: "missing" };

/** Live index-status push event payload. */
export type SearchStatusEvent = SearchIndexStatus;

// -- account (R-130 desktop registration) -----------------------------------

/**
 * Numeric error codes the backend returns for the account/auth flow. The UI
 * maps each one to a Chinese, actionable message; values mirror the backend
 * contract (auth register v2 + login/refresh/reset/change v0.3.1).
 */
export type AccountErrorCode =
  | 40002
  | 40101
  | 40102
  | 40103
  | 40901
  | 40902
  | 40903
  | 40904
  | 40905
  | 40908
  | 40909
  | 40910
  | 40911
  | 40912
  | 40920;

/**
 * Account-domain error. Distinct from `CapabilityError` (which describes the
 * local capability layer): this one is a faithful projection of a backend
 * `{code, message}` envelope, so the UI can branch on `code` for precise
 * messaging (e.g. "邮箱已注册" vs "验证码错误").
 */
export interface AccountError {
  code: number;
  message: string;
}

/** Request body for `POST /auth/register/send-code`. */
export interface SendCodeRequest {
  email: string;
  phone: string;
  password: string;
  betaCode: string;
}

/** Request body for `POST /auth/register`. */
export interface RegisterRequest {
  email: string;
  phone: string;
  password: string;
  betaCode: string;
  code: string;
  platform: string;
  deviceId?: string;
}

/** Success payload of `POST /auth/register/send-code`. */
export interface SendCodeResponse {
  expireIn: number;
}

/** Logged-in user profile returned inside `RegisterResponse`. */
export interface UserinfoResponse {
  userCode: string;
  email: string;
  phone: string;
  phoneVerified: boolean;
  nickname: string;
  status: string;
}

/** Success payload of `POST /auth/register`. */
export interface RegisterResponse {
  accessToken: string;
  refreshToken: string;
  refreshTokenTtl: number;
  tokenType: string;
  user: UserinfoResponse;
}

// -- account (v0.3.1 login/refresh/logout/password) -------------------------

/** Request body for `POST /auth/login`. */
export interface LoginRequest {
  identifier: string;
  password: string;
  platform: string;
  deviceId?: string;
}

/** Success payload of `POST /auth/login` (同 RegisterResponse 结构). */
export interface LoginResponse {
  accessToken: string;
  refreshToken: string;
  refreshTokenTtl: number;
  tokenType: string;
  user: UserinfoResponse;
}

/** Request body for `POST /auth/refresh`. */
export interface RefreshRequest {
  refreshToken: string;
  platform?: string;
  deviceId?: string;
}

/** Success payload of `POST /auth/refresh`. */
export interface RefreshResponse {
  accessToken: string;
  refreshToken: string;
  refreshTokenTtl: number;
  tokenType: string;
}

/** Request body for `POST /auth/password/reset/request`. */
export interface PasswordResetRequest {
  email: string;
}

/** Request body for `POST /auth/password/reset` (confirm with token). */
export interface PasswordResetConfirmRequest {
  resetToken: string;
  newPassword: string;
}

/** Request body for `POST /auth/password/change`. */
export interface PasswordChangeRequest {
  oldPassword: string;
  newPassword: string;
}

/** Success payload of `POST /auth/password/reset/request` (防账号枚举统一文案). */
export interface PasswordResetSentResponse {
  expireIn: number;
  message: string;
}

// -- account (v0.3.2 资料/手机号/会话) ---------------------------------------

/** Request body for `POST /users/me/profile` (昵称/头像). */
export interface ProfileUpdateRequest {
  nickname?: string;
  avatarUrl?: string;
}

/** Request body for `POST /users/me/email-change/request`. */
export interface EmailChangeRequest {
  newEmail: string;
}

/** Request body for `POST /users/me/email-change/confirm`. */
export interface EmailChangeConfirmRequest {
  newEmail: string;
  code: string;
}

/** Request body for `POST /users/me/phone`. */
export interface PhoneUpdateRequest {
  phone: string;
}

/** 会话列表项（R-139，不含令牌）. */
export interface SessionItem {
  jti: string;
  deviceId: string | null;
  platform: string | null;
  clientIp: string | null;
  status: string;
  gmtActive: string | null;
  gmtCreate: string | null;
  isCurrent: boolean;
}

// -- sync (v0.4.0 云同步 R-INF-209 / R-144) ---------------------------------

/**
 * 后端业务错误码集合（含 sync 段）。sync 端点复用账号令牌鉴权，
 * 因此与 AccountErrorCode 同构，UI 按数值分支映射中文文案。
 */
export type SyncErrorCode =
  | AccountErrorCode
  | 40921 // VAULT_NOT_READY
  | 40922 // QUOTA_EXCEEDED
  | 40923 // CONTENT_HASH_MISMATCH
  | 50302 // ANALYSIS_FAILED
  | 50303; // STORAGE_UNAVAILABLE

/** 同步域错误（与 AccountError 同构，携带后端业务码）. */
export interface SyncError {
  code: number;
  message: string;
}

/** 本地清单条目（扫描活动仓库产出，跨端 camelCase 契约）. */
export interface LocalManifestEntry {
  path: string;
  contentHash: string;
  size: number;
  mediaType: string;
  deleted: boolean;
}

/** 仓库信息响应（GET /sync/vault）. */
export interface VaultResponse {
  vaultId: string;
  status: "UNINITIALIZED" | "EMPTY" | "SYNCED";
  cursor: string;
  quotaUsed: number;
  quotaLimit: number;
}

/** GET /sync/status：账号云端生命周期与当前设备开关分层返回。 */
export interface SyncCloudStatus {
  accountState: "NEVER_ENABLED" | "CLOUD_READY" | "CLEARED" | "DELETION_PENDING";
  cloudInitialized: boolean;
  currentDeviceEnabled: boolean;
  enabledDeviceCount: number;
  vaultId: string | null;
  vaultStatus: string | null;
  quotaUsed: number;
  quotaLimit: number;
}

/** 首次分析归并统计. */
export interface AnalysisSummary {
  localCount: number;
  remoteCount: number;
  localOnly: number;
  remoteOnly: number;
  same: number;
  conflict: number;
}

/** 首次分析冲突明细条目. */
export interface ConflictItem {
  path: string;
  localHash: string;
  remoteHash: string;
  conflictType: "CONTENT" | "BINARY" | "DELETE_EDIT" | "PATH";
}

/** 首次分析响应（POST /sync/analysis）. */
export interface AnalysisResponse {
  summary: AnalysisSummary;
  conflicts: ConflictItem[];
  suggestedPath: "UPLOAD" | "RESTORE" | "MERGE" | "ALREADY_SYNCED";
  options: {
    upload: boolean;
    restore: boolean;
    merge: boolean;
  };
}

/** 首次分析结果（成功/失败二选一，失败携带 SyncError）. */
export type AnalysisResult =
  | { ok: true; value: AnalysisResponse }
  | { ok: false; error: SyncError };

/** 短时授权 URL 响应. */
export interface PresignedUrlResponse {
  url: string;
  method: "PUT" | "GET";
  objectKey: string;
  expireSeconds: number;
}

/** 提交对象元数据响应. */
export interface CommitObjectResponse {
  objectId: string;
  versionNo: number;
  contentHash: string | null;
  result: "APPLIED" | "DUPLICATED";
}

/** 同步状态（本地：未启用/已启用 + 基线游标）. */
export interface SyncState {
  enabled: boolean;
  vaultId: string;
  cursor: string;
}

/** 同步队列条目（本地持久化）. */
export interface SyncQueueEntry {
  mutationId: string;
  path: string;
  operation: string;
  contentHash: string;
  size: number;
  status: string;
  objectId?: string;
  baseVersion?: number;
  baselineHash?: string;
  retryCount?: number;
  lastError?: string;
  nextRetryAt?: string | null;
}

/** 某一路径的稳定对象身份与最后确认基线。 */
export interface SyncFileBaseline {
  normalizedPath: string;
  objectId: string;
  serverVersion: number;
  baselineHash: string;
  lastSourceDeviceId: string;
}

export interface LocalFileInfo {
  size: number;
  modifiedAt: number;
}

export interface ManifestFileEntry {
  objectId: string;
  versionNo: number;
  path: string;
  contentHash: string;
  size: number;
  mediaType: string;
  sourceDeviceId: string | null;
  /** 云端最后修改时间（ISO 8601，后端 sync_file_object.gmt_modified） */
  updatedAt: string | null;
}

export interface SyncManifest {
  headRev: number;
  files: ManifestFileEntry[];
  directories: string[];
}

// ===== v0.4.1 增量同步闭环（R-145/R-147/R-146 revision 游标模型）=====

/** 单条变更记录（changeset 成员，对应后端 sync_revision）. */
export interface ChangeEntry {
  rev: number;
  kind: "UPSERT" | "DELETE" | "MOVE" | "DIR_UPSERT" | "DIR_DELETE";
  objectId: string;
  versionNo: number | null;
  path: string;
  contentHash: string | null;
  size: number | null;
  sourceDeviceId: string | null;
  previousPath: string | null;
}

/** 增量 changeset 响应（GET /sync/changes?cursor=N）. */
export interface ChangesetResponse {
  /** 本次拉取起点 */
  sinceCursor: number;
  /** 本次返回的最大 rev；客户端全部应用后推进本地游标到此值 */
  nextCursor: number;
  /** 仓库当前最新 rev */
  headRev: number;
  /** 是否仍有未拉取变更（达 limit 上限） */
  hasMore: boolean;
  /** 变更列表（按 rev 升序，客户端按序应用） */
  changes: ChangeEntry[];
}

/** 配额信息（GET /sync/quota，R-146）. */
export interface QuotaInfo {
  usedBytes: number;
  limitBytes: number;
}

/**
 * 同步运行状态（v0.4.1 R-151 SyncRunner 派生）。
 * 状态由队列/游标/冲突/网络派生，UI 据此展示。
 */
export type SyncPhase =
  | "idle"
  | "syncing"
  | "waiting-network"
  | "error-retryable"
  | "conflict-pending"
  | "paused";

export interface SyncRunStatus {
  phase: SyncPhase;
  pendingCount: number;
  conflictCount: number;
  lastSyncRev: number;
  /** 最近一次成功同步的时间戳（ms），null 表示从未同步 */
  lastSyncAt: number | null;
  lastError: string | null;
  quotaUsed: number;
  quotaLimit: number;
}

// ===== v0.4.1 里程碑 2：版本历史与回滚（R-153）+ 冲突（R-148/149/150）=====

/** 当前版本或最近 90 天跨设备可见历史。 */
export interface VersionEntry {
  versionNo: number;
  contentHash: string;
  size: number;
  mediaType: string;
  parentVersion: number | null;
  gmtCreate: string;
  current: boolean;
}

/** 版本历史响应（GET /sync/objects/{id}/versions）. */
export interface VersionHistoryResponse {
  objectId: string;
  currentVersion: number;
  versions: VersionEntry[];
}

/** 冲突条目（待裁决）. */
export interface ConflictEntry {
  id: number;
  path: string;
  conflictType: "CONTENT" | "BINARY" | "DELETE_EDIT" | "PATH";
  baselineVersion: number | null;
  localVersion: number | null;
  remoteVersion: number | null;
  objectId?: string;
  allowedActions: ConflictResolutionAction[];
  gmtCreate: string;
}

export type ConflictResolutionAction =
  | "OVERWRITE"
  | "SAVE_AS"
  | "KEEP_EDITED"
  | "ACCEPT_DELETE";

export interface ConflictResolutionResponse {
  conflictId: number;
  action: ConflictResolutionAction;
  objectId: string;
  path: string;
  versionNo: number | null;
  contentHash: string | null;
}

/** 冲突列表响应（GET /sync/conflicts）. */
export interface ConflictResponse {
  conflicts: ConflictEntry[];
}
