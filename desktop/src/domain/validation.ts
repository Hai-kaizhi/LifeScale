import type { RangeScheduleTime, ScheduleTime } from "./model";

const TIME_PATTERN = /^(?:[01]\d|2[0-3]):[0-5]\d$/;
const WINDOWS_INVALID_NAME_PATTERN = /[<>:"/\\|?*]/;
const WINDOWS_RESERVED_NAMES = new Set([
  "CON",
  "PRN",
  "AUX",
  "NUL",
  ...Array.from({ length: 9 }, (_, index) => `COM${index + 1}`),
  ...Array.from({ length: 9 }, (_, index) => `LPT${index + 1}`),
]);

export function normalizeRequired(
  value: string,
  emptyMessage: string,
): { ok: true; value: string } | { ok: false; message: string } {
  const normalized = value.trim();
  return normalized.length > 0
    ? { ok: true, value: normalized }
    : { ok: false, message: emptyMessage };
}

export function createScheduleTime(
  start: string,
  end: string,
):
  | { ok: true; value: RangeScheduleTime }
  | { ok: false; message: string } {
  if (!TIME_PATTERN.test(start)) {
    return { ok: false, message: "请选择有效的开始时间" };
  }
  if (!TIME_PATTERN.test(end)) {
    return { ok: false, message: "请选择有效的结束时间" };
  }
  return {
    ok: true,
    value: {
      mode: "range",
      start,
      end,
      endsAtDayBoundary: false,
    },
  };
}

export function createPointScheduleTime(
  at: string,
): { ok: true; value: ScheduleTime } | { ok: false; message: string } {
  if (!TIME_PATTERN.test(at)) {
    return { ok: false, message: "请选择有效的时间" };
  }
  return {
    ok: true,
    value: {
      mode: "point",
      at,
    },
  };
}

export function validateVaultName(
  value: string,
): { ok: true; value: string } | { ok: false; message: string } {
  const normalized = value.trim();
  if (normalized.length === 0) {
    return { ok: false, message: "请输入仓库名称" };
  }
  if (normalized.length > 64) {
    return { ok: false, message: "仓库名称不能超过 64 个字符" };
  }
  if (
    normalized === "." ||
    normalized === ".." ||
    WINDOWS_INVALID_NAME_PATTERN.test(normalized) ||
    Array.from(normalized).some((character) => character.charCodeAt(0) <= 31) ||
    normalized.endsWith(".") ||
    normalized.endsWith(" ")
  ) {
    return {
      ok: false,
      message: "仓库名称包含 Windows 不允许的字符或结尾",
    };
  }
  const stem = normalized.split(".")[0]?.toUpperCase() ?? "";
  if (WINDOWS_RESERVED_NAMES.has(stem)) {
    return { ok: false, message: "该名称是 Windows 保留名称，请更换" };
  }
  return { ok: true, value: normalized };
}
