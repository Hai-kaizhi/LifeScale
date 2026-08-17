import type { ClockPort } from "../domain/ports";

/**
 * Production `ClockPort`. The interface is synchronous (`today(): string`), so
 * it cannot go through an async Tauri command; the device-local clock is the
 * source of truth (PRD G9: 日期和时间使用设备本地口径).
 *
 * `today()` returns the local `YYYY-MM-DD` (used as the workspace date key and
 * the `beforeDate` for the cross-day pending list). `now()` returns a full
 * ISO-8601 timestamp with the local timezone offset; it is stored verbatim as
 * `DailyWorkspace.lastSavedAt` and `QuickNote.createdAt`.
 */
export class LocalClockPort implements ClockPort {
  today(): string {
    const now = new Date();
    const year = now.getFullYear();
    const month = String(now.getMonth() + 1).padStart(2, "0");
    const day = String(now.getDate()).padStart(2, "0");
    return `${year}-${month}-${day}`;
  }

  now(): string {
    // toISOString() is UTC; instead format with the local offset so the
    // timestamp matches the device-local reading the user sees.
    const now = new Date();
    const offsetMinutes = -now.getTimezoneOffset();
    const sign = offsetMinutes >= 0 ? "+" : "-";
    const absoluteMinutes = Math.abs(offsetMinutes);
    const offsetHours = String(Math.floor(absoluteMinutes / 60)).padStart(
      2,
      "0",
    );
    const offsetMinutesPart = String(absoluteMinutes % 60).padStart(2, "0");
    const local = new Date(now.getTime() - offsetMinutes * 60_000);
    const iso = local.toISOString().replace(/\.\d{3}Z$/, "");
    return `${iso}${sign}${offsetHours}:${offsetMinutesPart}`;
  }
}
