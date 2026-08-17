import { invoke } from "@tauri-apps/api/core";
import {
  err,
  ok,
  type CapabilityError,
  type CapabilityErrorCode,
  type Result,
} from "../domain/errors";

/**
 * The complete bridge-validated error-code set. It MUST stay in lock-step with
 * the `CapabilityError` variants constructed on the Rust side
 * (`src-tauri/src/error.rs`). Any code returned by Rust that is not listed
 * here is masked as `vault_init_failed` by `nativeFailure` so the UI never
 * receives an untyped code.
 */
export const KNOWN_ERROR_CODES: ReadonlySet<CapabilityErrorCode> = new Set<
  CapabilityErrorCode
>([
  "unsupported_platform",
  "missing_resource",
  "window_start_failed",
  "corrupt_config",
  "vault_missing",
  "vault_unreadable",
  "vault_not_writable",
  "vault_name_invalid",
  "vault_target_exists",
  "vault_selection_expired",
  "vault_init_failed",
  "vault_name_conflict",
  "vault_registry_failed",
  "storage_recovered",
  "storage_unrecoverable",
  "storage_init_failed",
  "save_failed",
  "stale_entity",
  "workspace_load_failed",
  "record_invalid",
  "record_write_failed",
  "card_read_failed",
  "card_structure_missing",
  "card_structure_duplicate",
  "card_structure_order",
  "card_generate_failed",
  "card_missing",
  "card_write_denied",
  "disk_full",
  "card_verify_failed",
  "card_conflict",
  "watch_permission_denied",
  "watch_interrupted",
  "knowledge_read_failed",
  "knowledge_path_invalid",
  "knowledge_name_conflict",
  "knowledge_write_failed",
  "knowledge_layout_write_failed",
  "document_read_failed",
  "document_write_failed",
  "document_external_conflict",
  "document_roundtrip_unsafe",
  "review_source_incomplete",
  "report_no_records",
  "report_write_failed",
  "capability_not_ready",
  "search_index_unavailable",
  "search_index_building",
  "search_query_failed",
  "sync_engine_failed",
]);

export function isCapabilityError(value: unknown): value is CapabilityError {
  if (typeof value !== "object" || value === null) {
    return false;
  }
  const candidate = value as Partial<CapabilityError>;
  return (
    typeof candidate.code === "string" &&
    KNOWN_ERROR_CODES.has(candidate.code) &&
    typeof candidate.title === "string" &&
    typeof candidate.message === "string" &&
    typeof candidate.nextAction === "string" &&
    typeof candidate.retryable === "boolean"
  );
}

/**
 * Translate an opaque native rejection into a typed `CapabilityError`. Codes
 * the bridge does not recognise fall back to `vault_init_failed` so the UI can
 * always render an actionable message.
 */
export function nativeFailure(value: unknown): CapabilityError {
  if (isCapabilityError(value)) {
    return value;
  }
  return {
    code: "vault_init_failed",
    title: "本地能力调用失败",
    message: "桌面原生能力没有返回可识别的结果。",
    nextAction: "请重试；如仍失败，请重新启动 LifeScale。",
    retryable: true,
  };
}

/**
 * Invoke a Tauri command and fold its rejection into a typed `Result`. Every
 * production adapter goes through this single chokepoint so error semantics
 * stay consistent across ports.
 */
export async function callNative<T>(
  command: string,
  argumentsValue?: Record<string, unknown>,
): Promise<Result<T>> {
  try {
    return ok(await invoke<T>(command, argumentsValue));
  } catch (error: unknown) {
    return err(nativeFailure(error));
  }
}

/** Returns `true` only when running inside the real Tauri shell. */
export function isTauriRuntime(): boolean {
  return "__TAURI_INTERNALS__" in window;
}
