import { describe, expect, it, vi } from "vitest";
import type { SyncLocalPort, SyncPort } from "../../domain/ports";
import type { SyncQueueEntry } from "../../domain/model";
import { SyncRunner } from "./SyncRunner";

function queueEntry(): SyncQueueEntry {
  return {
    mutationId: "mutation-stable",
    path: "notes/a.md",
    operation: "UPLOAD",
    contentHash: "af63dc4c8601ec8c",
    size: 1,
    status: "PENDING",
    objectId: "obj-stable",
    baseVersion: 7,
    baselineHash: "old-hash",
  };
}

function dependencies(uploadResult: unknown, pending: SyncQueueEntry[] = [queueEntry()]) {
  const syncLocal = {
    getPending: vi.fn().mockResolvedValue({ ok: true, value: pending }),
    scanLocalManifest: vi.fn().mockResolvedValue({ ok: true, value: [] }),
    scanEmptyDirs: vi.fn().mockResolvedValue({ ok: true, value: [] }),
    listBaselines: vi.fn().mockResolvedValue({ ok: true, value: [] }),
    getBaseline: vi.fn().mockResolvedValue({ ok: true, value: null }),
    enqueueChange: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    readFileBytes: vi.fn().mockResolvedValue({ ok: true, value: new Uint8Array([97]) }),
    upsertBaseline: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    markConfirmed: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    markConflict: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    markRetry: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    getState: vi.fn().mockResolvedValue({ ok: true, value: { enabled: true, vaultId: "vault", cursor: "0" } }),
    setState: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
  } as unknown as SyncLocalPort;
  const syncPort = {
    uploadFile: vi.fn().mockResolvedValue(uploadResult),
    upsertDir: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    deleteDir: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    getChanges: vi.fn().mockResolvedValue({
      ok: true,
      value: { changes: [], sinceCursor: 0, nextCursor: 0, headRev: 0, hasMore: false },
    }),
    downloadContent: vi.fn().mockResolvedValue({ ok: true, value: new Uint8Array([1]) }),
    ack: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
    getQuota: vi.fn().mockResolvedValue({ ok: true, value: { usedBytes: 1, limitBytes: 100 } }),
    listConflicts: vi.fn().mockResolvedValue({ ok: true, value: { conflicts: [] } }),
  } as unknown as SyncPort;
  return { syncLocal, syncPort };
}

describe("SyncRunner stable upload protocol", () => {
  it("reuses objectId, baseVersion and mutationId and confirms after commit", async () => {
    const deps = dependencies({
      ok: true,
      value: { objectId: "obj-stable", versionNo: 8, contentHash: "af63dc4c8601ec8c" },
    });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    expect(await runner.runOnce()).toBe(true);
    expect(deps.syncPort.uploadFile).toHaveBeenCalledWith(
      "token",
      expect.objectContaining({ path: "notes/a.md" }),
      expect.any(ArrayBuffer),
      { objectId: "obj-stable", baseVersion: 7, mutationId: "mutation-stable" },
    );
    expect(deps.syncLocal.markConfirmed).toHaveBeenCalledWith("vault", "mutation-stable");
    expect(deps.syncLocal.upsertBaseline).toHaveBeenCalledWith("vault", expect.objectContaining({
      objectId: "obj-stable", serverVersion: 8,
    }));
  });

  it("marks only the file as conflict when the server rejects a stale baseline", async () => {
    const deps = dependencies({ ok: false, error: { code: 40924, message: "文件冲突" } });
    vi.mocked(deps.syncPort.listConflicts).mockResolvedValue({
      ok: true,
      value: {
        conflicts: [{
          id: 1, path: "notes/a.md", conflictType: "CONTENT", baselineVersion: 7,
          localVersion: null, remoteVersion: 8, objectId: "obj-stable",
          allowedActions: ["OVERWRITE", "SAVE_AS"], gmtCreate: "2026-08-10T22:00:00",
        }],
      },
    });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    expect(await runner.runOnce()).toBe(true);
    expect(deps.syncLocal.markConflict).toHaveBeenCalledWith("vault", "mutation-stable", "文件冲突");
    expect(runner.getStatus().phase).toBe("conflict-pending");
  });

  it("uploads an empty-directory tombstone instead of treating it as a file delete", async () => {
    const entry: SyncQueueEntry = {
      mutationId: "dir-delete-stable",
      path: "legacy/empty/",
      operation: "DIR_DELETE",
      contentHash: "",
      size: 0,
      status: "PENDING",
    };
    const deps = dependencies({ ok: true, value: undefined }, [entry]);
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    expect(await runner.runOnce()).toBe(true);
    expect(deps.syncPort.deleteDir).toHaveBeenCalledWith("token", "legacy/empty/", "dir-delete-stable");
    expect(deps.syncLocal.markConfirmed).toHaveBeenCalledWith("vault", "dir-delete-stable");
    expect(deps.syncPort.uploadFile).not.toHaveBeenCalled();
  });

  it("repairs a missed watcher delete by comparing local manifest with baselines", async () => {
    const deps = dependencies({ ok: true, value: undefined }, []);
    vi.mocked(deps.syncLocal.listBaselines).mockResolvedValue({
      ok: true,
      value: [{
        normalizedPath: "attachments/old.bin",
        objectId: "obj-old",
        serverVersion: 4,
        baselineHash: "old-hash",
        lastSourceDeviceId: "",
      }],
    });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    await runner.runOnce();

    expect(deps.syncLocal.enqueueChange).toHaveBeenCalledWith("vault", expect.objectContaining({
      path: "attachments/old.bin",
      operation: "DELETE",
      objectId: "obj-old",
      baseVersion: 4,
    }));
  });

  it("uses stable identities when the same unsynced file is reconciled again", async () => {
    const deps = dependencies({ ok: true, value: undefined }, []);
    vi.mocked(deps.syncLocal.scanLocalManifest).mockResolvedValue({
      ok: true,
      value: [{
        path: "attachments/new.bin",
        contentHash: "0123456789abcdef",
        size: 4,
        mediaType: "application/octet-stream",
        deleted: false,
      }],
    });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    await runner.runOnce();
    await runner.runOnce();

    const first = vi.mocked(deps.syncLocal.enqueueChange).mock.calls[0]![1];
    const second = vi.mocked(deps.syncLocal.enqueueChange).mock.calls[1]![1];
    expect(second.mutationId).toBe(first.mutationId);
    expect(second.objectId).toBe(first.objectId);
  });

  it("cancels an upload when a never-synced local file was already deleted", async () => {
    const ghost: SyncQueueEntry = {
      mutationId: "new-file-upload",
      path: "drafts/removed.md",
      operation: "UPLOAD",
      contentHash: "removed-hash",
      size: 7,
      status: "PENDING",
      objectId: "obj-local",
      baseVersion: 0,
      baselineHash: "",
    };
    const deps = dependencies({ ok: true, value: undefined }, []);
    vi.mocked(deps.syncLocal.getPending)
      .mockResolvedValueOnce({ ok: true, value: [ghost] })
      .mockResolvedValueOnce({ ok: true, value: [] });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    await runner.runOnce();

    expect(deps.syncLocal.markConfirmed).toHaveBeenCalledWith("vault", "new-file-upload");
    expect(deps.syncPort.uploadFile).not.toHaveBeenCalled();
  });
});

describe("SyncRunner auto-recovery (R3/R4/R6)", () => {
  it("returns false when no access token is present (no fake success)", async () => {
    const deps = dependencies({ ok: true, value: undefined });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => null, getVaultId: () => "vault" });

    expect(await runner.runOnce()).toBe(false);
    expect(deps.syncPort.uploadFile).not.toHaveBeenCalled();
    expect(deps.syncPort.getChanges).not.toHaveBeenCalled();
  });

  it("still pulls remote changes when an upload fails (R3)", async () => {
    const deps = dependencies({ ok: false, error: { code: 500, message: "上传失败" } });
    vi.mocked(deps.syncPort.getChanges).mockResolvedValue({
      ok: true,
      value: { changes: [], sinceCursor: 0, nextCursor: 5, headRev: 5, hasMore: false },
    });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    await runner.runOnce();

    // 上传失败不再跳过拉取
    expect(deps.syncPort.getChanges).toHaveBeenCalled();
    // 错误可见且不进入成功清错路径
    expect(runner.getStatus().lastError).toBe("上传失败");
    expect(runner.getStatus().phase).toBe("error-retryable");
    runner.stop();
  });

  it("skips a change after 3 consecutive failures and advances the cursor (R4)", async () => {
    const deps = dependencies({ ok: true, value: undefined }, []);
    vi.mocked(deps.syncLocal.getPending).mockResolvedValue({ ok: true, value: [] });
    vi.mocked(deps.syncLocal.getBaseline).mockResolvedValue({ ok: true, value: null });
    // 本地读不到内容 → 走下载应用路径（跳过 preserveLocalCandidate 上传分支）
    vi.mocked(deps.syncLocal.readFileBytes).mockResolvedValue({
      ok: false,
      error: {
        code: "knowledge_read_failed",
        message: "本地文件不存在",
        title: "读取失败",
        nextAction: "retry",
        retryable: true,
      },
    });
    vi.mocked(deps.syncPort.getChanges).mockResolvedValue({
      ok: true,
      value: {
        changes: [{
          rev: 10, kind: "UPSERT", objectId: "obj-remote", versionNo: 5,
          path: "notes/b.md", contentHash: "remote-hash", size: 9,
          sourceDeviceId: null, previousPath: null,
        }],
        sinceCursor: 0, nextCursor: 10, headRev: 10, hasMore: false,
      },
    });
    vi.mocked(deps.syncPort.downloadContent).mockResolvedValue({
      ok: false, error: { code: 500, message: "下载失败" },
    });
    const runner = new SyncRunner({ ...deps, getAccessToken: () => "token", getVaultId: () => "vault" });

    await runner.runOnce(); // 第 1 次失败：游标不推进
    expect(deps.syncPort.ack).not.toHaveBeenCalled();
    await runner.runOnce(); // 第 2 次失败
    expect(deps.syncPort.ack).not.toHaveBeenCalled();
    await runner.runOnce(); // 第 3 次 → 跳过并推进游标

    expect(deps.syncPort.ack).toHaveBeenCalledWith("token", 10);
    expect(runner.getStatus().lastError).toContain("已跳过");
    runner.stop();
  });
});
