import { cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { afterEach, describe, expect, it, vi } from "vitest";
import { ok } from "../../domain/errors";
import type { AppServices, DailyRecordPort, PlanPort } from "../../domain/ports";
import type { DailyRecord, DailyRecordOperation, PlanFile } from "../../domain/model";
import { normalizeDailyRecord } from "../../domain/model";
import { createMockServices } from "../../mock/mockServices";
import { ServicesProvider } from "../../app/ServicesContext";
import DayPlanPanel from "./DayPlanPanel";
import WeekTools from "./WeekTools";
import {
  periodFor,
  periodLabel,
  planReviewBodyOf,
  upsertPlanReview,
} from "./planFormat";

function makeRecord(date: string, revision = 3): DailyRecord {
  return normalizeDailyRecord({
    id: "record-1",
    vaultId: "vault",
    date,
    schedules: [],
    quickNotes: [],
    review: { content: "", completed: false },
    status: "draft",
    formalizedAt: null,
    revision,
    artifactPath: `我的记录/每日卡片/${date.slice(0, 4)}/${date.slice(5, 7)}/${date}.md`,
    projectionStatus: "clean",
    projectedRevision: null,
    projectionError: null,
    lastSavedAt: null,
    unmanagedMarkdown: "",
  });
}

function withOverrides(overrides: {
  plan?: Partial<PlanPort>;
  dailyRecords?: Partial<DailyRecordPort>;
}): AppServices {
  const services = createMockServices("draft-populated", true);
  return {
    ...services,
    plan: { ...services.plan, ...overrides.plan },
    dailyRecords: { ...services.dailyRecords, ...overrides.dailyRecords },
  };
}

afterEach(() => {
  cleanup();
  window.location.hash = "";
  localStorage.clear();
});

describe("v0.5.1 契约纯函数", () => {
  it("derives the day period and its label（R167-1）", () => {
    expect(periodFor("day", "2026-08-15")).toEqual({ kind: "day", key: "2026-08-15" });
    expect(periodLabel({ kind: "day", key: "2026-08-15" })).toBe("2026年8月15日 · 周六");
  });

  it("appends and replaces the week review section（R163-1）", () => {
    const appended = upsertPlanReview("# 2026-W33 本周计划\n\n## 计划\n- [ ] [任务] A\n", "第一周复盘");
    expect(appended).toContain("## 周复盘");
    expect(planReviewBodyOf(appended)).toBe("第一周复盘");
    const replaced = upsertPlanReview(appended, "更新后的复盘");
    expect(planReviewBodyOf(replaced)).toBe("更新后的复盘");
    expect(replaced).toContain("- [ ] [任务] A");
    expect(replaced.match(/## 周复盘/g)).toHaveLength(1);
  });
});

describe("v0.5.1 WeekTools（R-163）", () => {
  function planFileOf(source: string): PlanFile {
    return {
      document: {
        path: "计划/周/2026-W33.md",
        period: { kind: "week", key: "2026-W33" },
        source,
        headings: [],
        checkboxes: [
          { checked: false, text: "[任务] 未完成A", lineNumber: 3, heading: "计划" },
          { checked: true, text: "[任务] 已完成B", lineNumber: 4, heading: "计划" },
        ],
        links: [],
      },
      fingerprint: { contentHash: "abc", mtimeMillis: 1 },
      revision: 1,
    };
  }

  it("saves the review through the request channel（R163-1）", async () => {
    const user = userEvent.setup();
    const onRequestSave = vi.fn();
    render(
      <ServicesProvider services={withOverrides({})}>
        <WeekTools
          anchor="2026-08-12"
          file={planFileOf("# 2026-W33 本周计划\n\n## 计划\n")}
          items={[
            { lineNumber: 3, checked: false, text: "未完成A", kind: null },
          ]}
          onMessage={vi.fn()}
          onRequestSave={onRequestSave}
          period={{ kind: "week", key: "2026-W33" }}
          vaultId="vault"
        />
      </ServicesProvider>,
    );
    await user.click(screen.getByRole("button", { name: /复\s*盘/ }));
    const textarea = await screen.findByPlaceholderText(/这一周过得怎么样/);
    await user.type(textarea, "本周收获不错");
    await user.click(screen.getByRole("button", { name: "保存复盘" }));
    expect(onRequestSave).toHaveBeenCalledTimes(1);
    const saved = onRequestSave.mock.calls[0]?.[0] as string;
    expect(planReviewBodyOf(saved)).toBe("本周收获不错");
  });

  it("previews and commits the rollover（R163-2/5）", async () => {
    const user = userEvent.setup();
    const commitRollover = vi.fn(async () => ok({
      kind: "saved" as const,
      target: planFileOf("下周"),
      appendedCount: 1,
      duplicateCount: 1,
    }));
    const previewRollover = vi.fn(async () => ok({
      targetPeriod: { kind: "week" as const, key: "2026-W34" },
      targetPath: "计划/周/2026-W34.md",
      appended: ["未完成A"],
      duplicates: ["重复项"],
      sourceFingerprint: { contentHash: "abc", mtimeMillis: 1 },
      targetFingerprint: null,
    }));
    const onMessage = vi.fn();
    const rolloverSave = vi.fn();
    render(
      <ServicesProvider services={withOverrides({ plan: { previewRollover, commitRollover } })}>
        <WeekTools
          anchor="2026-08-12"
          file={planFileOf("# 2026-W33 本周计划\n\n## 计划\n- [ ] [任务] 未完成A\n")}
          items={[{ lineNumber: 4, checked: false, text: "未完成A", kind: null }]}
          onMessage={onMessage}
          onRequestSave={rolloverSave}
          period={{ kind: "week", key: "2026-W33" }}
          vaultId="vault"
        />
      </ServicesProvider>,
    );
    await user.click(screen.getByRole("button", { name: "滚动到下周" }));
    await user.click(await screen.findByRole("button", { name: "预览滚动" }));
    expect(await screen.findByText("2026-W34")).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "确认滚动" }));
    await waitFor(() => {
      expect(commitRollover).toHaveBeenCalledTimes(1);
    });
    expect(onMessage).toHaveBeenCalledWith(expect.stringContaining("已滚动 1 项"));
    // 移动语义：所选行从本周源文中移除（R163-2，CHG-021）。
    await waitFor(() => {
      expect(rolloverSave).toHaveBeenCalledTimes(1);
    });
    const savedSource = rolloverSave.mock.calls[0]?.[0] as string;
    expect(savedSource).not.toContain("未完成A");
    expect(savedSource).toContain("## 计划");
  });
});

describe("v0.5.1 DayPlanPanel（R-167）", () => {
  it("edits schedules for a future date through apply（R167-3）", async () => {
    const user = userEvent.setup();
    const apply = vi.fn(async (_input: {
      date: string;
      expectedRevision: number;
      operations: DailyRecordOperation[];
    }) => ok(makeRecord("2026-08-20", 4)));
    const dailyRecords: Partial<DailyRecordPort> = {
      load: vi.fn(async () => ok(makeRecord("2026-08-20", 3))),
      apply,
    };
    render(
      <MemoryRouter>
        <ServicesProvider services={withOverrides({ dailyRecords })}>
          <DayPlanPanel date="2026-08-20" today="2026-08-14" vaultId="vault" />
        </ServicesProvider>
      </MemoryRouter>,
    );
    expect(await screen.findByText("这一天还没有日程")).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: /添加日程/ }));
    const contentInput = await screen.findByPlaceholderText("要做什么？");
    await user.type(contentInput, "未来日程A");
    await user.click(screen.getByRole("button", { name: "保存" }));
    await waitFor(() => {
      expect(apply).toHaveBeenCalledTimes(1);
    });
    const input = apply.mock.calls[0]?.[0];
    expect(input?.date).toBe("2026-08-20");
    expect(input?.expectedRevision).toBe(3);
    expect(input?.operations[0]?.kind).toBe("upsert_schedule");
  });

  it("stays read-only for today and past dates with jump entries（R167-4）", async () => {
    const today = "2026-08-14";
    for (const [date, jumpLabel] of [
      [today, "去今日页编辑"],
      ["2026-08-01", "去日历编辑"],
    ] as const) {
      const dailyRecords: Partial<DailyRecordPort> = {
        load: vi.fn(async () => ok(makeRecord(date))),
        apply: vi.fn(),
      };
      render(
        <MemoryRouter>
          <ServicesProvider services={withOverrides({ dailyRecords })}>
            <DayPlanPanel date={date} today={today} vaultId="vault" />
          </ServicesProvider>
        </MemoryRouter>,
      );
      expect(await screen.findByRole("button", { name: jumpLabel })).toBeInTheDocument();
      expect(screen.queryByRole("button", { name: /添加日程/ })).not.toBeInTheDocument();
      cleanup();
    }
  });
});
