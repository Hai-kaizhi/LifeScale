import type { Result } from "../domain/errors";
import type { DailyCardPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `DailyCardPort` adapter. Only `openOriginal` (open a daily card in
 * the OS-default editor) remains after R-100 removed the legacy
 * generate/update/resolve lifecycle over the workspace write channel.
 */
export class TauriCardPort implements DailyCardPort {
  openOriginal(artifactPath: string): Promise<Result<string>> {
    return callNative("open_original_cmd", { artifactPath });
  }
}
