import { useEffect, useState } from "react";

/**
 * Design limits for the timeline's vertical density (pixels per hour).
 *
 * - MIN: the legacy fixed density (28px/h). Below this the timeline gets too
 *   cramped to read; very short windows render at this density.
 * - MAX: a comfortable upper bound. Past ~60px/h the event cards become
 *   oversized and the timeline wastes vertical space.
 */
export const MIN_TIMELINE_PX_PER_HOUR = 28;
export const MAX_TIMELINE_PX_PER_HOUR = 60;

/**
 * Vertical chrome (px) the timeline cannot reclaim: page heading, board header,
 * timeline panel header, canvas top/bottom margins, and page padding. This is a
 * conservative upper bound of the measured ~280–326px of overhead across
 * breakpoints; rounding up to 340 guarantees the canvas never pushes the page
 * past the viewport (which would create a spurious scrollbar on empty/short
 * days). Slightly larger than the absolute minimum so it stays correct even
 * when a sub-header or the "未安排" strip renders.
 */
export const TIMELINE_CHROME_PX = 360;

/**
 * Compute the timeline's pixels-per-hour from the viewport height.
 *
 * Density scales continuously with available height so event cards, period
 * blocks and hour ticks grow on tall windows and shrink on short ones — no
 * discrete tier jumps. The formula:
 *
 *   idealPxPerHour = (viewportHeight - chromePx) / hoursShown
 *
 * clamped to [MIN, MAX]. On short windows (e.g. 800×600, height 600) the
 * subtracted chrome leaves too little room, so the result bottoms out at MIN
 * (28px/h) — the legacy look, fully usable. On tall windows it tops out at MAX.
 *
 * Anchored on `window.innerHeight` (an independent input) rather than the
 * canvas's own height, to avoid the circular dependency between canvas height
 * and density.
 */
export function computePixelsPerHour(
  viewportHeight: number,
  startMinute: number,
  extraChrome = 0,
): number {
  const hoursShown = (1440 - startMinute) / 60;
  if (hoursShown <= 0 || viewportHeight <= 0) {
    return MIN_TIMELINE_PX_PER_HOUR;
  }
  const ideal = (viewportHeight - TIMELINE_CHROME_PX - extraChrome) / hoursShown;
  return Math.round(
    Math.min(MAX_TIMELINE_PX_PER_HOUR, Math.max(MIN_TIMELINE_PX_PER_HOUR, ideal)),
  );
}

/**
 * Derive the timeline's pixels-per-hour from the window height so event cards,
 * period blocks and hour ticks scale continuously with the available vertical
 * space. Listens to window resize (which fires for both width and height
 * changes), debounced via requestAnimationFrame.
 *
 * Anchored on `window.innerHeight` (not a ResizeObserver on the canvas) to
 * avoid the circular dependency between canvas height and density. The initial
 * value is computed synchronously so the first paint already matches.
 */
export function useTimelinePixelsPerHour(
  startMinute: number,
  extraChrome = 0,
): number {
  const [pixelsPerHour, setPixelsPerHour] = useState<number>(() =>
    computePixelsPerHour(
      typeof window === "undefined" ? 0 : window.innerHeight,
      startMinute,
      extraChrome,
    ),
  );

  useEffect(() => {
    const update = (): void => {
      const next = computePixelsPerHour(
        window.innerHeight,
        startMinute,
        extraChrome,
      );
      setPixelsPerHour((current) => (current === next ? current : next));
    };
    let frame = 0;
    const onResize = (): void => {
      if (frame !== 0) {
        return;
      }
      frame = requestAnimationFrame(() => {
        frame = 0;
        update();
      });
    };
    // Recompute for this startMinute immediately (it may have changed).
    update();
    window.addEventListener("resize", onResize);
    return () => {
      window.removeEventListener("resize", onResize);
      if (frame !== 0) {
        cancelAnimationFrame(frame);
      }
    };
  }, [startMinute, extraChrome]);

  return pixelsPerHour;
}
