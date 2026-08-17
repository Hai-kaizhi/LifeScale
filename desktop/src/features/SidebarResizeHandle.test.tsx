import { fireEvent, render, screen } from "@testing-library/react";
import { useRef, useState, type CSSProperties } from "react";
import { describe, expect, it, vi } from "vitest";
import {
  availableSidebarMaximum,
  clampSidebarWidth,
  DEFAULT_SIDEBAR_WIDTH,
  MAX_SIDEBAR_WIDTH,
  MIN_SIDEBAR_WIDTH,
  readSidebarWidthPreference,
  SidebarResizeHandle,
  SIDEBAR_WIDTH_PREFERENCE_KEY,
} from "./SidebarResizeHandle";

function ResizeHarness({
  collapsed = false,
  initialWidth = DEFAULT_SIDEBAR_WIDTH,
  onCommit = () => undefined,
}: {
  collapsed?: boolean;
  initialWidth?: number;
  onCommit?: (width: number) => void;
}): JSX.Element {
  const [width, setWidth] = useState(initialWidth);
  const shellRef = useRef<HTMLDivElement>(null);
  return (
    <div
      data-testid="workspace-shell"
      ref={shellRef}
      style={
        {
          "--workspace-sidebar-preferred-width": `${width}px`,
        } as CSSProperties
      }
    >
      <SidebarResizeHandle
        collapsed={collapsed}
        onWidthCommit={(nextWidth) => {
          setWidth(nextWidth);
          onCommit(nextWidth);
        }}
        preferredWidth={width}
        shellRef={shellRef}
      />
    </div>
  );
}

describe("SidebarResizeHandle", () => {
  it("clamps the width while preserving at least 640px for the workspace", () => {
    expect(availableSidebarMaximum(1_120)).toBe(MAX_SIDEBAR_WIDTH);
    expect(availableSidebarMaximum(1_000)).toBe(360);
    expect(clampSidebarWidth(600, 1_000)).toBe(360);
    expect(clampSidebarWidth(120, 1_400)).toBe(MIN_SIDEBAR_WIDTH);
  });

  it("reads valid persisted widths and rejects invalid values", () => {
    localStorage.setItem(SIDEBAR_WIDTH_PREFERENCE_KEY, "376");
    expect(readSidebarWidthPreference()).toBe(376);
    localStorage.setItem(SIDEBAR_WIDTH_PREFERENCE_KEY, "invalid");
    expect(readSidebarWidthPreference()).toBe(DEFAULT_SIDEBAR_WIDTH);
  });

  it("supports keyboard resizing and double-click reset", () => {
    const onCommit = vi.fn();
    render(<ResizeHarness initialWidth={300} onCommit={onCommit} />);
    const handle = screen.getByRole("separator", {
      name: "调整左侧栏宽度",
    });

    fireEvent.keyDown(handle, { key: "ArrowRight" });
    expect(onCommit).toHaveBeenLastCalledWith(308);
    fireEvent.keyDown(handle, { key: "ArrowLeft", shiftKey: true });
    expect(onCommit).toHaveBeenLastCalledWith(276);
    fireEvent.keyDown(handle, { key: "Home" });
    expect(onCommit).toHaveBeenLastCalledWith(MIN_SIDEBAR_WIDTH);
    fireEvent.keyDown(handle, { key: "End" });
    expect(onCommit).toHaveBeenLastCalledWith(384);
    fireEvent.doubleClick(handle);
    expect(onCommit).toHaveBeenLastCalledWith(DEFAULT_SIDEBAR_WIDTH);
  });

  it("commits one clamped width after a pointer drag", () => {
    const onCommit = vi.fn();
    render(<ResizeHarness onCommit={onCommit} />);
    const handle = screen.getByRole("separator", {
      name: "调整左侧栏宽度",
    });
    const shell = screen.getByTestId("workspace-shell");

    fireEvent.pointerDown(handle, {
      button: 0,
      clientX: DEFAULT_SIDEBAR_WIDTH,
      pointerId: 7,
    });
    expect(shell).toHaveAttribute("data-sidebar-resizing", "true");
    fireEvent.pointerMove(handle, {
      clientX: 900,
      pointerId: 7,
    });
    expect(onCommit).not.toHaveBeenCalled();
    fireEvent.pointerUp(handle, {
      clientX: 900,
      pointerId: 7,
    });

    expect(onCommit).toHaveBeenCalledTimes(1);
    expect(onCommit).toHaveBeenCalledWith(384);
    expect(shell).not.toHaveAttribute("data-sidebar-resizing");
  });

  it("does not render a handle while the sidebar is collapsed", () => {
    render(<ResizeHarness collapsed />);
    expect(
      screen.queryByRole("separator", { name: "调整左侧栏宽度" }),
    ).not.toBeInTheDocument();
  });
});
