import type { Result } from "../domain/errors";
import type {
  DocumentRef,
  MarkdownDocument,
  SaveDocumentOutcome,
} from "../domain/model";
import type { MarkdownDocumentPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `MarkdownDocumentPort` adapter. Opens and saves raw `.md` bytes
 * anywhere under the vault root (knowledge notes, daily cards, reports). The
 * document `revision` is the file's mtime in milliseconds, so an external edit
 * between open and save surfaces as `{ kind: "external_conflict" }` rather
 * than a silent overwrite (G8). Source is written verbatim — no AST round-trip
 * — so unknown Markdown extensions survive unchanged (R-026).
 */
export class TauriMarkdownDocumentPort implements MarkdownDocumentPort {
  open(vaultId: string, ref: DocumentRef): Promise<Result<MarkdownDocument>> {
    return callNative("open_document_cmd", { input: { vaultId, ref } });
  }

  save(input: {
    vaultId: string;
    ref: DocumentRef;
    source: string;
    expectedRevision: number;
  }): Promise<Result<SaveDocumentOutcome>> {
    return callNative("save_document_cmd", { input });
  }
}
