import type { PlanDocument, PlanKind, PlanPeriod } from "../../domain/model";

// 计划页纯函数：周期计算、md 行级编辑、清单条目解析。
// 与 Rust 侧 crates/lifescale-core/src/plan.rs 的契约保持一致：
// lineNumber 为 1 基（parse_plan 中 index + 1），复选框语法 `- [ ]`/`- [x]`。
// 清单条目 = md 复选框行；类型标签以 `[任务] `/`[记录] ` 前缀写在条目文本里，
// 沿用每日卡片 `- [x] [工作] 内容` 的既有惯例，不算新的私有语法。

const DAY_MS = 86_400_000;

export function dateKey(date: Date): string {
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
}

export function dateFrom(key: string): Date {
  return new Date(`${key}T12:00:00`);
}

export function isoWeek(date: Date): { year: number; week: number } {
  const current = new Date(date.getFullYear(), date.getMonth(), date.getDate(), 12);
  current.setDate(current.getDate() + 3 - ((current.getDay() + 6) % 7));
  const firstThursday = new Date(current.getFullYear(), 0, 4, 12);
  firstThursday.setDate(firstThursday.getDate() + 3 - ((firstThursday.getDay() + 6) % 7));
  return { year: current.getFullYear(), week: 1 + Math.round((current.getTime() - firstThursday.getTime()) / (7 * DAY_MS)) };
}

const WEEKDAY_LABELS = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];

export function periodFor(kind: PlanKind, anchor: string): PlanPeriod {
  if (kind === "day") return { kind, key: anchor };
  const date = dateFrom(anchor);
  if (kind === "week") {
    const value = isoWeek(date);
    return { kind, key: `${value.year}-W${String(value.week).padStart(2, "0")}` };
  }
  if (kind === "month") return { kind, key: anchor.slice(0, 7) };
  return { kind, key: anchor.slice(0, 4) };
}

export function weekMonday(key: string): Date {
  const [yearText, weekText] = key.split("-W");
  const jan4 = new Date(Number(yearText), 0, 4, 12);
  jan4.setDate(jan4.getDate() - ((jan4.getDay() + 6) % 7) + (Number(weekText) - 1) * 7);
  return jan4;
}

export function addMonths(month: string, amount: number): string {
  const [year, value] = month.split("-").map(Number);
  const date = new Date(year ?? 2000, (value ?? 1) - 1 + amount, 1, 12);
  return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}`;
}

export function calendarMonthWindow(center: string): string[] {
  return Array.from({ length: 13 }, (_, index) => addMonths(center, index - 6));
}

export function monthLabel(month: string): string {
  const [year, value] = month.split("-");
  return `${year}年${Number(value)}月`;
}

export function monthCells(month: string): string[] {
  const [year, value] = month.split("-").map(Number);
  const first = new Date(year ?? 2000, (value ?? 1) - 1, 1, 12);
  first.setDate(first.getDate() - ((first.getDay() + 6) % 7));
  return Array.from({ length: 42 }, (_, index) => {
    const day = new Date(first);
    day.setDate(first.getDate() + index);
    return dateKey(day);
  });
}

export function markdownAnchor(value: string): string {
  return value.trim().toLowerCase().replace(/\s+/g, "-").replace(/[^\p{L}\p{N}_-]/gu, "");
}

export function normalizeRepoPath(value: string): string {
  const parts: string[] = [];
  for (const part of value.replace(/\\/g, "/").split("/")) {
    if (!part || part === ".") continue;
    if (part === "..") parts.pop();
    else parts.push(part);
  }
  return parts.join("/");
}

/** 新建计划文件的骨架：一级标题 + `## 计划` 清单区块。 */
export function planDocumentTemplate(period: PlanPeriod): string {
  const label = period.kind === "week" ? "本周" : period.kind === "month" ? "本月" : "本年";
  return `# ${period.key} ${label}计划\n\n## 计划\n`;
}

/**
 * 翻转指定行（1 基 lineNumber，与 Rust parse_plan 对齐）的复选框标记：
 * `- [ ]` ↔ `- [x]`，仅替换标记字符，保留缩进、文本与行尾（含 CRLF）。
 * 行不存在或不再是合法复选框行时返回 null。
 * 注意：只替换标记位置本身，不锚定行尾——JS 正则的 `.` 不匹配 `\r`，
 * 锚定行尾会让 CRLF 文件（Windows 仓库常见）的行匹配失败。
 */
export function toggleCheckboxLine(source: string, lineNumber: number): string | null {
  const lines = source.split("\n");
  const index = lineNumber - 1;
  const line = lines[index];
  if (line === undefined) return null;
  const match = /^(\s*-\s*\[)([ xX])(\])/.exec(line);
  if (!match) return null;
  const marker = match[2] === " " ? "x" : " ";
  const markerIndex = (match[1] ?? "").length;
  lines[index] = `${line.slice(0, markerIndex)}${marker}${line.slice(markerIndex + 1)}`;
  return lines.join("\n");
}

/** 删除指定行（1 基）；行不存在时返回 null。 */
export function removeLine(source: string, lineNumber: number): string | null {
  const lines = source.split("\n");
  const index = lineNumber - 1;
  if (lines[index] === undefined) return null;
  lines.splice(index, 1);
  return lines.join("\n");
}

/** 清单条目的类型标签：任务（可勾选）/记录（圆点）。 */
export type PlanItemKind = "task" | "record";

const PLAN_ITEM_KIND_LABELS: Record<PlanItemKind, string> = {
  task: "任务",
  record: "记录",
};

export function planItemKindLabel(kind: PlanItemKind): string {
  return PLAN_ITEM_KIND_LABELS[kind];
}

const KIND_PREFIX = /^\[(任务|记录)\]\s+/;

/** 带类型标签的条目文本，如 `[任务] 完成需求分析`。 */
export function formatPlanItem(kind: PlanItemKind, text: string): string {
  return `[${planItemKindLabel(kind)}] ${text}`;
}

export interface PlanChecklistItem {
  lineNumber: number;
  checked: boolean;
  /** 去除 `[任务] `/`[记录] ` 前缀后的内容 */
  text: string;
  kind: PlanItemKind | null;
}

/** 把文档的复选框派生数据解析为清单条目（含类型标签提取；空文本条目是旧模板残留，不展示）。 */
export function planChecklistItems(document: PlanDocument): PlanChecklistItem[] {
  return document.checkboxes
    .map((item) => {
      const match = KIND_PREFIX.exec(item.text);
      if (!match) {
        return { lineNumber: item.lineNumber, checked: item.checked, text: item.text, kind: null };
      }
      const kind: PlanItemKind = match[1] === "任务" ? "task" : "record";
      return {
        lineNumber: item.lineNumber,
        checked: item.checked,
        text: item.text.slice(match[0].length),
        kind,
      };
    })
    .filter((item) => item.text.trim() !== "");
}

/**
 * 追加一条清单条目：目标文件不存在时返回完整骨架 + 条目，否则在末尾追加复选框行。
 */
export function appendPlanItem(period: PlanPeriod, source: string, kind: PlanItemKind, text: string): string {
  const line = `- [ ] ${formatPlanItem(kind, text.trim())}`;
  if (!source.trim()) return `${planDocumentTemplate(period)}${line}\n`;
  const normalized = source.replace(/\s+$/, "");
  return `${normalized}\n${line}\n`;
}

/**
 * 替换指定行（1 基）的条目内容与类型标签，保留勾选状态、缩进与行尾（含 CRLF）。
 * 行不存在或不再是合法复选框行时返回 null。
 */
export function replacePlanItem(source: string, lineNumber: number, kind: PlanItemKind, text: string): string | null {
  const lines = source.split("\n");
  const index = lineNumber - 1;
  const line = lines[index];
  if (line === undefined) return null;
  const match = /^(\s*-\s*\[)([ xX])(\]\s*)/.exec(line);
  if (!match) return null;
  const trailing = line.slice(match[0].length).endsWith("\r") ? "\r" : "";
  lines[index] = `${match[1]}${match[2]}] ${formatPlanItem(kind, text.trim())}${trailing}`;
  return lines.join("\n");
}

/**
 * 按新顺序重排文档中的复选框行（拖动排序）：非复选框行原位不动，
 * 复选框行按 orderedLineNumbers 依次填入原复选框位置。
 * 传入的不是「全部且仅全部」复选框行时返回 null。
 */
export function reorderPlanItems(source: string, orderedLineNumbers: number[]): string | null {
  const lines = source.split("\n");
  const byNumber = new Map<number, string>();
  const checkboxLines = new Set<number>();
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index] ?? "";
    if (/^\s*-\s*\[/.test(line)) {
      const lineNumber = index + 1;
      checkboxLines.add(lineNumber);
      byNumber.set(lineNumber, line);
    }
  }
  if (
    orderedLineNumbers.length !== checkboxLines.size ||
    orderedLineNumbers.some((value) => !byNumber.has(value)) ||
    new Set(orderedLineNumbers).size !== orderedLineNumbers.length
  ) {
    return null;
  }
  const queue = orderedLineNumbers.map((value) => byNumber.get(value) as string);
  let cursor = 0;
  const result = lines.map((line, index) => {
    if (checkboxLines.has(index + 1)) {
      const next = queue[cursor] ?? line;
      cursor += 1;
      return next;
    }
    return line;
  });
  return result.join("\n");
}

/** ISO 周 key 的人类可读区间，如 "8月10日–16日"（跨月则为 "8月31日–9月6日"）。 */
export function weekRangeLabel(key: string): string {
  const monday = weekMonday(key);
  const sunday = new Date(monday);
  sunday.setDate(monday.getDate() + 6);
  const start = `${monday.getMonth() + 1}月${monday.getDate()}日`;
  const end = monday.getMonth() === sunday.getMonth()
    ? `${sunday.getDate()}日`
    : `${sunday.getMonth() + 1}月${sunday.getDate()}日`;
  return `${start}–${end}`;
}

/** 顶部周期按钮显示的周期标签：日=「2026年8月15日 · 周六」，周=「2026年第33周 · 8月10日–16日」，
 *  月=「2026年8月」，年=「2026年」。 */
export function periodLabel(period: PlanPeriod): string {
  if (period.kind === "day") {
    const date = dateFrom(period.key);
    return `${date.getFullYear()}年${date.getMonth() + 1}月${date.getDate()}日 · ${WEEKDAY_LABELS[date.getDay()]}`;
  }
  if (period.kind === "week") {
    const [year, week] = period.key.split("-W");
    return `${year}年第${Number(week)}周 · ${weekRangeLabel(period.key)}`;
  }
  if (period.kind === "month") {
    const [year, month] = period.key.split("-");
    return `${year}年${Number(month)}月`;
  }
  return `${period.key}年`;
}

const WEEK_REVIEW_HEADING = "## 周复盘";

/** 读取周计划文件中 `## 周复盘` 节的正文；无该节时返回空串。 */
export function planReviewBodyOf(source: string): string {
  const lines = source.split("\n");
  let start = -1;
  for (let index = 0; index < lines.length; index += 1) {
    if (lines[index]?.trim() === WEEK_REVIEW_HEADING) start = index;
  }
  if (start < 0) return "";
  let end = lines.length;
  for (let index = start + 1; index < lines.length; index += 1) {
    const trimmed = (lines[index] ?? "").trimStart();
    if (trimmed.startsWith("# ") || trimmed.startsWith("## ")) {
      end = index;
      break;
    }
  }
  return lines.slice(start + 1, end).join("\n").trim();
}

/**
 * 把复盘正文写入周计划文件的 `## 周复盘` 节：节存在则替换其正文（保留其余内容），
 * 不存在则在文末追加该节。返回新 source，由调用方带指纹写盘。
 */
export function upsertPlanReview(source: string, body: string): string {
  const lines = source.split("\n");
  while (lines.length > 0 && lines[lines.length - 1] === "") {
    lines.pop();
  }
  let start = -1;
  for (let index = 0; index < lines.length; index += 1) {
    if (lines[index]?.trim() === WEEK_REVIEW_HEADING) start = index;
  }
  const replacement = ["", ...body.trim().split("\n"), ""];
  if (start >= 0) {
    let end = lines.length;
    for (let index = start + 1; index < lines.length; index += 1) {
      const trimmed = (lines[index] ?? "").trimStart();
      if (trimmed.startsWith("# ") || trimmed.startsWith("## ")) {
        end = index;
        break;
      }
    }
    lines.splice(start + 1, end - (start + 1), ...replacement);
  } else {
    if (lines.length > 0) lines.push("");
    lines.push(WEEK_REVIEW_HEADING);
    lines.push(...replacement);
  }
  return `${lines.join("\n")}\n`;
}

