import { describe, expect, it, vi } from "vitest";
import type { SyncLocalPort, SyncPort } from "../../domain/ports";
import { repairScopedSyncCache } from "./SyncRunnerContext";

describe("repairScopedSyncCache", () => {
  it("restores cloud-only files and keeps differing local content for conflict registration", async () => {
    const applyRemoteChange = vi.fn().mockResolvedValue({ ok: true, value: { path: "ok" } });
    const upsertBaseline = vi.fn().mockResolvedValue({ ok: true, value: undefined });
    const setState = vi.fn().mockResolvedValue({ ok: true, value: undefined });
    const syncLocal = {
      scanLocalManifest: vi.fn().mockResolvedValue({ ok: true, value: [
        { path: "notes/a.md", contentHash: "local-different", size: 3, mediaType: "text/markdown", deleted: false },
      ] }),
      applyRemoteChange,
      upsertBaseline,
      setState,
    } as unknown as SyncLocalPort;
    const syncPort = {
      getManifest: vi.fn().mockResolvedValue({ ok: true, value: {
        headRev: 9,
        files: [
          { objectId: "obj_a", versionNo: 2, path: "notes/a.md", contentHash: "remote-a", size: 4, mediaType: "text/markdown", sourceDeviceId: "phone" },
          { objectId: "obj_b", versionNo: 1, path: "files/b.bin", contentHash: "remote-b", size: 2, mediaType: "application/octet-stream", sourceDeviceId: "phone" },
        ],
        directories: ["empty/"],
      } }),
      downloadContent: vi.fn().mockResolvedValue({ ok: true, value: new Uint8Array([1, 2]).buffer }),
    } as unknown as SyncPort;

    const state = await repairScopedSyncCache(syncLocal, syncPort, "token", "local-vault");

    expect(state).toEqual({ enabled: true, vaultId: "local-vault", cursor: "9" });
    expect(syncPort.downloadContent).toHaveBeenCalledTimes(1);
    expect(applyRemoteChange).not.toHaveBeenCalledWith(expect.objectContaining({ path: "notes/a.md" }));
    expect(upsertBaseline).toHaveBeenCalledTimes(2);
    expect(setState).toHaveBeenCalledWith("local-vault", state);
  });
});
