import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { vi } from "vitest";
import { AppConfigProvider } from "../shared/antdSetup";
import { ScheduleDialog } from "./overlays";

/** Get a non-optional element by index (noUncheckedIndexedAccess guard). */
function nth(list: HTMLElement[], index: number): HTMLElement {
  const value = list[index];
  if (value === undefined) {
    throw new Error(`element at index ${index} not found`);
  }
  return value;
}

/**
 * Drive the dialog inside the antd theme provider (the TimeRangePicker needs
 * ConfigProvider for locale/tokens). Times are set by typing directly into the
 * inputs so the test does not depend on the antd popup panel internals.
 */
describe("schedule dialog", () => {
  it("uses a time range and reports a cross-day split", async () => {
    const user = userEvent.setup();
    const onSave = vi.fn().mockResolvedValue(true);
    render(
      <AppConfigProvider>
        <ScheduleDialog
          item={null}
          loading={false}
          onClose={vi.fn()}
          onSave={onSave}
          open
        />
      </AppConfigProvider>,
    );

    expect(screen.getByRole("dialog", { name: "新增日程" })).toHaveStyle({
      width: "min(480px, 100%)",
    });
    expect(
      screen.getAllByRole("button", { name: /工作|学习|生活/ }),
    ).toHaveLength(3);
    // Time-range mode only (documented v0.1.0 UI deviation).
    expect(
      screen.queryByRole("button", { name: "不设时间" }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "时间点" }),
    ).not.toBeInTheDocument();
    expect(
      screen.queryByRole("button", { name: "时间段" }),
    ).not.toBeInTheDocument();
    expect(screen.queryByText("时间段")).not.toBeInTheDocument();
    expect(
      screen.getByRole("group", { name: "时间范围" }),
    ).toBeInTheDocument();

    await user.type(screen.getByRole("textbox", { name: /日程内容/ }), "跨日安排");
    // Drive the start/end directly through the antd inputs to 23:30 / 01:00.
    const timeInputs = screen.getAllByRole("textbox");
    // timeInputs[0] is the content textarea; [1] start, [2] end.
    await user.clear(nth(timeInputs, 1));
    await user.type(nth(timeInputs, 1), "23:30");
    await user.tab();
    await user.clear(nth(timeInputs, 2));
    await user.type(nth(timeInputs, 2), "01:00");
    await user.tab();

    expect(
      screen.getByText(
        "结束时间早于开始时间，会拆分成两天各自两条日程。",
      ),
    ).toBeInTheDocument();
    await user.click(screen.getByRole("button", { name: "生活" }));
    await user.click(screen.getByRole("button", { name: "保存" }));
    expect(onSave).toHaveBeenCalledWith({
      content: "跨日安排",
      category: "life",
      kind: "task",
      time: {
        mode: "range",
        start: "23:30",
        end: "01:00",
        endsAtDayBoundary: false,
      },
    });
  });

  it("converts a legacy point schedule into an editable time range", async () => {
    const user = userEvent.setup();
    const onSave = vi.fn().mockResolvedValue(true);
    render(
      <AppConfigProvider>
        <ScheduleDialog
          item={{
            id: "legacy-point",
            content: "旧时间点事项",
            time: { mode: "point", at: "08:45" },
            category: "work",
            kind: "task",
            completed: false,
            isFocus: false,
          }}
          loading={false}
          onClose={vi.fn()}
          onSave={onSave}
          open
        />
      </AppConfigProvider>,
    );

    // A legacy point time at 08:45 maps to start 08:45 / end 09:45.
    const timeInputs = screen.getAllByRole("textbox");
    expect(nth(timeInputs, 1)).toHaveValue("08:45");
    expect(nth(timeInputs, 2)).toHaveValue("09:45");
    await user.click(screen.getByRole("button", { name: "保存" }));
    expect(onSave).toHaveBeenCalledWith({
      content: "旧时间点事项",
      category: "work",
      kind: "task",
      time: {
        mode: "range",
        start: "08:45",
        end: "09:45",
        endsAtDayBoundary: false,
      },
    });
  });

  it("keeps the duration when the start time shifts", async () => {
    const user = userEvent.setup();
    const onSave = vi.fn().mockResolvedValue(true);
    render(
      <AppConfigProvider>
        <ScheduleDialog
          item={null}
          loading={false}
          onClose={vi.fn()}
          onSave={onSave}
          open
        />
      </AppConfigProvider>,
    );

    const timeInputs = screen.getAllByRole("textbox");
    // Set a 3-hour span 14:00–17:00 by typing directly into the inputs.
    await user.clear(nth(timeInputs, 1));
    await user.type(nth(timeInputs, 1), "14:00");
    await user.tab();
    await user.clear(nth(timeInputs, 2));
    await user.type(nth(timeInputs, 2), "17:00");
    await user.tab();
    expect(nth(timeInputs, 1)).toHaveValue("14:00");
    expect(nth(timeInputs, 2)).toHaveValue("17:00");

    // Shift the start to 15:00 → end follows, keeping 3h.
    await user.clear(nth(timeInputs, 1));
    await user.type(nth(timeInputs, 1), "15:00");
    await user.tab();
    expect(nth(timeInputs, 2)).toHaveValue("18:00");

    await user.type(screen.getByRole("textbox", { name: /日程内容/ }), "下午会议");
    await user.click(screen.getByRole("button", { name: "保存" }));
    expect(onSave).toHaveBeenCalledWith({
      content: "下午会议",
      category: "work",
      kind: "task",
      time: {
        mode: "range",
        start: "15:00",
        end: "18:00",
        endsAtDayBoundary: false,
      },
    });
  });
});
