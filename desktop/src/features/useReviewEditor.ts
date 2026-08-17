import {
  useEffect,
  useRef,
  useState,
  type KeyboardEvent,
  type RefObject,
} from "react";
import type { DailyWorkspace } from "../domain/model";

/**
 * Shared editor logic for the review textarea, used by both the full
 * ReviewView page and the compact TodayReviewPanel module on the today page:
 *
 * - content state kept in sync with `workspace.review.content` (including
 *   external file reloads via `externalReloadVersion` and the Ctrl+Z undo of
 *   an externally-reloaded draft)
 * - 800ms debounced auto-save, skipped while `autoSavePaused` (external
 *   conflict) or when nothing changed
 * - flush of any pending draft when the editor unmounts
 * - draft-state reporting through `onDraftStateChange` (used by WorkbenchPage
 *   to track dirty content for external-conflict handling)
 * - transient "已保存" acknowledgement for manual saves
 */
export interface UseReviewEditorOptions {
  workspace: DailyWorkspace;
  /** Persist the review draft. Receives the current content + completion flag. */
  onSave: (
    content: string,
    completed: boolean,
  ) => Promise<DailyWorkspace | null>;
  onDraftStateChange?: ((content: string, dirty: boolean) => void) | undefined;
  externalReloadVersion?: number;
  autoSavePaused?: boolean;
}

export interface ReviewEditorHandle {
  content: string;
  textareaRef: RefObject<HTMLTextAreaElement>;
  justSaved: boolean;
  /** Feed textarea onChange with the new value. */
  handleChange: (value: string) => void;
  /** Attach to textarea onKeyDown (handles Ctrl+Z undo of external reloads). */
  handleKeyDown: (event: KeyboardEvent<HTMLTextAreaElement>) => void;
  /** Persist the current draft (used by manual "保存修改"). */
  saveDraft: () => Promise<DailyWorkspace | null>;
  /** Show the transient "已保存" acknowledgement after a manual save. */
  flashSaved: () => void;
}

export function useReviewEditor({
  workspace,
  onSave,
  onDraftStateChange,
  externalReloadVersion = 0,
  autoSavePaused = false,
}: UseReviewEditorOptions): ReviewEditorHandle {
  const [content, setContent] = useState(workspace.review.content);
  const contentRef = useRef(content);
  contentRef.current = content;
  const acknowledgedContentRef = useRef(workspace.review.content);
  const activeDateRef = useRef(workspace.date);
  const textareaRef = useRef<HTMLTextAreaElement>(null);
  const externalUndoRef = useRef<string | null>(null);
  const externalReloadVersionRef = useRef(externalReloadVersion);
  // Transient "已保存" acknowledgement shown after a manual save completes.
  const [justSaved, setJustSaved] = useState(false);
  const savedTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  // Debounce timer for review auto-save.
  const autoSaveTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  // Latest saveDraft so the unmount flush + debounce always call the newest.
  const saveDraftRef = useRef<() => Promise<DailyWorkspace | null>>(
    () => Promise.resolve(null),
  );

  useEffect(() => {
    const dateChanged = activeDateRef.current !== workspace.date;
    const draftWasClean = contentRef.current === acknowledgedContentRef.current;
    const forceExternalReload =
      externalReloadVersionRef.current !== externalReloadVersion;
    externalReloadVersionRef.current = externalReloadVersion;
    acknowledgedContentRef.current = workspace.review.content;
    activeDateRef.current = workspace.date;
    if (dateChanged || draftWasClean || forceExternalReload) {
      if (forceExternalReload && !dateChanged) {
        externalUndoRef.current = contentRef.current;
      }
      const textarea = textareaRef.current;
      const selectionStart = textarea?.selectionStart ?? 0;
      const selectionEnd = textarea?.selectionEnd ?? selectionStart;
      const scrollTop = textarea?.scrollTop ?? 0;
      const focused = textarea === globalThis.document.activeElement;
      contentRef.current = workspace.review.content;
      setContent(workspace.review.content);
      onDraftStateChange?.(workspace.review.content, false);
      requestAnimationFrame(() => {
        if (textarea === null) return;
        const end = textarea.value.length;
        textarea.setSelectionRange(
          Math.min(selectionStart, end),
          Math.min(selectionEnd, end),
        );
        textarea.scrollTop = scrollTop;
        if (focused) textarea.focus();
      });
    }
  }, [externalReloadVersion, onDraftStateChange, workspace.date, workspace.review.content]);

  function saveDraft(): Promise<DailyWorkspace | null> {
    return onSave(contentRef.current, workspace.review.completed);
  }
  saveDraftRef.current = saveDraft;

  // Briefly show a "已保存" tick after a save completes. Cleared on unmount.
  function flashSaved(): void {
    if (savedTimer.current !== null) {
      clearTimeout(savedTimer.current);
    }
    setJustSaved(true);
    savedTimer.current = setTimeout(() => {
      savedTimer.current = null;
      setJustSaved(false);
    }, 1500);
  }

  // Auto-save the review draft ~800ms after typing stops. Skipped when there
  // is no change or a save is already in flight; never changes `completed` and
  // never formalizes, so it cannot trigger card generation on its own.
  useEffect(() => {
    if (autoSavePaused) {
      return;
    }
    if (content === workspace.review.content) {
      return;
    }
    if (autoSaveTimer.current !== null) {
      clearTimeout(autoSaveTimer.current);
    }
    autoSaveTimer.current = setTimeout(() => {
      autoSaveTimer.current = null;
      void saveDraftRef.current();
    }, 800);
    return () => {
      if (autoSaveTimer.current !== null) {
        clearTimeout(autoSaveTimer.current);
        autoSaveTimer.current = null;
      }
    };
  }, [autoSavePaused, content, workspace.review.content]);

  // Flush any pending draft when the editor unmounts, and clear the "已保存"
  // acknowledgement timer.
  useEffect(() => {
    return () => {
      if (autoSaveTimer.current !== null) {
        clearTimeout(autoSaveTimer.current);
        autoSaveTimer.current = null;
        void saveDraftRef.current();
      }
      if (savedTimer.current !== null) {
        clearTimeout(savedTimer.current);
        savedTimer.current = null;
      }
    };
  }, []);

  function handleChange(value: string): void {
    contentRef.current = value;
    setContent(value);
    onDraftStateChange?.(
      value,
      value !== acknowledgedContentRef.current,
    );
  }

  function handleKeyDown(event: KeyboardEvent<HTMLTextAreaElement>): void {
    if (
      externalUndoRef.current !== null &&
      (event.ctrlKey || event.metaKey) &&
      event.key.toLowerCase() === "z"
    ) {
      event.preventDefault();
      const previous = externalUndoRef.current;
      externalUndoRef.current = null;
      contentRef.current = previous;
      setContent(previous);
      onDraftStateChange?.(
        previous,
        previous !== acknowledgedContentRef.current,
      );
    }
  }

  return {
    content,
    textareaRef,
    justSaved,
    handleChange,
    handleKeyDown,
    saveDraft,
    flashSaved,
  };
}
