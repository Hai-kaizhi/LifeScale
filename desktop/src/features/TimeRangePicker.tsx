import { useRef } from "react";
import { TimePicker } from "antd";
import type { Dayjs } from "dayjs";
import dayjs from "dayjs";
import styles from "./TimeRangePicker.module.css";

/**
 * A time-range picker built on Ant Design v6's `TimePicker`.
 *
 * Why this exists: the native `<input type="time">` rendered a clunky,
 * unstyleable system popup inside the Tauri WebView, and a self-drawn spinner
 * looked unprofessional. antd's `TimePicker` gives a real scroll/keyboard panel
 * that matches the rest of the form.
 *
 * Contract: the component is controlled with `value: { start: "HH:MM"; end:
 * "HH:MM" }` and emits the next pair via `onChange`. It owns the start→end
 * duration carry, the quick presets, and the duration hint; the host dialog
 * keeps the cross-midnight / `endsAtDayBoundary` logic (unchanged).
 */
export interface TimeRangeValue {
  start: string;
  end: string;
}

export interface TimeRangePickerProps {
  value: TimeRangeValue;
  onChange: (next: TimeRangeValue) => void;
  disabled?: boolean;
}

const TIME_FORMAT = "HH:mm";
const MAX_MINUTE_OF_DAY = 23 * 60 + 59;

function parseHM(value: string): { hour: number; minute: number } | null {
  const match = /^(\d{2}):(\d{2})$/.exec(value);
  if (match === null) {
    return null;
  }
  return { hour: Number(match[1]), minute: Number(match[2]) };
}

function toDayjs(value: string): Dayjs {
  const parsed = dayjs(value, TIME_FORMAT, true);
  return parsed.isValid() ? parsed : dayjs("09:00", TIME_FORMAT, true);
}

function fromDayjs(value: Dayjs | null): string {
  if (value === null) {
    return "09:00";
  }
  return value.format(TIME_FORMAT);
}

/** Minutes between start and end on a single day; null if either is invalid. */
function durationMinutes(start: string, end: string): number | null {
  const s = parseHM(start);
  const e = parseHM(end);
  if (s === null || e === null) {
    return null;
  }
  return e.hour * 60 + e.minute - (s.hour * 60 + s.minute);
}

function formatDuration(minutes: number): string {
  if (minutes <= 0) {
    return "0 分钟";
  }
  const hours = Math.floor(minutes / 60);
  const mins = minutes % 60;
  if (hours === 0) {
    return `${mins} 分钟`;
  }
  if (mins === 0) {
    return `${hours} 小时`;
  }
  return `${hours} 小时 ${mins} 分钟`;
}

export function TimeRangePicker({
  value,
  onChange,
  disabled = false,
}: TimeRangePickerProps): JSX.Element {
  // Anchor the antd popup inside this component (and thus inside the modal)
  // instead of document.body — the modal's focus trap otherwise intercepts the
  // portal and the popup can render behind the backdrop.
  const containerRef = useRef<HTMLDivElement>(null);
  const getPopupContainer = (): HTMLElement =>
    containerRef.current ?? document.body;

  /**
   * When the start changes, carry the existing duration forward by shifting the
   * end in lockstep — unless that would overflow the day, in which case we leave
   * end alone and let the user express a cross-midnight intent explicitly.
   */
  function handleStartChange(next: Dayjs | null): void {
    const nextStart = fromDayjs(next);
    const prevDuration = durationMinutes(value.start, value.end);
    let nextEnd = value.end;
    if (prevDuration !== null && prevDuration > 0) {
      const s = parseHM(nextStart);
      if (s !== null) {
        const endTotal = s.hour * 60 + s.minute + prevDuration;
        if (endTotal <= MAX_MINUTE_OF_DAY) {
          nextEnd = formatHM(Math.floor(endTotal / 60), endTotal % 60);
        }
      }
    }
    onChange({ start: nextStart, end: nextEnd });
  }

  function handleEndChange(next: Dayjs | null): void {
    onChange({ start: value.start, end: fromDayjs(next) });
  }

  const duration = durationMinutes(value.start, value.end);
  // Cross-midnight is surfaced by the host dialog (it owns the warning copy);
  // here we only show the duration hint for clean same-day spans.
  const showDuration = duration !== null && duration > 0;

  return (
    <div ref={containerRef} className={styles.container}>
      <div className={styles.fields}>
        <div className={styles.field}>
          <span className={styles.label}>开始时间</span>
          <TimePicker
            allowClear={false}
            disabled={disabled}
            format={TIME_FORMAT}
            getPopupContainer={getPopupContainer}
            minuteStep={5}
            onChange={handleStartChange}
            placeholder="开始"
            size="middle"
            value={toDayjs(value.start)}
            variant="outlined"
          />
        </div>
        <div className={styles.field}>
          <span className={styles.label}>结束时间</span>
          <TimePicker
            allowClear={false}
            disabled={disabled}
            format={TIME_FORMAT}
            getPopupContainer={getPopupContainer}
            minuteStep={5}
            onChange={handleEndChange}
            placeholder="结束"
            size="middle"
            value={toDayjs(value.end)}
            variant="outlined"
          />
        </div>
      </div>
      {showDuration ? (
        <p className={styles.durationHint}>
          持续 <strong>{formatDuration(duration)}</strong>
        </p>
      ) : null}
    </div>
  );
}

function formatHM(hour: number, minute: number): string {
  return `${String(hour).padStart(2, "0")}:${String(minute).padStart(2, "0")}`;
}
