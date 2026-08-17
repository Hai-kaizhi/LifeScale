import type { AccountError } from "./model";

export type CapabilityErrorCode =
  | "unsupported_platform"
  | "missing_resource"
  | "window_start_failed"
  | "corrupt_config"
  | "vault_missing"
  | "vault_unreadable"
  | "vault_not_writable"
  | "vault_name_invalid"
  | "vault_target_exists"
  | "vault_selection_expired"
  | "vault_init_failed"
  | "vault_name_conflict"
  | "vault_registry_failed"
  | "storage_recovered"
  | "storage_unrecoverable"
  | "storage_init_failed"
  | "save_failed"
  | "stale_entity"
  | "workspace_load_failed"
  | "record_invalid"
  | "record_write_failed"
  | "card_read_failed"
  | "card_structure_missing"
  | "card_structure_duplicate"
  | "card_structure_order"
  | "card_generate_failed"
  | "card_missing"
  | "card_write_denied"
  | "disk_full"
  | "card_verify_failed"
  | "card_conflict"
  | "watch_permission_denied"
  | "watch_interrupted"
  | "knowledge_read_failed"
  | "knowledge_path_invalid"
  | "knowledge_name_conflict"
  | "knowledge_write_failed"
  | "knowledge_layout_write_failed"
  | "document_read_failed"
  | "document_write_failed"
  | "document_external_conflict"
  | "document_roundtrip_unsafe"
  | "review_source_incomplete"
  | "report_no_records"
  | "report_write_failed"
  | "capability_not_ready"
  | "search_index_unavailable"
  | "search_index_building"
  | "search_query_failed"
  | "sync_engine_failed";

export interface CapabilityError {
  code: CapabilityErrorCode;
  title: string;
  message: string;
  nextAction: string;
  retryable: boolean;
}

export type Result<T> =
  | { ok: true; value: T }
  | { ok: false; error: CapabilityError };

export function ok<T>(value: T): Result<T> {
  return { ok: true, value };
}

export function err<T>(error: CapabilityError): Result<T> {
  return { ok: false, error };
}

/**
 * Result variant for the account domain. Local capability errors are
 * `CapabilityError` (string code), but the account backend returns a numeric
 * `{code, message}` envelope, so registration ports need a parallel type that
 * carries an `AccountError` on the failure branch.
 */
export type AccountResult<T> =
  | { ok: true; value: T }
  | { ok: false; error: AccountError };

export function okAccount<T>(value: T): AccountResult<T> {
  return { ok: true, value };
}

export function errAccount<T>(error: AccountError): AccountResult<T> {
  return { ok: false, error };
}
