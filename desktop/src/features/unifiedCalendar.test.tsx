import { cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { MemoryRouter } from "react-router-dom";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { AppServices } from "../domain/ports";
import type { PlanFile } from "../domain/model";
import { ok } from "../domain/errors";
import { createMockServices } from "../mock/mockServices";
import { ServicesProvider } from "../app/ServicesContext";
import {
  UnifiedCalendar,
  type UnifiedMode,
} from "./unifiedCalendar/UnifiedCalendar";

const TODAY = "2026-07-25";

function withPlanFile(services: AppServices, file: PlanFile): AppServices {
  return {
    ...services,
    plan: { ...services.plan, load: vi.fn(() => Promise.resolve(ok(file))) },
  };
}

function planFileOf(periodKey: string): PlanFile {
  return {
    document: {
      path: `计划/周/${periodKey}.md`,
      period: { kind: "week" as const, key: periodKey },
      source: `# ${periodKey} 本周计划\n\n## 计划\n- [ ] [任务] 目标A\n`,
      headings: [],
      checkboxes: [
        { checked: false, text: "[任务] 目标A", lineNumber: 3, heading: "计划" },
      ],
      links: [],
    },
    fingerprint: { contentHash: "abc", mtimeMillis: 1 },
    revision: 1,
  };
}

function renderCalendar(
  services: AppServices,
  overrides: Partial<{
    mode: UnifiedMode;
    selectedDate: string;
    editingRecord: null;
  }> = {},
): void {
  render(
    <MemoryRouter>
      <ServicesProvider services={services}>
        <UnifiedCalendar
          editingRecord={null}
          error={null}
          loading={false}
          mode={overrides.mode ?? "week"}
          onCloseEdit={vi.fn()}
          onEditDate={vi.fn()}
          onEditRecordChange={vi.fn()}
          onGenerateReport={vi.fn()}
          onModeChange={vi.fn()}
          onOpenDocument={vi.fn()}
          onRetry={vi.fn()}
          onReturnToday={vi.fn()}
          onReturnToTodayPage={vi.fn()}
          onSelectDate={vi.fn()}
          onShift={vi.fn()}
          range={null}
          reportBusy={false}
          selectedDate={overrides.selectedDate ?? TODAY}
          today={TODAY}
          vaultId="vault"
        />
      </ServicesProvider>
    </MemoryRouter>,
  );
}

afterEach(() => {
  cleanup();
  window.location.hash = "";
  localStorage.clear();
});

describe("v0.6 统一日历（R-168）时间方向分流", () => {
  it("未来日进入日计划（DayPlanPanel 可编辑未来日程）", async () => {
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "day", selectedDate: "2026-08-20" });
    expect(await screen.findByText("这一天还没有日程")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /添加日程/ })).toBeInTheDocument();
  });

  it("今天只读并跳今日页编辑", async () => {
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "day", selectedDate: TODAY });
    expect(
      await screen.findByRole("button", { name: "去今日页编辑" }),
    ).toBeInTheDocument();
  });

  it("过去日进入日回看并可编辑这一天", async () => {
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "day", selectedDate: "2026-07-01" });
    expect(await screen.findByText("2026年7月1日")).toBeInTheDocument();
    expect(screen.queryByText("所选日期")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: /编辑当天/ })).toBeInTheDocument();
    // 左栏为大月历网格（v0.6「左大日历 + 右详情」布局）。
    expect(screen.getAllByRole("gridcell").length).toBeGreaterThan(0);
  });

  it("未来周进入周计划清单", async () => {
    const services = withPlanFile(
      createMockServices("draft-populated", true),
      planFileOf("2026-W34"),
    );
    renderCalendar(services, { mode: "week", selectedDate: "2026-08-20" });
    expect(await screen.findByText("计划清单")).toBeInTheDocument();
    expect(screen.getByText("目标A")).toBeInTheDocument();
  });

  it("未来周无计划文件时展示空态", async () => {
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "week", selectedDate: "2026-08-20" });
    expect(await screen.findByText(/还没有这份计划/)).toBeInTheDocument();
  });

  it("过去周进入周回顾（含周报生成工具）", async () => {
    const user = userEvent.setup();
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "week", selectedDate: "2026-07-01" });
    expect(await screen.findByText("本周统计与周报")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /生成周报/ })).toBeInTheDocument();
    // 左栏为行式周日历板；右栏统计置顶，默认「周规划」，可切「日详情」。
    expect(screen.getByLabelText("周日历")).toBeInTheDocument();
    expect(screen.getByText("周一")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "周规划" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await user.click(screen.getByRole("button", { name: "日详情" }));
    expect(await screen.findByText("2026年7月1日")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /编辑当天/ })).toBeInTheDocument();
  });

  it("过去月进入月回顾（含月报生成工具）", async () => {
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "month", selectedDate: "2026-06-10" });
    expect(await screen.findByText("本月统计与月报")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /生成月报/ })).toBeInTheDocument();
    // 左栏为大月历网格；右栏默认「月规划」。
    expect(screen.getByLabelText("2026年6月月历")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "月规划" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
  });

  it("过去年右栏提供年/月规划切换（默认年规划，回顾占位已移除）", async () => {
    const services = createMockServices("draft-populated", true);
    renderCalendar(services, { mode: "year", selectedDate: "2025-06-10" });
    expect(await screen.findByText("年度概览")).toBeInTheDocument();
    expect(screen.queryByText("年度回顾")).not.toBeInTheDocument();
    expect(screen.getByRole("button", { name: "年规划" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    expect(screen.getByRole("button", { name: "月规划" })).toBeInTheDocument();
  });

  it("未来年进入年计划清单", async () => {
    const services = withPlanFile(
      createMockServices("draft-populated", true),
      { ...planFileOf("2026-W34"), document: { ...planFileOf("2026-W34").document, period: { kind: "year" as const, key: "2026" }, path: "计划/年/2026.md" } },
    );
    renderCalendar(services, { mode: "year", selectedDate: "2026-08-20" });
    expect(await screen.findByText("计划清单")).toBeInTheDocument();
  });

  it("工具栏提供四档粒度，页头对称切换回今日页", async () => {
    const user = userEvent.setup();
    const services = createMockServices("draft-populated", true);
    const onReturnToTodayPage = vi.fn();
    render(
      <MemoryRouter>
        <ServicesProvider services={services}>
          <UnifiedCalendar
            editingRecord={null}
            error={null}
            loading={false}
            mode="week"
            onCloseEdit={vi.fn()}
            onEditDate={vi.fn()}
            onEditRecordChange={vi.fn()}
            onGenerateReport={vi.fn()}
            onModeChange={vi.fn()}
            onOpenDocument={vi.fn()}
            onRetry={vi.fn()}
            onReturnToday={vi.fn()}
            onReturnToTodayPage={onReturnToTodayPage}
            onSelectDate={vi.fn()}
            onShift={vi.fn()}
            range={null}
            reportBusy={false}
            selectedDate={TODAY}
            today={TODAY}
            vaultId="vault"
          />
        </ServicesProvider>
      </MemoryRouter>,
    );
    for (const label of ["日", "周", "月", "年"]) {
      expect(screen.getByRole("button", { name: label })).toBeInTheDocument();
    }
    expect(screen.getByRole("button", { name: "周" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    // 页头对称的「今日|日历」切换（v0.6 对称入口），当前在日历侧。
    expect(screen.getByRole("button", { name: "日历" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await user.click(screen.getByRole("button", { name: "今日" }));
    expect(onReturnToTodayPage).toHaveBeenCalledTimes(1);
  });

  it("年视图点击月卡选中该月并切到月规划（不跳转）", async () => {
    const user = userEvent.setup();
    const services = createMockServices("draft-populated", true);
    const onModeChange = vi.fn();
    const onSelectDate = vi.fn();
    render(
      <MemoryRouter>
        <ServicesProvider services={services}>
          <UnifiedCalendar
            editingRecord={null}
            error={null}
            loading={false}
            mode="year"
            onCloseEdit={vi.fn()}
            onEditDate={vi.fn()}
            onEditRecordChange={vi.fn()}
            onGenerateReport={vi.fn()}
            onModeChange={onModeChange}
            onOpenDocument={vi.fn()}
            onRetry={vi.fn()}
            onReturnToday={vi.fn()}
            onReturnToTodayPage={vi.fn()}
            onSelectDate={onSelectDate}
            onShift={vi.fn()}
            range={null}
            reportBusy={false}
            selectedDate={TODAY}
            today={TODAY}
            vaultId="vault"
          />
        </ServicesProvider>
      </MemoryRouter>,
    );
    await user.click(await screen.findByRole("button", { name: "2026年3月" }));
    expect(onSelectDate).toHaveBeenCalledWith("2026-03-01");
    expect(onModeChange).not.toHaveBeenCalled();
    expect(screen.getByRole("button", { name: "月规划" })).toHaveAttribute(
      "aria-pressed",
      "true",
    );
  });
});
