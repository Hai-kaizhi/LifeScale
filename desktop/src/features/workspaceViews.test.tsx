import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { vi } from "vitest";
import type { ReviewProgress, ScheduleItem } from "../domain/model";
import { createWorkspace } from "../mock/scenarios";
import {
  ReviewView,
  TodayView,
} from "./workspaceViews";
import {
  DEFAULT_TIMELINE_AXIS,
  FULL_DAY_TIMELINE_AXIS,
  buildTimelineLayouts,
  buildTimelinePeriodLayouts,
  minuteToTimelinePixel,
  timelineStartMinute,
  timelineTotalHeight,
} from "./timelineLayout";

describe("today workspace presentation", () => {
  // Shared mini-calendar props (empty markers + no-op handlers) reused by
  // every TodayView/ReviewView render below.
  const miniCalendarProps = {
    onSelectDate: vi.fn(),
    onSelectToday: vi.fn(),
    reviewDates: new Set<string>(),
    scheduleDates: new Set<string>(),
  };
  // Shared review-panel props (no-op handlers) reused by every TodayView render.
  const reviewPanelProps = {
    autoSavePaused: false,
    cardBusy: false,
    externalReloadVersion: 0,
    onCompleteReview: vi.fn().mockResolvedValue(true),
    onReviewDraftStateChange: vi.fn(),
    onSaveReview: vi.fn().mockResolvedValue(null),
  };
  it("calculates minute-accurate and cross-midnight timeline placement", () => {
    const meeting: ScheduleItem = {
      id: "meeting",
      content: "精确到分钟",
      category: "work",
      time: {
        mode: "range",
        start: "09:30",
        end: "11:00",
        endsAtDayBoundary: false,
      },
      completed: false,
      isFocus: false, kind: "task",
    };
    const overnight: ScheduleItem = {
      id: "overnight",
      content: "跨午夜",
      category: "life",
      time: {
        mode: "range",
        start: "23:00",
        end: "00:00",
        endsAtDayBoundary: true,
      },
      completed: false,
      isFocus: false, kind: "task",
    };

    expect(
      buildTimelineLayouts([meeting, overnight], FULL_DAY_TIMELINE_AXIS),
    ).toEqual([
      expect.objectContaining({
        item: meeting,
        top: minuteToTimelinePixel(570, FULL_DAY_TIMELINE_AXIS),
        height: 42,
        lane: 0,
        laneCount: 1,
      }),
      expect.objectContaining({
        item: overnight,
        top: minuteToTimelinePixel(1380, FULL_DAY_TIMELINE_AXIS),
        height: 28,
        lane: 0,
        laneCount: 1,
      }),
    ]);
  });

  it("uses a data-driven start while keeping a stable 28px-per-hour scale", () => {
    expect(
      buildTimelinePeriodLayouts(DEFAULT_TIMELINE_AXIS).map(
        ({ height, label, top }) => ({
          height,
          label,
          top,
        }),
      ),
    ).toEqual([
      { label: "早晨", top: 0, height: 84 },
      { label: "上午", top: 84, height: 84 },
      { label: "下午", top: 168, height: 168 },
      { label: "晚上", top: 336, height: 168 },
    ]);
    expect(
      buildTimelinePeriodLayouts(FULL_DAY_TIMELINE_AXIS).map(
        ({ height, label, top }) => ({
          height,
          label,
          top,
        }),
      ),
    ).toEqual([
      { label: "凌晨", top: 0, height: 168 },
      { label: "早晨", top: 168, height: 84 },
      { label: "上午", top: 252, height: 84 },
      { label: "下午", top: 336, height: 168 },
      { label: "晚上", top: 504, height: 168 },
    ]);
    expect(minuteToTimelinePixel(360, DEFAULT_TIMELINE_AXIS)).toBe(0);
    expect(minuteToTimelinePixel(1440, DEFAULT_TIMELINE_AXIS)).toBe(504);
    expect(minuteToTimelinePixel(360, FULL_DAY_TIMELINE_AXIS)).toBe(168);
    expect(minuteToTimelinePixel(1440, FULL_DAY_TIMELINE_AXIS)).toBe(672);
    expect(timelineTotalHeight(DEFAULT_TIMELINE_AXIS)).toBe(504);
    expect(timelineTotalHeight(FULL_DAY_TIMELINE_AXIS)).toBe(672);

    const createSchedule = (start: string): ScheduleItem => ({
      id: start,
      content: start,
      category: "work",
      time: {
        mode: "range",
        start,
        end: "07:00",
        endsAtDayBoundary: false,
      },
      completed: false,
      isFocus: false, kind: "task",
    });
    expect(timelineStartMinute([])).toBe(360);
    expect(timelineStartMinute([createSchedule("09:00")])).toBe(360);
    expect(timelineStartMinute([createSchedule("04:40")])).toBe(240);
    expect(timelineStartMinute([createSchedule("00:10")])).toBe(0);
  });

  it("separates unscheduled and point items and reuses overlap lanes", () => {
    const createRange = (
      id: string,
      start: string,
      end: string,
    ): ScheduleItem => ({
      id,
      content: id,
      category: "work",
      time: {
        mode: "range",
        start,
        end,
        endsAtDayBoundary: false,
      },
      completed: false,
      isFocus: false, kind: "task",
    });
    const unscheduled: ScheduleItem = {
      ...createRange("unscheduled", "09:00", "10:00"),
      time: { mode: "unscheduled" },
    };
    const point: ScheduleItem = {
      ...createRange("point", "09:00", "10:00"),
      time: { mode: "point", at: "08:30" },
    };
    const layouts = buildTimelineLayouts([
      createRange("c", "10:00", "11:00"),
      createRange("b", "09:30", "10:30"),
      createRange("a", "09:00", "10:00"),
      unscheduled,
      point,
    ]);

    expect(layouts.map((layout) => layout.item.id)).toEqual([
      "point",
      "a",
      "b",
      "c",
    ]);
    expect(layouts.find((layout) => layout.item.id === "a")).toEqual(
      expect.objectContaining({ lane: 0, laneCount: 2 }),
    );
    expect(layouts.find((layout) => layout.item.id === "b")).toEqual(
      expect.objectContaining({ lane: 1, laneCount: 2 }),
    );
    expect(layouts.find((layout) => layout.item.id === "c")).toEqual(
      expect.objectContaining({ lane: 0, laneCount: 2 }),
    );
    const pointLayout = layouts.find((layout) => layout.item.id === "point");
    expect(pointLayout).toEqual(
      expect.objectContaining({
        kind: "point",
        top: minuteToTimelinePixel(510, DEFAULT_TIMELINE_AXIS),
      }),
    );
    expect(pointLayout?.height).toBeCloseTo(28 / 60);
    expect(layouts.find((layout) => layout.item.id === "unscheduled")).toBeUndefined();
  });

  it("uses three lanes for full concurrency and stable ID ordering", () => {
    const createRange = (id: string): ScheduleItem => ({
      id,
      content: id,
      category: "work",
      time: {
        mode: "range",
        start: "09:00",
        end: "09:30",
        endsAtDayBoundary: false,
      },
      completed: false,
      isFocus: false, kind: "task",
    });
    const layouts = buildTimelineLayouts([
      createRange("c"),
      createRange("a"),
      createRange("b"),
    ]);

    expect(layouts.map(({ height, item, lane, laneCount }) => ({
      height,
      id: item.id,
      lane,
      laneCount,
    }))).toEqual([
      { id: "a", lane: 0, laneCount: 3, height: 14 },
      { id: "b", lane: 1, laneCount: 3, height: 14 },
      { id: "c", lane: 2, laneCount: 3, height: 14 },
    ]);
  });

  it("automatically reveals dawn schedules without a folding control", () => {
    const workspace = createWorkspace("2026-07-25", "draft", true);
    workspace.schedules = [
      {
        id: "dawn",
        content: "凌晨计划",
        category: "work",
        time: {
          mode: "range",
          start: "04:40",
          end: "05:10",
          endsAtDayBoundary: false,
        },
        completed: false,
        isFocus: false, kind: "task",
      },
      {
        id: "cross-dawn",
        content: "跨越六点",
        category: "study",
        time: {
          mode: "range",
          start: "05:30",
          end: "06:30",
          endsAtDayBoundary: false,
        },
        completed: false,
        isFocus: false, kind: "task",
      },
    ];

    render(
      <TodayView
          today={workspace.date}
        onAddQuickNote={vi.fn().mockResolvedValue(true)}
        onAddSchedule={vi.fn()}
        onDeleteQuickNote={vi.fn()}
        onDeleteSchedule={vi.fn()}
        onEditSchedule={vi.fn()}
        onToggleScheduleCompleted={vi.fn()}
        onToggleScheduleFocus={vi.fn()}
        {...miniCalendarProps}
        syncing={false}
        saving={false}
        {...reviewPanelProps}
        workspace={workspace}
      />,
    );

    expect(screen.getByText("04:00")).toBeInTheDocument();
    expect(
      screen.getByRole("button", {
        name: "凌晨计划，04:40–05:10，工作",
      }),
    ).toBeInTheDocument();
    expect(
      screen.getByRole("button", {
        name: "跨越六点，05:30–06:30，学习",
      }),
    ).toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "展开凌晨时间轴" }),
    ).not.toBeInTheDocument();
  });

  it("expands quick notes on request and submits with Ctrl+Enter", async () => {
    const user = userEvent.setup();
    const workspace = createWorkspace("2026-07-25", "draft", true);
    workspace.quickNotes = [
      ...workspace.quickNotes,
      {
        id: "note-3",
        content: "第三条记录",
        createdAt: "2026-07-25T12:30:00+08:00",
      },
      {
        id: "note-4",
        content: "第四条记录",
        createdAt: "2026-07-25T11:30:00+08:00",
      },
    ];
    const onAddQuickNote = vi.fn().mockResolvedValue(true);

    const { container } = render(
      <TodayView
          today={workspace.date}
        onAddQuickNote={onAddQuickNote}
        onAddSchedule={vi.fn()}
        onDeleteSchedule={vi.fn()}
        onDeleteQuickNote={vi.fn()}
        onEditSchedule={vi.fn()}
        onToggleScheduleCompleted={vi.fn()}
        onToggleScheduleFocus={vi.fn()}
        {...miniCalendarProps}
        syncing={false}
        saving={false}
        {...reviewPanelProps}
        workspace={workspace}
      />,
    );

    expect(screen.getByText("日程清单")).toBeInTheDocument();
    expect(screen.getByText("已完成 1 / 2")).toBeInTheDocument();
    expect(container.querySelector('[class*="progressTrack"]')).toBeNull();
    expect(
      screen.queryByText("点击清单中的星标可设为今日重点（建议最多 3 个）"),
    ).not.toBeInTheDocument();
    expect(screen.queryByText("第四条记录")).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "查看全部" }));
    expect(screen.getByText("第四条记录")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "收起" })).toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: "快速记录" }));
    const input = screen.getByRole("textbox", { name: "快速记录内容" });
    await user.type(input, "第一行{enter}第二行");
    expect(onAddQuickNote).not.toHaveBeenCalled();
    await user.keyboard("{Control>}{Enter}{/Control}");
    expect(onAddQuickNote).toHaveBeenCalledWith("第一行\n第二行");
    expect(screen.queryByRole("textbox", { name: "快速记录内容" })).not.toBeInTheDocument();
    expect(screen.queryByText(/Shift\+Enter/)).not.toBeInTheDocument();
    expect(screen.queryByText("已自动保存到今天")).not.toBeInTheDocument();
  });

  it("keeps an escaped quick-note draft and exposes schedule actions from one source", async () => {
    const user = userEvent.setup();
    const workspace = createWorkspace("2026-07-25", "draft", true);
    const onToggleScheduleCompleted = vi.fn();
    const onToggleScheduleFocus = vi.fn();
    const onEditSchedule = vi.fn();
    const onDeleteSchedule = vi.fn();

    render(
      <TodayView
          today={workspace.date}
        onAddQuickNote={vi.fn().mockResolvedValue(true)}
        onAddSchedule={vi.fn()}
        onDeleteQuickNote={vi.fn()}
        onDeleteSchedule={onDeleteSchedule}
        onEditSchedule={onEditSchedule}
        onToggleScheduleCompleted={onToggleScheduleCompleted}
        onToggleScheduleFocus={onToggleScheduleFocus}
        {...miniCalendarProps}
        syncing={false}
        saving={false}
        {...reviewPanelProps}
        workspace={workspace}
      />,
    );

    expect(screen.getAllByText("检查每日工作台交互")).toHaveLength(2);
    const firstMoreButton = screen.getByRole("button", {
      name: "更多日程操作：检查每日工作台交互",
    });
    expect(firstMoreButton.parentElement?.nextElementSibling).toHaveTextContent(
      "工作",
    );
    const timelineCard = screen.getByRole("button", {
      name: /检查每日工作台交互，09:30–11:00，工作/,
    });
    expect(
      fireEvent.contextMenu(timelineCard, { clientX: 80, clientY: 96 }),
    ).toBe(false);
    expect(
      await screen.findByRole("menuitem", { name: "标记为未完成" }),
    ).toBeInTheDocument();
    await user.click(document.body);
    await waitFor(() => {
      expect(
        screen.queryByRole("menuitem", { name: "标记为未完成" }),
      ).not.toBeInTheDocument();
    });
    expect(onToggleScheduleCompleted).not.toHaveBeenCalled();
    fireEvent.contextMenu(timelineCard, { clientX: 80, clientY: 96 });
    await user.click(
      await screen.findByRole("menuitem", { name: "标记为未完成" }),
    );
    expect(onToggleScheduleCompleted).toHaveBeenCalledWith(
      workspace.schedules[0],
    );
    fireEvent.keyDown(timelineCard, { key: "F10", shiftKey: true });
    await user.click(
      await screen.findByRole("menuitem", { name: "取消今日重点" }),
    );
    expect(onToggleScheduleFocus).toHaveBeenCalledWith(workspace.schedules[0]);
    await user.click(firstMoreButton);
    await user.click(
      await screen.findByRole("menuitem", { name: "编辑日程" }),
    );
    expect(onEditSchedule).toHaveBeenCalledWith(workspace.schedules[0]);
    expect(screen.queryByRole("button", { name: "编辑日程" })).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "取消今日重点" }),
    ).not.toBeInTheDocument();
    const checklistRow = firstMoreButton.closest("article");
    expect(checklistRow).not.toBeNull();
    fireEvent.contextMenu(checklistRow as HTMLElement, {
      clientX: 120,
      clientY: 160,
    });
    await user.click(
      await screen.findByRole("menuitem", { name: "删除日程…" }),
    );
    expect(onDeleteSchedule).toHaveBeenCalledWith(workspace.schedules[0]);
    expect(screen.queryByRole("button", { name: "添加一项" })).not.toBeInTheDocument();

    await user.click(screen.getByRole("button", { name: /^快速记录$/ }));
    const editor = screen.getByRole("textbox", { name: "快速记录内容" });
    await user.type(editor, "暂不保存的草稿{escape}");
    expect(
      screen.queryByRole("textbox", { name: "快速记录内容" }),
    ).not.toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: /^快速记录$/ }));
    expect(screen.getByRole("textbox", { name: "快速记录内容" })).toHaveValue(
      "暂不保存的草稿",
    );
  });

  it("uses the same disabled desktop menu for unscheduled items while saving", async () => {
    const workspace = createWorkspace("2026-07-25", "draft", true);
    workspace.schedules = [
      {
        ...workspace.schedules[0],
        content: "暂未安排时间",
        time: { mode: "unscheduled" },
      } as ScheduleItem,
    ];
    const onEditSchedule = vi.fn();

    render(
      <TodayView
          today={workspace.date}
        onAddQuickNote={vi.fn().mockResolvedValue(true)}
        onAddSchedule={vi.fn()}
        onDeleteQuickNote={vi.fn()}
        onDeleteSchedule={vi.fn()}
        onEditSchedule={onEditSchedule}
        onToggleScheduleCompleted={vi.fn()}
        onToggleScheduleFocus={vi.fn()}
        saving
        {...miniCalendarProps}
        syncing={false}
        {...reviewPanelProps}
        workspace={workspace}
      />,
    );

    const unscheduledCard = screen.getAllByText("暂未安排时间")[0]?.closest(
      "button",
    );
    expect(unscheduledCard).not.toBeNull();
    expect(
      fireEvent.contextMenu(unscheduledCard as HTMLButtonElement, {
        clientX: 70,
        clientY: 80,
      }),
    ).toBe(false);
    const editItem = await screen.findByRole("menuitem", {
      name: "编辑日程",
    });
    expect(editItem).toHaveAttribute("aria-disabled", "true");
    fireEvent.click(editItem);
    expect(onEditSchedule).not.toHaveBeenCalled();
  });

  it("keeps sync status compact, removes deposit actions, and leaves one quick-note action", () => {
    const workspace = createWorkspace(
      "2026-07-25",
      "pending_update",
      true,
    );
    const { container } = render(
      <TodayView
          today={workspace.date}
        onAddQuickNote={vi.fn().mockResolvedValue(true)}
        onAddSchedule={vi.fn()}
        onDeleteQuickNote={vi.fn()}
        onDeleteSchedule={vi.fn()}
        onEditSchedule={vi.fn()}
        onToggleScheduleCompleted={vi.fn()}
        onToggleScheduleFocus={vi.fn()}
        saving={false}
        {...miniCalendarProps}
        syncing={false}
        {...reviewPanelProps}
        workspace={workspace}
      />,
    );

    expect(screen.getByRole("status")).toHaveTextContent("同步未完成");
    expect(screen.queryByText("沉淀")).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: /沉淀.*知识库/ }),
    ).not.toBeInTheDocument();
    expect(screen.getAllByRole("button", { name: "删除快速记录" })).toHaveLength(
      workspace.quickNotes.length,
    );
    const focusedRow = screen
      .getByRole("button", {
        name: "更多日程操作：检查每日工作台交互",
      })
      .closest("article");
    expect(focusedRow?.className).toContain("checklistRowFocused");
    const focusedTimelineCard = screen.getByRole("button", {
      name: /检查每日工作台交互，09:30–11:00，工作/,
    });
    expect(focusedTimelineCard.className).toContain("timelineEventFocused");
    expect(container.querySelector('[class*="saveState"]')).toBeNull();
  });
});

describe("free-form review presentation", () => {
  const miniCalendarProps = {
    onSelectDate: vi.fn(),
    onSelectToday: vi.fn(),
    reviewDates: new Set<string>(),
    scheduleDates: new Set<string>(),
  };

  it("uses one unlimited editor and preserves completed state when saving changes", async () => {
    const user = userEvent.setup();
    const workspace = createWorkspace("2026-07-25", "generated", true);
    workspace.review = {
      content: "已有复盘",
      completed: true,
    };
    const onSave = vi
      .fn<(review: ReviewProgress) => Promise<typeof workspace>>()
      .mockImplementation((review) =>
        Promise.resolve({
          ...workspace,
          review,
        }),
      );
    const longReview = "长篇复盘".repeat(180);

    render(
      <ReviewView
        cardBusy={false}
        onComplete={vi.fn().mockResolvedValue(true)}
        onOpenOriginal={vi.fn()}
        onSave={onSave}
        saving={false}
        {...miniCalendarProps}
        syncing={false}
        workspace={workspace}
      />,
    );

    const editor = screen.getByRole("textbox", { name: "今日复盘内容" });
    expect(editor).not.toHaveAttribute("maxlength");
    expect(editor).toHaveAttribute(
      "placeholder",
      expect.stringContaining("今天最有价值的事"),
    );
    fireEvent.change(editor, { target: { value: longReview } });
    await user.click(screen.getByRole("button", { name: "保存修改" }));
    expect(onSave).toHaveBeenCalledWith({
      content: longReview,
      completed: true,
    });
    expect(screen.queryByText(/沉淀这条回答/)).not.toBeInTheDocument();
  });

  it("does not let an older save response replace a newer fast draft", () => {
    const workspace = createWorkspace("2026-07-25", "generated", true);
    workspace.review = { content: "", completed: true };
    const onSave = vi.fn().mockResolvedValue(workspace);
    const view = (
      current: typeof workspace,
      externalReloadVersion = 0,
    ): JSX.Element => (
      <ReviewView
        cardBusy={false}
        externalReloadVersion={externalReloadVersion}
        onComplete={vi.fn().mockResolvedValue(true)}
        onOpenOriginal={vi.fn()}
        onSave={onSave}
        saving={false}
        {...miniCalendarProps}
        syncing={false}
        workspace={current}
      />
    );
    const { rerender } = render(view(workspace));
    const editor = screen.getByRole("textbox", { name: "今日复盘内容" });
    const fastDraft = "1".repeat(100);
    editor.focus();
    fireEvent.change(editor, { target: { value: fastDraft } });

    // An acknowledgement for an older captured version arrives after the user
    // has already typed much further.
    rerender(view({
      ...workspace,
      revision: workspace.revision + 1,
      review: { content: "1", completed: true },
    }));
    expect(editor).toHaveValue(fastDraft);
    expect(editor).toHaveFocus();
  });
});
