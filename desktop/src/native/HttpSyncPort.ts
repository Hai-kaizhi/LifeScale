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
  SyncCloudStatus,
  SyncManifest,
  VaultResponse,
  VersionEntry,
  VersionHistoryResponse,
} from "../domain/model";
import {
  resolveApiBase,
  syncAuthedDownload,
  syncAuthedRaw,
  syncAuthedRequest,
  type SyncHttpOptions,
} from "./syncHttp";
import { refreshAccessTokenShared } from "./tokenRefresh";

/**
 * 生产 `SyncPort` 适配器（v0.4.0/v0.4.1）：调远端 lifescale-backend 的 /sync 端点。
 *
 * 与 HttpAccountPort 同构：注入 Bearer、401 单飞刷新、解析 {code,message,data} 信封。
 * 非零 code 投影为 SyncError，供 UI 映射中文文案。网络失败也降级为 SyncError(code:0)。
 *
 * 复用 sessionStore 的令牌（与账号端口共享同一登录态）。
 *
 * v0.4.1：本地存储模式下 uploadFile 改走后端流式中转端点（POST /sync/objects/{id}/content），
 * 并新增 getChanges/downloadContent/deleteObject/ack/getQuota 增量同步方法。
 */
export class HttpSyncPort implements SyncPort {
  private readonly options: SyncHttpOptions;

  constructor(options?: SyncHttpOptions) {
    this.options = options ?? {};
  }

  async getStatus(accessToken: string): Promise<{ ok: true; value: SyncCloudStatus } | { ok: false; error: SyncError }> {
    void accessToken;
    return syncAuthedRequest<SyncCloudStatus>("/sync/status", "GET", null, this.options);
  }

  async getVault(accessToken: string): Promise<{ ok: true; value: VaultResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<VaultResponse>("/sync/vault", "GET", null, this.options);
  }

  async getManifest(accessToken: string): Promise<{ ok: true; value: SyncManifest } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<SyncManifest>("/sync/manifest", "GET", null, this.options);
  }

  async analyze(
    accessToken: string,
    localEntries: LocalManifestEntry[],
  ): Promise<{ ok: true; value: AnalysisResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<AnalysisResponse>(
      "/sync/analysis",
      "POST",
      { localEntries },
      this.options,
    );
  }

  async presignUpload(
    accessToken: string,
    req: {
      objectId: string;
      path: string;
      contentHash: string;
      size: number;
      mediaType?: string;
    },
  ): Promise<{ ok: true; value: PresignedUrlResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<PresignedUrlResponse>(
      "/sync/objects/upload-url",
      "POST",
      req,
      this.options,
    );
  }

  async commitObject(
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
  ): Promise<{ ok: true; value: CommitObjectResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<CommitObjectResponse>(
      "/sync/objects",
      "POST",
      req,
      this.options,
    );
  }

  async presignDownload(
    accessToken: string,
    objectId: string,
    versionNo?: number,
  ): Promise<{ ok: true; value: PresignedUrlResponse } | { ok: false; error: SyncError }> {
    const query = versionNo === undefined ? "" : `?versionNo=${versionNo}`;
    return syncAuthedRequest<PresignedUrlResponse>(
      `/sync/objects/${encodeURIComponent(objectId)}/download-url${query}`,
      "GET",
      null,
      this.options,
    );
  }

  async commitBaseline(
    accessToken: string,
    req: { path: string; mutationId: string },
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<undefined>(
      "/sync/commit-baseline",
      "POST",
      req,
      this.options,
    );
  }

  async disableSync(
    accessToken: string,
    req: { clearCloud: boolean },
  ): Promise<{ ok: true; value: { status: string; cleared: boolean } } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<{ status: string; cleared: boolean }>(
      "/sync/disable",
      "POST",
      req,
      this.options,
    );
  }

  /**
   * 上传单个文件（v0.4.1 改为后端流式中转）。
   *
   * 本地存储模式：POST /sync/objects/{id}/content，body=文件字节，参数走 query string。
   * 后端一次性完成落盘 + 版本元数据 + revision（等价原 presign+PUT+commit 三步）。
   * objectId 由客户端生成（obj_ 前缀 + 随机），mutationId 携带内容指纹保证幂等。
   */
  async uploadFile(
    accessToken: string,
    entry: LocalManifestEntry,
    content: ArrayBuffer,
    metadata?: { objectId: string; baseVersion: number; mutationId: string },
  ): Promise<{ ok: true; value: CommitObjectResponse } | { ok: false; error: SyncError }> {
    const objectId = metadata?.objectId ?? `obj_${crypto.randomUUID().replaceAll("-", "")}`;
    const mutationId = metadata?.mutationId ?? `upload:${objectId}:${entry.contentHash}`;
    const params = new URLSearchParams({
      path: entry.path,
      contentHash: entry.contentHash,
      size: String(entry.size),
      mutationId,
      operation: "UPLOAD",
      baseVersion: String(metadata?.baseVersion ?? 0),
    });
    if (entry.mediaType) {
      params.set("mediaType", entry.mediaType);
    }
    return syncAuthedRaw<CommitObjectResponse>(
      `/sync/objects/${encodeURIComponent(objectId)}/content?${params.toString()}`,
      "POST",
      content,
      this.options,
    );
  }

  // ===== v0.4.1 增量同步闭环（R-147/R-146/R-150）=====

  async getChanges(
    accessToken: string,
    cursor: number,
  ): Promise<{ ok: true; value: ChangesetResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<ChangesetResponse>(
      `/sync/changes?cursor=${cursor}`,
      "GET",
      null,
      this.options,
    );
  }

  async downloadContent(
    accessToken: string,
    objectId: string,
    versionNo?: number,
  ): Promise<{ ok: true; value: ArrayBuffer } | { ok: false; error: SyncError }> {
    const query = versionNo === undefined ? "" : `?versionNo=${versionNo}`;
    return syncAuthedDownload(
      `/sync/objects/${encodeURIComponent(objectId)}/content${query}`,
      this.options,
    );
  }

  async deleteObject(
    accessToken: string,
    objectId: string,
    req: { mutationId: string; path: string },
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    // DELETE 请求：syncAuthedRequest 只支持 GET/POST，用 fetch 直发（带信封解析）
    return this.deleteViaPost(objectId, req);
  }

  async ack(
    accessToken: string,
    cursor: number,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<undefined>(
      `/sync/ack?cursor=${cursor}`,
      "POST",
      null,
      this.options,
    );
  }

  async getQuota(
    accessToken: string,
  ): Promise<{ ok: true; value: QuotaInfo } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<QuotaInfo>(
      "/sync/quota",
      "GET",
      null,
      this.options,
    );
  }

  // ===== 里程碑 2：版本历史与回滚（R-153）+ 冲突处理（R-148/149/150）=====

  async listVersions(
    accessToken: string,
    objectId: string,
  ): Promise<{ ok: true; value: VersionHistoryResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<VersionHistoryResponse>(
      `/sync/objects/${encodeURIComponent(objectId)}/versions`,
      "GET",
      null,
      this.options,
    );
  }

  async rollback(
    accessToken: string,
    objectId: string,
    req: { targetVersionNo: number; mutationId: string },
  ): Promise<{ ok: true; value: VersionEntry } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<VersionEntry>(
      `/sync/objects/${encodeURIComponent(objectId)}/rollback`,
      "POST",
      req,
      this.options,
    );
  }

  async listConflicts(
    accessToken: string,
  ): Promise<{ ok: true; value: ConflictResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<ConflictResponse>(
      "/sync/conflicts",
      "GET",
      null,
      this.options,
    );
  }

  async resolveConflict(
    accessToken: string,
    conflictId: number,
    action: ConflictResolutionAction,
  ): Promise<{ ok: true; value: ConflictResolutionResponse } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<ConflictResolutionResponse>(
      `/sync/conflicts/${conflictId}/resolve`,
      "POST",
      { action },
      this.options,
    );
  }

  // ===== V9 空目录同步（完全同步）=====

  async upsertDir(
    accessToken: string,
    dirPath: string,
    mutationId: string,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<undefined>(
      "/sync/dirs",
      "PUT",
      { path: dirPath, mutationId },
      this.options,
    );
  }

  async deleteDir(
    accessToken: string,
    dirPath: string,
    mutationId: string,
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    return syncAuthedRequest<undefined>(
      "/sync/dirs",
      "DELETE",
      { path: dirPath, mutationId },
      this.options,
    );
  }

  /**
   * DELETE 端点：syncAuthedRequest 不支持 DELETE method，这里直接用 fetch 发 DELETE。
   * 响应仍是 JSON 信封，401 走单飞刷新重试。
   */
  private async deleteViaPost(
    objectId: string,
    req: { mutationId: string; path: string },
  ): Promise<{ ok: true; value: undefined } | { ok: false; error: SyncError }> {
    const baseUrl = this.options.baseUrl ?? resolveApiBase();
    const store = this.options.sessionStore;
    const session = store?.getSession() ?? null;
    if (session === null) {
      return { ok: false, error: { code: 40101, message: "请先登录后再使用云同步。" } };
    }
    const outcome = await this.rawDelete(baseUrl, objectId, req, session.accessToken);
    if (outcome.code === 40101 || outcome.code === 40102 || outcome.code === 40103) {
      if (store) {
        const retry = await refreshAccessTokenShared(store);
        if (retry) {
          return (await this.rawDelete(baseUrl, objectId, req, retry)).outcome;
        }
      }
    }
    return outcome.outcome;
  }

  private async rawDelete(
    baseUrl: string,
    objectId: string,
    req: { mutationId: string; path: string },
    token: string,
  ): Promise<{ code: number; outcome: { ok: true; value: undefined } | { ok: false; error: SyncError } }> {
    try {
      const response = await fetch(
        `${baseUrl}/sync/objects/${encodeURIComponent(objectId)}`,
        {
          method: "DELETE",
          headers: { Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
          body: JSON.stringify(req),
        },
      );
      const env = (await response.json()) as { code: number; message: string };
      if (env.code === 0) {
        return { code: 0, outcome: { ok: true, value: undefined } };
      }
      return { code: env.code, outcome: { ok: false, error: { code: env.code, message: env.message } } };
    } catch {
      return {
        code: 0,
        outcome: { ok: false, error: { code: 0, message: "无法连接到 LifeScale 服务，请检查网络后重试。" } },
      };
    }
  }
}
