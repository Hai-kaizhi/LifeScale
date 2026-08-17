import type { Result } from "../domain/errors";
import type {
  FileFingerprint,
  PlanFile,
  PlanPeriod,
  PlanPeriodSummary,
  PlanSaveOutcome,
  RolloverOutcome,
  RolloverPreview,
  WeekExecution,
  YearOverview,
} from "../domain/model";
import type { PlanPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

export class TauriPlanPort implements PlanPort {
  load(vaultId: string, period: PlanPeriod): Promise<Result<PlanFile | null>> {
    return callNative("load_plan_cmd", { input: { vaultId, period } });
  }

  save(input: {
    vaultId: string;
    period: PlanPeriod;
    source: string;
    expectedFingerprint?: FileFingerprint | null;
    mutationId?: string;
  }): Promise<Result<PlanSaveOutcome>> {
    return callNative("save_plan_cmd", { input });
  }

  loadWeekExecution(vaultId: string, period: PlanPeriod): Promise<Result<WeekExecution>> {
    return callNative("load_week_execution_cmd", { input: { vaultId, period } });
  }

  loadYearOverview(vaultId: string, year: number): Promise<Result<YearOverview>> {
    return callNative("load_year_overview_cmd", { input: { vaultId, year } });
  }

  loadRangeSummary(vaultId: string, periods: PlanPeriod[]): Promise<Result<PlanPeriodSummary[]>> {
    return callNative("load_plan_range_summary_cmd", { input: { vaultId, periods } });
  }

  previewRollover(input: {
    vaultId: string;
    sourcePeriod: PlanPeriod;
    selectedLineNumbers: number[];
  }): Promise<Result<RolloverPreview>> {
    return callNative("preview_rollover_cmd", { input });
  }

  commitRollover(input: {
    vaultId: string;
    sourcePeriod: PlanPeriod;
    selectedLineNumbers: number[];
    expectedSourceFingerprint: FileFingerprint;
    expectedTargetFingerprint: FileFingerprint | null;
    mutationId?: string;
  }): Promise<Result<RolloverOutcome>> {
    return callNative("commit_rollover_cmd", { input });
  }
}
