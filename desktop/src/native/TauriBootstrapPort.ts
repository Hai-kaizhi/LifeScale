import type { CapabilityError, Result } from "../domain/errors";
import type { Vault } from "../domain/model";
import type { BootstrapPort, StartupDestination } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `BootstrapPort` adapter. Delegates to `inspect_startup`, which
 * runs the platform/resource check, reads the vault registry, and probes the
 * SQLite work-state for the RINF005-3 recovery path.
 *
 * The Rust side returns a `{ kind: "setup" | "workspace" | "blocked", ... }`
 * payload that already matches the TS `StartupDestination` union (camelCase
 * fields, `vault`/`recoveryNotice`/`notice`/`error`). We normalise the
 * `workspace` vault object into the domain `Vault` shape for parity with the
 * rest of the UI.
 */
export class TauriBootstrapPort implements BootstrapPort {
  async inspect(): Promise<Result<StartupDestination>> {
    const result = await callNative<RawStartupDestination>("inspect_startup");
    if (!result.ok) {
      return result;
    }
    return { ok: true, value: normalise(result.value) };
  }
}

/** Raw payload shape returned by the Rust `inspect_startup` command. */
type RawStartupDestination =
  | { kind: "setup"; notice: CapabilityError | null }
  | {
      kind: "workspace";
      vault: { id: string; name: string; path: string };
      recoveryNotice: string | null;
    }
  | { kind: "blocked"; error: CapabilityError };

function normalise(raw: RawStartupDestination): StartupDestination {
  switch (raw.kind) {
    case "setup":
      return { kind: "setup", notice: raw.notice };
    case "workspace":
      return {
        kind: "workspace",
        vault: raw.vault as Vault,
        recoveryNotice: raw.recoveryNotice,
      };
    case "blocked":
      return { kind: "blocked", error: raw.error };
  }
}
