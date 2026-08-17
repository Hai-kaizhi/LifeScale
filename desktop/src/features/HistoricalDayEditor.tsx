import {
  FileText,
  NotebookPen,
  Pencil,
  Plus,
  RefreshCw,
  Save,
  Trash2,
} from "lucide-react";
import { useEffect, useMemo, useState } from "react";
import { useServices } from "../app/ServicesContext";
import type { CapabilityError } from "../domain/errors";
import type {
  DailyRecord,
  DailyRecordOperation,
  DocumentRef,
  QuickNote,
  ReviewProgress,
  ScheduleItem,
} from "../domain/model";
import { Button, ErrorBanner } from "../shared/ui";
import {
  ConfirmDeleteDialog,
  FocusLimitDialog,
  ScheduleDialog,
  type ScheduleDraft,
} from "./overlays";
import { ScheduleDayOverview } from "./scheduleDayOverview";
import styles from "./workspace-redesign.module.css";

type DeleteTarget =
  | { kind: "schedule"; item: ScheduleItem }
  | { kind: "note"; item: QuickNote };

interface HistoricalDayEditorProps {
  record: DailyRecord;
  onDirtyChange: (dirty: boolean) => void;
  onOpenDocument: (ref: DocumentRef) => void;
  onRecordChange: (record: DailyRecord) => void;
}

function entityId(prefix: string): string {
  return `${prefix}-${
    typeof crypto.randomUUID === "function"
      ? crypto.randomUUID()
      : `${Date.now()}-${Math.random().toString(16).slice(2)}`
  }`;
}

function followingDate(date: string): string {
  const value = new Date(`${date}T12:00:00`);
  value.setDate(value.getDate() + 1);
  return [
    value.getFullYear(),
    String(value.getMonth() + 1).padStart(2, "0"),
    String(value.getDate()).padStart(2, "0"),
  ].join("-");
}

export function HistoricalDayEditor({
  onDirtyChange,
  onOpenDocument,
  onRecordChange,
  record,
}: HistoricalDayEditorProps): JSX.Element {
  const services = useServices();
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<CapabilityError | null>(null);
  const [scheduleOpen, setScheduleOpen] = useState(false);
  const [editingSchedule, setEditingSchedule] =
    useState<ScheduleItem | null>(null);
  const [deleteTarget, setDeleteTarget] = useState<DeleteTarget | null>(null);
  const [focusTarget, setFocusTarget] = useState<ScheduleItem | null>(null);
  const [noteDraft, setNoteDraft] = useState("");
  const [editingNote, setEditingNote] = useState<QuickNote | null>(null);
  const [editingNoteContent, setEditingNoteContent] = useState("");
  const [reviewDraft, setReviewDraft] = useState(record.review.content);
  const reviewDirty = reviewDraft !== record.review.content;

  useEffect(() => {
    setReviewDraft(record.review.content);
  }, [record.date, record.review.content]);

  useEffect(() => {
    onDirtyChange(reviewDirty);
    return () => {
      onDirtyChange(false);
    };
  }, [onDirtyChange, reviewDirty]);

  async function apply(
    operations: DailyRecordOperation[],
  ): Promise<DailyRecord | null> {
    if (saving || operations.length === 0) {
      return null;
    }
    setSaving(true);
    setError(null);
    const result = await services.dailyRecords.apply({
      vaultId: record.vaultId,
      date: record.date,
      expectedRevision: record.revision,
      operations,
    });
    setSaving(false);
    if (!result.ok) {
      setError(result.error);
      return null;
    }
    onRecordChange(result.value);
    if (result.value.projectionStatus === "failed") {
      setError({
        code: "record_write_failed",
        title: "记录已保存，Markdown 更新失败",
        message:
          result.value.projectionError ??
          "历史数据已经保存，但每日 Markdown 暂时没有更新。",
        nextAction: "请检查文件权限后重试文档更新。",
        retryable: true,
      });
    }
    return result.value;
  }

  async function saveSchedule(draft: ScheduleDraft): Promise<boolean> {
    const base = {
      id: editingSchedule?.id ?? entityId("schedule"),
      content: draft.content,
      category: draft.category,
      kind: draft.kind,
      completed: draft.kind === "record" ? false : (editingSchedule?.completed ?? false),
      isFocus: draft.kind === "record" ? false : (editingSchedule?.isFocus ?? false),
    };
    if (!draft.time.endsAtDayBoundary && draft.time.end < draft.time.start) {
      setSaving(true);
      setError(null);
      const nextDate = followingDate(record.date);
      const next = await services.dailyRecords.load(record.vaultId, nextDate);
      if (!next.ok) {
        setSaving(false);
        setError(next.error);
        return false;
      }
      const result = await services.dailyRecords.applyBatch([
        {
          vaultId: record.vaultId,
          date: record.date,
          expectedRevision: record.revision,
          operations: [
            {
              kind: "upsert_schedule",
              schedule: {
                ...base,
                time: {
                  mode: "range",
                  start: draft.time.start,
                  end: "00:00",
                  endsAtDayBoundary: true,
                },
              },
            },
          ],
        },
        {
          vaultId: record.vaultId,
          date: nextDate,
          expectedRevision: next.value.revision,
          operations: [
            {
              kind: "upsert_schedule",
              schedule: {
                ...base,
                id: entityId("schedule"),
                time: {
                  mode: "range",
                  start: "00:00",
                  end: draft.time.end,
                  endsAtDayBoundary: false,
                },
              },
            },
          ],
        },
      ]);
      setSaving(false);
      if (!result.ok) {
        setError(result.error);
        return false;
      }
      const current = result.value.find(({ date }) => date === record.date);
      if (current !== undefined) {
        onRecordChange(current);
      }
      return true;
    }
    return (
      (await apply([
        {
          kind: "upsert_schedule",
          schedule: { ...base, time: draft.time },
        },
      ])) !== null
    );
  }

  function toggleFocus(item: ScheduleItem): void {
    if (
      !item.isFocus &&
      record.schedules.filter(({ isFocus }) => isFocus).length >= 3
    ) {
      setFocusTarget(item);
      return;
    }
    void apply([
      {
        kind: "upsert_schedule",
        schedule: { ...item, isFocus: !item.isFocus },
      },
    ]);
  }

  async function saveReview(): Promise<void> {
    const review: ReviewProgress = {
      content: reviewDraft,
      completed: record.review.completed,
    };
    const saved = await apply([{ kind: "set_review", review }]);
    if (saved !== null) {
      setReviewDraft(saved.review.content);
      onDirtyChange(false);
    }
  }

  async function formalize(): Promise<void> {
    let current = record;
    if (reviewDirty) {
      const saved = await apply([
        {
          kind: "set_review",
          review: { content: reviewDraft, completed: true },
        },
      ]);
      if (saved === null) {
        return;
      }
      current = saved;
    }
    setSaving(true);
    setError(null);
    const result = await services.dailyRecords.formalize({
      vaultId: current.vaultId,
      date: current.date,
      expectedRevision: current.revision,
    });
    setSaving(false);
    if (result.ok) {
      onRecordChange(result.value);
    } else {
      setError(result.error);
    }
  }

  async function retryProjection(): Promise<void> {
    setSaving(true);
    setError(null);
    const result = await services.dailyRecords.retryProjection(
      record.vaultId,
      record.date,
    );
    setSaving(false);
    if (result.ok) {
      onRecordChange(result.value);
    } else {
      setError(result.error);
    }
  }

  async function submitNote(): Promise<void> {
    const content = noteDraft.trim();
    if (content === "") {
      return;
    }
    const saved = await apply([
      {
        kind: "upsert_quick_note",
        note: {
          id: entityId("note"),
          content,
          createdAt: services.clock.now(),
        },
      },
    ]);
    if (saved !== null) {
      setNoteDraft("");
    }
  }

  const deleteName = useMemo(
    () => (deleteTarget?.kind === "schedule" ? "日程" : "快速记录"),
    [deleteTarget],
  );

  return (
    <>
      {error !== null ? (
        <div className={styles.calendarRangeError}>
          <ErrorBanner
            error={error}
            onRetry={
              record.projectionStatus === "failed"
                ? () => {
                    void retryProjection();
                  }
                : undefined
            }
          />
        </div>
      ) : null}
      <div className={styles.calendarDayColumns}>
        <section className={styles.calendarDayReview}>
          <header className={styles.calendarEditHeader}>
            <h2>
              {Number(record.date.slice(5, 7))}月{Number(record.date.slice(8))}日
              · 编辑
            </h2>
            <Button
              disabled={saving}
              onClick={() => {
                setEditingSchedule(null);
                setScheduleOpen(true);
              }}
              variant="primary"
            >
              <Plus aria-hidden="true" />
              新增日程
            </Button>
          </header>
          <ScheduleDayOverview
            extraDensityChromePx={80}
            onDeleteSchedule={(item) => {
              setDeleteTarget({ kind: "schedule", item });
            }}
            onEditSchedule={(item) => {
              setEditingSchedule(item);
              setScheduleOpen(true);
            }}
            onToggleScheduleCompleted={(item) => {
              void apply([
                {
                  kind: "upsert_schedule",
                  schedule: { ...item, completed: !item.completed },
                },
              ]);
            }}
            onToggleScheduleFocus={toggleFocus}
            saving={saving}
            schedules={record.schedules}
          />
        </section>
        <aside className={styles.calendarDayRail}>
          <section className={styles.calendarRailCard}>
            <small>编辑日期</small>
            <h2>{record.date}</h2>
            <div className={styles.calendarStatusRow}>
              <span>
                {record.status === "formalized" ? "正式记录" : "历史草稿"}
              </span>
              <span>
                {record.projectionStatus === "clean"
                  ? "文档已更新"
                  : record.projectionStatus === "failed"
                    ? "文档更新失败"
                    : "文档待更新"}
              </span>
            </div>
          </section>
          <section className={styles.calendarRailCard}>
            <header>
              <span>
                <NotebookPen aria-hidden="true" />
                <strong>快速记录</strong>
              </span>
              <em>{record.quickNotes.length} 条</em>
            </header>
            <div className={styles.calendarQuickNoteComposer}>
              <textarea
                aria-label="新增历史快速记录"
                onChange={(event) => {
                  setNoteDraft(event.target.value);
                }}
                placeholder="记录这一天的补充内容"
                rows={2}
                value={noteDraft}
              />
              <Button
                disabled={noteDraft.trim() === "" || saving}
                onClick={() => {
                  void submitNote();
                }}
                variant="secondary"
              >
                <Plus aria-hidden="true" />
                添加
              </Button>
            </div>
            <div className={styles.calendarEditableNotes}>
              {record.quickNotes.map((note) => (
                <article key={note.id}>
                  {editingNote?.id === note.id ? (
                    <>
                      <textarea
                        aria-label="编辑历史快速记录"
                        onChange={(event) => {
                          setEditingNoteContent(event.target.value);
                        }}
                        rows={2}
                        value={editingNoteContent}
                      />
                      <button
                        aria-label="保存快速记录修改"
                        disabled={editingNoteContent.trim() === "" || saving}
                        onClick={() => {
                          void apply([
                            {
                              kind: "upsert_quick_note",
                              note: { ...note, content: editingNoteContent.trim() },
                            },
                          ]).then((saved) => {
                            if (saved !== null) {
                              setEditingNote(null);
                            }
                          });
                        }}
                        type="button"
                      >
                        <Save aria-hidden="true" />
                      </button>
                    </>
                  ) : (
                    <>
                      <p>{note.content}</p>
                      <button
                        aria-label="编辑快速记录"
                        disabled={saving}
                        onClick={() => {
                          setEditingNote(note);
                          setEditingNoteContent(note.content);
                        }}
                        type="button"
                      >
                        <Pencil aria-hidden="true" />
                      </button>
                      <button
                        aria-label="删除快速记录"
                        disabled={saving}
                        onClick={() => {
                          setDeleteTarget({ kind: "note", item: note });
                        }}
                        type="button"
                      >
                        <Trash2 aria-hidden="true" />
                      </button>
                    </>
                  )}
                </article>
              ))}
            </div>
          </section>
          <section className={styles.calendarRailCard}>
            <header>
              <span>
                <RefreshCw aria-hidden="true" />
                <strong>复盘内容</strong>
              </span>
            </header>
            <textarea
              aria-label="编辑历史复盘"
              className={styles.calendarReviewEditor}
              onChange={(event) => {
                setReviewDraft(event.target.value);
              }}
              placeholder="补充或修改这一天的复盘"
              rows={8}
              value={reviewDraft}
            />
            <div className={styles.calendarEditorActions}>
              <Button
                disabled={!reviewDirty || saving}
                onClick={() => {
                  void saveReview();
                }}
                variant="secondary"
              >
                <Save aria-hidden="true" />
                保存复盘修改
              </Button>
              {record.status === "draft" ? (
                <Button
                  loading={saving}
                  onClick={() => {
                    void formalize();
                  }}
                  variant="primary"
                >
                  完成这一天
                </Button>
              ) : null}
            </div>
          </section>
          {record.status === "formalized" ? (
            <section className={styles.calendarRailCard}>
              <Button
                onClick={() => {
                  onOpenDocument({
                    path: record.artifactPath,
                    kind: "daily_card",
                  });
                }}
                variant="secondary"
              >
                <FileText aria-hidden="true" />
                打开 Markdown
              </Button>
            </section>
          ) : null}
        </aside>
      </div>
      <ScheduleDialog
        item={editingSchedule}
        loading={saving}
        onClose={() => {
          setScheduleOpen(false);
        }}
        onSave={saveSchedule}
        open={scheduleOpen}
      />
      <ConfirmDeleteDialog
        loading={saving}
        onCancel={() => {
          setDeleteTarget(null);
        }}
        onConfirm={() => {
          if (deleteTarget === null) {
            return;
          }
          const operation: DailyRecordOperation =
            deleteTarget.kind === "schedule"
              ? {
                  kind: "delete_schedule",
                  scheduleId: deleteTarget.item.id,
                }
              : { kind: "delete_quick_note", noteId: deleteTarget.item.id };
          void apply([operation]).then((saved) => {
            if (saved !== null) {
              setDeleteTarget(null);
            }
          });
        }}
        open={deleteTarget !== null}
        targetName={deleteName}
      />
      <FocusLimitDialog
        loading={saving}
        onCancel={() => {
          setFocusTarget(null);
        }}
        onConfirm={() => {
          if (focusTarget !== null) {
            void apply([
              {
                kind: "upsert_schedule",
                schedule: { ...focusTarget, isFocus: true },
              },
            ]);
          }
          setFocusTarget(null);
        }}
        open={focusTarget !== null}
      />
    </>
  );
}
