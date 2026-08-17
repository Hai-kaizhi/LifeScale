import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type PointerEvent as ReactPointerEvent,
  type RefObject,
} from "react";
import styles from "./workspace-redesign.module.css";

export const SIDEBAR_WIDTH_PREFERENCE_KEY =
  "lifescale.ui.sidebar-width.v1";
export const DEFAULT_SIDEBAR_WIDTH = 252;
export const MIN_SIDEBAR_WIDTH = 220;
export const MAX_SIDEBAR_WIDTH = 480;
export const MIN_WORKSPACE_MAIN_WIDTH = 640;

interface SidebarResizeHandleProps {
  collapsed: boolean;
  preferredWidth: number;
  shellRef: RefObject<HTMLDivElement>;
  onWidthCommit: (width: number) => void;
}

interface PointerResize {
  pointerId: number;
  startClientX: number;
  startWidth: number;
}

export function availableSidebarMaximum(containerWidth: number): number {
  return Math.max(
    MIN_SIDEBAR_WIDTH,
    Math.min(MAX_SIDEBAR_WIDTH, containerWidth - MIN_WORKSPACE_MAIN_WIDTH),
  );
}

export function clampSidebarWidth(
  width: number,
  containerWidth: number,
): number {
  const finiteWidth = Number.isFinite(width)
    ? width
    : DEFAULT_SIDEBAR_WIDTH;
  return Math.round(
    Math.min(
      availableSidebarMaximum(containerWidth),
      Math.max(MIN_SIDEBAR_WIDTH, finiteWidth),
    ),
  );
}

export function readSidebarWidthPreference(): number {
  try {
    const parsed = Number(
      window.localStorage.getItem(SIDEBAR_WIDTH_PREFERENCE_KEY),
    );
    return Number.isFinite(parsed) && parsed >= MIN_SIDEBAR_WIDTH
      ? Math.min(parsed, MAX_SIDEBAR_WIDTH)
      : DEFAULT_SIDEBAR_WIDTH;
  } catch {
    return DEFAULT_SIDEBAR_WIDTH;
  }
}

function containerWidth(shell: HTMLDivElement): number {
  const measured = shell.getBoundingClientRect().width;
  return measured > 0 ? measured : window.innerWidth;
}

export function SidebarResizeHandle({
  collapsed,
  onWidthCommit,
  preferredWidth,
  shellRef,
}: SidebarResizeHandleProps): JSX.Element | null {
  const [currentWidth, setCurrentWidth] = useState(preferredWidth);
  const [currentMaximum, setCurrentMaximum] = useState(MAX_SIDEBAR_WIDTH);
  const pointerResizeRef = useRef<PointerResize | null>(null);
  const pendingWidthRef = useRef<number | null>(null);
  const animationFrameRef = useRef<number | null>(null);

  const applyVisualWidth = useCallback(
    (width: number): void => {
      const shell = shellRef.current;
      if (shell === null) {
        return;
      }
      shell.style.setProperty(
        "--workspace-sidebar-preferred-width",
        `${width}px`,
      );
      setCurrentWidth(width);
    },
    [shellRef],
  );

  const flushPendingWidth = useCallback((): number => {
    if (animationFrameRef.current !== null) {
      window.cancelAnimationFrame(animationFrameRef.current);
      animationFrameRef.current = null;
    }
    const width = pendingWidthRef.current ?? currentWidth;
    pendingWidthRef.current = null;
    applyVisualWidth(width);
    return width;
  }, [applyVisualWidth, currentWidth]);

  const scheduleVisualWidth = useCallback(
    (width: number): void => {
      pendingWidthRef.current = width;
      if (animationFrameRef.current !== null) {
        return;
      }
      animationFrameRef.current = window.requestAnimationFrame(() => {
        animationFrameRef.current = null;
        const pendingWidth = pendingWidthRef.current;
        pendingWidthRef.current = null;
        if (pendingWidth !== null) {
          applyVisualWidth(pendingWidth);
        }
      });
    },
    [applyVisualWidth],
  );

  const commitWidth = useCallback(
    (requestedWidth: number): void => {
      const shell = shellRef.current;
      if (shell === null) {
        return;
      }
      const width = clampSidebarWidth(
        requestedWidth,
        containerWidth(shell),
      );
      pendingWidthRef.current = width;
      flushPendingWidth();
      onWidthCommit(width);
    },
    [flushPendingWidth, onWidthCommit, shellRef],
  );

  const finishPointerResize = useCallback(
    (commit: boolean): void => {
      const shell = shellRef.current;
      if (pointerResizeRef.current === null || shell === null) {
        return;
      }
      pointerResizeRef.current = null;
      shell.removeAttribute("data-sidebar-resizing");
      if (commit) {
        const width = flushPendingWidth();
        onWidthCommit(width);
      } else {
        pendingWidthRef.current = preferredWidth;
        flushPendingWidth();
      }
    },
    [flushPendingWidth, onWidthCommit, preferredWidth, shellRef],
  );

  useEffect(() => {
    const shell = shellRef.current;
    if (shell === null) {
      return undefined;
    }
    const updateAvailableWidth = (): void => {
      const measuredWidth = containerWidth(shell);
      const maximum = availableSidebarMaximum(measuredWidth);
      setCurrentMaximum(maximum);
      setCurrentWidth(clampSidebarWidth(preferredWidth, measuredWidth));
    };
    updateAvailableWidth();
    const observer = new ResizeObserver(updateAvailableWidth);
    observer.observe(shell);
    window.addEventListener("resize", updateAvailableWidth);
    return () => {
      observer.disconnect();
      window.removeEventListener("resize", updateAvailableWidth);
    };
  }, [preferredWidth, shellRef]);

  useEffect(
    () => () => {
      if (animationFrameRef.current !== null) {
        window.cancelAnimationFrame(animationFrameRef.current);
      }
      shellRef.current?.removeAttribute("data-sidebar-resizing");
    },
    [shellRef],
  );

  if (collapsed) {
    return null;
  }

  return (
    <div
      aria-label="调整左侧栏宽度"
      aria-orientation="vertical"
      aria-valuemax={currentMaximum}
      aria-valuemin={MIN_SIDEBAR_WIDTH}
      aria-valuenow={currentWidth}
      className={styles.sidebarResizeHandle}
      onDoubleClick={() => {
        commitWidth(DEFAULT_SIDEBAR_WIDTH);
      }}
      onKeyDown={(event) => {
        const step = event.shiftKey ? 32 : 8;
        let nextWidth: number | null = null;
        switch (event.key) {
          case "ArrowLeft":
            nextWidth = currentWidth - step;
            break;
          case "ArrowRight":
            nextWidth = currentWidth + step;
            break;
          case "Home":
            nextWidth = MIN_SIDEBAR_WIDTH;
            break;
          case "End":
            nextWidth = currentMaximum;
            break;
          default:
            break;
        }
        if (nextWidth !== null) {
          event.preventDefault();
          commitWidth(nextWidth);
        }
      }}
      onLostPointerCapture={() => {
        finishPointerResize(true);
      }}
      onPointerCancel={() => {
        finishPointerResize(false);
      }}
      onPointerDown={(event: ReactPointerEvent<HTMLDivElement>) => {
        if (event.button !== 0) {
          return;
        }
        const shell = shellRef.current;
        if (shell === null) {
          return;
        }
        event.preventDefault();
        pointerResizeRef.current = {
          pointerId: event.pointerId,
          startClientX: event.clientX,
          startWidth: clampSidebarWidth(
            currentWidth,
            containerWidth(shell),
          ),
        };
        shell.setAttribute("data-sidebar-resizing", "true");
        event.currentTarget.setPointerCapture(event.pointerId);
      }}
      onPointerMove={(event: ReactPointerEvent<HTMLDivElement>) => {
        const resize = pointerResizeRef.current;
        const shell = shellRef.current;
        if (
          resize === null ||
          shell === null ||
          resize.pointerId !== event.pointerId
        ) {
          return;
        }
        event.preventDefault();
        scheduleVisualWidth(
          clampSidebarWidth(
            resize.startWidth + event.clientX - resize.startClientX,
            containerWidth(shell),
          ),
        );
      }}
      onPointerUp={(event: ReactPointerEvent<HTMLDivElement>) => {
        if (pointerResizeRef.current?.pointerId !== event.pointerId) {
          return;
        }
        event.currentTarget.releasePointerCapture(event.pointerId);
        finishPointerResize(true);
      }}
      role="separator"
      tabIndex={0}
      title="拖动调整侧栏宽度，双击恢复默认宽度"
    >
      <span aria-hidden="true" />
    </div>
  );
}
