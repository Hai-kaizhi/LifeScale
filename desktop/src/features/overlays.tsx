import { useEffect, useState } from "react";
import type { CapabilityError } from "../domain/errors";
import {
  SCHEDULE_CATEGORY_LABELS,
  SCHEDULE_KIND_LABELS,
  type PendingItem,
  type ScheduleCategory,
  type ScheduleItem,
  type ScheduleKind,
  type RangeScheduleTime,
} from "../domain/model";
import {
  createScheduleTime,
  normalizeRequired,
} from "../domain/validation";
import { formatTime } from "../shared/format";
import { Button, EmptyState, ErrorBanner, Modal, Notice } from "../shared/ui";
import { TimeRangePicker } from "./TimeRangePicker";
import styles from "./overlays.module.css";

interface ConfirmDeleteDialogProps {
  open: boolean;
  targetName: string;
  loading: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}

export function ConfirmDeleteDialog({
  loading,
  onCancel,
  onConfirm,
  open,
  targetName,
}: ConfirmDeleteDialogProps): JSX.Element | null {
  return (
    <Modal
      description={`删除后将从当前工作态移除${targetName}。`}
      onClose={onCancel}
      open={open}
      title={`确认删除${targetName}？`}
    >
      <p className={styles.dialogCopy}>此操作会立即保存到草稿；取消不会产生任何变化。</p>
      <div className={styles.dialogActions}>
        <Button disabled={loading} onClick={onCancel}>
          取消
        </Button>
        <Button loading={loading} onClick={onConfirm} variant="danger">
          确认删除
        </Button>
      </div>
    </Modal>
  );
}

interface FocusLimitDialogProps {
  open: boolean;
  loading: boolean;
  onCancel: () => void;
  onConfirm: () => void;
}

export function FocusLimitDialog({
  loading,
  onCancel,
  onConfirm,
  open,
}: FocusLimitDialogProps): JSX.Element | null {
  return (
    <Modal
      description="重点数量是聚焦建议，不是硬性限制。"
      onClose={onCancel}
      open={open}
      title="已经有 3 条重点日程"
    >
      <p className={styles.dialogCopy}>建议聚焦最重要的三件事，仍要继续设为重点吗？</p>
      <div className={styles.dialogActions}>
        <Button disabled={loading} onClick={onCancel}>
          取消
        </Button>
        <Button loading={loading} onClick={onConfirm} variant="primary">
          仍设为重点
        </Button>
      </div>
    </Modal>
  );
}

export interface ScheduleDraft {
  content: string;
  category: ScheduleCategory;
  kind: ScheduleKind;
  time: RangeScheduleTime;
}

interface ScheduleDialogProps {
  open: boolean;
  item: ScheduleItem | null;
  loading: boolean;
  onClose: () => void;
  onSave: (draft: ScheduleDraft) => Promise<boolean>;
}

const EDITABLE_SCHEDULE_CATEGORIES: readonly ScheduleCategory[] = [
  "work",
  "study",
  "life",
];

const EDITABLE_SCHEDULE_KINDS: readonly ScheduleKind[] = ["task", "record"];

function oneHourAfter(time: string): string {
  const [hourText, minuteText] = time.split(":");
  const hour = Number(hourText);
  if (!Number.isInteger(hour) || minuteText === undefined) {
    return "10:00";
  }
  return `${String((hour + 1) % 24).padStart(2, "0")}:${minuteText}`;
}

export function ScheduleDialog({
  item,
  loading,
  onClose,
  onSave,
  open,
}: ScheduleDialogProps): JSX.Element | null {
  const [content, setContent] = useState("");
  const [category, setCategory] = useState<ScheduleCategory>("work");
  const [kind, setKind] = useState<ScheduleKind>("task");
  const [start, setStart] = useState("09:00");
  const [end, setEnd] = useState("10:00");
  const [validationError, setValidationError] = useState<string | null>(null);

  useEffect(() => {
    if (!open) {
      return;
    }
    setContent(item?.content ?? "");
    setCategory(item?.category ?? "work");
    setKind(item?.kind ?? "task");
    if (item?.time.mode === "range") {
      setStart(item.time.start);
      setEnd(item.time.endsAtDayBoundary ? "00:00" : item.time.end);
    } else if (item?.time.mode === "point") {
      setStart(item.time.at);
      setEnd(oneHourAfter(item.time.at));
    } else {
      setStart("09:00");
      setEnd("10:00");
    }
    setValidationError(null);
  }, [item, open]);

  async function submit(): Promise<void> {
    const normalized = normalizeRequired(content, "日程内容不能为空");
    if (!normalized.ok) {
      setValidationError(normalized.message);
      return;
    }
    const timeResult = createScheduleTime(start, end);
    if (!timeResult.ok) {
      setValidationError(timeResult.message);
      return;
    }
    setValidationError(null);
    const preservesDayBoundary =
      item?.time.mode === "range" &&
      item.time.endsAtDayBoundary &&
      end === "00:00";
    const nextTime: RangeScheduleTime = {
      ...timeResult.value,
      endsAtDayBoundary: preservesDayBoundary,
    };
    const saved = await onSave({
      content: normalized.value,
      category,
      kind,
      time: nextTime,
    });
    if (saved) {
      onClose();
    }
  }

  const preservesDayBoundary =
    item?.time.mode === "range" &&
    item.time.endsAtDayBoundary &&
    end === "00:00";
  const crossesMidnight =
    !preservesDayBoundary &&
    createScheduleTime(start, end).ok &&
    end < start;

  return (
    <Modal
      onClose={onClose}
      open={open}
      title={item === null ? "新增日程" : "编辑日程"}
      width={"compact"}
    >
      <form
        className={styles.formStack}
        onSubmit={(event) => {
          event.preventDefault();
          void submit();
        }}
      >
        <label className={`${styles.field} ${styles.scheduleContentField}`}>
          <span>
            日程内容 <em>*</em>
          </span>
          <textarea
            autoFocus
            disabled={loading}
            onChange={(event) => {
              setContent(event.target.value);
            }}
            placeholder="要做什么？"
            rows={2}
            value={content}
          />
          <small>{content.length} 字</small>
        </label>
        <fieldset aria-label="时间范围" className={styles.fieldset}>
          <TimeRangePicker
            disabled={loading}
            onChange={(next) => {
              setStart(next.start);
              setEnd(next.end);
            }}
            value={{ start, end }}
          />
        </fieldset>
        {crossesMidnight ? (
          <Notice tone="warning">
            结束时间早于开始时间，会拆分成两天各自两条日程。
          </Notice>
        ) : null}
        <fieldset className={styles.fieldset}>
          <legend>性质</legend>
          <div className={styles.categoryChoices}>
            {EDITABLE_SCHEDULE_CATEGORIES.map((value) => (
              <button
                aria-pressed={category === value}
                disabled={loading}
                key={value}
                onClick={() => {
                  setCategory(value);
                }}
                type="button"
              >
                {SCHEDULE_CATEGORY_LABELS[value]}
              </button>
            ))}
          </div>
        </fieldset>
        <fieldset className={styles.fieldset}>
          <legend>类型</legend>
          <div className={styles.categoryChoices}>
            {EDITABLE_SCHEDULE_KINDS.map((value) => (
              <button
                aria-pressed={kind === value}
                disabled={loading}
                key={value}
                onClick={() => {
                  setKind(value);
                }}
                type="button"
              >
                {SCHEDULE_KIND_LABELS[value]}
              </button>
            ))}
          </div>
        </fieldset>
        {validationError !== null ? (
          <p className={styles.fieldError} role="alert">
            {validationError}
          </p>
        ) : null}
        <div className={styles.dialogActions}>
          <Button disabled={loading} onClick={onClose}>
            取消
          </Button>
          <Button loading={loading} type="submit" variant="primary">
            保存
          </Button>
        </div>
      </form>
    </Modal>
  );
}

interface PendingDrawerProps {
  open: boolean;
  items: PendingItem[];
  loading: boolean;
  error: CapabilityError | null;
  onClose: () => void;
  onOpenItem: (item: PendingItem) => void;
  onRetry: () => void;
}

export function PendingDrawer({
  error,
  items,
  loading,
  onClose,
  onOpenItem,
  onRetry,
  open,
}: PendingDrawerProps): JSX.Element | null {
  return (
    <Modal
      description="过去日期未完成的复盘和同步异常会保留在这里，不会阻断今天。"
      onClose={onClose}
      open={open}
      title="跨日待处理"
    >
      {error !== null ? <ErrorBanner error={error} onRetry={onRetry} /> : null}
      {loading ? <Notice>正在读取待处理内容…</Notice> : null}
      {!loading && items.length === 0 ? (
        <EmptyState
          action={<Button onClick={onClose}>返回今日</Button>}
          description="过去日期没有未完成复盘或同步异常。"
          title="没有待处理内容"
        />
      ) : (
        <div className={styles.pendingList}>
          {items.map((item) => (
            <article className={styles.pendingItem} key={`${item.vaultId}-${item.date}`}>
              <div>
                <time>{item.date}</time>
                <span>
                  {item.status === "draft" ? "未完成复盘" : "同步未完成"}
                </span>
                <small>最近保存 {formatTime(item.lastSavedAt)}</small>
              </div>
              <Button
                onClick={() => {
                  onOpenItem(item);
                }}
                variant={item.status === "pending_update" ? "primary" : "secondary"}
              >
                {item.status === "draft" ? "继续复盘" : "打开处理"}
              </Button>
            </article>
          ))}
        </div>
      )}
    </Modal>
  );
}
