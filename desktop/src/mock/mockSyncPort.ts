import type { SyncPort } from "../domain/ports";
import type {
  AnalysisResponse,
  ChangesetResponse,
  CommitObjectResponse,
  ConflictResponse,
  ConflictResolutionAction,
  ConflictResolutionResponse,
  LocalManifestEntry,
  PresignedUrlResponse,
  QuotaInfo,
  SyncError,
  SyncManifest,
  SyncCloudStatus,
  VaultResponse,
  VersionEntry,
  VersionHistoryResponse,
} from "../domain/model";

/**
 * Mock `SyncPort`（浏览器演示模式 / Tauri ?mockScenario 模式）。
 *
 * 不连接真实后端：返回一个"云端为空"的首次分析场景，让首次分析三选项 UI 可演示。
 * 真实路径由 HttpSyncPort 承载。
 */
export class MockSyncPort implements SyncPort {
  async getStatus(): Promise<{ ok: true; value: SyncCloudStatus }> {
    return { ok: true, value: {
      accountState: "NEVER_ENABLED", cloudInitialized: false, currentDeviceEnabled: false,
      enabledDeviceCount: 0, vaultId: null, vaultStatus: null, quotaUsed: 0, quotaLimit: 2147483648,
    } };
  }
  async getVault(): Promise<{ ok: true; value: VaultResponse } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: {
        vaultId: "vlt_mock_demo",
        status: "EMPTY",
        cursor: "",
        quotaUsed: 0,
        quotaLimit: 2147483648,
      },
    };
  }

  async getManifest(): Promise<{ ok: true; value: SyncManifest } | { ok: false; error: SyncError }> {
    return { ok: true, value: { headRev: 0, files: [], directories: [] } };
  }

  async analyze(
    _accessToken: string,
    localEntries: LocalManifestEntry[],
  ): Promise<{ ok: true; value: AnalysisResponse } | { ok: false; error: SyncError }> {
    // Mock：云端恒为空 → 建议上传本机仓库
    const value: AnalysisResponse = {
      summary: {
        localCount: localEntries.length,
        remoteCount: 0,
        localOnly: localEntries.length,
        remoteOnly: 0,
        same: 0,
        conflict: 0,
      },
      conflicts: [],
      suggestedPath: "UPLOAD",
      options: { upload: true, restore: false, merge: false },
    };
    return { ok: true, value };
  }

  async presignUpload(): Promise<{ ok: true; value: PresignedUrlResponse } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: { url: "mock://upload", method: "PUT", objectKey: "mock/object", expireSeconds: 900 },
    };
  }

  async commitObject(
    _token: string,
    req: { objectId: string },
  ): Promise<{ ok: true; value: CommitObjectResponse } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: { objectId: req.objectId, versionNo: 1, contentHash: null, result: "APPLIED" },
    };
  }

  async presignDownload(
    _token: string,
    objectId: string,
  ): Promise<{ ok: true; value: PresignedUrlResponse } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: { url: `mock://download/${objectId}`, method: "GET", objectKey: "mock/object", expireSeconds: 900 },
    };
  }

  async commitBaseline(): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return { ok: true, value: undefined };
  }

  async disableSync(
    _token: string,
    req: { clearCloud: boolean },
  ): Promise<{ ok: true; value: { status: string; cleared: boolean } } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: { status: req.clearCloud ? "CLEARED" : "PAUSED", cleared: req.clearCloud },
    };
  }

  async uploadFile(
    _token: string,
    entry: LocalManifestEntry,
    _content: ArrayBuffer,
    metadata?: { objectId: string; baseVersion: number; mutationId: string },
  ): Promise<{ ok: true; value: CommitObjectResponse } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: {
        objectId: metadata?.objectId ?? `obj_mock_${Date.now()}`,
        versionNo: (metadata?.baseVersion ?? 0) + 1,
        contentHash: entry.contentHash,
        result: "APPLIED",
      },
    };
  }

  // ===== v0.4.1 里程碑 1+2 mock 实现（演示模式桩，返回空/成功）=====

  async getChanges(
    _token: string,
    cursor: number,
  ): Promise<{ ok: true; value: ChangesetResponse } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: { sinceCursor: cursor, nextCursor: cursor, headRev: cursor, hasMore: false, changes: [] },
    };
  }

  async downloadContent(
    _token: string,
    _objectId: string,
    _versionNo?: number,
  ): Promise<{ ok: true; value: ArrayBuffer } | { ok: false; error: SyncError }> {
    return { ok: true, value: new ArrayBuffer(0) };
  }

  async deleteObject(
    _token: string,
    _objectId: string,
    _req: { mutationId: string; path: string },
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return { ok: true, value: undefined };
  }

  async ack(
    _token: string,
    _cursor: number,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return { ok: true, value: undefined };
  }

  async getQuota(
    _token: string,
  ): Promise<{ ok: true; value: QuotaInfo } | { ok: false; error: SyncError }> {
    return { ok: true, value: { usedBytes: 0, limitBytes: 2147483648 } };
  }

  async listVersions(
    _token: string,
    objectId: string,
  ): Promise<{ ok: true; value: VersionHistoryResponse } | { ok: false; error: SyncError }> {
    return { ok: true, value: { objectId, currentVersion: 0, versions: [] } };
  }

  async rollback(
    _token: string,
    objectId: string,
    req: { targetVersionNo: number; mutationId: string },
  ): Promise<{ ok: true; value: VersionEntry } | { ok: false; error: SyncError }> {
    return {
      ok: true,
      value: {
        versionNo: req.targetVersionNo,
        contentHash: "",
        size: 0,
        mediaType: "application/octet-stream",
        parentVersion: req.targetVersionNo,
        gmtCreate: new Date().toISOString(),
        current: true,
      },
    };
  }

  async listConflicts(
    _token: string,
  ): Promise<{ ok: true; value: ConflictResponse } | { ok: false; error: SyncError }> {
    return { ok: true, value: { conflicts: [] } };
  }

  async resolveConflict(
    _token: string,
    conflictId: number,
    action: ConflictResolutionAction,
  ): Promise<{ ok: true; value: ConflictResolutionResponse } | { ok: false; error: SyncError }> {
    return { ok: true, value: { conflictId, action, objectId: "obj_mock", path: "mock.md", versionNo: 1, contentHash: "" } };
  }

  // ===== V9 空目录同步（mock 桩）=====

  async upsertDir(
    _token: string,
    _dirPath: string,
    _mutationId: string,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return { ok: true, value: undefined };
  }

  async deleteDir(
    _token: string,
    _dirPath: string,
    _mutationId: string,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return { ok: true, value: undefined };
  }
}
