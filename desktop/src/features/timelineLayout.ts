import type { ScheduleItem } from "../domain/model";

export const TIMELINE_PIXELS_PER_HOUR = 28;

export interface TimelineAxisConfig {
  startMinute: number;
}

export const DEFAULT_TIMELINE_AXIS: TimelineAxisConfig = {
  startMinute: 360,
};

export const FULL_DAY_TIMELINE_AXIS: TimelineAxisConfig = {
  startMinute: 0,
};

export const TIMELINE_PERIODS = [
  { label: "凌晨", time: "00:00–06:00", tone: "dawn", hours: 6 },
  { label: "早晨", time: "06:00–09:00", tone: "morning", hours: 3 },
  { label: "上午", time: "09:00–12:00", tone: "noon", hours: 3 },
  { label: "下午", time: "12:00–18:00", tone: "afternoon", hours: 6 },
  { label: "晚上", time: "18:00–24:00", tone: "evening", hours: 6 },
] as const;

export interface TimelineLayout {
  item: ScheduleItem;
  kind: "point" | "range";
  startMinute: number;
  endMinute: number;
  top: number;
  height: number;
  lane: number;
  laneCount: number;
}

interface TimelineCandidate {
  item: ScheduleItem;
  kind: TimelineLayout["kind"];
  startMinute: number;
  endMinute: number;
}

export function minutesFromTime(value: string): number {
  const [hours = "0", minutes = "0"] = value.split(":");
  return Math.min(1440, Math.max(0, Number(hours) * 60 + Number(minutes)));
}

export function timelineTotalHeight(
  config: TimelineAxisConfig,
  pixelsPerHour: number = TIMELINE_PIXELS_PER_HOUR,
): number {
  return ((1440 - config.startMinute) / 60) * pixelsPerHour;
}

export function minuteToTimelinePixel(
  minute: number,
  config: TimelineAxisConfig = DEFAULT_TIMELINE_AXIS,
  pixelsPerHour: number = TIMELINE_PIXELS_PER_HOUR,
): number {
  const clampedMinute = Math.min(
    1440,
    Math.max(config.startMinute, minute),
  );
  return ((clampedMinute - config.startMinute) / 60) * pixelsPerHour;
}

export function formatTimelineMinute(minute: number): string {
  if (minute === 1440) {
    return "24:00";
  }
  const hours = Math.floor(minute / 60);
  const minutes = minute % 60;
  return `${String(hours).padStart(2, "0")}:${String(minutes).padStart(2, "0")}`;
}

export function timelineStartMinute(
  schedules: readonly ScheduleItem[],
): number {
  let earliestMinute = 360;
  for (const item of schedules) {
    if (item.time.mode === "unscheduled") {
      continue;
    }
    const startMinute = minutesFromTime(
      item.time.mode === "point" ? item.time.at : item.time.start,
    );
    if (startMinute < earliestMinute) {
      earliestMinute = startMinute;
    }
  }
  if (earliestMinute >= 360) {
    return 360;
  }
  return Math.floor(Math.max(0, earliestMinute - 30) / 60) * 60;
}

export function buildTimelinePeriodLayouts(
  config: TimelineAxisConfig,
  pixelsPerHour: number = TIMELINE_PIXELS_PER_HOUR,
) {
  let startMinute = 0;
  return TIMELINE_PERIODS.flatMap((period) => {
    const periodStart = startMinute;
    const periodEnd = periodStart + period.hours * 60;
    startMinute = periodEnd;
    if (periodEnd <= config.startMinute) {
      return [];
    }
    const visibleStart = Math.max(periodStart, config.startMinute);
    const top = minuteToTimelinePixel(visibleStart, config, pixelsPerHour);
    return [
      {
        ...period,
        time: `${formatTimelineMinute(visibleStart)}–${formatTimelineMinute(periodEnd)}`,
        startMinute: visibleStart,
        top,
        height:
          minuteToTimelinePixel(periodEnd, config, pixelsPerHour) - top,
      },
    ];
  });
}

export function buildTimelineLayouts(
  schedules: readonly ScheduleItem[],
  config: TimelineAxisConfig = DEFAULT_TIMELINE_AXIS,
  pixelsPerHour: number = TIMELINE_PIXELS_PER_HOUR,
): TimelineLayout[] {
  const candidates = schedules
    .flatMap<TimelineCandidate>((item) => {
      if (item.time.mode === "unscheduled") {
        return [];
      }
      if (item.time.mode === "point") {
        const minute = minutesFromTime(item.time.at);
        return [
          {
            item,
            kind: "point",
            startMinute: minute,
            endMinute: Math.min(1440, minute + 1),
          },
        ];
      }
      const startMinute = minutesFromTime(item.time.start);
      const endMinute = item.time.endsAtDayBoundary
        ? 1440
        : minutesFromTime(item.time.end);
      return [
        {
          item,
          kind: "range",
          startMinute,
          endMinute: Math.max(startMinute + 1, endMinute),
        },
      ];
    })
    .sort(
      (left, right) =>
        left.startMinute - right.startMinute ||
        left.endMinute - right.endMinute ||
        left.item.id.localeCompare(right.item.id),
    );

  const layouts: TimelineLayout[] = [];
  let group: Array<TimelineCandidate & { lane: number }> = [];
  let groupEnd = -1;

  function commitGroup(): void {
    if (group.length === 0) {
      return;
    }
    const laneCount =
      group.reduce((maximum, candidate) => Math.max(maximum, candidate.lane), 0) +
      1;
    for (const candidate of group) {
      layouts.push({
        ...candidate,
        top: minuteToTimelinePixel(candidate.startMinute, config, pixelsPerHour),
        height:
          minuteToTimelinePixel(candidate.endMinute, config, pixelsPerHour) -
          minuteToTimelinePixel(candidate.startMinute, config, pixelsPerHour),
        laneCount,
      });
    }
    group = [];
  }

  for (const candidate of candidates) {
    if (group.length > 0 && candidate.startMinute >= groupEnd) {
      commitGroup();
      groupEnd = -1;
    }
    const laneEnds: number[] = [];
    for (const current of group) {
      laneEnds[current.lane] = Math.max(
        laneEnds[current.lane] ?? -1,
        current.endMinute,
      );
    }
    let lane = laneEnds.findIndex(
      (endMinute) => endMinute <= candidate.startMinute,
    );
    if (lane < 0) {
      lane = laneEnds.length;
    }
    group.push({ ...candidate, lane });
    groupEnd = Math.max(groupEnd, candidate.endMinute);
  }
  commitGroup();
  return layouts;
}
