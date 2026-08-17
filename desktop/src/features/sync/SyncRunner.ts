import type { FileWatchPort, SyncLocalPort, SyncPort } from "../../domain/ports";
import type {
  ChangeEntry,
  LocalManifestEntry,
  SyncFileBaseline,
  SyncQueueEntry,
  SyncRunStatus,
} from "../../domain/model";

/**
 * v0.4.1 单飞同步循环：上传待处理队列 → 拉取 revision → 刷新配额与冲突。
 * 任一远端变更未安全应用时不推进 cursor；冲突只暂停对应文件。
 */
export class SyncRunner {
  private pollTimer: ReturnType<typeof setInterval> | null = null;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private running = false;
  private active = false;
  private unsubscribeWatch: (() => void) | null = null;
  private backoffMs = 2_000;
  /** rev → 连续应用失败次数；≥3 次后跳过该变更避免阻塞后续拉取（R4）。 */
  private failedRevs = new Map<number, number>();
  /** 本轮拉取是否有变更被跳过（R4）；有则成功路径保留 lastError 提示。 */
  private degraded = false;
  private static readonly MAX_BACKOFF = 60_000;
  private readonly listeners = new Set<(status: SyncRunStatus) => void>();
  private status: SyncRunStatus = {
    phase: "idle",
    pendingCount: 0,
    conflictCount: 0,
    lastSyncRev: 0,
    lastSyncAt: null,
    lastError: null,
    quotaUsed: 0,
    quotaLimit: 0,
  };

  constructor(
    private readonly deps: {
      syncPort: SyncPort;
      syncLocal: SyncLocalPort;
      watch?: FileWatchPort;
      getAccessToken: () => string | null;
      getVaultId: () => string;
    },
  ) {}

  start(): void {
    if (this.active) return;
    this.active = true;
    if (this.deps.watch) {
      this.unsubscribeWatch = this.deps.watch.subscribe((change) => {
        if (!change.mutationId?.startsWith("remote:")) {
          void this.enqueueLocalChange(change.path, change.kind);
        }
      });
    }
    this.pollTimer = setInterval(() => void this.runCycle(), 60_000);
    void this.runCycle();
  }

  stop(): void {
    this.active = false;
    if (this.pollTimer) clearInterval(this.pollTimer);
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.pollTimer = null;
    this.retryTimer = null;
    this.unsubscribeWatch?.();
    this.unsubscribeWatch = null;
    this.failedRevs.clear();
    this.setPhase("idle");
  }

  subscribe(listener: (status: SyncRunStatus) => void): () => void {
    this.listeners.add(listener);
    listener(this.getStatus());
    return () => this.listeners.delete(listener);
  }

  getStatus(): SyncRunStatus {
    return { ...this.status };
  }

  async runOnce(): Promise<boolean> {
    this.clearRetryTimer();
    // 未登录/令牌已失效时直接失败，避免"什么都没同步却提示成功"
    if (!this.deps.getAccessToken()) return false;
    await this.runCycle(true);
    return this.status.phase !== "error-retryable";
  }

  private async runCycle(manual = false): Promise<void> {
    if (this.running || (!this.active && !manual)) return;
    const token = this.deps.getAccessToken();
    if (!token) return;
    this.running = true;
    this.setPhase("syncing");
    try {
      await this.reconcileLocalManifest();
      const uploaded = await this.uploadPending(token, manual);
      if (!this.active && !manual) return;
      // 上传失败不跳过拉取（R3）：单条变更失败不应拖住其他端的变更；
      // 任一失败都不进入成功清错路径，错误信息与退避重试保留。
      const pulled = await this.pullChanges(token);
      if (!uploaded || !pulled) return;
      const [quota, conflicts] = await Promise.all([
        this.deps.syncPort.getQuota(token),
        this.deps.syncPort.listConflicts(token),
      ]);
      if (quota.ok) {
        this.status.quotaUsed = quota.value.usedBytes;
        this.status.quotaLimit = quota.value.limitBytes;
      }
      if (conflicts.ok) {
        this.status.conflictCount = conflicts.value.conflicts.length;
      }
      this.backoffMs = 2_000;
      if (!this.degraded) this.status.lastError = null;
      this.status.lastSyncAt = Date.now();
      this.setPhase(this.status.conflictCount > 0 ? "conflict-pending" : "idle");
    } finally {
      this.running = false;
    }
  }

  private async reconcileLocalManifest(): Promise<void> {
    const vaultId = this.deps.getVaultId();
    const manifest = await this.deps.syncLocal.scanLocalManifest(vaultId);
    if (!manifest.ok) return;
    const pending = await this.deps.syncLocal.getPending(vaultId);
    const conflictPaths = new Set(
      pending.ok
        ? pending.value.filter((entry) => entry.status === "CONFLICT").map((entry) => entry.path)
        : [],
    );
    const localPaths = new Set(manifest.value.map((entry) => entry.path));
    for (const entry of manifest.value) {
      if (conflictPaths.has(entry.path)) continue;
      const baseline = await this.deps.syncLocal.getBaseline(vaultId, entry.path);
      if (baseline.ok && baseline.value?.baselineHash === entry.contentHash) continue;
      await this.enqueueEntry(vaultId, entry, baseline.ok ? baseline.value : null);
    }
    const baselines = await this.deps.syncLocal.listBaselines(vaultId);
    if (baselines.ok) {
      const baselinePaths = new Set(baselines.value.map((baseline) => baseline.normalizedPath));
      if (pending.ok) {
        for (const entry of pending.value) {
          if (entry.status === "PENDING" && entry.operation === "UPLOAD"
            && !localPaths.has(entry.path) && !baselinePaths.has(entry.path)) {
            // 新文件从未形成云端对象就被删除：取消幽灵上传，不生成文件 tombstone。
            await this.deps.syncLocal.markConfirmed(vaultId, entry.mutationId);
          }
        }
      }
      for (const baseline of baselines.value) {
        if (localPaths.has(baseline.normalizedPath) || conflictPaths.has(baseline.normalizedPath)) continue;
        await this.deps.syncLocal.enqueueChange(vaultId, {
          mutationId: mutationId("DELETE", baseline.normalizedPath, baseline.baselineHash),
          path: baseline.normalizedPath,
          operation: "DELETE",
          contentHash: "",
          size: 0,
          status: "PENDING",
          objectId: baseline.objectId,
          baseVersion: baseline.serverVersion,
          baselineHash: baseline.baselineHash,
        });
      }
    }
    const dirs = await this.deps.syncLocal.scanEmptyDirs(vaultId);
    if (dirs.ok) {
      for (const path of dirs.value) {
        await this.deps.syncLocal.enqueueChange(vaultId, {
          mutationId: mutationId("DIR_UPSERT", path, ""),
          path,
          operation: "DIR_UPSERT",
          contentHash: "",
          size: 0,
          status: "PENDING",
        });
      }
    }
  }

  private async enqueueLocalChange(path: string, kind: string): Promise<void> {
    const vaultId = this.deps.getVaultId();
    const baselineResult = await this.deps.syncLocal.getBaseline(vaultId, path);
    const baseline = baselineResult.ok ? baselineResult.value : null;
    if (kind === "deleted") {
      // 文件有稳定 objectId 基线；无文件基线的删除事件按目录 tombstone 处理。
      // 新建后立即删除的未上传文件同样落入 DIR_DELETE，但服务端幂等忽略不存在目录，
      // 且本地同路径 PENDING 会被队列 upsert 覆盖，不会留下幽灵上传。
      const directoryDelete = baseline === null;
      await this.deps.syncLocal.enqueueChange(vaultId, {
        mutationId: mutationId(directoryDelete ? "DIR_DELETE" : "DELETE", path, baseline?.baselineHash ?? ""),
        path: directoryDelete ? ensureDirectoryPath(path) : path,
        operation: directoryDelete ? "DIR_DELETE" : "DELETE",
        contentHash: "",
        size: 0,
        status: "PENDING",
        objectId: baseline?.objectId ?? "",
        baseVersion: baseline?.serverVersion ?? 0,
        baselineHash: baseline?.baselineHash ?? "",
      });
      void this.runCycle();
      return;
    }
    const bytes = await this.deps.syncLocal.readFileBytes(vaultId, path);
    if (!bytes.ok) {
      // watcher 对目录也会发 created/modified；目录没有字节内容，改为空目录条目。
      const directoryPath = ensureDirectoryPath(path);
      await this.deps.syncLocal.enqueueChange(vaultId, {
        mutationId: mutationId("DIR_UPSERT", directoryPath, ""),
        path: directoryPath,
        operation: "DIR_UPSERT",
        contentHash: "",
        size: 0,
        status: "PENDING",
      });
      void this.runCycle();
      return;
    }
    const hash = fnv1a64Hex(bytes.value);
    await this.enqueueEntry(vaultId, {
      path,
      contentHash: hash,
      size: bytes.value.length,
      mediaType: guessMediaType(path),
      deleted: false,
    }, baseline);
    void this.runCycle();
  }

  private async enqueueEntry(vaultId: string, entry: LocalManifestEntry,
                             baseline: SyncFileBaseline | null): Promise<void> {
    await this.deps.syncLocal.enqueueChange(vaultId, {
      mutationId: mutationId("UPLOAD", entry.path, entry.contentHash),
      path: entry.path,
      operation: "UPLOAD",
      contentHash: entry.contentHash,
      size: entry.size,
      status: "PENDING",
      objectId: baseline?.objectId ?? newObjectId(vaultId, entry.path),
      baseVersion: baseline?.serverVersion ?? 0,
      baselineHash: baseline?.baselineHash ?? "",
    });
  }

  private async uploadPending(token: string, manual = false): Promise<boolean> {
    const vaultId = this.deps.getVaultId();
    const pendingResult = await this.deps.syncLocal.getPending(vaultId);
    if (!pendingResult.ok) return this.retry("无法读取本地同步队列");
    const now = Date.now();
    const entries = pendingResult.value.filter((entry) => entry.status === "PENDING"
      && (!entry.nextRetryAt || Date.parse(entry.nextRetryAt) <= now));
    this.status.pendingCount = entries.length;
    this.notify();

    for (const entry of entries) {
      if (!this.active && !manual) return false;
      let outcome: { ok: true; value?: unknown } | { ok: false; error: { code: number; message: string } };
      if (entry.operation === "DIR_UPSERT") {
        outcome = await this.deps.syncPort.upsertDir(token, entry.path, entry.mutationId);
      } else if (entry.operation === "DIR_DELETE") {
        outcome = await this.deps.syncPort.deleteDir(token, entry.path, entry.mutationId);
      } else if (entry.operation === "DELETE") {
        if (!entry.objectId) {
          await this.deps.syncLocal.markConfirmed(vaultId, entry.mutationId);
          continue;
        }
        outcome = await this.deps.syncPort.deleteObject(token, entry.objectId, {
          mutationId: entry.mutationId,
          path: entry.path,
        });
        if (outcome.ok) await this.deps.syncLocal.removeBaseline(vaultId, entry.path);
      } else {
        const bytes = await this.deps.syncLocal.readFileBytes(vaultId, entry.path);
        if (!bytes.ok) {
          await this.markRetry(entry, "文件暂时无法稳定读取");
          return false;
        }
        const objectId = entry.objectId || newObjectId(vaultId, entry.path);
        outcome = await this.deps.syncPort.uploadFile(token, {
          path: entry.path,
          contentHash: entry.contentHash,
          size: entry.size,
          mediaType: guessMediaType(entry.path),
          deleted: false,
        }, bytes.value.buffer.slice(0) as ArrayBuffer, {
          objectId,
          baseVersion: entry.baseVersion ?? 0,
          mutationId: entry.mutationId,
        });
        if (outcome.ok) {
          const committed = outcome.value as { objectId: string; versionNo: number; contentHash: string | null };
          await this.deps.syncLocal.upsertBaseline(vaultId, {
            normalizedPath: entry.path,
            objectId: committed.objectId,
            serverVersion: committed.versionNo,
            baselineHash: committed.contentHash ?? entry.contentHash,
            lastSourceDeviceId: "",
          });
        }
      }

      if (outcome.ok) {
        await this.deps.syncLocal.markConfirmed(vaultId, entry.mutationId);
        this.status.pendingCount = Math.max(0, this.status.pendingCount - 1);
        this.notify();
        continue;
      }
      if (outcome.error.code === 40924) {
        await this.deps.syncLocal.markConflict(vaultId, entry.mutationId, outcome.error.message);
        this.status.conflictCount += 1;
        this.status.pendingCount = Math.max(0, this.status.pendingCount - 1);
        this.setPhase("conflict-pending");
        continue;
      }
      if (outcome.error.code === 40922) {
        this.status.lastError = "云端配额已满，上传已暂停";
      } else {
        this.status.lastError = outcome.error.message;
      }
      await this.markRetry(entry, this.status.lastError);
      return false;
    }
    return true;
  }

  private async pullChanges(token: string): Promise<boolean> {
    const vaultId = this.deps.getVaultId();
    const stateResult = await this.deps.syncLocal.getState(vaultId);
    if (!stateResult.ok || !stateResult.value.enabled) return true;
    let state = stateResult.value;
    let cursor = parseCursor(state.cursor);
    let hasMore = true;
    this.degraded = false;
    while (hasMore) {
      const result = await this.deps.syncPort.getChanges(token, cursor);
      if (!result.ok) return this.retry(result.error.message);
      if (result.value.changes.length === 0) break;
      for (const change of result.value.changes) {
        if (!(await this.applyChange(token, vaultId, change))) {
          const failed = (this.failedRevs.get(change.rev) ?? 0) + 1;
          if (failed >= 3) {
            // 降级（R4）：同一 rev 连续失败 3 次后跳过，避免卡死后续所有变更。
            // 该变更保持本地旧版本，lastError 可见；后续新 rev 仍可正常到达。
            this.failedRevs.delete(change.rev);
            this.degraded = true;
            this.status.lastError =
              `1 项远端变更（rev ${change.rev}）无法应用，已跳过避免阻塞同步`;
            this.setPhase("error-retryable");
            continue;
          }
          this.failedRevs.set(change.rev, failed);
          return false;
        }
        this.failedRevs.delete(change.rev);
      }
      cursor = result.value.nextCursor;
      const ack = await this.deps.syncPort.ack(token, cursor);
      if (!ack.ok) return this.retry(ack.error.message);
      state = { ...state, cursor: String(cursor) };
      const saved = await this.deps.syncLocal.setState(vaultId, state);
      if (!saved.ok) return this.retry("无法保存同步游标");
      this.status.lastSyncRev = cursor;
      hasMore = result.value.hasMore;
    }
    return true;
  }

  private async applyChange(token: string, vaultId: string, change: ChangeEntry): Promise<boolean> {
    if (change.kind === "DIR_UPSERT" || change.kind === "DIR_DELETE") {
      const applied = await this.deps.syncLocal.applyRemoteChange(vaultId, {
        kind: change.kind, path: change.path, mutationId: remoteMutation(change),
      });
      return applied.ok || this.retry("远端目录变更应用失败");
    }
    if (change.kind === "MOVE") {
      if (!change.previousPath) return this.retry("远端移动缺少旧路径");
      const pending = await this.hasPendingPath(vaultId, change.previousPath);
      if (pending) return this.retry("本地文件仍有待上传修改，暂缓应用远端移动");
      const movePayload: Parameters<SyncLocalPort["applyRemoteChange"]>[1] = {
        kind: "MOVE", path: change.path, previousPath: change.previousPath,
        mutationId: remoteMutation(change),
      };
      if (change.contentHash) movePayload.contentHash = change.contentHash;
      const applied = await this.deps.syncLocal.applyRemoteChange(vaultId, movePayload);
      if (!applied.ok) return this.retry("远端移动目标被占用，未覆盖本地文件");
      await this.deps.syncLocal.moveBaseline(vaultId, change.previousPath, change.path);
      await this.upsertChangeBaseline(vaultId, change);
      return true;
    }

    const baselineResult = await this.deps.syncLocal.getBaseline(vaultId, change.path);
    const baseline = baselineResult.ok ? baselineResult.value : null;
    const local = await this.deps.syncLocal.readFileBytes(vaultId, change.path);
    const localHash = local.ok ? fnv1a64Hex(local.value) : null;
    const pending = await this.hasPendingPath(vaultId, change.path);

    if (change.kind === "DELETE") {
      if (pending || (localHash && baseline && localHash !== baseline.baselineHash)) {
        return this.preserveLocalCandidate(token, vaultId, change.path, local, baseline);
      }
      const applied = await this.deps.syncLocal.applyRemoteChange(vaultId, {
        kind: "DELETE", path: change.path, mutationId: remoteMutation(change),
      });
      if (!applied.ok) return this.retry("远端删除应用失败");
      await this.deps.syncLocal.removeBaseline(vaultId, change.path);
      return true;
    }

    if (change.contentHash && localHash === change.contentHash) {
      await this.upsertChangeBaseline(vaultId, change);
      return true;
    }
    if (pending || (localHash && (!baseline || localHash !== baseline.baselineHash))) {
      return this.preserveLocalCandidate(token, vaultId, change.path, local, baseline);
    }
    const downloaded = await this.deps.syncPort.downloadContent(token, change.objectId,
      change.versionNo ?? undefined);
    if (!downloaded.ok) return this.retry(downloaded.error.message);
    const payload: Parameters<SyncLocalPort["applyRemoteChange"]>[1] = {
      kind: "UPSERT",
      path: change.path,
      contentBytes: new Uint8Array(downloaded.value),
      mutationId: remoteMutation(change),
    };
    if (change.contentHash) payload.contentHash = change.contentHash;
    const applied = await this.deps.syncLocal.applyRemoteChange(vaultId, payload);
    if (!applied.ok) return this.retry("远端文件校验或原子写入失败");
    await this.upsertChangeBaseline(vaultId, change);
    return true;
  }

  private async preserveLocalCandidate(
    token: string,
    vaultId: string,
    path: string,
    local: Awaited<ReturnType<SyncLocalPort["readFileBytes"]>>,
    baseline: SyncFileBaseline | null,
  ): Promise<boolean> {
    if (!local.ok) return this.retry("本地候选内容读取失败");
    const hash = fnv1a64Hex(local.value);
    const entry: SyncQueueEntry = {
      mutationId: mutationId("CONFLICT", path, hash),
      path,
      operation: "UPLOAD",
      contentHash: hash,
      size: local.value.length,
      status: "PENDING",
      objectId: baseline?.objectId ?? newObjectId(vaultId, path),
      baseVersion: baseline?.serverVersion ?? 0,
      baselineHash: baseline?.baselineHash ?? "",
    };
    await this.deps.syncLocal.enqueueChange(vaultId, entry);
    const uploaded = await this.deps.syncPort.uploadFile(token, {
      path, contentHash: hash, size: local.value.length, mediaType: guessMediaType(path), deleted: false,
    }, local.value.buffer.slice(0) as ArrayBuffer, {
      objectId: entry.objectId ?? newObjectId(vaultId, path), baseVersion: entry.baseVersion ?? 0,
      mutationId: entry.mutationId,
    });
    if (!uploaded.ok && uploaded.error.code === 40924) {
      await this.deps.syncLocal.markConflict(vaultId, entry.mutationId, uploaded.error.message);
      this.status.conflictCount += 1;
      this.setPhase("conflict-pending");
      // 候选已安全登记，可以越过该 revision；裁决后新 revision 会让所有端收敛。
      return true;
    }
    if (!uploaded.ok) return this.retry(uploaded.error.message);
    await this.deps.syncLocal.markConfirmed(vaultId, entry.mutationId);
    return true;
  }

  private async upsertChangeBaseline(vaultId: string, change: ChangeEntry): Promise<void> {
    await this.deps.syncLocal.upsertBaseline(vaultId, {
      normalizedPath: change.path,
      objectId: change.objectId,
      serverVersion: change.versionNo ?? 0,
      baselineHash: change.contentHash ?? "",
      lastSourceDeviceId: change.sourceDeviceId ?? "",
    });
  }

  private async hasPendingPath(vaultId: string, path: string): Promise<boolean> {
    const queue = await this.deps.syncLocal.getPending(vaultId);
    return queue.ok && queue.value.some((entry) => entry.path === path
      && (entry.status === "PENDING" || entry.status === "UPLOADING"));
  }

  private async markRetry(entry: SyncQueueEntry, message: string): Promise<void> {
    const next = new Date(Date.now() + this.backoffMs).toISOString();
    await this.deps.syncLocal.markRetry(this.deps.getVaultId(), entry.mutationId, message, next);
    this.retry(message);
  }

  private retry(message: string): false {
    this.status.lastError = message;
    this.setPhase("error-retryable");
    if (this.active && !this.retryTimer) {
      const wait = this.backoffMs;
      this.backoffMs = Math.min(this.backoffMs * 2, SyncRunner.MAX_BACKOFF);
      this.retryTimer = setTimeout(() => {
        this.retryTimer = null;
        void this.runCycle();
      }, wait);
    }
    return false;
  }

  private clearRetryTimer(): void {
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.retryTimer = null;
    this.backoffMs = 2_000;
  }

  private setPhase(phase: SyncRunStatus["phase"]): void {
    this.status.phase = phase;
    this.notify();
  }

  private notify(): void {
    const snapshot = this.getStatus();
    this.listeners.forEach((listener) => listener(snapshot));
  }
}

function ensureDirectoryPath(path: string): string {
  const normalized = path.replaceAll("\\", "/");
  return normalized.endsWith("/") ? normalized : `${normalized}/`;
}

export function fnv1a64Hex(data: Uint8Array): string {
  let hash = 0xcbf29ce484222325n;
  const prime = 0x100000001b3n;
  for (const byte of data) {
    hash ^= BigInt(byte);
    hash = (hash * prime) & 0xffffffffffffffffn;
  }
  return hash.toString(16).padStart(16, "0");
}

function parseCursor(cursor: string): number {
  const parsed = Number.parseInt(cursor, 10);
  return Number.isFinite(parsed) && parsed >= 0 ? parsed : 0;
}

function newObjectId(vaultId: string, path: string): string {
  const seed = new TextEncoder().encode(`${vaultId}:${path}`);
  return `obj_local_${fnv1a64Hex(seed)}`;
}

function mutationId(operation: string, path: string, hash: string): string {
  const seed = new TextEncoder().encode(`${operation}:${path}:${hash}`);
  return `${operation.toLowerCase()}:${fnv1a64Hex(seed)}`;
}

function remoteMutation(change: ChangeEntry): string {
  return `remote:${change.kind}:${change.objectId}:${change.rev}`;
}

function guessMediaType(path: string): string {
  const lower = path.toLowerCase();
  if (lower.endsWith(".md") || lower.endsWith(".markdown")) return "text/markdown";
  if (lower.endsWith(".txt")) return "text/plain";
  if (lower.endsWith(".png")) return "image/png";
  if (lower.endsWith(".jpg") || lower.endsWith(".jpeg")) return "image/jpeg";
  if (lower.endsWith(".gif")) return "image/gif";
  if (lower.endsWith(".pdf")) return "application/pdf";
  return "application/octet-stream";
}
