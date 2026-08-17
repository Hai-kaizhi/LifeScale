import { err, ok, type Result } from "../domain/errors";
import type { Vault, VaultHistoryItem } from "../domain/model";
import type {
  DirectoryPurpose,
  FolderSelection,
  VaultPort,
} from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `VaultPort` adapter. Delegates each method to a Rust command
 * registered in `src-tauri/src/lib.rs`. Selection tokens and registry
 * persistence are owned by the Rust side; this layer only marshals arguments
 * and re-types rejections.
 */
export class TauriVaultPort implements VaultPort {
  selectDirectory(
    purpose: DirectoryPurpose,
  ): Promise<Result<FolderSelection | null>> {
    return callNative("select_vault_directory", { purpose });
  }

  create(input: {
    name: string;
    selectionToken: string;
  }): Promise<Result<Vault>> {
    return callNative("create_vault", { input });
  }

  open(selectionToken: string): Promise<Result<Vault>> {
    return callNative("open_vault", { selectionToken });
  }

  listHistory(): Promise<Result<VaultHistoryItem[]>> {
    return callNative("list_vault_history");
  }

  activateHistory(id: string): Promise<Result<Vault>> {
    return callNative("activate_vault_history", { id });
  }

  removeHistory(id: string): Promise<Result<void>> {
    return callNative<unknown>("remove_vault_history", { id }).then((result) =>
      result.ok ? ok(undefined) : err(result.error),
    );
  }

  getCurrent(): Promise<Result<Vault | null>> {
    return callNative("get_current_vault");
  }
}
