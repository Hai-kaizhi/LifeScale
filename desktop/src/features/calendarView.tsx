import {
  BarChart3,
  CalendarDays,
  CheckCircle2,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  Clock3,
  FileText,
  Pencil,
  LoaderCircle,
  NotebookPen,
  RefreshCw,
  RotateCcw,
  TriangleAlert,
} from "lucide-react";
import {
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type ReactNode,
} from "react";
import type { CapabilityError } from "../domain/errors";
import {
  REVIEW_CATEGORY_LABELS,
  type DocumentRef,
  type DailyRecord,
  type ReportKind,
  type ReviewDayState,
  type ReviewRange,
  type ScheduleItem,
} from "../domain/model";
import { Button, ErrorBanner } from "../shared/ui";
import { ScheduleDayOverview } from "./scheduleDayOverview";
import { HistoricalDayEditor } from "./HistoricalDayEditor";
import styles from "./workspace-redesign.module.css";

export type CalendarMode = "day" | "week" | "month";

export const WEEKDAY_LABELS = ["一", "二", "三", "四", "五", "六", "日"];
const NOOP_EDIT_DATE = (date: string): void => {
  void date;
};
const NOOP_CLOSE_EDIT = (): void => undefined;
const NOOP_EDIT_RECORD = (record: DailyRecord): void => {
  void record;
};

export type CalendarDayStatus =
  | "empty"
  | "pending_update"
  | "reviewed"
  | "recorded"
  | "unreadable"
  | "malformed";

export interface CalendarQuickNotePresentation {
  id: string;
  content: string;
  time: string;
}

export interface CalendarDayPresentation {
  date: string;
  documentRef: DocumentRef | null;
  schedules: ScheduleItem[];
  quickNotes: CalendarQuickNotePresentation[];
  hasContent: boolean;
  status: CalendarDayStatus;
  statusLabel: string;
  pendingLabel: string | null;
  reviewSummary: string;
  canOpenOriginal: boolean;
  message: string | null;
}

export interface CalendarPeriodStats {
  contentDays: number;
  reviewedDays: number;
  unreviewedDays: number;
  quickNoteCount: number;
}

interface CalendarViewProps {
  mode: CalendarMode;
  selectedDate: string;
  today: string;
  range: ReviewRange | null;
  loading: boolean;
  error: CapabilityError | null;
  reportBusy: boolean;
  onModeChange: (mode: CalendarMode) => void;
  onSelectDate: (date: string) => void;
  onShift: (amount: number) => void;
  onReturnToday: () => void;
  onRetry: () => void;
  onOpenDocument: (ref: DocumentRef) => void;
  onGenerateReport: (kind: ReportKind, overwrite: boolean) => void;
  editingRecord?: DailyRecord | null;
  editLoading?: boolean;
  onEditDate?: (date: string) => void;
  onCloseEdit?: () => void;
  onEditRecordChange?: (record: DailyRecord) => void;
}

function parseDate(date: string): Date {
  return new Date(`${date}T12:00:00`);
}

function toDateKey(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

export function addDays(date: string, amount: number): string {
  const value = parseDate(date);
  value.setDate(value.getDate() + amount);
  return toDateKey(value);
}

export function startOfWeek(date: string): string {
  const value = parseDate(date);
  const weekday = value.getDay() === 0 ? 7 : value.getDay();
  value.setDate(value.getDate() - weekday + 1);
  return toDateKey(value);
}

export function monthBounds(date: string): { start: string; end: string } {
  const value = parseDate(date);
  return {
    start: toDateKey(new Date(value.getFullYear(), value.getMonth(), 1, 12)),
    end: toDateKey(
      new Date(value.getFullYear(), value.getMonth() + 1, 0, 12),
    ),
  };
}

export function dateLabel(date: string): string {
  const value = parseDate(date);
  return `${value.getFullYear()}年${value.getMonth() + 1}月${value.getDate()}日`;
}

export function weekdayLabel(date: string): string {
  return `周${"日一二三四五六"[parseDate(date).getDay()]}`;
}

const QUICK_NOTE_TIMESTAMP =
  /^(.*?)\s*\((\d{4}-\d{2}-\d{2}T(\d{2}):(\d{2})(?::\d{2})?(?:Z|[+-]\d{2}:\d{2})?)\)\s*$/;

function quickNotePresentation(
  date: string,
  source: string,
  index: number,
): CalendarQuickNotePresentation {
  const matched = source.match(QUICK_NOTE_TIMESTAMP);
  return {
    id: `${date}-quick-note-${index}`,
    content: matched?.[1]?.trim() || source,
    time:
      matched?.[3] === undefined || matched[4] === undefined
        ? ""
        : `${matched[3]}:${matched[4]}`,
  };
}

export function calendarDayPresentation(
  date: string,
  state?: ReviewDayState,
): CalendarDayPresentation {
  if (state?.kind === "record") {
    // 区分「已复盘」与「有记录未复盘」（v0.6 状态点体系）。
    const hasReview = state.card.review.some(
      (line) => line.trim().length > 0,
    );
    const reviewSummary = hasReview
      ? state.card.review
          .map((line) => line.trim())
          .find((line) => line.length > 0) ?? "当天已完成复盘，暂无文字摘要。"
      : "当天有记录，尚未填写复盘。";
    return {
      date,
      documentRef: state.card.ref,
      schedules: state.card.schedules,
      quickNotes: state.card.quickNotes.map((note, index) =>
        quickNotePresentation(date, note, index),
      ),
      hasContent: true,
      status: hasReview ? "reviewed" : "recorded",
      statusLabel: hasReview ? "已复盘" : "未复盘",
      pendingLabel:
        state.pendingStatus === "pending_update" ? "同步未完成" : null,
      reviewSummary,
      canOpenOriginal: true,
      message: null,
    };
  }

  if (state?.kind === "unreadable" || state?.kind === "malformed") {
    return {
      date,
      documentRef: state.kind === "malformed" ? state.ref : null,
      schedules: [],
      quickNotes: [],
      hasContent: false,
      status: state.kind,
      statusLabel: state.kind === "unreadable" ? "读取异常" : "结构异常",
      pendingLabel: null,
      reviewSummary: state.message,
      canOpenOriginal: state.kind === "malformed",
      message: state.message,
    };
  }

  const pendingLabel =
    state?.kind === "empty" && state.pendingStatus === "pending_update"
      ? "同步未完成"
      : state?.kind === "empty" && state.pendingStatus === "draft"
        ? "待处理"
        : null;
  return {
    date,
    documentRef: null,
    schedules: [],
    quickNotes: [],
    hasContent: false,
    status: pendingLabel === null ? "empty" : "pending_update",
    statusLabel: pendingLabel ?? "无数据",
    pendingLabel,
    reviewSummary:
      pendingLabel === null
        ? "当天尚未填写复盘。"
        : "当天存在尚未进入正式记录的工作态。",
    canOpenOriginal: false,
    message: null,
  };
}

export function calendarPeriodStats(
  days: readonly CalendarDayPresentation[],
): CalendarPeriodStats {
  let contentDays = 0;
  let reviewedDays = 0;
  let pendingDays = 0;
  let quickNoteCount = 0;
  for (const day of days) {
    if (day.hasContent) {
      contentDays += 1;
      if (day.status === "reviewed") {
        reviewedDays += 1;
      }
    }
    if (day.pendingLabel !== null) {
      pendingDays += 1;
    }
    quickNoteCount += day.quickNotes.length;
  }
  return {
    contentDays,
    reviewedDays,
    unreviewedDays: pendingDays,
    quickNoteCount,
  };
}

export function buildMonthCells(date: string): string[] {
  const bounds = monthBounds(date);
  const first = parseDate(bounds.start);
  const leading = first.getDay() === 0 ? 6 : first.getDay() - 1;
  const monthDays = parseDate(bounds.end).getDate();
  const cellCount = leading + monthDays <= 35 ? 35 : 42;
  return Array.from({ length: cellCount }, (_, index) =>
    addDays(bounds.start, index - leading),
  );
}

export function monthCellHeightForRows(rowCount: number): string {
  return rowCount >= 6
    ? "clamp(64px, calc(16.667dvh - 68px), 84px)"
    : "clamp(72px, calc(20dvh - 82px), 96px)";
}

export function rangeForCalendarMode(
  date: string,
  mode: CalendarMode,
): { start: string; end: string } {
  if (mode === "day") {
    return { start: date, end: date };
  }
  if (mode === "week") {
    const start = startOfWeek(date);
    return { start, end: addDays(start, 6) };
  }
  const cells = buildMonthCells(date);
  return { start: cells[0] ?? date, end: cells.at(-1) ?? date };
}

export function shiftedCalendarDate(
  date: string,
  mode: CalendarMode,
  amount: number,
): string {
  if (mode === "day") {
    return addDays(date, amount);
  }
  if (mode === "week") {
    return addDays(date, amount * 7);
  }
  const value = parseDate(date);
  const originalDay = value.getDate();
  value.setDate(1);
  value.setMonth(value.getMonth() + amount);
  const lastDay = new Date(
    value.getFullYear(),
    value.getMonth() + 1,
    0,
    12,
  ).getDate();
  value.setDate(Math.min(originalDay, lastDay));
  return toDateKey(value);
}

export function CalendarView({
  error,
  editingRecord = null,
  editLoading = false,
  loading,
  mode,
  onGenerateReport,
  onEditDate = NOOP_EDIT_DATE,
  onCloseEdit = NOOP_CLOSE_EDIT,
  onEditRecordChange = NOOP_EDIT_RECORD,
  onModeChange,
  onOpenDocument,
  onRetry,
  onReturnToday,
  onSelectDate,
  onShift,
  range,
  reportBusy,
  selectedDate,
  today,
}: CalendarViewProps): JSX.Element {
  const [editDirty, setEditDirty] = useState(false);
  const dayStateMap = useMemo(
    () => new Map(range?.days.map((day) => [day.date, day]) ?? []),
    [range?.days],
  );
  const selected = useMemo(
    () => calendarDayPresentation(selectedDate, dayStateMap.get(selectedDate)),
    [dayStateMap, selectedDate],
  );
  const rangeLabel = calendarRangeLabel(selectedDate, mode);
  const guardEdit = (action: () => void): void => {
    if (
      editDirty &&
      !window.confirm("复盘内容尚未保存，确定离开当前编辑吗？")
    ) {
      return;
    }
    setEditDirty(false);
    action();
  };

  return (
    <div className={styles.calendarPage}>
      <header className={styles.pageHeading}>
        <div>
          <h1>历史</h1>
          <span>按日、周、月回看历史内容，查看日程、快速记录与复盘。</span>
        </div>
        <em className={styles.localOnlyState}>
          <i aria-hidden="true" />
          仅本地
        </em>
      </header>

      <CalendarToolbar
        loading={loading}
        mode={mode}
        onModeChange={(nextMode) => {
          guardEdit(() => {
            onModeChange(nextMode);
          });
        }}
        onReturnToday={() => {
          guardEdit(() => {
            onReturnToday();
          });
        }}
        onSelectDate={(date) => {
          guardEdit(() => {
            onSelectDate(date);
          });
        }}
        onShift={(amount) => {
          guardEdit(() => {
            onShift(amount);
          });
        }}
        rangeLabel={rangeLabel}
        selectedDate={selectedDate}
        today={today}
      />

      {error === null ? null : (
        <div className={styles.calendarRangeError}>
          <ErrorBanner error={error} onRetry={onRetry} />
        </div>
      )}
      {range !== null && (!range.complete || range.pendingCount > 0) ? (
        <div className={styles.calendarCompactNotices}>
          {!range.complete ? (
            <span>
              <TriangleAlert aria-hidden="true" />
              部分日期暂时无法读取，当前内容和统计可能不完整。
            </span>
          ) : null}
          {range.pendingCount > 0 ? (
            <span>
              <Clock3 aria-hidden="true" />
              当前范围有 {range.pendingCount} 天待处理，未计入正式内容。
            </span>
          ) : null}
        </div>
      ) : null}

      {mode === "day" ? (
        editingRecord !== null ? (
          <>
            <div className={styles.calendarEditToolbar}>
              <span>正在编辑 {editingRecord.date} 的结构化历史记录</span>
              <Button
                onClick={() => {
                  guardEdit(onCloseEdit);
                }}
                variant="secondary"
              >
                完成编辑
              </Button>
            </div>
            <HistoricalDayEditor
              onDirtyChange={setEditDirty}
              onOpenDocument={onOpenDocument}
              onRecordChange={onEditRecordChange}
              record={editingRecord}
            />
          </>
        ) : (
          <CalendarDayView
            day={selected}
            today={today}
            editLoading={editLoading}
            onEditDay={() => {
              onEditDate(selectedDate);
            }}
            onOpenDocument={onOpenDocument}
            selectedDate={selectedDate}
          />
        )
      ) : mode === "week" ? (
        <CalendarWeekView
          today={today}
          onGenerateReport={onGenerateReport}
          onModeChange={onModeChange}
          onOpenDocument={onOpenDocument}
          onSelectDate={onSelectDate}
          onEditDate={onEditDate}
          range={range}
          reportBusy={reportBusy}
          selected={selected}
          selectedDate={selectedDate}
          stateMap={dayStateMap}
        />
      ) : (
        <CalendarMonthView
          onGenerateReport={onGenerateReport}
          onModeChange={onModeChange}
          onOpenDocument={onOpenDocument}
          onSelectDate={onSelectDate}
          onEditDate={onEditDate}
          range={range}
          reportBusy={reportBusy}
          selected={selected}
          selectedDate={selectedDate}
          stateMap={dayStateMap}
          today={today}
        />
      )}
    </div>
  );
}

interface CalendarToolbarProps {
  loading: boolean;
  mode: CalendarMode;
  rangeLabel: string;
  selectedDate: string;
  today: string;
  onModeChange: (mode: CalendarMode) => void;
  onSelectDate: (date: string) => void;
  onShift: (amount: number) => void;
  onReturnToday: () => void;
}

function CalendarToolbar({
  loading,
  mode,
  onModeChange,
  onReturnToday,
  onSelectDate,
  onShift,
  rangeLabel,
  selectedDate,
  today,
}: CalendarToolbarProps): JSX.Element {
  return (
    <div className={styles.calendarToolbar}>
      <div aria-label="历史范围" className={styles.segmented} role="group">
        {(["day", "week", "month"] as const).map((item) => (
          <button
            aria-pressed={mode === item}
            className={mode === item ? styles.segmentedActive : undefined}
            key={item}
            onClick={() => {
              onModeChange(item);
            }}
            type="button"
          >
            {{ day: "日", week: "周", month: "月" }[item]}
          </button>
        ))}
      </div>
      <div className={styles.dateStepper}>
        <button
          aria-label="上一个日期范围"
          onClick={() => {
            onShift(-1);
          }}
          type="button"
        >
          <ChevronLeft aria-hidden="true" />
        </button>
        <CalendarDatePicker
          label={rangeLabel}
          onSelectDate={onSelectDate}
          selectedDate={selectedDate}
          today={today}
        />
        <button
          aria-label="下一个日期范围"
          disabled={(() => {
            // 历史页只回看过去（R-166）：向前不再越过今天。
            const next = shiftedCalendarDate(selectedDate, mode, 1);
            return mode === "month"
              ? next.slice(0, 7) > today.slice(0, 7)
              : next > today;
          })()}
          onClick={() => {
            onShift(1);
          }}
          type="button"
        >
          <ChevronRight aria-hidden="true" />
        </button>
      </div>
      <Button className={styles.todayButton} onClick={onReturnToday} variant="ghost">
        <CalendarDays aria-hidden="true" />
        回到今天
      </Button>
      {loading ? (
        <span aria-live="polite" className={styles.calendarRangeLoading}>
          <LoaderCircle aria-hidden="true" />
          正在更新
        </span>
      ) : null}
    </div>
  );
}

interface CalendarDatePickerProps {
  label: string;
  selectedDate: string;
  today: string;
  onSelectDate: (date: string) => void;
}

function CalendarDatePicker({
  label,
  onSelectDate,
  selectedDate,
  today,
}: CalendarDatePickerProps): JSX.Element {
  const [open, setOpen] = useState(false);
  const [visibleMonth, setVisibleMonth] = useState(selectedDate);
  const rootRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!open) {
      return undefined;
    }
    setVisibleMonth(selectedDate);
    function handlePointerDown(event: PointerEvent): void {
      if (
        event.target instanceof Node &&
        rootRef.current?.contains(event.target) !== true
      ) {
        setOpen(false);
      }
    }
    function handleKeyDown(event: KeyboardEvent): void {
      if (event.key === "Escape") {
        setOpen(false);
      }
    }
    document.addEventListener("pointerdown", handlePointerDown);
    document.addEventListener("keydown", handleKeyDown);
    return () => {
      document.removeEventListener("pointerdown", handlePointerDown);
      document.removeEventListener("keydown", handleKeyDown);
    };
  }, [open, selectedDate]);

  const cells = useMemo(() => buildMonthCells(visibleMonth), [visibleMonth]);
  const bounds = monthBounds(visibleMonth);

  return (
    <div className={styles.calendarPickerRoot} ref={rootRef}>
      <button
        aria-expanded={open}
        aria-haspopup="dialog"
        className={styles.calendarPeriodTrigger}
        onClick={() => {
          setOpen((current) => !current);
        }}
        type="button"
      >
        <CalendarDays aria-hidden="true" />
        <strong>{label}</strong>
        <ChevronDown aria-hidden="true" />
      </button>
      {open ? (
        <div
          aria-label="选择回看日期"
          className={styles.calendarPickerPopover}
          role="dialog"
        >
          <header>
            <button
              aria-label="上一个月"
              onClick={() => {
                setVisibleMonth(
                  shiftedCalendarDate(visibleMonth, "month", -1),
                );
              }}
              type="button"
            >
              <ChevronLeft aria-hidden="true" />
            </button>
            <strong>{calendarRangeLabel(visibleMonth, "month")}</strong>
            <button
              aria-label="下一个月"
              disabled={
                // 历史页只回看过去（R-166）：翻月不越过当前月。
                shiftedCalendarDate(visibleMonth, "month", 1).slice(0, 7) >
                today.slice(0, 7)
              }
              onClick={() => {
                setVisibleMonth(
                  shiftedCalendarDate(visibleMonth, "month", 1),
                );
              }}
              type="button"
            >
              <ChevronRight aria-hidden="true" />
            </button>
          </header>
          <div className={styles.calendarPickerWeekdays}>
            {WEEKDAY_LABELS.map((weekday) => (
              <span key={weekday}>{weekday}</span>
            ))}
          </div>
          <div className={styles.calendarPickerGrid} role="grid">
            {cells.map((date) => {
              const isFuture = date > today;
              return (
              <button
                aria-current={date === today ? "date" : undefined}
                aria-label={dateLabel(date)}
                aria-selected={date === selectedDate}
                className={[
                  date < bounds.start || date > bounds.end
                    ? styles.calendarPickerOutside
                    : "",
                  date === selectedDate ? styles.calendarPickerSelected : "",
                  date === today ? styles.calendarPickerToday : "",
                  isFuture ? styles.calendarPickerOutside : "",
                ].join(" ")}
                disabled={isFuture}
                key={date}
                onClick={() => {
                  onSelectDate(date);
                  setOpen(false);
                }}
                role="gridcell"
                type="button"
              >
                {Number(date.slice(-2))}
              </button>
              );
            })}
          </div>
          <button
            className={styles.calendarPickerTodayAction}
            onClick={() => {
              onSelectDate(today);
              setOpen(false);
            }}
            type="button"
          >
            今天
          </button>
        </div>
      ) : null}
    </div>
  );
}

export function calendarRangeLabel(date: string, mode: CalendarMode): string {
  if (mode === "day") {
    return `${dateLabel(date)} · ${weekdayLabel(date)}`;
  }
  if (mode === "week") {
    const start = startOfWeek(date);
    return `${start.replaceAll("-", ".")} – ${addDays(start, 6).replaceAll("-", ".")}`;
  }
  const value = parseDate(date);
  return `${value.getFullYear()}年${value.getMonth() + 1}月`;
}

interface CalendarDayViewProps {
  day: CalendarDayPresentation;
  selectedDate: string;
  /** 历史页只回看过去（R-166）：未来日不提供编辑入口。 */
  today: string;
  editLoading: boolean;
  onEditDay: () => void;
  onOpenDocument: (ref: DocumentRef) => void;
}

export function CalendarDayView({
  day,
  editLoading,
  onEditDay,
  onOpenDocument,
  selectedDate,
  today,
}: CalendarDayViewProps): JSX.Element {
  return (
    <div className={styles.calendarDayColumns}>
      <section className={styles.calendarDayReview}>
        <header className={styles.calendarEditHeader}>
          <h2>
            {parseDate(selectedDate).getMonth() + 1}月
            {parseDate(selectedDate).getDate()}日 · 日回看
          </h2>
          {selectedDate <= today ? (
          <Button loading={editLoading} onClick={onEditDay} variant="secondary">
            <Pencil aria-hidden="true" />
            编辑这一天
          </Button>
          ) : null}
        </header>
        {/*
          The calendar day-review page has more vertical chrome than the today
          page (date h2 + status bar), so pass extra density chrome to keep the
          timeline from overflowing the viewport.
        */}
        <ScheduleDayOverview
          extraDensityChromePx={80}
          readOnly
          schedules={day.schedules}
        />
      </section>
      <aside className={styles.calendarDayRail}>
        <section className={styles.calendarRailCard}>
          <small>所选日期</small>
          <h2>{dateLabel(selectedDate)}</h2>
          <span>{weekdayLabel(selectedDate)} · 本地日期</span>
          <div className={styles.calendarStatusRow}>
            <StatusBadge status={day.status} label={day.statusLabel} />
            {day.pendingLabel !== null && day.status === "reviewed" ? (
              <StatusBadge status="pending_update" label={day.pendingLabel} />
            ) : null}
          </div>
        </section>
        <section className={styles.calendarRailCard}>
          <header>
            <span>
              <NotebookPen aria-hidden="true" />
              <strong>快速记录</strong>
            </span>
            <em>{day.quickNotes.length} 条</em>
          </header>
          {day.quickNotes.length === 0 ? (
            <p className={styles.calendarRailEmpty}>这一天暂无快速记录。</p>
          ) : (
            <div className={styles.calendarQuickNotes}>
              {day.quickNotes.map((note) => (
                <p key={note.id}>
                  <time>{note.time}</time>
                  <span>{note.content}</span>
                </p>
              ))}
            </div>
          )}
        </section>
        <section className={styles.calendarRailCard}>
          <header>
            <span>
              <RotateCcw aria-hidden="true" />
              <strong>复盘内容</strong>
            </span>
            <StatusBadge
              label={day.status === "reviewed" ? "已填写" : "未填写"}
              status={day.status === "reviewed" ? "reviewed" : "empty"}
            />
          </header>
          <p>{day.message ?? day.reviewSummary}</p>
        </section>
        <section className={styles.calendarRailCard}>
          <header>
            <span>
              <FileText aria-hidden="true" />
              <strong>Markdown 文档</strong>
            </span>
            <StatusBadge label={day.statusLabel} status={day.status} />
          </header>
          <p className={styles.calendarArtifactPath}>
            {day.documentRef?.path ??
              `我的记录/每日卡片/${selectedDate.slice(0, 4)}/${selectedDate.slice(5, 7)}/${selectedDate}.md`}
          </p>
          <Button
            disabled={!day.canOpenOriginal}
            onClick={() => {
              if (day.documentRef !== null) {
                onOpenDocument(day.documentRef);
              }
            }}
            variant="secondary"
          >
            <FileText aria-hidden="true" />
            打开原文件
          </Button>
        </section>
      </aside>
    </div>
  );
}

interface CalendarWeekViewProps {
  selected: CalendarDayPresentation;
  selectedDate: string;
  /** 历史页只回看过去（R-166）：未来日不提供编辑入口。 */
  today: string;
  stateMap: Map<string, ReviewDayState>;
  range: ReviewRange | null;
  reportBusy: boolean;
  onSelectDate: (date: string) => void;
  onEditDate: (date: string) => void;
  onModeChange: (mode: CalendarMode) => void;
  onOpenDocument: (ref: DocumentRef) => void;
  onGenerateReport: (kind: ReportKind, overwrite: boolean) => void;
}

export function CalendarWeekView({
  onEditDate,
  onGenerateReport,
  onModeChange,
  onOpenDocument,
  onSelectDate,
  range,
  reportBusy,
  selected,
  selectedDate,
  stateMap,
  today,
}: CalendarWeekViewProps): JSX.Element {
  const weekStart = startOfWeek(selectedDate);
  const dates = useMemo(
    () => Array.from({ length: 7 }, (_, index) => addDays(weekStart, index)),
    [weekStart],
  );
  const days = useMemo(
    () =>
      dates.map((date) =>
        calendarDayPresentation(date, stateMap.get(date)),
      ),
    [dates, stateMap],
  );
  const stats = useMemo(() => calendarPeriodStats(days), [days]);

  return (
    <div className={styles.calendarColumns}>
      <main>
        <CalendarOverview
          badge="7 天"
          label="本周概览"
          stats={stats}
          subtitle={`${weekStart.slice(5).replace("-", ".")} – ${addDays(weekStart, 6).slice(5).replace("-", ".")}`}
        />
        <div className={styles.weekGrid}>
          {days.map((day) => (
            <button
              aria-pressed={day.date === selectedDate}
              className={
                day.date === selectedDate ? styles.weekSelected : undefined
              }
              key={day.date}
              onClick={() => {
                onSelectDate(day.date);
              }}
              type="button"
            >
              <header>
                <strong>{weekdayLabel(day.date)}</strong>
                <span>{day.date.slice(5).replace("-", ".")}</span>
              </header>
              <WeekSection
                empty="暂无日程"
                icon={CalendarDays}
                items={day.schedules.map((item) => item.content)}
                label="日程"
              />
              <WeekSection
                empty="暂无记录"
                icon={NotebookPen}
                items={day.quickNotes.map((item) => item.content)}
                label="快速记录"
              />
              <WeekSection
                badge={day.status === "reviewed" ? "已复盘" : "未填写"}
                empty="暂无复盘"
                icon={RotateCcw}
                items={day.status === "reviewed" ? [day.reviewSummary] : []}
                label="复盘"
              />
              <footer>
                <i
                  className={
                    day.hasContent ? styles.dotOrange : styles.dotGray
                  }
                />
                {day.statusLabel}
                {day.pendingLabel !== null && day.status === "reviewed"
                  ? " · 同步未完成"
                  : ""}
              </footer>
            </button>
          ))}
        </div>
      </main>
      <div className={styles.calendarDetailRail}>
        <CalendarSelectedDetail
          day={selected}
          onEditDay={
            selected.date <= today
              ? () => {
                  onEditDate(selected.date);
                }
              : undefined
          }
          onOpenDay={() => {
            onModeChange("day");
          }}
        />
        <PeriodTools
          kind="week"
          onGenerateReport={onGenerateReport}
          onOpenDocument={onOpenDocument}
          range={range}
          reportBusy={reportBusy}
        />
      </div>
    </div>
  );
}

interface WeekSectionProps {
  label: string;
  items: string[];
  empty: string;
  badge?: string;
  icon: typeof CalendarDays;
}

function WeekSection({
  badge,
  empty,
  icon: Icon,
  items,
  label,
}: WeekSectionProps): JSX.Element {
  const visibleItems = items.slice(0, 3);
  const remainder = items.length - visibleItems.length;
  return (
    <section>
      <h3>
        <Icon aria-hidden="true" />
        {label}
        <span>{badge ?? items.length}</span>
      </h3>
      {items.length === 0 ? (
        <p>{empty}</p>
      ) : (
        <>
          {visibleItems.map((item, index) => (
            <p key={`${index}-${item}`}>· {item}</p>
          ))}
          {remainder > 0 ? <p>+{remainder}</p> : null}
        </>
      )}
    </section>
  );
}

interface WeekBoardPaneProps {
  selectedDate: string;
  stateMap: Map<string, ReviewDayState>;
  today: string;
  onSelectDate: (date: string) => void;
}

const WEEK_DOT_LABELS: Record<CalendarDayDot, string> = {
  reviewed: "已复盘",
  recorded: "未复盘",
  planned: "已规划",
};

/**
 * 周日历板（统一日历左栏，周档）：每天一行的行式布局——
 * 星期日期 | 完成进度环 | 日程/快记摘要（可换行）| 状态点。
 * 高度随内容自适应，空日在摘要区居中显示一行提示。
 */
export function WeekBoardPane({
  onSelectDate,
  selectedDate,
  stateMap,
  today,
}: WeekBoardPaneProps): JSX.Element {
  const weekStart = startOfWeek(selectedDate);
  const dates = useMemo(
    () => Array.from({ length: 7 }, (_, index) => addDays(weekStart, index)),
    [weekStart],
  );
  return (
    <div aria-label="周日历" className={styles.weekRowBoard}>
      {dates.map((date) => {
        const day = calendarDayPresentation(date, stateMap.get(date));
        const done = day.schedules.filter((item) => item.completed).length;
        const hasSummary =
          day.schedules.length > 0 || day.quickNotes.length > 0;
        const dot = calendarDayDot(day, today);
        return (
          <button
            aria-pressed={date === selectedDate}
            className={[
              styles.weekRow,
              date === selectedDate ? styles.weekRowSelected : "",
            ].join(" ")}
            key={date}
            onClick={() => {
              onSelectDate(date);
            }}
            type="button"
          >
            <span className={styles.weekRowDate}>
              <strong>{weekdayLabel(date)}</strong>
              <em>{date.slice(5).replace("-", ".")}</em>
              {date === today ? (
                <i className={styles.weekTodayTag}>今天</i>
              ) : null}
            </span>
            <span className={styles.weekRowProgress}>
              <WeekProgressRing done={done} total={day.schedules.length} />
              <span>
                {day.schedules.length === 0
                  ? "无日程"
                  : `${done}/${day.schedules.length}`}
              </span>
            </span>
            <span className={styles.weekRowSummary}>
              {hasSummary ? (
                <>
                  {day.schedules.slice(0, 3).map((item) => (
                    <p key={item.id}>· {item.content}</p>
                  ))}
                  {day.schedules.length > 3 ? (
                    <p>+{day.schedules.length - 3} 条日程</p>
                  ) : null}
                  {day.quickNotes.slice(0, 2).map((note) => (
                    <p className={styles.weekRowNote} key={note.id}>
                      ✎ {note.content}
                    </p>
                  ))}
                  {day.quickNotes.length > 2 ? (
                    <p>+{day.quickNotes.length - 2} 条快记</p>
                  ) : null}
                </>
              ) : (
                <p className={styles.weekRowEmpty}>暂无记录</p>
              )}
            </span>
            <span className={styles.weekRowState}>
              {dot === null ? null : (
                <>
                  <i className={dayDotClass(dot)} />
                  {WEEK_DOT_LABELS[dot]}
                  {day.pendingLabel === "同步未完成" && day.hasContent
                    ? " · 同步未完成"
                    : ""}
                </>
              )}
            </span>
          </button>
        );
      })}
    </div>
  );
}

/** 每日日程完成进度环（小尺寸 SVG，中心显示完成数）。 */
function WeekProgressRing({
  done,
  total,
}: {
  done: number;
  total: number;
}): JSX.Element {
  const ratio = total === 0 ? 0 : done / total;
  const circumference = 2 * Math.PI * 15;
  return (
    <svg
      aria-hidden="true"
      className={styles.weekProgressRing}
      viewBox="0 0 36 36"
    >
      <circle
        className={styles.weekProgressTrack}
        cx="18"
        cy="18"
        fill="none"
        r="15"
        strokeWidth="4"
      />
      <circle
        className={styles.weekProgressValue}
        cx="18"
        cy="18"
        fill="none"
        r="15"
        strokeDasharray={`${(circumference * ratio).toFixed(2)} ${circumference.toFixed(2)}`}
        strokeLinecap="round"
        strokeWidth="4"
        transform="rotate(-90 18 18)"
      />
      <text
        className={styles.weekProgressText}
        dominantBaseline="central"
        textAnchor="middle"
        x="18"
        y="18"
      >
        {total === 0 ? "–" : done}
      </text>
    </svg>
  );
}

interface MonthBoardPaneProps {
  selectedDate: string;
  stateMap: Map<string, ReviewDayState>;
  today: string;
  onSelectDate: (date: string) => void;
}

/**
 * 大月历网格（统一日历左栏，日/月档共用）：每格日期 + 日程/快记数 + 状态点，
 * 选中日高亮。点击格子切换选中日期。
 */
export function MonthBoardPane({
  onSelectDate,
  selectedDate,
  stateMap,
  today,
}: MonthBoardPaneProps): JSX.Element {
  const bounds = monthBounds(selectedDate);
  const cells = useMemo(() => buildMonthCells(selectedDate), [selectedDate]);
  const monthRowCount = cells.length / 7;
  const value = parseDate(selectedDate);
  const monthBoardStyle = {
    "--calendar-month-cell-height": monthCellHeightForRows(monthRowCount),
  } as CSSProperties;

  return (
    <section
      aria-label={`${value.getFullYear()}年${value.getMonth() + 1}月月历`}
      className={styles.monthBoard}
      style={monthBoardStyle}
    >
      <div className={styles.monthWeekdays}>
        {WEEKDAY_LABELS.map((weekday) => (
          <span key={weekday}>{weekday}</span>
        ))}
      </div>
      <div className={styles.monthGrid} role="grid">
        {cells.map((date) => {
          const day = calendarDayPresentation(date, stateMap.get(date));
          const inMonth = date >= bounds.start && date <= bounds.end;
          return (
            <button
              aria-current={date === today ? "date" : undefined}
              aria-label={`${dateLabel(date)}，${day.statusLabel}`}
              aria-selected={date === selectedDate}
              className={[
                date === selectedDate ? styles.monthSelected : "",
                date === today ? styles.monthToday : "",
                inMonth ? "" : styles.monthOutside,
              ].join(" ")}
              key={date}
              onClick={() => {
                onSelectDate(date);
              }}
              role="gridcell"
              type="button"
            >
              <strong>{Number(date.slice(-2))}</strong>
              {day.schedules.length > 0 || day.quickNotes.length > 0 ? (
                <span>
                  {day.schedules.length > 0
                    ? `${day.schedules.length} 日程`
                    : ""}
                  {day.quickNotes.length > 0
                    ? `${day.schedules.length > 0 ? "  " : ""}${day.quickNotes.length} 快记`
                    : ""}
                </span>
              ) : null}
              <span className={styles.monthStatusDots}>
                <i className={dayDotClass(calendarDayDot(day, today))} />
                {day.pendingLabel !== null && day.hasContent ? (
                  <i className={styles.dotPending} />
                ) : null}
              </span>
            </button>
          );
        })}
      </div>
    </section>
  );
}

interface YearBoardPaneProps {
  selectedDate: string;
  today: string;
  /** 点击整月卡片 → 选中该月（不跳转），右栏切到该月的月规划。 */
  onSelectMonth: (date: string) => void;
}

/**
 * 年日历板（统一日历左栏，年档）：12 个小月历，整卡点击选中该月
 * （高亮，不跳转）。小月历本身为纯导航定位（R-158「无状态标记点」取向）。
 */
export function YearBoardPane({
  onSelectMonth,
  selectedDate,
  today,
}: YearBoardPaneProps): JSX.Element {
  const year = selectedDate.slice(0, 4);
  const months = useMemo(
    () =>
      Array.from(
        { length: 12 },
        (_, index) => `${year}-${String(index + 1).padStart(2, "0")}-01`,
      ),
    [year],
  );
  return (
    <section aria-label={`${year}年日历`} className={styles.yearBoard}>
      {months.map((monthStart) => {
        const month = monthStart.slice(0, 7);
        const cells = buildMonthCells(monthStart);
        return (
          <button
            aria-label={`${year}年${Number(month.slice(5))}月`}
            aria-pressed={month === selectedDate.slice(0, 7)}
            className={[
              styles.yearMonthCard,
              month === today.slice(0, 7) ? styles.yearMonthCurrent : "",
              month === selectedDate.slice(0, 7)
                ? styles.yearMonthSelected
                : "",
            ].join(" ")}
            key={month}
            onClick={() => {
              onSelectMonth(monthStart);
            }}
            type="button"
          >
            <header>
              <h3>{Number(month.slice(5))}月</h3>
              {month === today.slice(0, 7) ? <em>本月</em> : null}
            </header>
            <div className={styles.yearMonthWeekdays}>
              {WEEKDAY_LABELS.map((weekday) => (
                <span key={weekday}>{weekday}</span>
              ))}
            </div>
            <div className={styles.yearMonthGrid}>
              {cells.map((date) => (
                <span
                  className={[
                    date.slice(0, 7) === month ? "" : styles.yearDayOutside,
                    date === today ? styles.yearDayToday : "",
                  ].join(" ")}
                  key={date}
                >
                  {Number(date.slice(-2))}
                </span>
              ))}
            </div>
          </button>
        );
      })}
    </section>
  );
}

interface CalendarMonthViewProps {
  selected: CalendarDayPresentation;
  selectedDate: string;
  today: string;
  stateMap: Map<string, ReviewDayState>;
  range: ReviewRange | null;
  reportBusy: boolean;
  onSelectDate: (date: string) => void;
  onEditDate: (date: string) => void;
  onModeChange: (mode: CalendarMode) => void;
  onOpenDocument: (ref: DocumentRef) => void;
  onGenerateReport: (kind: ReportKind, overwrite: boolean) => void;
}

export function CalendarMonthView({
  onEditDate,
  onGenerateReport,
  onModeChange,
  onOpenDocument,
  onSelectDate,
  range,
  reportBusy,
  selected,
  selectedDate,
  stateMap,
  today,
}: CalendarMonthViewProps): JSX.Element {
  const bounds = monthBounds(selectedDate);
  const cells = useMemo(() => buildMonthCells(selectedDate), [selectedDate]);
  const monthDates = useMemo(
    () =>
      cells.filter((date) => date >= bounds.start && date <= bounds.end),
    [bounds.end, bounds.start, cells],
  );
  const monthDays = useMemo(
    () =>
      monthDates.map((date) =>
        calendarDayPresentation(date, stateMap.get(date)),
      ),
    [monthDates, stateMap],
  );
  const stats = useMemo(() => calendarPeriodStats(monthDays), [monthDays]);
  const value = parseDate(selectedDate);

  return (
    <div className={styles.calendarColumns}>
      <main>
        <CalendarOverview
          badge={`${monthDates.length} 天`}
          label="本月概览"
          showLegend={stats.contentDays > 0}
          stats={stats}
          subtitle={`${value.getFullYear()}年${value.getMonth() + 1}月`}
        />
        <MonthBoardPane
          onSelectDate={onSelectDate}
          selectedDate={selectedDate}
          stateMap={stateMap}
          today={today}
        />
      </main>
      <div className={styles.calendarDetailRail}>
        <CalendarSelectedDetail
          day={selected}
          onEditDay={() => {
            onEditDate(selected.date);
          }}
          onOpenDay={() => {
            onModeChange("day");
          }}
        />
        <PeriodTools
          kind="month"
          onGenerateReport={onGenerateReport}
          onOpenDocument={onOpenDocument}
          range={range}
          reportBusy={reportBusy}
        />
      </div>
    </div>
  );
}

interface PeriodToolsProps {
  kind: ReportKind;
  range: ReviewRange | null;
  reportBusy: boolean;
  onOpenDocument: (ref: DocumentRef) => void;
  onGenerateReport: (kind: ReportKind, overwrite: boolean) => void;
}

export function PeriodTools({
  kind,
  onGenerateReport,
  onOpenDocument,
  range,
  reportBusy,
}: PeriodToolsProps): JSX.Element {
  const isWeek = kind === "week";
  const existingReport = isWeek ? range?.weeklyReport : range?.monthlyReport;
  const hasFormalRecord =
    range?.days.some((day) => day.kind === "record") === true;

  return (
    <section
      aria-label={isWeek ? "本周统计与周报" : "本月统计与月报"}
      className={styles.calendarPeriodTools}
    >
      <header>
        <span>
          <BarChart3 aria-hidden="true" />
          <strong>{isWeek ? "本周统计与周报" : "本月统计与月报"}</strong>
        </span>
      </header>
      <div className={styles.calendarPeriodToolsBody}>
        <div
          aria-label="类别统计"
          className={styles.calendarCategoryStats}
          role="list"
        >
          {(range?.stats ?? []).map((stat) => (
            <span key={stat.category} role="listitem">
              <strong>{REVIEW_CATEGORY_LABELS[stat.category]}</strong>
              <small>
                {stat.count}
                {stat.percentage === null ? "" : ` · ${stat.percentage}%`}
              </small>
            </span>
          ))}
          {range?.stats.length === 0 || range === null ? (
            <p>暂无类别统计</p>
          ) : null}
        </div>

        <footer>
          {existingReport !== null && existingReport !== undefined ? (
            <>
              <Button
                disabled={reportBusy}
                onClick={() => {
                  onOpenDocument(existingReport);
                }}
                variant="primary"
              >
                <FileText aria-hidden="true" />
                打开{isWeek ? "周" : "月"}报
              </Button>
              <Button
                disabled={reportBusy}
                onClick={() => {
                  onGenerateReport(kind, true);
                }}
                variant="danger"
              >
                <RefreshCw aria-hidden="true" />
                重新生成
              </Button>
            </>
          ) : (
            <Button
              disabled={!hasFormalRecord || reportBusy}
              loading={reportBusy}
              onClick={() => {
                onGenerateReport(kind, false);
              }}
              variant="primary"
            >
              <FileText aria-hidden="true" />
              生成{isWeek ? "周" : "月"}报
            </Button>
          )}
          {!hasFormalRecord && existingReport === null ? (
            <small>当前周期暂无正式记录，不能生成报告。</small>
          ) : null}
        </footer>
      </div>
    </section>
  );
}

interface CalendarOverviewProps {
  badge: string;
  label: string;
  subtitle: string;
  stats: CalendarPeriodStats;
  showLegend?: boolean;
}

function CalendarOverview({
  badge,
  label,
  showLegend = false,
  stats,
  subtitle,
}: CalendarOverviewProps): JSX.Element {
  return (
    <section className={styles.calendarOverview}>
      <header>
        <span>
          <strong>{label}</strong>
          <small>{subtitle}</small>
        </span>
        <em>{badge}</em>
      </header>
      <div className={styles.calendarOverviewStats}>
        <span>
          <CalendarDays aria-hidden="true" />
          <strong>{stats.contentDays}</strong>
          有内容天数
        </span>
        <span>
          <CheckCircle2 aria-hidden="true" />
          <strong>{stats.reviewedDays}</strong>
          已复盘天数
        </span>
        <span>
          <Clock3 aria-hidden="true" />
          <strong>{stats.unreviewedDays}</strong>
          待处理天数
        </span>
        <span>
          <NotebookPen aria-hidden="true" />
          <strong>{stats.quickNoteCount}</strong>
          快速记录条数
        </span>
      </div>
      {showLegend ? (
        <div className={styles.calendarLegend}>
          <span>
            <CalendarDays aria-hidden="true" /> 有日程
          </span>
          <span>
            <NotebookPen aria-hidden="true" /> 快速记录
          </span>
          <span>
            <i className={styles.dotGreen} /> 已复盘
          </span>
          <span>
            <i className={styles.dotOrange} /> 有内容
          </span>
          <span>
            <i className={styles.dotGray} /> 无数据
          </span>
        </div>
      ) : null}
    </section>
  );
}

interface CalendarSelectedDetailProps {
  day: CalendarDayPresentation;
  /** 切到完整日回看（周/月档详情用）；日档本身已是完整视图，可不传以隐藏入口。 */
  onOpenDay?: (() => void) | undefined;
  /** 历史页只回看过去（R-166）：未来日不提供编辑入口。 */
  onEditDay?: (() => void) | undefined;
  /** 自定义动作区（按时间方向分流：编辑当天/去今日页/规划这一天）；传入时替代默认按钮。 */
  actions?: ReactNode;
}

export function CalendarSelectedDetail({
  actions,
  day,
  onEditDay,
  onOpenDay,
}: CalendarSelectedDetailProps): JSX.Element {
  return (
    <aside className={styles.calendarSelectedDetail}>
      <header>
        <h2>{dateLabel(day.date)}</h2>
        <span>{weekdayLabel(day.date)} · 本地日期</span>
        <div className={styles.calendarStatusRow}>
          <StatusBadge label={day.statusLabel} status={day.status} />
          {day.pendingLabel !== null && day.status === "reviewed" ? (
            <StatusBadge label={day.pendingLabel} status="pending_update" />
          ) : null}
        </div>
      </header>
      <div className={styles.detailCounters}>
        <span>
          <CalendarDays aria-hidden="true" />
          <strong>{day.schedules.length}</strong> 日程
        </span>
        <span>
          <NotebookPen aria-hidden="true" />
          <strong>{day.quickNotes.length}</strong> 快速记录
        </span>
      </div>
      <DetailSection
        empty="当天暂无日程安排。"
        items={day.schedules.map((item) => item.content)}
        title="日程安排"
      />
      <DetailSection
        empty="当天暂无快速记录。"
        items={day.quickNotes.map(
          (item) => `· ${item.time === "" ? "" : `${item.time} `}${item.content}`,
        )}
        title="快速记录"
      />
      <section>
        <h3>复盘摘要</h3>
        <p>{day.message ?? day.reviewSummary}</p>
      </section>
      {actions !== undefined ? (
        actions
      ) : (
        <>
          {onOpenDay !== undefined ? (
            <Button onClick={onOpenDay} variant={day.hasContent ? "primary" : "secondary"}>
              查看完整日回看
            </Button>
          ) : null}
          {onEditDay !== undefined ? (
            <Button onClick={onEditDay} variant="secondary">
              <Pencil aria-hidden="true" />
              编辑当天
            </Button>
          ) : null}
        </>
      )}
    </aside>
  );
}

function DetailSection({
  empty,
  items,
  title,
}: {
  empty: string;
  items: string[];
  title: string;
}): JSX.Element {
  const visibleItems = items.slice(0, 4);
  return (
    <section>
      <h3>{title}</h3>
      {visibleItems.length === 0 ? <p>{empty}</p> : null}
      {visibleItems.map((item, index) => (
        <p key={`${index}-${item}`}>{item}</p>
      ))}
      {items.length > visibleItems.length ? (
        <p>+{items.length - visibleItems.length}</p>
      ) : null}
    </section>
  );
}

function StatusBadge({
  label,
  status,
}: {
  label: string;
  status: CalendarDayStatus;
}): JSX.Element {
  return (
    <em
      className={`${styles.calendarStatusBadge} ${styles[`calendarStatus_${status}`] ?? ""}`}
    >
      {label}
    </em>
  );
}

/** 日历格子状态点（v0.6 统一日历）：绿=已复盘、橙=有记录未复盘、蓝=有规划。 */
export type CalendarDayDot = "reviewed" | "recorded" | "planned";

export function calendarDayDot(
  day: CalendarDayPresentation,
  today: string,
): CalendarDayDot | null {
  if (day.status === "reviewed") {
    return "reviewed";
  }
  if (day.date < today) {
    // 过去日：只有确有记录才出现橙点，空日无点。
    return day.hasContent ? "recorded" : null;
  }
  // 今天/未来：有日程安排或存在草稿卡（DayPlanPanel 规划产生的待处理态）即为有规划。
  if (day.schedules.length > 0 || day.pendingLabel === "待处理") {
    return "planned";
  }
  return null;
}

function dayDotClass(dot: CalendarDayDot | null): string {
  if (dot === "reviewed") {
    return styles.dotGreen ?? "";
  }
  if (dot === "recorded") {
    return styles.dotOrange ?? "";
  }
  if (dot === "planned") {
    return styles.dotBlue ?? "";
  }
  return "";
}
