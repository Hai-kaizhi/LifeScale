import {
  Check,
  CheckCircle2,
  Clock3,
  Ellipsis,
  ListChecks,
} from "lucide-react";
import {
  useCallback,
  useLayoutEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
  type KeyboardEvent as ReactKeyboardEvent,
  type MouseEvent as ReactMouseEvent,
  type ReactNode,
} from "react";
import type { ScheduleCategory, ScheduleItem } from "../domain/model";
import { SCHEDULE_CATEGORY_LABELS } from "../domain/model";
import {
  ScheduleContextMenu,
  type ScheduleContextMenuHandle,
} from "./ScheduleContextMenu";
import {
  buildTimelineLayouts,
  buildTimelinePeriodLayouts,
  formatTimelineMinute,
  minuteToTimelinePixel,
  timelineStartMinute,
  timelineTotalHeight,
} from "./timelineLayout";
import { useTimelinePixelsPerHour } from "./useTimelinePixelsPerHour";
import styles from "./workspace-redesign.module.css";

const PERIOD_CLASS = {
  dawn: styles.periodDawn ?? "",
  morning: styles.periodMorning ?? "",
  noon: styles.periodNoon ?? "",
  afternoon: styles.periodAfternoon ?? "",
  evening: styles.periodEvening ?? "",
};

const CATEGORY_CLASS: Record<ScheduleCategory, string> = {
  work: styles.categoryWork ?? "",
  study: styles.categoryStudy ?? "",
  life: styles.categoryLife ?? "",
};

export function scheduleTimeLabel(item: ScheduleItem): string {
  if (item.time.mode === "unscheduled") {
    return "未安排";
  }
  if (item.time.mode === "point") {
    return item.time.at;
  }
  return `${item.time.start}–${
    item.time.endsAtDayBoundary ? "24:00" : item.time.end
  }`;
}

interface ScheduleDayOverviewProps {
  schedules: readonly ScheduleItem[];
  readOnly?: boolean;
  saving?: boolean;
  /**
   * Optional compact "今日复盘" module rendered under the checklist (today
   * page only). When present, the side column (checklist + review) is anchored
   * to the timeline panel height so 日程清单高度 + 今日复盘高度 = 时间轴高度, with the
   * checklist scrolling internally when it overflows. Hidden on readOnly
   * (calendar day-review) pages, which render their own review material.
   */
  reviewPanel?: ReactNode;
  /**
   * Extra vertical chrome (px) to subtract when computing the adaptive timeline
   * density. The today page needs ~360px (heading + headers + paddings); the
   * calendar day-review page renders an additional date header + status bar, so
   * it passes a larger offset to keep the timeline from overflowing.
   */
  extraDensityChromePx?: number;
  onDeleteSchedule?: (item: ScheduleItem) => void;
  onEditSchedule?: (item: ScheduleItem) => void;
  onToggleScheduleCompleted?: (item: ScheduleItem) => void;
  onToggleScheduleFocus?: (item: ScheduleItem) => void;
}

export function ScheduleDayOverview({
  extraDensityChromePx = 0,
  onDeleteSchedule,
  onEditSchedule,
  onToggleScheduleCompleted,
  onToggleScheduleFocus,
  readOnly = false,
  reviewPanel,
  saving = false,
  schedules,
}: ScheduleDayOverviewProps): JSX.Element {
  const contextMenuRef = useRef<ScheduleContextMenuHandle>(null);
  // Anchors for the side-column balance (checklist + review = timeline height).
  const contentRef = useRef<HTMLDivElement | null>(null);
  const timelinePanelRef = useRef<HTMLElement | null>(null);
  const [wideLayout, setWideLayout] = useState(false);
  const [timelinePanelHeight, setTimelinePanelHeight] = useState<number | null>(
    null,
  );

  /*
   * The side column only mirrors the timeline height in the wide two-column
   * layout (the `@container schedule-board (min-width: 720px)` breakpoint).
   * Track the content width ourselves — the container query measures the
   * schedule board's content box, which equals this element's border-box
   * width — so the fixed height is only applied when the CSS actually shows
   * the columns side by side.
   */
  useLayoutEffect(() => {
    const content = contentRef.current;
    if (content === null) {
      return;
    }
    const measure = (): void => {
      setWideLayout(content.getBoundingClientRect().width >= 720);
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(content);
    return () => {
      observer.disconnect();
    };
  }, []);

  /*
   * Anchor 日程清单高度 + 今日复盘高度 to the timeline panel: measure the
   * timeline panel's actual height (header + unscheduled bar + canvas) and
   * pin the side column to it, so both columns always end on the same bottom
   * edge no matter how tall the timeline is. The checklist flexes with
   * internal scrolling; the review module stays pinned at the bottom.
   */
  useLayoutEffect(() => {
    const panel = timelinePanelRef.current;
    if (panel === null) {
      return;
    }
    const measure = (): void => {
      setTimelinePanelHeight(panel.offsetHeight);
    };
    measure();
    const observer = new ResizeObserver(measure);
    observer.observe(panel);
    return () => {
      observer.disconnect();
    };
  }, []);
  // R103-5: completion stats only count tasks, not records.
  const taskSchedules = schedules.filter((item) => item.kind !== "record");
  const completed = taskSchedules.filter((item) => item.completed).length;
  const timelineAxis = useMemo(
    () => ({ startMinute: timelineStartMinute(schedules) }),
    [schedules],
  );
  /*
   * Adaptive timeline density: scale pixels-per-hour with the viewport width so
   * event cards, period blocks and hour ticks grow on large screens (and stay
   * at the legacy 28px/h on small screens). Anchored on window width to avoid
   * the circular dependency between canvas height and density.
   */
  const pixelsPerHour = useTimelinePixelsPerHour(
    timelineAxis.startMinute,
    extraDensityChromePx,
  );
  const unscheduledItems = useMemo(
    () => schedules.filter((item) => item.time.mode === "unscheduled"),
    [schedules],
  );
  const timelineLayouts = useMemo(
    () => buildTimelineLayouts(schedules, timelineAxis, pixelsPerHour),
    [schedules, timelineAxis, pixelsPerHour],
  );
  const timelinePeriods = useMemo(
    () => buildTimelinePeriodLayouts(timelineAxis, pixelsPerHour),
    [timelineAxis, pixelsPerHour],
  );
  const timelineHeight = timelineTotalHeight(timelineAxis, pixelsPerHour);
  const timelineTicks = useMemo(() => {
    const standardTicks = [0, 180, 360, 540, 720, 900, 1080, 1260, 1440]
      .filter((minute) => minute >= timelineAxis.startMinute);
    return standardTicks[0] === timelineAxis.startMinute
      ? standardTicks
      : [timelineAxis.startMinute, ...standardTicks];
  }, [timelineAxis.startMinute]);

  const openContextMenu = useCallback(
    (event: ReactMouseEvent<HTMLElement>, item: ScheduleItem) => {
      if (readOnly) {
        return;
      }
      event.preventDefault();
      event.stopPropagation();
      contextMenuRef.current?.open(item, {
        x: event.clientX,
        y: event.clientY,
      });
    },
    [readOnly],
  );

  const openContextMenuFromKeyboard = useCallback(
    (event: ReactKeyboardEvent<HTMLElement>, item: ScheduleItem) => {
      if (
        readOnly ||
        (event.key !== "ContextMenu" &&
          !(event.shiftKey && event.key === "F10"))
      ) {
        return;
      }
      event.preventDefault();
      event.stopPropagation();
      const rect = event.currentTarget.getBoundingClientRect();
      contextMenuRef.current?.open(item, {
        x: rect.left + Math.min(rect.width, 32),
        y: rect.top + Math.min(rect.height, 28),
      });
    },
    [readOnly],
  );

  const openContextMenuFromButton = useCallback(
    (event: ReactMouseEvent<HTMLButtonElement>, item: ScheduleItem) => {
      event.preventDefault();
      event.stopPropagation();
      const rect = event.currentTarget.getBoundingClientRect();
      contextMenuRef.current?.open(item, {
        x: rect.right,
        y: rect.bottom,
      });
    },
    [],
  );

  const deleteSchedule = useCallback(
    (item: ScheduleItem) => {
      onDeleteSchedule?.(item);
    },
    [onDeleteSchedule],
  );
  const editSchedule = useCallback(
    (item: ScheduleItem) => {
      onEditSchedule?.(item);
    },
    [onEditSchedule],
  );
  const toggleScheduleCompleted = useCallback(
    (item: ScheduleItem) => {
      onToggleScheduleCompleted?.(item);
    },
    [onToggleScheduleCompleted],
  );
  const toggleScheduleFocus = useCallback(
    (item: ScheduleItem) => {
      onToggleScheduleFocus?.(item);
    },
    [onToggleScheduleFocus],
  );

  function timelineEventContent(item: ScheduleItem): ReactNode {
    return (
      <>
        <strong>{item.content}</strong>
        <span>
          <small>{scheduleTimeLabel(item)}</small>
          <em>{SCHEDULE_CATEGORY_LABELS[item.category]}</em>
        </span>
      </>
    );
  }

  return (
    <div
      className={styles.scheduleContent}
      data-read-only={readOnly ? "true" : undefined}
      ref={contentRef}
    >
      <section className={styles.timelinePanel} ref={timelinePanelRef}>
        <header className={styles.scheduleSubheader}>
          <span>
            <Clock3 aria-hidden="true" />
            <strong>时间轴</strong>
          </span>
        </header>
        {unscheduledItems.length > 0 ? (
          <section aria-label="未安排日程" className={styles.unscheduledSection}>
            <span>未安排</span>
            <div>
              {unscheduledItems.map((item) =>
                readOnly ? (
                  <article
                    className={[
                      styles.unscheduledItem,
                      CATEGORY_CLASS[item.category],
                      item.isFocus ? styles.timelineEventFocused : "",
                      item.completed ? styles.timelineEventCompleted : "",
                    ].join(" ")}
                    key={item.id}
                  >
                    <strong>{item.content}</strong>
                    <em>{SCHEDULE_CATEGORY_LABELS[item.category]}</em>
                  </article>
                ) : (
                  <button
                    className={[
                      styles.unscheduledItem,
                      CATEGORY_CLASS[item.category],
                      item.isFocus ? styles.timelineEventFocused : "",
                      item.completed ? styles.timelineEventCompleted : "",
                    ].join(" ")}
                    key={item.id}
                    onClick={() => {
                      onEditSchedule?.(item);
                    }}
                    onContextMenu={(event) => {
                      openContextMenu(event, item);
                    }}
                    onKeyDown={(event) => {
                      openContextMenuFromKeyboard(event, item);
                    }}
                    type="button"
                  >
                    <strong>{item.content}</strong>
                    <em>{SCHEDULE_CATEGORY_LABELS[item.category]}</em>
                  </button>
                ),
              )}
            </div>
          </section>
        ) : null}
        <div className={styles.timelineViewport}>
          <div
            className={styles.timelineCanvas}
            style={{ height: `${timelineHeight}px` }}
          >
            {timelinePeriods.map((period) => (
              <div
                className={`${styles.periodBlock} ${PERIOD_CLASS[period.tone]}`}
                key={period.label}
                style={{ height: `${period.height}px`, top: `${period.top}px` }}
              >
                <strong>{period.label}</strong>
                <span>{period.time}</span>
              </div>
            ))}
            <div className={styles.timelineTrack}>
              {timelineTicks.map((minute) => (
                <span
                  className={styles.timelineHour}
                  data-edge={
                    minute === timelineAxis.startMinute
                      ? "start"
                      : minute === 1440
                        ? "end"
                        : undefined
                  }
                  key={minute}
                  style={{
                    top: `${minuteToTimelinePixel(minute, timelineAxis, pixelsPerHour)}px`,
                  }}
                >
                  <time>{formatTimelineMinute(minute)}</time>
                </span>
              ))}
              {timelineLayouts.map((layout) => {
                const item = layout.item;
                const className = [
                  styles.timelineEvent,
                  layout.kind === "point"
                    ? styles.timelinePointEvent
                    : styles.timelineRangeEvent,
                  CATEGORY_CLASS[item.category],
                  item.isFocus ? styles.timelineEventFocused : "",
                  item.completed ? styles.timelineEventCompleted : "",
                ].join(" ");
                const eventStyle = {
                  "--timeline-event-height": `${layout.height}px`,
                  left: `calc(${
                    (layout.lane / layout.laneCount) * 100
                  }% + ${layout.lane === 0 ? 8 : 4}px)`,
                  top: `${layout.top}px`,
                  width: `calc(${100 / layout.laneCount}% - ${
                    layout.lane === 0 ? 12 : 8
                  }px)`,
                } as CSSProperties;
                const label = `${item.content}，${scheduleTimeLabel(item)}，${
                  SCHEDULE_CATEGORY_LABELS[item.category]
                }`;

                return readOnly ? (
                  <article
                    aria-label={label}
                    className={className}
                    data-full-title={item.content}
                    key={item.id}
                    style={eventStyle}
                  >
                    {timelineEventContent(item)}
                  </article>
                ) : (
                  <button
                    aria-label={label}
                    className={className}
                    data-full-title={item.content}
                    key={item.id}
                    onClick={() => {
                      onEditSchedule?.(item);
                    }}
                    onContextMenu={(event) => {
                      openContextMenu(event, item);
                    }}
                    onKeyDown={(event) => {
                      openContextMenuFromKeyboard(event, item);
                    }}
                    style={eventStyle}
                    type="button"
                  >
                    {timelineEventContent(item)}
                  </button>
                );
              })}
            </div>
          </div>
        </div>
      </section>

      <div
        className={styles.scheduleSideColumn}
        data-pinned={
          reviewPanel !== undefined && wideLayout && timelinePanelHeight !== null
            ? "true"
            : undefined
        }
        style={
          reviewPanel !== undefined && wideLayout && timelinePanelHeight !== null
            ? { height: `${timelinePanelHeight}px` }
            : undefined
        }
      >
      <section className={styles.checklistPanel}>
        <header className={styles.scheduleSubheader}>
          <span>
            <CheckCircle2 aria-hidden="true" />
            <strong>日程清单</strong>
          </span>
          <span className={styles.checklistSummary}>
            已完成 {completed} / {taskSchedules.length}
            <span className={styles.scheduleCount}>{taskSchedules.length}</span>
          </span>
        </header>
        <div className={styles.checklistItems}>
          {schedules.map((item) => (
            <article
              className={`${styles.checklistRow} ${
                item.isFocus ? styles.checklistRowFocused : ""
              }`}
              key={item.id}
              onContextMenu={(event) => {
                openContextMenu(event, item);
              }}
              onKeyDown={(event) => {
                openContextMenuFromKeyboard(event, item);
              }}
              tabIndex={readOnly ? undefined : 0}
            >
              {item.kind === "record" ? (
                <span aria-hidden="true" className={styles.recordDot} />
              ) : readOnly ? (
                <span
                  aria-label={item.completed ? "已完成" : "未完成"}
                  className={
                    item.completed ? styles.checkButtonDone : styles.checkButton
                  }
                >
                  {item.completed ? <Check aria-hidden="true" /> : null}
                </span>
              ) : (
                <button
                  aria-label={item.completed ? "标记为未完成" : "标记为完成"}
                  className={
                    item.completed ? styles.checkButtonDone : styles.checkButton
                  }
                  disabled={saving}
                  onClick={() => {
                    onToggleScheduleCompleted?.(item);
                  }}
                  type="button"
                >
                  {item.completed ? <Check aria-hidden="true" /> : null}
                </button>
              )}
              <div
                className={`${styles.scheduleRowContent} ${
                  item.completed ? styles.itemCompleted : ""
                }`}
              >
                <strong>{item.content}</strong>
                <small>{scheduleTimeLabel(item)}</small>
              </div>
              {readOnly ? null : (
                <div className={styles.checklistActions}>
                  <button
                    aria-label={`更多日程操作：${item.content}`}
                    className={styles.cardActionButton}
                    data-tooltip="更多操作"
                    disabled={saving}
                    onClick={(event) => {
                      openContextMenuFromButton(event, item);
                    }}
                    type="button"
                  >
                    <Ellipsis aria-hidden="true" />
                  </button>
                </div>
              )}
              <span className={styles.checklistCategory}>
                {SCHEDULE_CATEGORY_LABELS[item.category]}
              </span>
            </article>
          ))}
          {schedules.length === 0 ? (
            <div className={styles.listEmpty}>
              <ListChecks aria-hidden="true" />
              <strong>暂无日程</strong>
              <span>点击上方“新建日程”开始安排。</span>
            </div>
          ) : null}
        </div>
      </section>
      {readOnly ? null : reviewPanel}
      </div>

      {readOnly ? null : (
        <ScheduleContextMenu
          disabled={saving}
          onDelete={deleteSchedule}
          onEdit={editSchedule}
          onToggleCompleted={toggleScheduleCompleted}
          onToggleFocus={toggleScheduleFocus}
          ref={contextMenuRef}
        />
      )}
    </div>
  );
}
