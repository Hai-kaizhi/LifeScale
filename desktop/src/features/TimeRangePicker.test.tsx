import { render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { useState } from "react";
import { vi } from "vitest";
import { AppConfigProvider } from "../shared/antdSetup";
import { TimeRangePicker, type TimeRangeValue } from "./TimeRangePicker";

/** Get a non-optional element by index (noUncheckedIndexedAccess guard). */
function nth(list: HTMLElement[], index: number): HTMLElement {
  const value = list[index];
  if (value === undefined) {
    throw new Error(`element at index ${index} not found`);
  }
  return value;
}

/** Controlled harness so onChange calls are observable and state flows back. */
function Harness({
  initial,
  onChange,
}: {
  initial: TimeRangeValue;
  onChange?: (next: TimeRangeValue) => void;
}): JSX.Element {
  const [value, setValue] = useState<TimeRangeValue>(initial);
  return (
    <AppConfigProvider>
      <TimeRangePicker
        onChange={(next) => {
          onChange?.(next);
          setValue(next);
        }}
        value={value}
      />
    </AppConfigProvider>
  );
}

describe("TimeRangePicker", () => {
  it("renders both start and end antd TimePicker inputs", () => {
    render(<Harness initial={{ start: "09:00", end: "10:00" }} />);
    const inputs = screen.getAllByRole("textbox");
    expect(inputs.length).toBeGreaterThanOrEqual(2);
    expect(inputs[0]).toHaveValue("09:00");
    expect(inputs[1]).toHaveValue("10:00");
  });

  it("shows the duration hint for a same-day span", () => {
    render(<Harness initial={{ start: "09:00", end: "12:00" }} />);
    expect(screen.getByText(/3 小时/)).toBeInTheDocument();
  });

  it("carries the duration forward when start shifts within the day", async () => {
    const user = userEvent.setup();
    const onChange = vi.fn();
    render(
      <Harness
        initial={{ start: "09:00", end: "10:00" }}
        onChange={onChange}
      />,
    );
    // Open the start picker and type a new start via the editable input.
    const startInput = nth(screen.getAllByRole("textbox"), 0);
    await user.clear(startInput);
    await user.type(startInput, "11:00");
    // Commit by blurring (antd fires onChange on valid blur).
    await user.tab();
    // The last call should keep the 1-hour duration → end 12:00.
    const last = onChange.mock.calls.at(-1)?.[0] as
      | TimeRangeValue
      | undefined;
    expect(last).toBeDefined();
    expect(last?.end).toBe("12:00");
  });
});
