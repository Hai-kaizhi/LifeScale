import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const invokeMock = vi.fn<(command: string, args?: unknown) => unknown>();
vi.mock("@tauri-apps/api/core", () => ({
  invoke: (command: string, args?: unknown) => invokeMock(command, args),
}));

import type { DailyRecord } from "../domain/model";
import { TauriDailyRecordPort } from "./TauriDailyRecordPort";

function record(overrides: Partial<DailyRecord> = {}): DailyRecord {
  return {
    id: "record-1",
    vaultId: "vault-1",
    date: "2026-07-29",
    schedules: [],
    quickNotes: [],
    review: { content: "", completed: false },
    status: "draft",
    formalizedAt: null,
    projectionStatus: "pending",
    projectedRevision: null,
    projectionError: null,
    unmanagedMarkdown: "",
    artifactStatus: "draft",
    lastSavedAt: null,
    revision: 0,
    artifactPath: "我的记录/每日卡片/2026/07/2026-07-29.md",
    ...overrides,
  };
}

describe("TauriDailyRecordPort", () => {
  beforeEach(() => invokeMock.mockReset());
  afterEach(() => vi.clearAllMocks());

  it("forwards typed operations under one transactional apply input", async () => {
    invokeMock.mockResolvedValueOnce(record({ revision: 1 }));
    const input = {
      vaultId: "vault-1",
      date: "2026-07-29",
      expectedRevision: 0,
      operations: [
        {
          kind: "set_review" as const,
          review: { content: "历史复盘", completed: false },
        },
      ],
    };
    const result = await new TauriDailyRecordPort().apply(input);
    expect(invokeMock).toHaveBeenCalledWith("apply_daily_record_cmd", { input });
    expect(result).toMatchObject({ ok: true, value: { revision: 1 } });
  });

  it("normalizes formal projection state into the compatibility status", async () => {
    invokeMock.mockResolvedValueOnce(
      record({
        status: "formalized",
        projectionStatus: "failed",
        artifactStatus: "generated",
      }),
    );
    const result = await new TauriDailyRecordPort().load(
      "vault-1",
      "2026-07-29",
    );
    expect(result).toMatchObject({
      ok: true,
      value: { artifactStatus: "pending_update" },
    });
  });
});
