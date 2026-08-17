import { listen, type UnlistenFn } from "@tauri-apps/api/event";
import type { Result } from "../domain/errors";
import type { FileChange, WatchStatus } from "../domain/model";
import type { FileWatchPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `FileWatchPort` adapter. Status is fetched from the Rust watcher
 * state; change events arrive over the Tauri event bus (`lifescale://file-change`).
 * Per PRD R-INF-003, watcher failures are never blocking — they surface only as
 * a degraded `WatchStatus` that the UI shows as a non-blocking banner.
 */
export class TauriFileWatchPort implements FileWatchPort {
  getStatus(): Promise<Result<WatchStatus>> {
    return callNative("get_watch_status");
  }

  /**
   * Subscribe to file-change events. Synchronous per the port contract: returns
   * an unsubscribe function immediately and invokes `listener` on each native
   * change event. The native layer already filters to `.md` files inside the
   * current vault.
   */
  subscribe(listener: (change: FileChange) => void): () => void {
    let active = true;
    let cleanup: UnlistenFn | null = null;
    // `listen` is async; we attach it without blocking the caller. Events that
    // arrive before the listener is wired are dropped (acceptable: the UI only
    // uses the event as a "refresh hint").
    void listen<FileChange>("lifescale://file-change", (event) => {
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
        // A failed subscription is non-fatal; the UI keeps working without
        // live-change notifications.
      });
    return () => {
      active = false;
      cleanup?.();
    };
  }
}
