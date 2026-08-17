import type { AccountResult, CapabilityError, Result } from "./errors";
import type {
  AnalysisResult,
  ChangesetResponse,
  CommitObjectResponse,
  ConflictResponse,
  ConflictResolutionAction,
  ConflictResolutionResponse,
  DailyRecord,
  DailyRecordOperation,
  DocumentRef,
  EmailChangeConfirmRequest,
  EmailChangeRequest,
  FileChange,
  FileFingerprint,
  GenerateReportOutcome,
  KnowledgeNodeKind,
  KnowledgeTreeSnapshot,
  LocalManifestEntry,
  LocalFileInfo,
  LoginRequest,
  LoginResponse,
  MarkdownDocument,
  OpenOriginalOutcome,
  PasswordChangeRequest,
  PasswordResetConfirmRequest,
  PasswordResetRequest,
  PasswordResetSentResponse,
  PendingItem,
  PlanFile,
  PlanPeriod,
  PlanSaveOutcome,
  PhoneUpdateRequest,
  PresignedUrlResponse,
  ProfileUpdateRequest,
  QuotaInfo,
  RefreshRequest,
  RefreshResponse,
  RegisterRequest,
  RegisterResponse,
  ReportKind,
  ReviewRange,
  RolloverOutcome,
  RolloverPreview,
  SaveDocumentOutcome,
  SearchHit,
  SearchIndexStatus,
  SearchStatusEvent,
  SendCodeRequest,
  SendCodeResponse,
  SessionItem,
  SyncError,
  SyncCloudStatus,
  SyncFileBaseline,
  SyncManifest,
  SyncQueueEntry,
  SyncState,
  TrashedKnowledgeItem,
  UserinfoResponse,
  Vault,
  VaultHistoryItem,
  VaultResponse,
  VersionEntry,
  VersionHistoryResponse,
  WatchStatus,
  WeekExecution,
  YearOverview,
  PlanPeriodSummary,
} from "./model";

export type StartupDestination =
  | { kind: "setup"; notice: CapabilityError | null }
  | { kind: "workspace"; vault: Vault; recoveryNotice: string | null }
  | { kind: "blocked"; error: CapabilityError };

export interface BootstrapPort {
  inspect(): Promise<Result<StartupDestination>>;
}

export type DirectoryPurpose = "create-parent" | "open-existing";

export interface FolderSelection {
  path: string;
  token: string;
}

export interface VaultPort {
  selectDirectory(
    purpose: DirectoryPurpose,
  ): Promise<Result<FolderSelection | null>>;
  create(input: {
    name: string;
    selectionToken: string;
  }): Promise<Result<Vault>>;
  open(selectionToken: string): Promise<Result<Vault>>;
  listHistory(): Promise<Result<VaultHistoryItem[]>>;
  activateHistory(id: string): Promise<Result<Vault>>;
  removeHistory(id: string): Promise<Result<void>>;
  getCurrent(): Promise<Result<Vault | null>>;
}

export interface DailyRecordPort {
  load(vaultId: string, date: string): Promise<Result<DailyRecord>>;
  listRange(
    vaultId: string,
    startDate: string,
    endDate: string,
  ): Promise<Result<DailyRecord[]>>;
  apply(input: {
    vaultId: string;
    date: string;
    expectedRevision: number;
    operations: DailyRecordOperation[];
  }): Promise<Result<DailyRecord>>;
  applyBatch(inputs: ReadonlyArray<{
    vaultId: string;
    date: string;
    expectedRevision: number;
    operations: DailyRecordOperation[];
  }>): Promise<Result<DailyRecord[]>>;
  formalize(input: {
    vaultId: string;
    date: string;
    expectedRevision: number;
  }): Promise<Result<DailyRecord>>;
  retryProjection(vaultId: string, date: string): Promise<Result<DailyRecord>>;
  listPending(vaultId: string, beforeDate: string): Promise<Result<PendingItem[]>>;
}

/**
 * Daily-card adapter. The legacy generate/update/resolve lifecycle was removed
 * with the workspace write channel in R-100 — daily-card generation now flows
 * through `dailyRecords.formalize`. Only `openOriginal` (open a card in the
 * OS-default editor) remains.
 */
export interface DailyCardPort {
  openOriginal(artifactPath: string): Promise<Result<string>>;
}

export interface FileWatchPort {
  getStatus(): Promise<Result<WatchStatus>>;
  subscribe(listener: (change: FileChange) => void): () => void;
}

export interface ClockPort {
  today(): string;
  now(): string;
}

export interface KnowledgePort {
  loadTree(vaultId: string): Promise<Result<KnowledgeTreeSnapshot>>;
  create(input: {
    vaultId: string;
    parentPath: string;
    kind: KnowledgeNodeKind;
    name: string;
    expectedRevision: number;
  }): Promise<Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>>;
  rename(input: {
    vaultId: string;
    path: string;
    name: string;
    expectedRevision: number;
  }): Promise<Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>>;
  placeNode(input: {
    vaultId: string;
    nodeId: string;
    targetParentId: string | null;
    targetIndex: number;
    expectedLayoutRevision: number;
  }): Promise<Result<KnowledgeTreeSnapshot>>;
  softDelete(input: {
    vaultId: string;
    path: string;
    expectedRevision: number;
  }): Promise<Result<KnowledgeTreeSnapshot>>;
  listTrash(vaultId: string): Promise<Result<TrashedKnowledgeItem[]>>;
  restore(input: {
    vaultId: string;
    trashId: string;
    targetFolderPath: string;
    name: string;
    expectedRevision: number;
  }): Promise<Result<{ tree: KnowledgeTreeSnapshot; selectedPath: string }>>;
  purgeTrashItem(input: {
    vaultId: string;
    trashId: string;
  }): Promise<Result<KnowledgeTreeSnapshot>>;
  resolveLink(input: {
    vaultId: string;
    sourcePath: string;
    href: string;
  }): Promise<Result<DocumentRef>>;
}

export interface MarkdownDocumentPort {
  open(vaultId: string, ref: DocumentRef): Promise<Result<MarkdownDocument>>;
  save(input: {
    vaultId: string;
    ref: DocumentRef;
    source: string;
    expectedRevision: number;
    expectedFingerprint?: FileFingerprint;
    mutationId?: string;
  }): Promise<Result<SaveDocumentOutcome>>;
}

export interface CalendarReviewPort {
  loadRange(input: {
    vaultId: string;
    startDate: string;
    endDate: string;
  }): Promise<Result<ReviewRange>>;
  generateReport(input: {
    vaultId: string;
    kind: ReportKind;
    anchorDate: string;
    overwrite: boolean;
  }): Promise<Result<GenerateReportOutcome>>;
}

export interface PlanPort {
  load(vaultId: string, period: PlanPeriod): Promise<Result<PlanFile | null>>;
  save(input: {
    vaultId: string;
    period: PlanPeriod;
    source: string;
    expectedFingerprint?: FileFingerprint | null;
    mutationId?: string;
  }): Promise<Result<PlanSaveOutcome>>;
  loadWeekExecution(vaultId: string, period: PlanPeriod): Promise<Result<WeekExecution>>;
  loadYearOverview(vaultId: string, year: number): Promise<Result<YearOverview>>;
  loadRangeSummary(vaultId: string, periods: PlanPeriod[]): Promise<Result<PlanPeriodSummary[]>>;
  previewRollover(input: {
    vaultId: string;
    sourcePeriod: PlanPeriod;
    selectedLineNumbers: number[];
  }): Promise<Result<RolloverPreview>>;
  commitRollover(input: {
    vaultId: string;
    sourcePeriod: PlanPeriod;
    selectedLineNumbers: number[];
    expectedSourceFingerprint: FileFingerprint;
    expectedTargetFingerprint: FileFingerprint | null;
    mutationId?: string;
  }): Promise<Result<RolloverOutcome>>;
}

/**
 * Local full-text search (R-023 / R-024). Entirely offline; the index lives
 * under `<vault>/.lifescale/search-index/` and never leaves the device.
 */
export interface SearchPort {
  getStatus(vaultId: string): Promise<Result<SearchIndexStatus>>;
  search(input: {
    vaultId: string;
    keyword: string;
    limit?: number;
  }): Promise<Result<SearchHit[]>>;
  rebuildIndex(vaultId: string): Promise<Result<SearchIndexStatus>>;
  openOriginal(input: {
    vaultId: string;
    relativePath: string;
    matchSnippet?: string;
  }): Promise<Result<OpenOriginalOutcome>>;
  /** Subscribe to live index-status changes (R-023-12). Returns unsubscribe. */
  subscribe(listener: (event: SearchStatusEvent) => void): () => void;
}

/**
 * Account port (R-130 注册 + v0.3.1 登录/刷新/退出/密码). The only domain port
 * that talks to the remote backend; everything else is local-first. Errors are
 * `AccountError` (numeric backend codes), not `CapabilityError`, because the
 * UI branches on the precise code for user-facing messaging. Optional on
 * `AppServices` because the app must stay usable before login.
 */
export interface AccountPort {
  sendRegisterCode(req: SendCodeRequest): Promise<AccountResult<SendCodeResponse>>;
  register(req: RegisterRequest): Promise<AccountResult<RegisterResponse>>;
  // v0.3.1
  login(req: LoginRequest): Promise<AccountResult<LoginResponse>>;
  refresh(req: RefreshRequest): Promise<AccountResult<RefreshResponse>>;
  logout(accessToken: string): Promise<AccountResult<undefined>>;
  requestPasswordReset(
    req: PasswordResetRequest,
  ): Promise<AccountResult<PasswordResetSentResponse>>;
  confirmPasswordReset(
    req: PasswordResetConfirmRequest,
  ): Promise<AccountResult<undefined>>;
  changePassword(
    accessToken: string,
    req: PasswordChangeRequest,
  ): Promise<AccountResult<undefined>>;
  getCurrentUser(accessToken: string): Promise<AccountResult<UserinfoResponse>>;
  // v0.3.2 资料/手机号/会话
  updateProfile(
    accessToken: string,
    req: ProfileUpdateRequest,
  ): Promise<AccountResult<UserinfoResponse>>;
  requestEmailChange(
    accessToken: string,
    req: EmailChangeRequest,
  ): Promise<AccountResult<number>>;
  confirmEmailChange(
    accessToken: string,
    req: EmailChangeConfirmRequest,
  ): Promise<AccountResult<UserinfoResponse>>;
  updatePhone(
    accessToken: string,
    req: PhoneUpdateRequest,
  ): Promise<AccountResult<UserinfoResponse>>;
  listSessions(accessToken: string): Promise<AccountResult<SessionItem[]>>;
  revokeSession(
    accessToken: string,
    jti: string,
  ): Promise<AccountResult<undefined>>;
  revokeOtherSessions(accessToken: string): Promise<AccountResult<number>>;
  /** 注销账号并清除云端数据（v0.4.1 R-154，本地文件保留） */
  deleteAccount(accessToken: string): Promise<AccountResult<undefined>>;
}

/**
 * Sync port (v0.4.0 R-INF-209 / R-144). 远端云同步端口：仓库、首次分析、对象存取、
 * 基线确认。与 AccountPort 一样是远端端口（HTTP），错误为后端业务码。
 *
 * 本地侧能力（队列持久化、清单扫描）走 SyncLocalPort（Tauri 命令）。
 * 可选挂载：未接入账号时 sync 入口不渲染。
 */
export interface SyncPort {
  /** 只读状态；不会因为查看设置而创建云端仓库。 */
  getStatus(accessToken: string): Promise<{ ok: true; value: SyncCloudStatus } | { ok: false; error: SyncError }>;
  getVault(accessToken: string): Promise<{ ok: true; value: VaultResponse } | { ok: false; error: SyncError }>;
  getManifest(accessToken: string): Promise<{ ok: true; value: SyncManifest } | { ok: false; error: SyncError }>;
  analyze(
    accessToken: string,
    localEntries: LocalManifestEntry[],
  ): Promise<AnalysisResult>;
  presignUpload(
    accessToken: string,
    req: {
      objectId: string;
      path: string;
      contentHash: string;
      size: number;
      mediaType?: string;
    },
  ): Promise<{ ok: true; value: PresignedUrlResponse } | { ok: false; error: SyncError }>;
  commitObject(
    accessToken: string,
    req: {
      mutationId: string;
      objectId: string;
      path: string;
      contentHash: string;
      size: number;
      mediaType?: string;
      operation: string;
      baseVersion: number;
    },
  ): Promise<{ ok: true; value: CommitObjectResponse } | { ok: false; error: SyncError }>;
  presignDownload(
    accessToken: string,
    objectId: string,
    versionNo?: number,
  ): Promise<{ ok: true; value: PresignedUrlResponse } | { ok: false; error: SyncError }>;
  commitBaseline(
    accessToken: string,
    req: { path: string; mutationId: string },
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }>;
  /** 关闭云同步（可选清除云端数据） */
  disableSync(
    accessToken: string,
    req: { clearCloud: boolean },
  ): Promise<{ ok: true; value: { status: string; cleared: boolean } } | { ok: false; error: SyncError }>;

  /**
   * 上传单个文件到云端。
   * 本地存储模式：走后端流式中转端点 POST /sync/objects/{id}/content（body=content）。
   * MinIO/OSS 模式：presignUpload → PUT 直传 → commitObject 三步合一（由实现判断）。
   */
  uploadFile(
    accessToken: string,
    entry: LocalManifestEntry,
    content: ArrayBuffer,
    metadata?: { objectId: string; baseVersion: number; mutationId: string },
  ): Promise<{ ok: true; value: CommitObjectResponse } | { ok: false; error: SyncError }>;

  // ===== v0.4.1 增量同步闭环（R-145/R-147/R-146）=====

  /** 拉取增量 changeset（revision 游标模型，R-147） */
  getChanges(
    accessToken: string,
    cursor: number,
  ): Promise<{ ok: true; value: ChangesetResponse } | { ok: false; error: SyncError }>;

  /** 流式下载对象正文（本地存储模式走后端中转，R-147） */
  downloadContent(
    accessToken: string,
    objectId: string,
    versionNo?: number,
  ): Promise<{ ok: true; value: ArrayBuffer } | { ok: false; error: SyncError }>;

  /** 删除对象（tombstone，R-150） */
  deleteObject(
    accessToken: string,
    objectId: string,
    req: { mutationId: string; path: string },
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }>;

  /** 确认游标（客户端已应用 changeset 到该 rev，R-147） */
  ack(
    accessToken: string,
    cursor: number,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }>;

  /** 查询配额（R-146） */
  getQuota(
    accessToken: string,
  ): Promise<{ ok: true; value: QuotaInfo } | { ok: false; error: SyncError }>;

  // ===== 里程碑 2：版本历史与回滚（R-153）+ 冲突处理（R-148/149/150）=====

  /** 查询文件版本历史（90 天窗口，R-153） */
  listVersions(
    accessToken: string,
    objectId: string,
  ): Promise<{ ok: true; value: VersionHistoryResponse } | { ok: false; error: SyncError }>;

  /** 快照式回滚到历史版本（R-153） */
  rollback(
    accessToken: string,
    objectId: string,
    req: { targetVersionNo: number; mutationId: string },
  ): Promise<{ ok: true; value: VersionEntry } | { ok: false; error: SyncError }>;

  /** 列出待裁决冲突（R-148/149/150） */
  listConflicts(
    accessToken: string,
  ): Promise<{ ok: true; value: ConflictResponse } | { ok: false; error: SyncError }>;

  /** 裁决冲突（标记 RESOLVED，R-148/149/150） */
  resolveConflict(
    accessToken: string,
    conflictId: number,
    action: ConflictResolutionAction,
  ): Promise<{ ok: true; value: ConflictResolutionResponse } | { ok: false; error: SyncError }>;

  // ===== V9 空目录同步（完全同步）=====

  /** 记录空目录条目（UPSERT，DIR revision） */
  upsertDir(
    accessToken: string,
    dirPath: string,
    mutationId: string,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }>;

  /** 标记空目录条目删除（DIR_DELETE revision） */
  deleteDir(
    accessToken: string,
    dirPath: string,
    mutationId: string,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }>;
}

/**
 * Sync local port (R-INF-210). 本地侧同步引擎能力：队列持久化、状态存取、
 * 活动仓库清单扫描。走 Tauri 命令，错误为 CapabilityError。
 */
export interface SyncLocalPort {
  /** 绑定当前登录账号；本地仓库不变，cursor/baseline/queue 按账号隔离。 */
  setAccountScope?(accountKey: string): Promise<Result<void>>;
  getState(vaultId: string): Promise<Result<SyncState>>;
  setState(vaultId: string, state: SyncState): Promise<Result<void>>;
  scanLocalManifest(vaultId: string): Promise<Result<LocalManifestEntry[]>>;
  /** 扫描活动仓库中的空目录（V9 完全同步，返回以 / 结尾的目录相对路径） */
  scanEmptyDirs(vaultId: string): Promise<Result<string[]>>;
  enqueueChange(vaultId: string, entry: SyncQueueEntry): Promise<Result<void>>;
  getPending(vaultId: string): Promise<Result<SyncQueueEntry[]>>;
  clearQueue(vaultId: string): Promise<Result<void>>;
  /** 读取仓库内文件字节（供上传到对象存储） */
  readFileBytes(vaultId: string, relativePath: string): Promise<Result<Uint8Array>>;
  getFileInfo(vaultId: string, relativePath: string): Promise<Result<LocalFileInfo>>;
  openInSystem(vaultId: string, relativePath: string): Promise<Result<void>>;
  /** 标记某条队列为已确认（v0.4.1 R-145） */
  markConfirmed(vaultId: string, mutationId: string): Promise<Result<void>>;
  markConflict(vaultId: string, mutationId: string, message: string): Promise<Result<void>>;
  markRetry(vaultId: string, mutationId: string, message: string, nextRetryAt: string): Promise<Result<void>>;
  getBaseline(vaultId: string, path: string): Promise<Result<SyncFileBaseline | null>>;
  listBaselines(vaultId: string): Promise<Result<SyncFileBaseline[]>>;
  upsertBaseline(vaultId: string, baseline: SyncFileBaseline): Promise<Result<void>>;
  moveBaseline(vaultId: string, previousPath: string, path: string): Promise<Result<void>>;
  removeBaseline(vaultId: string, path: string): Promise<Result<void>>;
  /**
   * 应用远端变更到本地仓库（v0.4.1 R-147 关键命令）。
   * - UPSERT：原子写入文件字节 + 登记写回执（防 watcher 二次入队）+ 校验 hash；
   * - DELETE：移入本地回收站（.lifescale/trash/）。
   * 返回写入后的内容指纹（UPSERT），DELETE 返回空 path。
   */
  applyRemoteChange(
    vaultId: string,
    change: { kind: "UPSERT" | "DELETE" | "MOVE" | "DIR_UPSERT" | "DIR_DELETE"; path: string; previousPath?: string; contentBytes?: Uint8Array; contentHash?: string; mutationId: string },
  ): Promise<Result<{ path: string; contentHash?: string }>>;
}

export interface AppServices {
  bootstrap: BootstrapPort;
  vault: VaultPort;
  card: DailyCardPort;
  dailyRecords: DailyRecordPort;
  watch: FileWatchPort;
  clock: ClockPort;
  knowledge: KnowledgePort;
  documents: MarkdownDocumentPort;
  calendarReview: CalendarReviewPort;
  plan: PlanPort;
  search: SearchPort;
  /**
   * Account port is optional: the local-first workspace works without it, and
   * the registration entry only renders when an adapter is wired up.
   */
  account?: AccountPort;
  /**
   * Sync ports are optional (v0.4.0): 未接入账号或未启用同步时，入口不渲染。
   * syncLocal 在非 Tauri 环境下用 Mock。
   */
  sync?: SyncPort;
  syncLocal?: SyncLocalPort;
}
