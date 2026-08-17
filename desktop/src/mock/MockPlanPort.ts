import { ok, type Result } from "../domain/errors";
import type {
  FileFingerprint,
  PlanCheckbox,
  PlanDocument,
  PlanFile,
  PlanLink,
  PlanPeriod,
  PlanPeriodSummary,
  PlanSaveOutcome,
  RolloverOutcome,
  RolloverPreview,
  WeekExecution,
  YearOverview,
} from "../domain/model";
import type { PlanPort } from "../domain/ports";

const STORAGE_KEY = "lifescale.mock.plans.v1";

function pathFor(period: PlanPeriod): string {
  const folder = period.kind === "week" ? "周" : period.kind === "month" ? "月" : "年";
  return `计划/${folder}/${period.key}.md`;
}

function hash(source: string): string {
  let value = 0x811c9dc5;
  for (let index = 0; index < source.length; index += 1) {
    value ^= source.charCodeAt(index);
    value = Math.imul(value, 0x01000193);
  }
  return (value >>> 0).toString(16).padStart(8, "0");
}

function fingerprint(source: string): FileFingerprint {
  return { contentHash: hash(source), mtimeMillis: Date.now() };
}

function parse(period: PlanPeriod, source: string): PlanDocument {
  const headings: PlanDocument["headings"] = [];
  const checkboxes: PlanCheckbox[] = [];
  const links: PlanLink[] = [];
  let heading: string | null = null;
  let fence: "`" | "~" | null = null;
  source.split("\n").forEach((line, index) => {
    const trimmed = line.trimStart();
    if (fence !== null) {
      if (trimmed.startsWith(fence.repeat(3))) fence = null;
      return;
    }
    if (trimmed.startsWith("```")) { fence = "`"; return; }
    if (trimmed.startsWith("~~~")) { fence = "~"; return; }
    const headingMatch = /^(##|###)\s+(.+?)\s*$/.exec(trimmed);
    if (headingMatch) {
      heading = headingMatch[2] ?? "";
      headings.push({ level: (headingMatch[1]?.length ?? 2) as 2 | 3, text: heading, lineNumber: index + 1 });
    }
    const checkbox = /^- \[([ xX])\]\s*(.*)$/.exec(trimmed);
    if (checkbox) {
      checkboxes.push({ checked: checkbox[1] !== " ", text: checkbox[2] ?? "", lineNumber: index + 1, heading });
    }
    for (const match of line.matchAll(/\[([^\]]+)\]\(([^)]+)\)/g)) {
      links.push({ label: match[1] ?? "", href: match[2] ?? "", lineNumber: index + 1 });
    }
  });
  return { path: pathFor(period), period, source, headings, checkboxes, links };
}

function nextWeek(key: string): PlanPeriod {
  const match = /^(\d{4})-W(\d{2})$/.exec(key);
  if (!match) return { kind: "week", key };
  const jan4 = new Date(Number(match[1]), 0, 4, 12);
  const monday = new Date(jan4);
  monday.setDate(jan4.getDate() - ((jan4.getDay() + 6) % 7) + (Number(match[2]) - 1) * 7 + 7);
  const thursday = new Date(monday);
  thursday.setDate(monday.getDate() + 3);
  const isoYear = thursday.getFullYear();
  const yearStart = new Date(isoYear, 0, 4, 12);
  const firstMonday = new Date(yearStart);
  firstMonday.setDate(yearStart.getDate() - ((yearStart.getDay() + 6) % 7));
  const week = Math.round((monday.getTime() - firstMonday.getTime()) / 604800000) + 1;
  return { kind: "week", key: `${isoYear}-W${String(week).padStart(2, "0")}` };
}

// 与 Rust 侧 shift_period(period, 1) 对齐：周→下一 ISO 周、月→下月、年→下年。
function nextPeriod(period: PlanPeriod): PlanPeriod {
  if (period.kind === "week") return nextWeek(period.key);
  if (period.kind === "month") {
    const [year, month] = period.key.split("-").map(Number);
    const date = new Date(year ?? 2000, (month ?? 1) - 1 + 1, 1, 12);
    return { kind: "month", key: `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}` };
  }
  return { kind: "year", key: String(Number(period.key) + 1) };
}

export class MockPlanPort implements PlanPort {
  private files = new Map<string, PlanFile>();

  constructor(reset = false) {
    if (reset) window.localStorage.removeItem(STORAGE_KEY);
    try {
      const stored = JSON.parse(window.localStorage.getItem(STORAGE_KEY) ?? "{}") as Record<string, PlanFile>;
      this.files = new Map(Object.entries(stored));
    } catch { this.files = new Map(); }
  }

  private persist(): void {
    window.localStorage.setItem(STORAGE_KEY, JSON.stringify(Object.fromEntries(this.files)));
  }

  load(_vaultId: string, period: PlanPeriod): Promise<Result<PlanFile | null>> {
    return Promise.resolve(ok(this.files.get(pathFor(period)) ?? null));
  }

  save(input: { vaultId: string; period: PlanPeriod; source: string; expectedFingerprint?: FileFingerprint | null; mutationId?: string }): Promise<Result<PlanSaveOutcome>> {
    const path = pathFor(input.period);
    const current = this.files.get(path);
    if (current && (!input.expectedFingerprint || current.fingerprint.contentHash !== input.expectedFingerprint.contentHash)) {
      return Promise.resolve(ok({ kind: "external_conflict", diskPlan: current, attemptedSource: input.source }));
    }
    const next: PlanFile = { document: parse(input.period, input.source), fingerprint: fingerprint(input.source), revision: Date.now() };
    this.files.set(path, next);
    this.persist();
    const value: PlanSaveOutcome = input.mutationId === undefined
      ? { kind: "saved", plan: next }
      : { kind: "saved", plan: next, mutationId: input.mutationId };
    return Promise.resolve(ok(value));
  }

  loadWeekExecution(_vaultId: string, period: PlanPeriod): Promise<Result<WeekExecution>> {
    // Mock 样本数据：让 mock 环境能看到执行率卡的真实形态；测试断言用注入的假端口。
    const monday = new Date(`${period.key.slice(0, 4)}-01-04T12:00:00`);
    monday.setDate(monday.getDate() - ((monday.getDay() + 6) % 7) + (Number(period.key.slice(5)) - 1) * 7);
    const key = (offset: number): string => {
      const date = new Date(monday);
      date.setDate(monday.getDate() + offset);
      return `${date.getFullYear()}-${String(date.getMonth() + 1).padStart(2, "0")}-${String(date.getDate()).padStart(2, "0")}`;
    };
    const days = [
      { date: key(0), completed: 2, total: 3, skipped: false },
      { date: key(1), completed: 2, total: 2, skipped: false },
      { date: key(2), completed: 1, total: 3, skipped: false },
      { date: key(3), completed: 2, total: 2, skipped: false },
      { date: key(4), completed: 0, total: 0, skipped: false },
      { date: key(5), completed: 0, total: 0, skipped: false },
      { date: key(6), completed: 0, total: 0, skipped: false },
    ];
    const completed = days.reduce((sum, day) => sum + day.completed, 0);
    const total = days.reduce((sum, day) => sum + day.total, 0);
    return Promise.resolve(ok({
      completed,
      total,
      ratio: total > 0 ? completed / total : null,
      days,
      warningDates: [],
    }));
  }

  loadYearOverview(_vaultId: string, year: number): Promise<Result<YearOverview>> {
    return Promise.resolve(ok({ year, completed: 0, total: 0, months: Array.from({ length: 12 }, (_, index) => ({ month: index + 1, recordedDays: 0, completed: 0, total: 0, reportExists: false })) }));
  }

  loadRangeSummary(_vaultId: string, periods: PlanPeriod[]): Promise<Result<PlanPeriodSummary[]>> {
    return Promise.resolve(ok(periods.map((period) => {
      const path = pathFor(period);
      const file = this.files.get(path);
      const review = period.kind === "week" ? "周复盘" : period.kind === "month" ? "月末复盘" : "年度复盘";
      return { period, path, exists: file !== undefined, reviewed: file?.document.headings.some((heading) => heading.level === 2 && heading.text === review) ?? false };
    })));
  }

  previewRollover(input: { vaultId: string; sourcePeriod: PlanPeriod; selectedLineNumbers: number[] }): Promise<Result<RolloverPreview>> {
    const source = this.files.get(pathFor(input.sourcePeriod));
    const targetPeriod = nextPeriod(input.sourcePeriod);
    const target = this.files.get(pathFor(targetPeriod));
    const selected = new Set(input.selectedLineNumbers);
    const existing = new Set((target?.document.checkboxes ?? []).map((item) => item.text.trim().replace(/\s+/g, " ")));
    const candidates = (source?.document.checkboxes ?? []).filter((item) => !item.checked && selected.has(item.lineNumber)).map((item) => item.text);
    const appended = candidates.filter((item) => !existing.has(item.trim().replace(/\s+/g, " ")));
    const duplicates = candidates.filter((item) => !appended.includes(item));
    return Promise.resolve(ok({ targetPeriod, targetPath: pathFor(targetPeriod), appended, duplicates, sourceFingerprint: source?.fingerprint ?? fingerprint(""), targetFingerprint: target?.fingerprint ?? null }));
  }

  async commitRollover(input: { vaultId: string; sourcePeriod: PlanPeriod; selectedLineNumbers: number[]; expectedSourceFingerprint: FileFingerprint; expectedTargetFingerprint: FileFingerprint | null; mutationId?: string }): Promise<Result<RolloverOutcome>> {
    const previewResult = await this.previewRollover(input);
    if (!previewResult.ok) return previewResult;
    const preview = previewResult.value;
    const source = this.files.get(pathFor(input.sourcePeriod));
    const target = this.files.get(preview.targetPath);
    if (source?.fingerprint.contentHash !== input.expectedSourceFingerprint.contentHash || (target?.fingerprint.contentHash ?? null) !== (input.expectedTargetFingerprint?.contentHash ?? null)) {
      return ok({ kind: "conflict", message: "计划文件已发生变化，请重新预览后再滚动" });
    }
    const existing = target?.document.source.replace(/\n+$/, "") ?? "";
    const addition = preview.appended.map((item) => `- [ ] ${item}`).join("\n");
    const sourceText = `${existing}${existing && addition ? "\n\n" : ""}${addition}${addition ? "\n" : ""}`;
    const saveInput = { vaultId: input.vaultId, period: preview.targetPeriod, source: sourceText, expectedFingerprint: target?.fingerprint ?? null };
    const saved = await this.save(input.mutationId === undefined ? saveInput : { ...saveInput, mutationId: input.mutationId });
    if (!saved.ok || saved.value.kind !== "saved") return ok({ kind: "conflict", message: "下周计划已发生变化，请重新预览后再滚动" });
    return ok({ kind: "saved", target: saved.value.plan, appendedCount: preview.appended.length, duplicateCount: preview.duplicates.length });
  }
}
