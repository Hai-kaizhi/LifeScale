import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import type { Result } from "../domain/errors";
import type {
  OpenOriginalOutcome,
  SearchHit,
  SearchIndexStatus,
  SearchStatusEvent,
} from "../domain/model";
import type { SearchPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `SearchPort` adapter. Status is fetched from the Rust index
 * state; live lifecycle changes arrive over the Tauri event bus
 * (`lifescale://search-status`). Per PRD R-023, index failures never block the
 * app — they surface as a degraded `SearchIndexStatus` that the UI shows as a
 * non-blocking notice with a rebuild entry.
 */
export class TauriSearchPort implements SearchPort {
  getStatus(vaultId: string): Promise<Result<SearchIndexStatus>> {
    return callNative("search_get_status_cmd", { input: { vaultId } });
  }

  search(input: {
    vaultId: string;
    keyword: string;
    limit?: number;
  }): Promise<Result<SearchHit[]>> {
    return callNative("search_query_cmd", { input });
  }

  rebuildIndex(vaultId: string): Promise<Result<SearchIndexStatus>> {
    return callNative("search_rebuild_cmd", { input: { vaultId } });
  }

  openOriginal(input: {
    vaultId: string;
    relativePath: string;
    matchSnippet?: string;
  }): Promise<Result<OpenOriginalOutcome>> {
    return callNative("search_open_original_cmd", { input });
  }

  /**
   * Subscribe to index-status changes. Synchronous per the port contract:
   * returns an unsubscribe function immediately and invokes `listener` on each
   * native status event. A failed subscription is non-fatal; the UI keeps
   * working (it polls `getStatus` on entry as a fallback).
   */
  subscribe(listener: (event: SearchStatusEvent) => void): () => void {
    let active = true;
    let cleanup: UnlistenFn | null = null;
    void listen<SearchStatusEvent>("lifescale://search-status", (event) => {
      if (active) {
        listener(event.payload);
      }
    })
      .then((unlisten) => {
        if (!active) {
          unlisten();
        } else {
          cleanup = unlisten;
        }
      })
      .catch(() => {
        // Non-fatal: the UI falls back to explicit getStatus() calls.
      });
    return () => {
      active = false;
      cleanup?.();
    };
  }
}
