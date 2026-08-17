import type { Result } from "../domain/errors";
import {
  normalizeDailyRecord,
  type DailyRecord,
  type PendingItem,
} from "../domain/model";
import type { DailyRecordPort } from "../domain/ports";
import { callNative } from "./nativeBridge";

export class TauriDailyRecordPort implements DailyRecordPort {
  async load(vaultId: string, date: string): Promise<Result<DailyRecord>> {
    const result = await callNative<DailyRecord>("load_daily_record_cmd", {
      vaultId,
      date,
    });
    return result.ok
      ? { ok: true, value: normalizeDailyRecord(result.value) }
      : result;
  }

  async listRange(
    vaultId: string,
    startDate: string,
    endDate: string,
  ): Promise<Result<DailyRecord[]>> {
    const result = await callNative<DailyRecord[]>("list_daily_records_cmd", {
      vaultId,
      startDate,
      endDate,
    });
    return result.ok
      ? {
          ok: true,
          value: result.value.map(normalizeDailyRecord),
        }
      : result;
  }

  async apply(
    input: Parameters<DailyRecordPort["apply"]>[0],
  ): Promise<Result<DailyRecord>> {
    const result = await callNative<DailyRecord>("apply_daily_record_cmd", {
      input,
    });
    return result.ok
      ? { ok: true, value: normalizeDailyRecord(result.value) }
      : result;
  }

  async applyBatch(
    inputs: Parameters<DailyRecordPort["applyBatch"]>[0],
  ): Promise<Result<DailyRecord[]>> {
    const result = await callNative<DailyRecord[]>("apply_daily_record_batch_cmd", {
      inputs,
    });
    return result.ok
      ? { ok: true, value: result.value.map(normalizeDailyRecord) }
      : result;
  }

  async formalize(
    input: Parameters<DailyRecordPort["formalize"]>[0],
  ): Promise<Result<DailyRecord>> {
    const result = await callNative<DailyRecord>("formalize_daily_record_cmd", input);
    return result.ok
      ? { ok: true, value: normalizeDailyRecord(result.value) }
      : result;
  }

  async retryProjection(
    vaultId: string,
    date: string,
  ): Promise<Result<DailyRecord>> {
    const result = await callNative<DailyRecord>("retry_daily_projection_cmd", {
      vaultId,
      date,
    });
    return result.ok
      ? { ok: true, value: normalizeDailyRecord(result.value) }
      : result;
  }

  listPending(
    vaultId: string,
    beforeDate: string,
  ): Promise<Result<PendingItem[]>> {
    return callNative("list_daily_record_pending_cmd", {
      vaultId,
      beforeDate,
    });
  }
}
