import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { vi } from "vitest";
import type {
  ReviewDayState,
  ReviewRange,
  ScheduleItem,
} from "../domain/model";
import { createWorkspace } from "../mock/scenarios";
import {
  CalendarView,
  buildMonthCells,
  calendarDayDot,
  calendarDayPresentation,
  calendarPeriodStats,
  monthCellHeightForRows,
  rangeForCalendarMode,
  shiftedCalendarDate,
  type CalendarDayPresentation,
  type CalendarMode,
} from "./calendarView";

const TODAY = "2026-07-25";

function makeRecord(date: string): ReviewDayState {
  const workspace = createWorkspace(date, "generated", true);
  return {
    kind: "record",
    date,
    pendingStatus: null,
    card: {
      date,
      ref: {
        path: `我的记录/每日卡片/${date.slice(0, 4)}/${date.slice(5, 7)}/${date}.md`,
        kind: "daily_card",
      },
      priorities: ["完成核心交互评审"],
      schedules: workspace.schedules,
      quickNotes: [
        `正式快速记录 (${date}T15:42:00+08:00)`,
        "没有时间的历史记录",
      ],
      review: ["完成核心交互评审。"],
    },
  };
}

function makeRange(
  mode: CalendarMode,
  populated: boolean,
  overrides: Partial<ReviewRange> = {},
): ReviewRange {
  const bounds = rangeForCalendarMode(TODAY, mode);
  const dates =
    mode === "month"
      ? buildMonthCells(TODAY)
      : mode === "week"
        ? Array.from({ length: 7 }, (_, index) => {
            const value = new Date(`${bounds.start}T12:00:00`);
            value.setDate(value.getDate() + index);
            return value.toISOString().slice(0, 10);
          })
        : [TODAY];
  const days = dates.map<ReviewDayState>((date) =>
    populated && date === TODAY
      ? makeRecord(date)
      : { kind: "empty", date, pendingStatus: null },
  );
  return {
    startDate: bounds.start,
    endDate: bounds.end,
    days,
    stats: [
      { category: "important", count: populated ? 1 : 0, percentage: populated ? 50 : null },
      { category: "work", count: populated ? 1 : 0, percentage: populated ? 50 : null },
      { category: "study", count: 0, percentage: populated ? 0 : null },
      { category: "life", count: 0, percentage: populated ? 0 : null },
      { category: "inspiration", count: 0, percentage: populated ? 0 : null },
    ],
    conflicts: [],
    patterns: [],
    pendingCount: 0,
    complete: true,
    weeklyReport: null,
    monthlyReport: null,
    ...overrides,
  };
}

function renderCalendar({
  mode,
  populated,
  range = makeRange(mode, populated),
}: {
  mode: CalendarMode;
  populated: boolean;
  range?: ReviewRange;
}) {
  return render(
    <CalendarView
      error={null}
      loading={false}
      mode={mode}
      onGenerateReport={vi.fn()}
      onModeChange={vi.fn()}
      onOpenDocument={vi.fn()}
      onRetry={vi.fn()}
      onReturnToday={vi.fn()}
      onSelectDate={vi.fn()}
      onShift={vi.fn()}
      range={range}
      reportBusy={false}
      selectedDate={TODAY}
      today={TODAY}
    />,
  );
}

describe("calendar review presentation", () => {
  it("derives formal, pending, unreadable, malformed and empty states", () => {
    const record = calendarDayPresentation(TODAY, makeRecord(TODAY));
    const pending = calendarDayPresentation(TODAY, {
      kind: "empty",
      date: TODAY,
      pendingStatus: "pending_update",
    });
    const unreadable = calendarDayPresentation(TODAY, {
      kind: "unreadable",
      date: TODAY,
      path: "我的记录/每日卡片/broken.md",
      message: "读取失败",
    });
    const malformed = calendarDayPresentation(TODAY, {
      kind: "malformed",
      date: TODAY,
      ref: { path: "我的记录/每日卡片/malformed.md", kind: "daily_card" },
      message: "结构异常",
    });
    const empty = calendarDayPresentation(TODAY);

    expect(record.statusLabel).toBe("已复盘");
    expect(record.quickNotes[0]).toMatchObject({
      content: "正式快速记录",
      time: "15:42",
    });
    expect(record.quickNotes[1]?.time).toBe("");
    expect(pending.pendingLabel).toBe("同步未完成");
    expect(unreadable.canOpenOriginal).toBe(false);
    expect(malformed.canOpenOriginal).toBe(true);
    expect(empty.statusLabel).toBe("无数据");
    expect(calendarPeriodStats([record, pending, unreadable, malformed, empty])).toEqual({
      contentDays: 1,
      reviewedDays: 1,
      unreviewedDays: 1,
      quickNoteCount: 2,
    });
  });

  it("builds only the required 35 or 42 month cells", () => {
    expect(buildMonthCells("2026-01-15")).toHaveLength(35);
    expect(buildMonthCells("2026-08-15")).toHaveLength(42);
    expect(rangeForCalendarMode("2026-01-15", "month")).toEqual({
      start: "2025-12-29",
      end: "2026-02-01",
    });
    expect(rangeForCalendarMode("2026-12-31", "week")).toEqual({
      start: "2026-12-28",
      end: "2027-01-03",
    });
    expect(shiftedCalendarDate("2026-01-31", "month", 1)).toBe(
      "2026-02-28",
    );
    expect(monthCellHeightForRows(6)).toContain("16.667dvh");
    expect(monthCellHeightForRows(5)).toContain("20dvh");
  });

  it.each([
    ["day", false, "这一天暂无快速记录。"],
    ["day", true, "打开原文件"],
    ["week", false, "本周概览"],
    ["week", true, "完成核心交互评审。"],
    ["month", false, "本月概览"],
    ["month", true, "快速记录条数"],
  ] as const)(
    "renders the %s reference state when populated is %s",
    (mode, populated, expectedText) => {
      renderCalendar({ mode, populated });
      expect(screen.getAllByText(expectedText).length).toBeGreaterThan(0);
      expect(screen.queryByText(/只读取正式 Markdown/)).not.toBeInTheDocument();
    },
  );

  it("opens the date picker and preserves the selected day when switching views", async () => {
    const user = userEvent.setup();

    function InteractiveCalendar(): JSX.Element {
      const [mode, setMode] = useState<CalendarMode>("month");
      const [date, setDate] = useState(TODAY);
      return (
        <CalendarView
          error={null}
          loading={false}
          mode={mode}
          onGenerateReport={vi.fn()}
          onModeChange={setMode}
          onOpenDocument={vi.fn()}
          onRetry={vi.fn()}
          onReturnToday={() => {
            setDate(TODAY);
          }}
          onSelectDate={setDate}
          onShift={(amount) => {
            setDate(shiftedCalendarDate(date, mode, amount));
          }}
          range={makeRange(mode, false)}
          reportBusy={false}
          selectedDate={date}
          today={TODAY}
        />
      );
    }

    render(<InteractiveCalendar />);
    await user.click(screen.getByRole("button", { name: /2026年7月/ }));
    await user.click(screen.getByRole("gridcell", { name: "2026年7月14日" }));
    await user.click(screen.getByRole("button", { name: "周" }));
    expect(screen.getByText(/2026\.07\.13/)).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "查看完整日回看" }));
    expect(screen.getByText("7月14日 · 日回看")).toBeInTheDocument();
  });

  it("shows five category stats and report actions without disclosure controls", async () => {
    const user = userEvent.setup();
    const onGenerateReport = vi.fn();
    const range = makeRange("week", true, {
      conflicts: [
        {
          id: "conflict-1",
          date: TODAY,
          time: "09:00",
          schedules: [
            { id: "s1", content: "评审 A" },
            { id: "s2", content: "评审 B" },
          ],
        },
      ],
    });
    render(
      <CalendarView
        error={null}
        loading={false}
        mode="week"
        onGenerateReport={onGenerateReport}
        onModeChange={vi.fn()}
        onOpenDocument={vi.fn()}
        onRetry={vi.fn()}
        onReturnToday={vi.fn()}
        onSelectDate={vi.fn()}
        onShift={vi.fn()}
        range={range}
        reportBusy={false}
        selectedDate={TODAY}
        today={TODAY}
      />,
    );

    expect(
      screen.getByRole("region", { name: "本周统计与周报" }),
    ).toBeVisible();
    expect(screen.getByRole("list", { name: "类别统计" })).toBeVisible();
    expect(screen.getByText("重要")).toBeVisible();
    expect(screen.getByText("灵感/待办")).toBeVisible();
    expect(screen.queryByText("同时段冲突")).not.toBeInTheDocument();
    expect(screen.queryByText("评审 A、评审 B")).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "生成周报" }));
    expect(onGenerateReport).toHaveBeenCalledWith("week", false);
  });

  it("opens or regenerates an existing report from the second row", async () => {
    const user = userEvent.setup();
    const onOpenDocument = vi.fn();
    const onGenerateReport = vi.fn();
    const report = {
      path: "我的记录/月报/月报-2026-07.md",
      kind: "monthly_report" as const,
    };
    const range = makeRange("month", true, {
      monthlyReport: report,
      patterns: [
        {
          id: "pattern-1",
          time: "09:00",
          category: "work",
          startDate: "2026-07-21",
          endDate: "2026-07-23",
          dates: ["2026-07-21", "2026-07-22", "2026-07-23"],
          schedules: [],
        },
      ],
    });
    render(
      <CalendarView
        error={null}
        loading={false}
        mode="month"
        onGenerateReport={onGenerateReport}
        onModeChange={vi.fn()}
        onOpenDocument={onOpenDocument}
        onRetry={vi.fn()}
        onReturnToday={vi.fn()}
        onSelectDate={vi.fn()}
        onShift={vi.fn()}
        range={range}
        reportBusy={false}
        selectedDate={TODAY}
        today={TODAY}
      />,
    );

    expect(screen.queryByText("连续占用规律")).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "打开月报" }));
    expect(onOpenDocument).toHaveBeenCalledWith(report);
    await user.click(screen.getByRole("button", { name: "重新生成" }));
    expect(onGenerateReport).toHaveBeenCalledWith("month", true);
  });

  it("disables report generation for an empty period", () => {
    renderCalendar({ mode: "week", populated: false });
    expect(screen.getByRole("button", { name: "生成周报" })).toBeDisabled();
    expect(
      screen.getByText("当前周期暂无正式记录，不能生成报告。"),
    ).toBeVisible();
  });

  it("shows compact incomplete and pending feedback without replacing the layout", () => {
    renderCalendar({
      mode: "month",
      populated: false,
      range: makeRange("month", false, {
        complete: false,
        pendingCount: 2,
      }),
    });
    expect(screen.getByText(/部分日期暂时无法读取/)).toBeInTheDocument();
    expect(screen.getByText(/当前范围有 2 天待处理/)).toBeInTheDocument();
    expect(screen.getByText("本月概览")).toBeInTheDocument();
  });

  it("closes the date picker with Escape or an outside click", async () => {
    const user = userEvent.setup();
    renderCalendar({ mode: "month", populated: false });
    const trigger = screen.getByRole("button", { name: "2026年7月" });

    await user.click(trigger);
    expect(
      screen.getByRole("dialog", { name: "选择回看日期" }),
    ).toBeInTheDocument();
    await user.keyboard("{Escape}");
    expect(
      screen.queryByRole("dialog", { name: "选择回看日期" }),
    ).not.toBeInTheDocument();

    await user.click(trigger);
    await user.click(
      screen.getByRole("heading", { name: "历史", level: 1 }),
    );
    expect(
      screen.queryByRole("dialog", { name: "选择回看日期" }),
    ).not.toBeInTheDocument();
  });

  it("keeps range loading and retry feedback inside the calendar page", async () => {
    const user = userEvent.setup();
    const onRetry = vi.fn();
    render(
      <CalendarView
        error={{
          code: "workspace_load_failed",
          title: "日历范围加载失败",
          message: "暂时无法读取这段日期。",
          nextAction: "请重试。",
          retryable: true,
        }}
        loading
        mode="month"
        onGenerateReport={vi.fn()}
        onModeChange={vi.fn()}
        onOpenDocument={vi.fn()}
        onRetry={onRetry}
        onReturnToday={vi.fn()}
        onSelectDate={vi.fn()}
        onShift={vi.fn()}
        range={makeRange("month", false)}
        reportBusy={false}
        selectedDate={TODAY}
        today={TODAY}
      />,
    );

    expect(screen.getByText("正在更新")).toBeInTheDocument();
    expect(screen.getByRole("alert")).toHaveTextContent("日历范围加载失败");
    await user.click(screen.getByRole("button", { name: "重试" }));
    expect(onRetry).toHaveBeenCalledTimes(1);
    expect(screen.getByText("本月概览")).toBeInTheDocument();
  });
});

describe("calendarDayDot（v0.6 状态点：绿=已复盘/橙=有记录未复盘/蓝=有规划）", () => {
  const plannedSchedule: ScheduleItem = {
    id: "1",
    content: "规划中的日程",
    time: { mode: "unscheduled" },
    category: "work",
    kind: "task",
    completed: false,
    isFocus: false,
  };

  const day = (
    overrides: Partial<CalendarDayPresentation> & { date: string },
  ): CalendarDayPresentation => ({
    documentRef: null,
    schedules: [],
    quickNotes: [],
    hasContent: false,
    status: "empty",
    statusLabel: "无数据",
    pendingLabel: null,
    reviewSummary: "",
    canOpenOriginal: false,
    message: null,
    ...overrides,
  });

  it("已复盘 → 绿", () => {
    expect(
      calendarDayDot(
        day({ date: "2026-07-01", status: "reviewed", hasContent: true }),
        TODAY,
      ),
    ).toBe("reviewed");
  });

  it("过去日有记录未复盘 → 橙；过去空日无点", () => {
    expect(
      calendarDayDot(
        day({ date: "2026-07-01", status: "recorded", hasContent: true }),
        TODAY,
      ),
    ).toBe("recorded");
    expect(calendarDayDot(day({ date: "2026-07-02" }), TODAY)).toBeNull();
  });

  it("今天/未来有规划（日程或草稿待处理）→ 蓝；否则无点", () => {
    expect(
      calendarDayDot(day({ date: TODAY, schedules: [plannedSchedule] }), TODAY),
    ).toBe("planned");
    expect(
      calendarDayDot(day({ date: "2026-08-01", pendingLabel: "待处理" }), TODAY),
    ).toBe("planned");
    expect(calendarDayDot(day({ date: "2026-08-02" }), TODAY)).toBeNull();
  });
});
