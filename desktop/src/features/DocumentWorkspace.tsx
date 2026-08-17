import {
  ArrowLeft,
  Code2,
  History,
  LoaderCircle,
  RefreshCw,
  Rows3,
  ShieldAlert,
} from "lucide-react";
import {
  lazy,
  Suspense,
  useCallback,
  useEffect,
  useRef,
  useState,
} from "react";
import { useServices } from "../app/ServicesContext";
import type { CapabilityError } from "../domain/errors";
import type {
  DocumentRef,
  FileFingerprint,
  MarkdownDocument,
  SaveDocumentOutcome,
} from "../domain/model";
import { Button, ErrorBanner, Modal, Notice } from "../shared/ui";
import { useSyncRunner } from "./sync/SyncRunnerContext";
import styles from "./v011.module.css";

const MilkdownEditor = lazy(() => import("./MilkdownEditor"));
const VersionHistoryDialog = lazy(() => import("./sync/VersionHistoryDialog"));

/** Normalize a vault-relative path for case-/slash-insensitive comparison
 * (watcher events may arrive with either separator). */
function sameDocPath(a: string, b: string): boolean {
  return a.replaceAll("\\", "/") === b.replaceAll("\\", "/");
}

function sameFingerprint(
  left: FileFingerprint | undefined,
  right: FileFingerprint | null | undefined,
): boolean {
  return left !== undefined && right != null && left.contentHash === right.contentHash;
}

function createMutationId(): string {
  return typeof globalThis.crypto.randomUUID === "function"
    ? globalThis.crypto.randomUUID()
    : `edit-${Date.now()}-${Math.random()}`;
}

type EditorMode = "wysiwyg" | "source";
type SaveState = "saved" | "dirty" | "saving" | "failed" | "conflict" | "unsafe";

interface DocumentWorkspaceProps {
  vaultId: string;
  documentRef: DocumentRef;
  onBack: () => void;
  onOpenDocument: (ref: DocumentRef) => void;
}

export function DocumentWorkspace({
  documentRef,
  onBack,
  onOpenDocument,
  vaultId,
}: DocumentWorkspaceProps): JSX.Element {
  const { documents, knowledge, watch, sync, syncLocal } = useServices();
  const syncContext = useSyncRunner();
  const [document, setDocument] = useState<MarkdownDocument | null>(null);
  const [source, setSource] = useState("");
  const [savedSource, setSavedSource] = useState("");
  const [mode, setMode] = useState<EditorMode>("wysiwyg");
  const [saveState, setSaveState] = useState<SaveState>("saved");
  const [error, setError] = useState<CapabilityError | null>(null);
  const [editingTitle, setEditingTitle] = useState(false);
  const [titleDraft, setTitleDraft] = useState("");
  const [titleValidation, setTitleValidation] = useState("");
  const [titleBusy, setTitleBusy] = useState(false);
  const [conflictDocument, setConflictDocument] =
    useState<MarkdownDocument | null>(null);
  const [conflictDialogOpen, setConflictDialogOpen] = useState(false);
  const [historyOpen, setHistoryOpen] = useState(false);
  const sourceRef = useRef("");
  const savedSourceRef = useRef("");
  const revisionRef = useRef(0);
  const saveTaskRef = useRef<Promise<boolean> | null>(null);
  const mountedRef = useRef(true);
  const fingerprintRef = useRef<FileFingerprint | undefined>(undefined);
  const savePausedRef = useRef(false);
  const sourceTextareaRef = useRef<HTMLTextAreaElement>(null);
  const externalUndoRef = useRef<string | null>(null);

  const applyDocument = useCallback((nextDocument: MarkdownDocument): void => {
    const textarea = sourceTextareaRef.current;
    const restoreSelection =
      textarea !== null && globalThis.document.activeElement === textarea
        ? {
            start: textarea.selectionStart,
            end: textarea.selectionEnd,
            direction: textarea.selectionDirection,
            scrollTop: textarea.scrollTop,
          }
        : null;
    setDocument(nextDocument);
    setSource(nextDocument.source);
    setSavedSource(nextDocument.source);
    sourceRef.current = nextDocument.source;
    savedSourceRef.current = nextDocument.source;
    revisionRef.current = nextDocument.revision;
    fingerprintRef.current = nextDocument.fingerprint;
    setMode(nextDocument.modePolicy === "source_required" ? "source" : "wysiwyg");
    setSaveState("saved");
    setEditingTitle(false);
    setTitleDraft(nextDocument.title);
    setTitleValidation("");
    setError(null);
    savePausedRef.current = false;
    if (restoreSelection !== null) {
      requestAnimationFrame(() => {
        const current = sourceTextareaRef.current;
        if (current === null) {
          return;
        }
        const length = current.value.length;
        current.focus();
        current.setSelectionRange(
          Math.min(restoreSelection.start, length),
          Math.min(restoreSelection.end, length),
          restoreSelection.direction,
        );
        current.scrollTop = restoreSelection.scrollTop;
      });
    }
  }, []);

  const load = useCallback(async (): Promise<void> => {
    setDocument(null);
    setError(null);
    const result = await documents.open(vaultId, documentRef);
    if (!result.ok) {
      setError(result.error);
      return;
    }
    applyDocument(result.value);
    setConflictDocument(null);
    setConflictDialogOpen(false);
  }, [applyDocument, documentRef, documents, vaultId]);

  useEffect(() => {
    mountedRef.current = true;
    void load();
    return () => {
      mountedRef.current = false;
    };
  }, [load]);

  // The .md file is the single source of truth. When an external editor
  // (Obsidian, VS Code, …) changes the file currently open here, reload so the
  // view reflects disk — instead of freezing on the stale in-memory copy.
  const refreshFromDiskRef = useRef<() => Promise<void>>(() => Promise.resolve());
  refreshFromDiskRef.current = async () => {
    const result = await documents.open(vaultId, documentRef);
    if (!result.ok || !mountedRef.current) {
      if (!result.ok) {
        setError(result.error);
      }
      return;
    }
    const diskDocument = result.value;
    if (
      sameFingerprint(fingerprintRef.current, diskDocument.fingerprint) ||
      diskDocument.source === savedSourceRef.current
    ) {
      setDocument(diskDocument);
      revisionRef.current = diskDocument.revision;
      fingerprintRef.current = diskDocument.fingerprint;
      return;
    }
    if (sourceRef.current !== savedSourceRef.current || saveTaskRef.current !== null) {
      savePausedRef.current = true;
      setConflictDocument(diskDocument);
      setConflictDialogOpen(true);
      setSaveState("conflict");
      return;
    }
    externalUndoRef.current = sourceRef.current;
    applyDocument(diskDocument);
  };
  useEffect(() => {
    const unsubscribe = watch.subscribe((change) => {
      if (!sameDocPath(change.path, documentRef.path)) {
        return;
      }
      if (
        change.origin === "lifescale" ||
        sameFingerprint(fingerprintRef.current, change.fingerprint)
      ) {
        return;
      }
      void refreshFromDiskRef.current();
    });
    return () => {
      unsubscribe();
    };
  }, [documentRef.path, watch]);

  const saveNow = useCallback(async (): Promise<boolean> => {
    if (savePausedRef.current) {
      return false;
    }
    const activeTask = saveTaskRef.current;
    if (activeTask !== null) {
      return activeTask;
    }
    const current = sourceRef.current;
    if (document === null || current === savedSourceRef.current) {
      return true;
    }

    const task = (async (): Promise<boolean> => {
      setSaveState("saving");
      const expectedFingerprint = fingerprintRef.current;
      const result = await documents.save({
        vaultId,
        ref: document.ref,
        source: current,
        expectedRevision: revisionRef.current,
        ...(expectedFingerprint === undefined ? {} : { expectedFingerprint }),
        mutationId: createMutationId(),
      });
      if (!mountedRef.current) {
        return false;
      }
      if (!result.ok) {
        setError(result.error);
        setSaveState("failed");
        return false;
      }
      handleSaveOutcome(result.value, current);
      return result.value.kind === "saved";
    })();
    saveTaskRef.current = task;
    const saved = await task;
    if (saveTaskRef.current === task) {
      saveTaskRef.current = null;
    }
    if (saved && sourceRef.current !== current) {
      queueMicrotask(() => void saveNow());
    }
    return saved;
  }, [document, documents, vaultId]);

  function handleSaveOutcome(outcome: SaveDocumentOutcome, captured: string): void {
    if (outcome.kind === "saved") {
      revisionRef.current = outcome.document.revision;
      fingerprintRef.current = outcome.document.fingerprint;
      setDocument(outcome.document);
      setSavedSource(captured);
      savedSourceRef.current = captured;
      setError(null);
      setSaveState(sourceRef.current === captured ? "saved" : "dirty");
    } else if (outcome.kind === "external_conflict") {
      setSaveState("conflict");
      savePausedRef.current = true;
      setConflictDocument(outcome.diskDocument);
      setConflictDialogOpen(true);
    } else {
      setSaveState("unsafe");
    }
  }

  useEffect(() => {
    if (document === null || source === savedSource || savePausedRef.current) {
      return undefined;
    }
    setSaveState("dirty");
    const timer = window.setTimeout(() => {
      void saveNow();
    }, 500);
    return () => { window.clearTimeout(timer); };
  }, [document, saveNow, savedSource, source]);

  async function openRelativeLink(href: string): Promise<void> {
    if (document === null) {
      return;
    }
    const result = await knowledge.resolveLink({
      vaultId,
      sourcePath: document.ref.path,
      href,
    });
    if (!result.ok) {
      setError(result.error);
      return;
    }
    onOpenDocument(result.value);
  }

  function reloadConflictVersion(): void {
    if (conflictDocument === null) {
      return;
    }
    externalUndoRef.current = sourceRef.current;
    applyDocument(conflictDocument);
    setConflictDocument(null);
    setConflictDialogOpen(false);
  }

  function keepCurrentDraft(): void {
    savePausedRef.current = true;
    setConflictDialogOpen(false);
    setSaveState("conflict");
  }

  function overwriteConflictVersion(): void {
    if (conflictDocument === null) {
      return;
    }
    revisionRef.current = conflictDocument.revision;
    fingerprintRef.current = conflictDocument.fingerprint;
    savedSourceRef.current = conflictDocument.source;
    setSavedSource(conflictDocument.source);
    setDocument(conflictDocument);
    setConflictDocument(null);
    setConflictDialogOpen(false);
    savePausedRef.current = false;
    queueMicrotask(() => void saveNow());
  }

  function beginTitleEdit(): void {
    if (document?.ref.kind !== "knowledge_note") {
      return;
    }
    setTitleDraft(document.title);
    setTitleValidation("");
    setEditingTitle(true);
  }

  async function submitTitleRename(): Promise<void> {
    if (
      document === null ||
      document.ref.kind !== "knowledge_note" ||
      titleBusy
    ) {
      return;
    }
    const nextTitle = titleDraft.trim();
    if (nextTitle.length === 0) {
      setTitleValidation("标题不能为空");
      return;
    }
    const hasControlCharacter = Array.from(nextTitle).some(
      (character) => character.charCodeAt(0) < 32,
    );
    if (hasControlCharacter || /[<>:"/\\|?*]/u.test(nextTitle)) {
      setTitleValidation("标题不能包含 < > : \" / \\ | ? *");
      return;
    }
    if (nextTitle.replace(/\.md$/iu, "") === document.title) {
      setEditingTitle(false);
      return;
    }

    setTitleBusy(true);
    setTitleValidation("");
    let contentSaved = true;
    for (
      let attempt = 0;
      attempt < 3 && sourceRef.current !== savedSourceRef.current;
      attempt += 1
    ) {
      contentSaved = await saveNow();
      if (!contentSaved) {
        break;
      }
    }
    if (!contentSaved || sourceRef.current !== savedSourceRef.current) {
      setTitleBusy(false);
      setTitleValidation("请先处理正文保存问题，再重命名");
      return;
    }
    const tree = await knowledge.loadTree(vaultId);
    if (!tree.ok) {
      setTitleBusy(false);
      setError(tree.error);
      return;
    }
    const renamed = await knowledge.rename({
      vaultId,
      path: document.ref.path,
      name: nextTitle,
      expectedRevision: tree.value.revision,
    });
    setTitleBusy(false);
    if (!renamed.ok) {
      setError(renamed.error);
      return;
    }
    setEditingTitle(false);
    setError(null);
    onOpenDocument({
      ...document.ref,
      path: renamed.value.selectedPath,
    });
  }

  if (document === null) {
    return (
      <div className={styles.documentWorkspace}>
        {error === null ? (
          <div className={styles.knowledgeLoading}>
            <LoaderCircle aria-hidden="true" /> 正在打开文档…
          </div>
        ) : (
          <ErrorBanner error={error} onRetry={() => void load()} />
        )}
      </div>
    );
  }

  return (
    <section className={styles.documentWorkspace}>
      <header className={styles.documentHeader}>
        <Button
          aria-label="返回"
          className={styles.documentBackButton}
          onClick={() => {
            void saveNow();
            onBack();
          }}
          variant="ghost"
        >
          <ArrowLeft aria-hidden="true" />
        </Button>
        <div className={styles.documentIdentity}>
          {editingTitle ? (
            <>
              <input
                aria-label="笔记标题"
                aria-invalid={titleValidation.length > 0}
                autoFocus
                className={styles.documentTitleInput}
                disabled={titleBusy}
                onBlur={() => {
                  void submitTitleRename();
                }}
                onChange={(event) => {
                  setTitleDraft(event.target.value);
                  setTitleValidation("");
                }}
                onFocus={(event) => {
                  event.currentTarget.select();
                }}
                onKeyDown={(event) => {
                  if (event.key === "Enter") {
                    event.preventDefault();
                    event.currentTarget.blur();
                  } else if (event.key === "Escape") {
                    event.preventDefault();
                    setEditingTitle(false);
                    setTitleValidation("");
                  }
                }}
                value={titleDraft}
              />
              <p className={titleValidation.length > 0 ? styles.documentTitleError : undefined}>
                {titleValidation.length > 0 ? titleValidation : document.ref.path}
              </p>
            </>
          ) : (
            <>
              <h1>
                {document.ref.kind === "knowledge_note" ? (
                  <button
                    aria-label={`重命名笔记“${document.title}”`}
                    className={styles.documentTitleButton}
                    onDoubleClick={beginTitleEdit}
                    onKeyDown={(event) => {
                      if (event.key === "Enter" || event.key === "F2") {
                        event.preventDefault();
                        beginTitleEdit();
                      }
                    }}
                    title="双击重命名"
                    type="button"
                  >
                    {document.title}
                  </button>
                ) : (
                  document.title
                )}
              </h1>
              <p>{document.ref.path}</p>
            </>
          )}
        </div>
        <div className={styles.documentActions}>
          {syncContext?.syncState.enabled && sync && syncLocal ? (
            <Button
              aria-label="查看版本历史"
              onClick={() => {
                void saveNow().then(() => setHistoryOpen(true));
              }}
              title="版本历史"
              variant="ghost"
            >
              <History aria-hidden="true" /> 历史
            </Button>
          ) : null}
          {document.modePolicy === "source_required" ? (
            <span
              className={styles.sourceProtectionBadge}
              title="文档包含无法安全表达的扩展语法"
            >
              <ShieldAlert aria-hidden="true" />
              源码保护
            </span>
          ) : (
            <Button
              aria-label={mode === "wysiwyg" ? "切换到源码" : "返回编辑"}
              aria-pressed={mode === "source"}
              className={styles.documentModeButton}
              onClick={() => {
                void saveNow();
                setMode(mode === "wysiwyg" ? "source" : "wysiwyg");
              }}
              title={
                mode === "wysiwyg"
                  ? "查看并编辑 Markdown 源码"
                  : "返回可视化编辑"
              }
              variant="ghost"
            >
              {mode === "wysiwyg" ? (
                <>
                  <Code2 aria-hidden="true" /> 源码
                </>
              ) : (
                <>
                  <Rows3 aria-hidden="true" /> 返回编辑
                </>
              )}
            </Button>
          )}
        </div>
      </header>

      {document.modePolicy === "source_required" ? (
        <Notice tone="warning">
          <ShieldAlert aria-hidden="true" />
          检测到未知 Markdown 扩展，已强制使用源码模式保护原文。
        </Notice>
      ) : null}
      {error !== null ? (
        <ErrorBanner
          error={error}
          onRetry={saveState === "failed" ? () => void saveNow() : undefined}
          onSecondary={saveState === "conflict" ? () => void load() : undefined}
          secondaryLabel="重新载入磁盘版本"
        />
      ) : null}
      {conflictDocument !== null && !conflictDialogOpen ? (
        <Notice tone="warning">
          文件已在外部程序中更改，自动保存已暂停。
          <Button onClick={reloadConflictVersion} variant="ghost">
            重新载入磁盘版本
          </Button>
          <Button onClick={overwriteConflictVersion} variant="primary">
            覆盖磁盘版本
          </Button>
        </Notice>
      ) : null}

      <div className={styles.editorCard} data-mode={mode}>
        {mode === "source" ? (
          <textarea
            aria-label="Markdown 源码"
            className={styles.sourceEditor}
            onBlur={() => void saveNow()}
            onChange={(event) => {
              externalUndoRef.current = null;
              sourceRef.current = event.target.value;
              setSource(event.target.value);
            }}
            onKeyDown={(event) => {
              if (
                (event.ctrlKey || event.metaKey) &&
                event.key.toLowerCase() === "z" &&
                externalUndoRef.current !== null
              ) {
                event.preventDefault();
                const previous = externalUndoRef.current;
                externalUndoRef.current = null;
                sourceRef.current = previous;
                setSource(previous);
                setSaveState("dirty");
              }
            }}
            ref={sourceTextareaRef}
            spellCheck={false}
            value={source}
          />
        ) : (
          <Suspense fallback={<div className={styles.knowledgeLoading}><RefreshCw aria-hidden="true" /> 正在加载编辑器…</div>}>
            <MilkdownEditor
              onChange={(value) => {
                sourceRef.current = value;
                setSource(value);
              }}
              onOpenLink={(href) => void openRelativeLink(href)}
              value={source}
            />
          </Suspense>
        )}
      </div>
      {historyOpen && sync && syncLocal ? (
        <Suspense fallback={null}>
          <VersionHistoryDialog
            open
            vaultId={vaultId}
            path={document.ref.path}
            syncPort={sync}
            syncLocal={syncLocal}
            onClose={() => setHistoryOpen(false)}
            onApplied={load}
          />
        </Suspense>
      ) : null}
      <Modal
        blocking
        description="是否重新载入磁盘中的最新版本？重新载入后可通过撤销恢复当前草稿。"
        onClose={keepCurrentDraft}
        open={conflictDialogOpen && conflictDocument !== null}
        title="文件内容已在外部程序更改"
        width="compact"
      >
        <div className={styles.modalActions}>
          <Button onClick={keepCurrentDraft} variant="ghost">
            保留当前内容
          </Button>
          <Button onClick={reloadConflictVersion} variant="primary">
            重新载入磁盘版本
          </Button>
        </div>
      </Modal>
    </section>
  );
}
