import { describe, expect, it } from "vitest";
import { MockPlanPort } from "../../mock/MockPlanPort";
import { periodFor } from "./planFormat";

describe("v0.5 plan", () => {
  it("derives ISO week identity across the calendar-year boundary", () => {
    expect(periodFor("week", "2024-12-30")).toEqual({
      kind: "week",
      key: "2025-W01",
    });
    expect(periodFor("month", "2026-08-12").key).toBe("2026-08");
    expect(periodFor("year", "2026-08-12").key).toBe("2026");
  });

  it("keeps the draft and disk version when a mock save conflicts", async () => {
    const port = new MockPlanPort(true);
    const period = { kind: "week" as const, key: "2026-W33" };
    const first = await port.save({ vaultId: "vault", period, source: "初稿\n" });
    expect(first.ok && first.value.kind).toBe("saved");
    const conflict = await port.save({ vaultId: "vault", period, source: "本地草稿\n" });
    expect(conflict.ok && conflict.value.kind).toBe("external_conflict");
    if (conflict.ok && conflict.value.kind === "external_conflict") {
      expect(conflict.value.diskPlan.document.source).toBe("初稿\n");
      expect(conflict.value.attemptedSource).toBe("本地草稿\n");
    }
  });
});
