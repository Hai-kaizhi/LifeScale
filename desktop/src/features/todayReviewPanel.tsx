import { ChevronUp, MessageSquareText } from "lucide-react";
import { useEffect, useState } from "react";
import type { DailyWorkspace, ReviewProgress } from "../domain/model";
import { Button, Modal } from "../shared/ui";
import styles from "./workspace-redesign.module.css";
import { useReviewEditor } from "./useReviewEditor";

/**
 * Compact "今日复盘" module on the today page. Lives under the schedule
 * checklist inside the 今日日程 board, so 日程清单高度 + 今日复盘高度 = 时间轴高度.
 *
 * Collapsed by default — just a rounded bar pinned at the bottom of the
 * checklist column. Clicking it expands the editor (squeezing the checklist,
 * which scrolls internally), and completing the review collapses it again.
 * Deliberately minimal: an auto-growing textarea with debounced auto-save, a
 * save-state hint and a single small "完成复盘" (or "保存修改") text button.
 * The full ReviewView page keeps the complete experience (stats, 当天素材…).
 */
interface TodayReviewPanelProps {
  workspace: DailyWorkspace;
  saving: boolean;
  syncing: boolean;
  cardBusy: boolean;
  autoSavePaused?: boolean;
  externalReloadVersion?: number;
  onSave: (review: ReviewProgress) => Promise<DailyWorkspace | null>;
  onComplete: (workspace: DailyWorkspace) => Promise<boolean>;
  onDraftStateChange?: (content: string, dirty: boolean) => void;
}

const REVIEW_INPUT_MIN_HEIGHT = 76; // ≈ 3 行
const REVIEW_INPUT_MAX_HEIGHT = 140; // ≈ 7 行，超出后输入框内部滚动

export function TodayReviewPanel({
  workspace,
  saving,
  syncing,
  cardBusy,
  autoSavePaused = false,
  externalReloadVersion = 0,
  onSave,
  onComplete,
  onDraftStateChange,
}: TodayReviewPanelProps): JSX.Element {
  const [confirmOpen, setConfirmOpen] = useState(false);
  const [expanded, setExpanded] = useState(false);
  const editor = useReviewEditor({
    workspace,
    onSave: (content, completed) => onSave({ content, completed }),
    onDraftStateChange,
    externalReloadVersion,
    autoSavePaused,
  });
  const { content, handleChange, handleKeyDown, justSaved, textareaRef } = editor;

  // Auto-grow: fit the content up to REVIEW_INPUT_MAX_HEIGHT, then scroll.
  useEffect(() => {
    const textarea = textareaRef.current;
    if (textarea === null) {
      return;
    }
    textarea.style.height = "auto";
    textarea.style.height = `${Math.min(
      Math.max(textarea.scrollHeight, REVIEW_INPUT_MIN_HEIGHT),
      REVIEW_INPUT_MAX_HEIGHT,
    )}px`;
  }, [content, textareaRef]);

  async function saveAndAck(): Promise<void> {
    const saved = await editor.saveDraft();
    if (saved !== null) {
      editor.flashSaved();
    }
  }

  async function complete(): Promise<boolean> {
    const saved = await onSave({ content, completed: true });
    if (saved === null) {
      return false;
    }
    const ok = await onComplete(saved);
    if (ok) {
      setExpanded(false);
    }
    return ok;
  }

  const statusBadge = (
    <span
      className={
        workspace.review.completed
          ? styles.reviewComplete
          : styles.reviewIncomplete
      }
    >
      {workspace.review.completed ? "已复盘" : "未复盘"}
    </span>
  );

  // Collapsed: a single rounded bar. Clicking it expands the editor.
  if (!expanded) {
    return (
      <button
        aria-expanded={false}
        className={styles.todayReviewCollapsed}
        onClick={() => {
          setExpanded(true);
        }}
        type="button"
      >
        <span>
          <MessageSquareText aria-hidden="true" />
          <strong>今日复盘</strong>
        </span>
        {statusBadge}
      </button>
    );
  }

  return (
    <section aria-label="今日复盘" className={styles.todayReviewPanelOpen}>
      <header className={styles.todayReviewHeader}>
        <span>
          <MessageSquareText aria-hidden="true" />
          <strong>今日复盘</strong>
        </span>
        <span className={styles.todayReviewHeaderActions}>
          {statusBadge}
          <button
            aria-label="收起今日复盘"
            className={styles.todayReviewCollapseButton}
            onClick={() => {
              setExpanded(false);
            }}
            type="button"
          >
            <ChevronUp aria-hidden="true" />
          </button>
        </span>
      </header>
      <textarea
        aria-label="今日复盘内容"
        className={styles.todayReviewInput}
        onChange={(event) => {
          handleChange(event.target.value);
        }}
        onKeyDown={handleKeyDown}
        placeholder={
          "今天最有价值的事：\n\n遇到的问题：\n\n今天的收获或想法：\n\n明天最重要的一件事："
        }
        ref={textareaRef}
        rows={3}
        value={content}
      />
      <footer className={styles.todayReviewFooter}>
        <span className={justSaved ? styles.todayReviewSaved : undefined}>
          {justSaved ? (
            "已保存"
          ) : saving ? (
            "正在保存…"
          ) : syncing ? (
            "正在同步"
          ) : (
            "输入会自动保存"
          )}
        </span>
        {workspace.review.completed ? (
          <button
            className={styles.todayReviewAction}
            disabled={saving}
            onClick={() => {
              void saveAndAck();
            }}
            type="button"
          >
            保存修改
          </button>
        ) : (
          <button
            className={styles.todayReviewAction}
            disabled={saving || cardBusy}
            onClick={() => {
              setConfirmOpen(true);
            }}
            type="button"
          >
            完成复盘
          </button>
        )}
      </footer>
      <Modal
        blocking
        description="今天辛苦了。完成后将正式归档这一天，生成每日卡片。之后的每一天，这里都会陪你慢慢长出来。"
        onClose={() => {
          if (!saving && !cardBusy) setConfirmOpen(false);
        }}
        open={confirmOpen}
        title="完成这一天的复盘？"
        width="compact"
      >
        <div className={styles.dialogActions}>
          <Button
            disabled={saving || cardBusy}
            onClick={() => {
              setConfirmOpen(false);
            }}
            variant="ghost"
          >
            再想想
          </Button>
          <Button
            loading={saving || cardBusy}
            onClick={() => {
              void complete().then((ok) => {
                if (ok) {
                  setConfirmOpen(false);
                }
              });
            }}
            variant="primary"
          >
            完成归档
          </Button>
        </div>
      </Modal>
    </section>
  );
}
