import type { Result } from "../domain/errors";
import type { GenerateReportOutcome, ReportKind, ReviewRange } from "../domain/model";
import type { CalendarReviewPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

/**
 * Production `CalendarReviewPort` adapter. Reads formal daily cards at
 * `我的记录/每日卡片/YYYY/MM/YYYY-MM-DD.md` (written by the daily-card
 * adapter), aggregates day/week/month statistics, conflict and regularity
 * analysis, and assembles weekly/monthly report Markdown under
 * `我的记录/周报/` and `我的记录/月报/`. Work-state (SQLite) is read-only here
 * and surfaces only as `pendingStatus` markers — it never enters the review
 * body or statistics (G3).
 */
export class TauriCalendarReviewPort implements CalendarReviewPort {
  loadRange(input: {
    vaultId: string;
    startDate: string;
    endDate: string;
  }): Promise<Result<ReviewRange>> {
    return callNative("load_range_cmd", { input });
  }

  generateReport(input: {
    vaultId: string;
    kind: ReportKind;
    anchorDate: string;
    overwrite: boolean;
  }): Promise<Result<GenerateReportOutcome>> {
    return callNative("generate_report_cmd", { input });
  }
}
