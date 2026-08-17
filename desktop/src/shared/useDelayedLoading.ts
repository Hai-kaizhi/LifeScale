import { useEffect, useRef, useState } from "react";

/**
 * R-107-5/6: 延迟加载态 hook，避免短操作闪烁。
 *
 * - 操作在 {@link LOADING_DELAY_MS} 内完成 → 不显示加载态（用户无感知）
 * - 超过阈值 → 显示加载态，且至少停留 {@link MIN_LOADING_MS} 再消失（避免一闪而过）
 *
 * @param isLoading 外部的"是否正在加载"信号
 * @returns 是否应该显示加载态 UI
 */
export function useDelayedLoading(isLoading: boolean): boolean {
  const [shouldShow, setShouldShow] = useState(false);
  const delayTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const minShowTimer = useRef<ReturnType<typeof setTimeout> | null>(null);
  const shownAt = useRef<number | null>(null);

  useEffect(() => {
    if (isLoading) {
      // 延迟显示：50ms 内如果加载完成，永不显示加载态。
      if (delayTimer.current === null && !shouldShow) {
        delayTimer.current = setTimeout(() => {
          delayTimer.current = null;
          shownAt.current = Date.now();
          setShouldShow(true);
        }, LOADING_DELAY_MS);
      }
    } else {
      // 加载完成：取消延迟显示。
      if (delayTimer.current !== null) {
        clearTimeout(delayTimer.current);
        delayTimer.current = null;
      }
      // 如果已显示，至少停留 MIN_LOADING_MS。
      if (shouldShow && shownAt.current !== null) {
        const elapsed = Date.now() - shownAt.current;
        const remaining = Math.max(0, MIN_LOADING_MS - elapsed);
        if (minShowTimer.current === null) {
          minShowTimer.current = setTimeout(() => {
            minShowTimer.current = null;
            shownAt.current = null;
            setShouldShow(false);
          }, remaining);
        }
      } else {
        setShouldShow(false);
      }
    }
    // 清理函数在 unmount 时取消所有计时器。
    return () => {
      if (delayTimer.current !== null) clearTimeout(delayTimer.current);
      if (minShowTimer.current !== null) clearTimeout(minShowTimer.current);
    };
  }, [isLoading, shouldShow]);

  return shouldShow;
}

/** 加载态显示延迟（ms）——低于此值的操作不显示加载态，避免闪烁。 */
const LOADING_DELAY_MS = 50;

/** 加载态最小停留时间（ms）——一旦显示至少停留此时长，避免一闪而过。 */
const MIN_LOADING_MS = 200;
