import {
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from "react";
import {
  CalendarDays,
  ChevronDown,
  ChevronLeft,
  ChevronRight,
  LoaderCircle,
  Pencil,
  TriangleAlert,
} from "lucide-react";
import type { CapabilityError } from "../../domain/errors";
import {
  REVIEW_CATEGORY_LABELS,
  type DailyRecord,
  type DocumentRef,
  type ReportKind,
  type ReviewRange,
} from "../../domain/model";
import { Button, ErrorBanner } from "../../shared/ui";
import {
  WEEKDAY_LABELS,
  CalendarSelectedDetail,
  MonthBoardPane,
  WeekBoardPane,
  YearBoardPane,
  addDays,
  buildMonthCells,
  calendarDayPresentation,
  dateLabel,
  monthBounds,
  startOfWeek,
  weekdayLabel,
} from "../calendarView";
import { HistoricalDayEditor } from "../HistoricalDayEditor";
import DayPlanPanel from "../plan/DayPlanPanel";
import PlanListPanel from "../plan/PlanListPanel";
import { periodFor } from "../plan/planFormat";
import { TodayCalendarSwitch } from "../todayCalendarSwitch";
import styles from "../workspace-redesign.module.css";

/**
 * 统一日历（v0.6，R-168）：计划与历史折叠进今日页的「日历模式」。
 * 布局为「左大日历 + 右详情」——左栏随粒度切换（周=7 天卡片带完成进度环、
 * 日/月=大月历网格、年=12 小月历板），右栏按时间方向分流：
 * 未来（含当前周期）= 计划清单/日计划（可编辑）；今天 = 去今日页编辑；
 * 过去 = 只读日详情 + 周报/月报 + 历史日编辑。编辑入口唯一。
 */
export type UnifiedMode = "day" | "week" | "month" | "year";

interface UnifiedCalendarProps {
  vaultId: string;
  mode: UnifiedMode;
  selectedDate: string;
  today: string;
  range: ReviewRange | null;
  loading: boolean;
  error: CapabilityError | null;
  reportBusy: boolean;
  editingRecord?: DailyRecord | null;
  editLoading?: boolean;
  /** 切换粒度；可带目标日期（年→月下钻一次导航到位，避免旧日期闪烁）。 */
  onModeChange: (mode: UnifiedMode, date?: string) => void;
  onSelectDate: (date: string) => void;
  onShift: (amount: number) => void;
  onReturnToday: () => void;
  /** 切回今日页（今日模式）。 */
  onReturnToTodayPage: () => void;
  onRetry: () => void;
  onOpenDocument: (ref: DocumentRef) => void;
  onGenerateReport: (kind: ReportKind, overwrite: boolean) => void;
  onEditDate: (date: string) => void;
  onCloseEdit: () => void;
  onEditRecordChange: (record: DailyRecord) => void;
}

/** 周期是否整体早于今天（全部过去 → 回顾侧）。 */
function periodIsPast(mode: UnifiedMode, date: string, today: string): boolean {
  if (mode === "day") {
    return date < today;
  }
  if (mode === "week") {
    return addDays(startOfWeek(date), 6) < today;
  }
  if (mode === "month") {
    return monthBounds(date).end < today;
  }
  return date.slice(0, 4) < today.slice(0, 4);
}

export function UnifiedCalendar({
  editingRecord = null,
  error,
  loading,
  mode,
  onEditDate,
  onEditRecordChange,
  onCloseEdit,
  onGenerateReport,
  onModeChange,
  onOpenDocument,
  onRetry,
  onReturnToday,
  onReturnToTodayPage,
  onSelectDate,
  onShift,
  range,
  reportBusy,
  selectedDate,
  today,
  vaultId,
}: UnifiedCalendarProps): JSX.Element {
  const [editDirty, setEditDirty] = useState(false);
  // 周/月/年右栏视图：默认显示当前周期的粗略规划；周/月点左栏日期切「日详情」，
  // 年点月卡切该月的「月规划」。切换粒度时回到默认规划视图。
  const [railTab, setRailTab] = useState<"plan" | "day" | "month">("plan");
  const dayStateMap = useMemo(
    () => new Map(range?.days.map((day) => [day.date, day]) ?? []),
    [range?.days],
  );
  const selected = useMemo(
    () => calendarDayPresentation(selectedDate, dayStateMap.get(selectedDate)),
    [dayStateMap, selectedDate],
  );
  const rangeLabel = unifiedRangeLabel(selectedDate, mode);
  const past = periodIsPast(mode, selectedDate, today);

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

  const navigateMode = (nextMode: UnifiedMode): void => {
    guardEdit(() => {
      // 切换粒度后右栏回到默认的「规划」视图；点左栏日期才进入日详情。
      setRailTab("plan");
      onModeChange(nextMode);
    });
  };
  const navigateDate = (date: string): void => {
    guardEdit(() => {
      onSelectDate(date);
    });
  };
  const navigateShift = (amount: number): void => {
    guardEdit(() => {
      onShift(amount);
    });
  };

  /** 左栏点选日期：切换选中日并自动把右栏切到「日详情」。 */
  const selectDayFromBoard = (date: string): void => {
    guardEdit(() => {
      setRailTab("day");
      onSelectDate(date);
    });
  };

  const renderPlanList = (kind: Exclude<UnifiedMode, "day">): JSX.Element => (
    <div className={styles.unifiedPlanShell}>
      <PlanListPanel
        anchor={selectedDate}
        kind={kind}
        onAnchorChange={(nextKind, date) => {
          onModeChange(nextKind, date);
        }}
        vaultId={vaultId}
      />
    </div>
  );

  /** 日详情动作区：按时间方向分流（过去=编辑/回看，今天=去今日页，未来=规划）。 */
  const dayDetailActions = (allowOpenDay: boolean): ReactNode => {
    if (selected.date < today) {
      return (
        <>
          {allowOpenDay ? (
            <Button
              onClick={() => {
                navigateMode("day");
              }}
              variant="secondary"
            >
              查看完整日回看
            </Button>
          ) : null}
          <Button
            onClick={() => {
              onEditDate(selected.date);
            }}
            variant="primary"
          >
            <Pencil aria-hidden="true" />
            编辑当天
          </Button>
        </>
      );
    }
    if (selected.date === today) {
      return (
        <Button
          onClick={() => {
            guardEdit(onReturnToTodayPage);
          }}
          variant="primary"
        >
          去今日页编辑
        </Button>
      );
    }
    return (
      <Button
        onClick={() => {
          navigateMode("day");
        }}
        variant="primary"
      >
        规划这一天
      </Button>
    );
  };

  /** 右栏详情：粒度 × 时间方向分流（编辑态除外，编辑态整页呈现）。 */
  const renderDetail = (): JSX.Element => {
    if (mode === "day") {
      // 未来日可规划未来日程；今天只读并跳今日页编辑（R-167 契约不变）。
      if (!past) {
        return (
          <section className={styles.unifiedDetailCard}>
            <header className={styles.calendarEditHeader}>
              <h2>
                {new Date(`${selectedDate}T12:00:00`).getMonth() + 1}月
                {new Date(`${selectedDate}T12:00:00`).getDate()}日 · 日计划
              </h2>
            </header>
            <DayPlanPanel date={selectedDate} today={today} vaultId={vaultId} />
          </section>
        );
      }
      return (
        <CalendarSelectedDetail
          actions={dayDetailActions(false)}
          day={selected}
        />
      );
    }
    if (mode === "year") {
      // 年档右栏与日/周/月同构：「年规划 | 月规划」切换，默认年规划
      //（今年的粗略目标，类似月规划清单）；点左侧月卡切到该月月规划。
      return (
        <>
          <YearOverviewCard selectedDate={selectedDate} today={today} />
          <div aria-label="右栏视图" className={styles.segmented} role="group">
            <button
              aria-pressed={railTab !== "month"}
              className={
                railTab !== "month" ? styles.segmentedActive : undefined
              }
              onClick={() => {
                setRailTab("plan");
              }}
              type="button"
            >
              年规划
            </button>
            <button
              aria-pressed={railTab === "month"}
              className={
                railTab === "month" ? styles.segmentedActive : undefined
              }
              onClick={() => {
                setRailTab("month");
              }}
              type="button"
            >
              月规划
            </button>
          </div>
          {railTab === "month"
            ? renderPlanList("month")
            : renderPlanList("year")}
        </>
      );
    }
    // 周/月：「X规划 | 日详情」切换，默认规划；统计与报表工具在两栏整体上方（过去）。
    return (
      <>
        <div aria-label="右栏视图" className={styles.segmented} role="group">
          <button
            aria-pressed={railTab === "plan"}
            className={railTab === "plan" ? styles.segmentedActive : undefined}
            onClick={() => {
              setRailTab("plan");
            }}
            type="button"
          >
            {mode === "week" ? "周规划" : "月规划"}
          </button>
          <button
            aria-pressed={railTab === "day"}
            className={railTab === "day" ? styles.segmentedActive : undefined}
            onClick={() => {
              setRailTab("day");
            }}
            type="button"
          >
            日详情
          </button>
        </div>
        {railTab === "plan" ? (
          renderPlanList(mode)
        ) : (
          <CalendarSelectedDetail
            actions={dayDetailActions(true)}
            day={selected}
          />
        )}
      </>
    );
  };

  let body: JSX.Element;
  if (mode === "day" && editingRecord !== null) {
    body = (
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
    );
  } else {
    body = (
      <>
        {mode !== "day" && mode !== "year" && past ? (
          <PeriodStatsBar
            kind={mode}
            onGenerateReport={onGenerateReport}
            onOpenDocument={onOpenDocument}
            range={range}
            reportBusy={reportBusy}
          />
        ) : null}
        <div className={styles.unifiedCalendarLayout}>
          <main className={styles.unifiedCalendarBoard}>
            {mode === "week" ? (
              <WeekBoardPane
                onSelectDate={selectDayFromBoard}
                selectedDate={selectedDate}
                stateMap={dayStateMap}
                today={today}
              />
            ) : mode === "year" ? (
              <YearBoardPane
                onSelectMonth={(date) => {
                  guardEdit(() => {
                    setRailTab("month");
                    onSelectDate(date);
                  });
                }}
                selectedDate={selectedDate}
                today={today}
              />
            ) : (
              <MonthBoardPane
                onSelectDate={selectDayFromBoard}
                selectedDate={selectedDate}
                stateMap={dayStateMap}
                today={today}
              />
            )}
          </main>
          <aside className={styles.unifiedCalendarAside}>{renderDetail()}</aside>
        </div>
      </>
    );
  }

  return (
    <div className={styles.calendarPage}>
      <header className={styles.pageHeading}>
        <div>
          <h1>日历</h1>
          <span>按日、周、月、年统一规划未来、执行今天、回看过去。</span>
        </div>
        <div className={styles.pageHeadingSide}>
          <em className={styles.localOnlyState}>
            <i aria-hidden="true" />
            仅本地
          </em>
          <TodayCalendarSwitch
            active="calendar"
            onSelectCalendar={() => undefined}
            onSelectToday={() => {
              guardEdit(onReturnToTodayPage);
            }}
          />
        </div>
      </header>

      <div className={styles.calendarToolbar}>
        <div aria-label="日历粒度" className={styles.segmented} role="group">
          {(["day", "week", "month", "year"] as const).map((item) => (
            <button
              aria-pressed={mode === item}
              className={mode === item ? styles.segmentedActive : undefined}
              key={item}
              onClick={() => {
                navigateMode(item);
              }}
              type="button"
            >
              {{ day: "日", week: "周", month: "月", year: "年" }[item]}
            </button>
          ))}
        </div>
        <div className={styles.dateStepper}>
          <button
            aria-label="上一个日期范围"
            onClick={() => {
              navigateShift(-1);
            }}
            type="button"
          >
            <ChevronLeft aria-hidden="true" />
          </button>
          <UnifiedDatePicker
            label={rangeLabel}
            onSelectDate={navigateDate}
            selectedDate={selectedDate}
          />
          <button
            aria-label="下一个日期范围"
            onClick={() => {
              navigateShift(1);
            }}
            type="button"
          >
            <ChevronRight aria-hidden="true" />
          </button>
        </div>
        <Button
          className={styles.todayButton}
          onClick={() => {
            guardEdit(onReturnToday);
          }}
          variant="ghost"
        >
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

      {error === null ? null : (
        <div className={styles.calendarRangeError}>
          <ErrorBanner error={error} onRetry={onRetry} />
        </div>
      )}
      {range !== null && !range.complete && mode !== "year" ? (
        <div className={styles.calendarCompactNotices}>
          <span>
            <TriangleAlert aria-hidden="true" />
            部分日期暂时无法读取，当前内容和统计可能不完整。
          </span>
        </div>
      ) : null}

      {body}
    </div>
  );
}

export function unifiedRangeLabel(date: string, mode: UnifiedMode): string {
  if (mode === "day") {
    return `${dateLabel(date)} · ${weekdayLabel(date)}`;
  }
  if (mode === "week") {
    const start = startOfWeek(date);
    return `${start.replaceAll("-", ".")} – ${addDays(start, 6).replaceAll("-", ".")}`;
  }
  if (mode === "month") {
    const value = new Date(`${date}T12:00:00`);
    return `${value.getFullYear()}年${value.getMonth() + 1}月`;
  }
  return `${date.slice(0, 4)}年`;
}

interface YearProgress {
  year: number;
  isCurrent: boolean;
  isPast: boolean;
  week: number;
  totalWeeks: number;
  dayOfYear: number;
  totalDays: number;
  percent: number;
}

function yearProgressOf(selectedDate: string, today: string): YearProgress {
  const year = Number(selectedDate.slice(0, 4));
  const todayYear = Number(today.slice(0, 4));
  const startMs = new Date(`${year}-01-01T12:00:00`).getTime();
  const totalDays =
    Math.round(
      (new Date(`${year}-12-31T12:00:00`).getTime() - startMs) / 86_400_000,
    ) + 1;
  const isCurrent = year === todayYear;
  const isPast = year < todayYear;
  const dayOfYear = isCurrent
    ? Math.round(
        (new Date(`${today}T12:00:00`).getTime() - startMs) / 86_400_000,
      ) + 1
    : isPast
      ? totalDays
      : 0;
  const weekOf = (date: string): number =>
    Number(periodFor("week", date).key.split("W")[1]);
  return {
    year,
    isCurrent,
    isPast,
    week: isCurrent ? weekOf(today) : 0,
    totalWeeks: weekOf(`${year}-12-28`),
    dayOfYear,
    totalDays,
    percent: Math.min(100, Math.round((dayOfYear / totalDays) * 100)),
  };
}

/** 年度概览卡：年份状态、第几周/共几周、已过天数、年度进度条。 */
function YearOverviewCard({
  selectedDate,
  today,
}: {
  selectedDate: string;
  today: string;
}): JSX.Element {
  const info = useMemo(
    () => yearProgressOf(selectedDate, today),
    [selectedDate, today],
  );
  return (
    <section aria-label="年度概览" className={styles.yearOverviewCard}>
      <header>
        <strong>
          {info.year}年<span>年度概览</span>
        </strong>
        <em>
          {info.isCurrent ? "进行中" : info.isPast ? "已结束" : "未开始"}
        </em>
      </header>
      <div className={styles.yearOverviewStats}>
        <span>
          <strong>{info.isCurrent ? `第 ${info.week} 周` : `${info.totalWeeks} 周`}</strong>
          <small>共 {info.totalWeeks} 周</small>
        </span>
        <span>
          <strong>{info.dayOfYear}</strong>
          <small>
            {info.isPast ? "记录天数 / " : "已过天数 / "}
            {info.totalDays}
          </small>
        </span>
        <span>
          <strong>{info.percent}%</strong>
          <small>年度进度</small>
        </span>
      </div>
      <div
        aria-label="年度进度"
        aria-valuenow={info.percent}
        className={styles.yearProgressBar}
        role="progressbar"
      >
        <i style={{ width: `${info.percent}%` }} />
      </div>
    </section>
  );
}

interface PeriodStatsBarProps {
  kind: "week" | "month";
  range: ReviewRange | null;
  reportBusy: boolean;
  onOpenDocument: (ref: DocumentRef) => void;
  onGenerateReport: (kind: ReportKind, overwrite: boolean) => void;
}

/**
 * 周期统计条（过去周/月）：横贯两栏上方——左侧类别统计，右侧周报/月报按钮。
 */
function PeriodStatsBar({
  kind,
  onGenerateReport,
  onOpenDocument,
  range,
  reportBusy,
}: PeriodStatsBarProps): JSX.Element {
  const isWeek = kind === "week";
  const existingReport = isWeek ? range?.weeklyReport : range?.monthlyReport;
  const hasFormalRecord =
    range?.days.some((day) => day.kind === "record") === true;

  return (
    <section
      aria-label={isWeek ? "本周统计与周报" : "本月统计与月报"}
      className={styles.periodStatsBar}
    >
      <div className={styles.periodStatsMain}>
        <strong>{isWeek ? "本周统计与周报" : "本月统计与月报"}</strong>
        <div aria-label="类别统计" className={styles.periodStatsChips} role="list">
          {(range?.stats ?? []).map((stat) => (
            <span key={stat.category} role="listitem">
              <strong>{REVIEW_CATEGORY_LABELS[stat.category]}</strong>
              <small>
                {stat.count}
                {stat.percentage === null ? "" : ` · ${stat.percentage}%`}
              </small>
            </span>
          ))}
          {range === null || range.stats.length === 0 ? (
            <p>暂无类别统计</p>
          ) : null}
        </div>
      </div>
      <div className={styles.periodStatsActions}>
        {existingReport !== null && existingReport !== undefined ? (
          <>
            <Button
              disabled={reportBusy}
              onClick={() => {
                onOpenDocument(existingReport);
              }}
              variant="secondary"
            >
              打开{isWeek ? "周" : "月"}报
            </Button>
            <Button
              disabled={reportBusy}
              onClick={() => {
                onGenerateReport(kind, true);
              }}
              variant="secondary"
            >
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
            生成{isWeek ? "周" : "月"}报
          </Button>
        )}
      </div>
    </section>
  );
}

function shiftMonth(date: string, amount: number): string {
  const value = new Date(`${date}T12:00:00`);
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
  const year = value.getFullYear();
  const month = String(value.getMonth() + 1).padStart(2, "0");
  const day = String(value.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

/** 统一日历的日期选择：月格弹层，允许未来（未来=计划方向）。 */
function UnifiedDatePicker({
  label,
  onSelectDate,
  selectedDate,
}: {
  label: string;
  onSelectDate: (date: string) => void;
  selectedDate: string;
}): JSX.Element {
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
          aria-label="选择日历日期"
          className={styles.calendarPickerPopover}
          role="dialog"
        >
          <header>
            <button
              aria-label="上一个月"
              onClick={() => {
                setVisibleMonth(shiftMonth(visibleMonth, -1));
              }}
              type="button"
            >
              <ChevronLeft aria-hidden="true" />
            </button>
            <strong>{unifiedRangeLabel(visibleMonth, "month")}</strong>
            <button
              aria-label="下一个月"
              onClick={() => {
                setVisibleMonth(shiftMonth(visibleMonth, 1));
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
            {cells.map((date) => (
              <button
                aria-current={date === selectedDate ? "date" : undefined}
                aria-label={dateLabel(date)}
                aria-selected={date === selectedDate}
                className={[
                  date < bounds.start || date > bounds.end
                    ? styles.calendarPickerOutside
                    : "",
                  date === selectedDate ? styles.calendarPickerSelected : "",
                  date === new Date().toISOString().slice(0, 10)
                    ? styles.calendarPickerToday
                    : "",
                ].join(" ")}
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
            ))}
          </div>
          <button
            className={styles.calendarPickerTodayAction}
            onClick={() => {
              onSelectDate(selectedDate);
              setOpen(false);
            }}
            type="button"
          >
            当前所选
          </button>
        </div>
      ) : null}
    </div>
  );
}
