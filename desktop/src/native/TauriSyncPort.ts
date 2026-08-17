import type { SyncLocalPort } from "../domain/ports";
import type { Result } from "../domain/errors";
import type { LocalFileInfo, LocalManifestEntry, SyncFileBaseline, SyncQueueEntry, SyncState } from "../domain/model";
import { callNative } from "./nativeBridge";

/**
 * Tauri 本地同步适配器（R-INF-210）：桥接 Rust sync 命令。
 *
 * 只承载本地能力：队列持久化、状态存取、活动仓库清单扫描。
 * 真正的云端传输由 HttpSyncPort 负责。
 *
 * 命令名与 src-tauri/src/sync.rs 的 #[tauri::command] 一一对应（snake_case）。
 */
export class TauriSyncPort implements SyncLocalPort {
  async setAccountScope(accountKey: string): Promise<Result<void>> {
    return callNative<void>("sync_set_account_scope_cmd", { accountKey });
  }

  async getState(vaultId: string): Promise<Result<SyncState>> {
    return callNative<SyncState>("sync_get_state_cmd", { vaultId });
  }

  async setState(vaultId: string, state: SyncState): Promise<Result<void>> {
    return callNative<void>("sync_set_state_cmd", { vaultId, state });
  }

  async scanLocalManifest(vaultId: string): Promise<Result<LocalManifestEntry[]>> {
    return callNative<LocalManifestEntry[]>("sync_scan_local_manifest_cmd", { vaultId });
  }

  async scanEmptyDirs(vaultId: string): Promise<Result<string[]>> {
    return callNative<string[]>("sync_scan_empty_dirs_cmd", { vaultId });
  }

  async enqueueChange(vaultId: string, entry: SyncQueueEntry): Promise<Result<void>> {
    return callNative<void>("sync_enqueue_change_cmd", { vaultId, entry });
  }

  async getPending(vaultId: string): Promise<Result<SyncQueueEntry[]>> {
    return callNative<SyncQueueEntry[]>("sync_get_pending_cmd", { vaultId });
  }

  async clearQueue(vaultId: string): Promise<Result<void>> {
    return callNative<void>("sync_clear_queue_cmd", { vaultId });
  }

  async readFileBytes(vaultId: string, relativePath: string): Promise<Result<Uint8Array>> {
    return callNative<number[]>("sync_read_file_cmd", { vaultId, relativePath: relativePath })
      .then((r) => {
        if (!r.ok) return r;
        return { ok: true, value: new Uint8Array(r.value) } as Result<Uint8Array>;
      });
  }

  async getFileInfo(vaultId: string, relativePath: string): Promise<Result<LocalFileInfo>> {
    return callNative<LocalFileInfo>("sync_get_file_info_cmd", { vaultId, relativePath });
  }

  async openInSystem(vaultId: string, relativePath: string): Promise<Result<void>> {
    return callNative<void>("sync_open_file_cmd", { vaultId, relativePath });
  }

  async markConfirmed(vaultId: string, mutationId: string): Promise<Result<void>> {
    return callNative<void>("sync_mark_confirmed_cmd", { vaultId, mutationId });
  }

  async markConflict(vaultId: string, mutationId: string, message: string): Promise<Result<void>> {
    return callNative<void>("sync_mark_conflict_cmd", { vaultId, mutationId, message });
  }

  async markRetry(vaultId: string, mutationId: string, message: string, nextRetryAt: string): Promise<Result<void>> {
    return callNative<void>("sync_mark_retry_cmd", { vaultId, mutationId, message, nextRetryAt });
  }

  async getBaseline(vaultId: string, path: string): Promise<Result<SyncFileBaseline | null>> {
    return callNative<SyncFileBaseline | null>("sync_get_baseline_cmd", { vaultId, path });
  }

  async listBaselines(vaultId: string): Promise<Result<SyncFileBaseline[]>> {
    return callNative<SyncFileBaseline[]>("sync_list_baselines_cmd", { vaultId });
  }

  async upsertBaseline(vaultId: string, baseline: SyncFileBaseline): Promise<Result<void>> {
    return callNative<void>("sync_upsert_baseline_cmd", { vaultId, baseline });
  }

  async moveBaseline(vaultId: string, previousPath: string, path: string): Promise<Result<void>> {
    return callNative<void>("sync_move_baseline_cmd", { vaultId, previousPath, path });
  }

  async removeBaseline(vaultId: string, path: string): Promise<Result<void>> {
    return callNative<void>("sync_remove_baseline_cmd", { vaultId, path });
  }

  async applyRemoteChange(
    vaultId: string,
    change: { kind: "UPSERT" | "DELETE" | "MOVE" | "DIR_UPSERT" | "DIR_DELETE"; path: string; previousPath?: string; contentBytes?: Uint8Array; contentHash?: string; mutationId: string },
  ): Promise<Result<{ path: string; contentHash?: string }>> {
    // Vec<u8> 经 JSON 传输：content_bytes 以 number[] 形式传给 Rust（serde 反序列化 Vec<u8>）
    const payload: Record<string, unknown> = {
      kind: change.kind,
      path: change.path,
      mutationId: change.mutationId,
    };
    if (change.previousPath) {
      payload.previousPath = change.previousPath;
    }
    if (change.contentBytes) {
      payload.contentBytes = Array.from(change.contentBytes);
    }
    if (change.contentHash) {
      payload.contentHash = change.contentHash;
    }
    return callNative<{ path: string; contentHash?: string }>("sync_apply_remote_change_cmd", {
      vaultId,
      change: payload,
    });
  }
}
