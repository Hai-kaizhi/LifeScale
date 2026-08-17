import styles from "./workspace-redesign.module.css";

/**
 * 今日页头部的「今日|日历」对称切换（v0.6 R-168）。
 * 今日模式与日历模式共用 /today 路由，此控件在两种模式的页头
 * 同一位置渲染同一样式，保证双向切换入口一致。
 */
export type WorkbenchPageMode = "today" | "calendar";

interface TodayCalendarSwitchProps {
  active: WorkbenchPageMode;
  onSelectToday: () => void;
  onSelectCalendar: () => void;
}

export function TodayCalendarSwitch({
  active,
  onSelectCalendar,
  onSelectToday,
}: TodayCalendarSwitchProps): JSX.Element {
  return (
    <div aria-label="今日/日历切换" className={styles.segmented} role="group">
      <button
        aria-pressed={active === "today"}
        className={active === "today" ? styles.segmentedActive : undefined}
        onClick={active === "today" ? undefined : onSelectToday}
        type="button"
      >
        今日
      </button>
      <button
        aria-pressed={active === "calendar"}
        className={active === "calendar" ? styles.segmentedActive : undefined}
        onClick={active === "calendar" ? undefined : onSelectCalendar}
        type="button"
      >
        日历
      </button>
    </div>
  );
}
