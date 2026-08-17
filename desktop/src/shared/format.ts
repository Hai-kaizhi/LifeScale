import type { ScheduleTime } from "../domain/model";

export function formatDate(date: string): string {
  const value = new Date(`${date}T12:00:00+08:00`);
  return new Intl.DateTimeFormat("zh-CN", {
    year: "numeric",
    month: "long",
    day: "numeric",
    weekday: "long",
  }).format(value);
}

export function formatTime(iso: string | null): string {
  if (iso === null) {
    return "尚未保存";
  }
  return new Intl.DateTimeFormat("zh-CN", {
    hour: "2-digit",
    minute: "2-digit",
    hour12: false,
  }).format(new Date(iso));
}

export function formatScheduleTime(time: ScheduleTime): string | null {
  if (time.mode === "unscheduled") {
    return null;
  }
  if (time.mode === "point") {
    return time.at;
  }
  return `${time.start}–${time.endsAtDayBoundary ? "24:00" : time.end}`;
}
