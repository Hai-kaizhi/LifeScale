import {
  useCallback,
  useEffect,
  useMemo,
  useRef,
  useState,
  type CSSProperties,
} from "react";
import { LoaderCircle, X } from "lucide-react";
import { useLocation, useNavigate } from "react-router-dom";
import { useServices } from "../app/ServicesContext";
import type { CapabilityError } from "../domain/errors";
import type {
  DailyRecord,
  DailyRecordOperation,
  DailyWorkspace,
  DocumentRef,
  PendingItem,
  QuickNote,
  ReviewProgress,
  ScheduleItem,
  ReportKind,
  ReviewRange,
  Vault,
  WatchStatus,
} from "../domain/model";
import {
  ConfirmDeleteDialog,
  FocusLimitDialog,
  PendingDrawer,
  ScheduleDialog,
  type ScheduleDraft,
} from "../features/overlays";
import {
  TodayView,
  WorkspaceSidebar,
  type WorkspaceView,
} from "../features/workspaceViews";
import {
  rangeForCalendarMode,
  shiftedCalendarDate,
  type CalendarMode,
} from "../features/calendarView";
import {
  UnifiedCalendar,
  type UnifiedMode,
} from "../features/unifiedCalendar/UnifiedCalendar";
import { DocumentWorkspace } from "../features/DocumentWorkspace";
import { GenericFilePreview } from "../features/GenericFilePreview";
import { KnowledgeSidebar } from "../features/KnowledgeSidebar";
import { SearchPalette, useSearchPaletteHotkey } from "../features/SearchPalette";
import { SyncRunnerProvider } from "../features/sync/SyncRunnerContext";
import {
  readSidebarWidthPreference,
  SidebarResizeHandle,
  SIDEBAR_WIDTH_PREFERENCE_KEY,
} from "../features/SidebarResizeHandle";
import styles from "../features/workspace-redesign.module.css";
import v011Styles from "../features/v011.module.css";
import { Button, ErrorBanner, Modal, Notice } from "../shared/ui";
import { useDelayedLoading } from "../shared/useDelayedLoading";

interface WorkbenchLocationState {
  recoveryNotice?: string | null;
}

/** Format a Date as a `YYYY-MM-DD` key (local, noon-anchored to avoid DST drift). */
function toIsoDate(value: Date): string {
  return [
    value.getFullYear(),
    String(value.getMonth() + 1).padStart(2, "0"),
    String(value.getDate()).padStart(2, "0"),
  ].join("-");
}

const SIDEBAR_PREFERENCE_KEY = "lifescale.ui.sidebar-collapsed.v1";
const FEEDBACK_VISIBLE_MS = 3_000;
const FEEDBACK_EXIT_MS = 180;

interface TransientFeedback {
  id: number;
  message: string;
  tone: "success" | "info";
}

type DeleteTarget =
  | { kind: "schedule"; item: ScheduleItem }
  | { kind: "note"; item: QuickNote };

type RetryKind = "load" | "pending" | "generate" | "update" | null;

interface WorkbenchPageProps {
  view?: WorkspaceView;
}

function createEntityId(prefix: string): string {
  const suffix =
    typeof crypto.randomUUID === "function"
      ? crypto.randomUUID()
      : `${Date.now()}-${Math.random().toString(16).slice(2)}`;
  return `${prefix}-${suffix}`;
}

function nextDate(date: string): string {
  const value = new Date(`${date}T12:00:00`);
  value.setDate(value.getDate() + 1);
  const year = value.getFullYear();
  const month = String(value.getMonth() + 1).padStart(2, "0");
  const day = String(value.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function recordOperations(
  current: DailyRecord,
  candidate: DailyWorkspace,
): DailyRecordOperation[] {
  const operations: DailyRecordOperation[] = [];
  const currentSchedules = new Map(
    current.schedules.map((item) => [item.id, item]),
  );
  const candidateScheduleIds = new Set(candidate.schedules.map(({ id }) => id));
  for (const schedule of candidate.schedules) {
    const previous = currentSchedules.get(schedule.id);
    if (previous === undefined || JSON.stringify(previous) !== JSON.stringify(schedule)) {
      operations.push({ kind: "upsert_schedule", schedule });
    }
  }
  for (const schedule of current.schedules) {
    if (!candidateScheduleIds.has(schedule.id)) {
      operations.push({ kind: "delete_schedule", scheduleId: schedule.id });
    }
  }
  const currentNotes = new Map(current.quickNotes.map((item) => [item.id, item]));
  const candidateNoteIds = new Set(candidate.quickNotes.map(({ id }) => id));
  for (const note of candidate.quickNotes) {
    const previous = currentNotes.get(note.id);
    if (previous === undefined || JSON.stringify(previous) !== JSON.stringify(note)) {
      operations.push({ kind: "upsert_quick_note", note });
    }
  }
  for (const note of current.quickNotes) {
    if (!candidateNoteIds.has(note.id)) {
      operations.push({ kind: "delete_quick_note", noteId: note.id });
    }
  }
  if (JSON.stringify(current.review) !== JSON.stringify(candidate.review)) {
    operations.push({ kind: "set_review", review: candidate.review });
  }
  return operations;
}

function projectionFailure(record: DailyRecord): CapabilityError | null {
  if (record.projectionStatus !== "failed") {
    return null;
  }
  return {
    code: "record_write_failed",
    title: "记录已保存，Markdown 更新失败",
    message:
      record.projectionError ??
      "结构化历史已经安全保存，但每日 Markdown 暂时没有更新。",
    nextAction: "请检查文档权限后重试更新文档。",
    retryable: true,
  };
}

function useCompactWindow(): boolean {
  const [compact, setCompact] = useState(
    () =>
      typeof window.matchMedia === "function" &&
      window.matchMedia("(max-width: 1120px)").matches,
  );

  useEffect(() => {
    if (typeof window.matchMedia !== "function") {
      return;
    }
    const query = window.matchMedia("(max-width: 1120px)");
    const update = (event: MediaQueryListEvent): void => {
      setCompact(event.matches);
    };
    setCompact(query.matches);
    query.addEventListener("change", update);
    return () => {
      query.removeEventListener("change", update);
    };
  }, []);

  return compact;
}

export function WorkbenchPage({
  view = "today",
}: WorkbenchPageProps): JSX.Element {
  const services = useServices();
  const navigate = useNavigate();
  const location = useLocation();
  const locationState = location.state as WorkbenchLocationState | null;
  const today = services.clock.today();
  const [vault, setVault] = useState<Vault | null>(null);
  // /today?date= 支持从计划页日视图跳转到指定日期（R-167）。
  const [selectedDate, setSelectedDate] = useState<string>(() => {
    if (view !== "today") return today;
    const requested = new URLSearchParams(
      window.location.hash.split("?")[1] ?? "",
    ).get("date");
    return requested ?? today;
  });
  const [workspace, setWorkspace] = useState<DailyRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const workspaceRef = useRef<DailyRecord | null>(workspace);
  workspaceRef.current = workspace;
  const pendingSaveOperationsRef = useRef<DailyRecordOperation[]>([]);
  const saveQueueTaskRef = useRef<Promise<DailyRecord | null> | null>(null);
  const latestSaveCandidateRef = useRef<DailyWorkspace | null>(null);
  const reviewDraftRef = useRef({ date: selectedDate, content: "", dirty: false });
  const reviewSavePausedRef = useRef(false);
  const [reviewConflict, setReviewConflict] = useState<DailyRecord | null>(null);
  const [reviewConflictOpen, setReviewConflictOpen] = useState(false);
  const [reviewOverwriteOpen, setReviewOverwriteOpen] = useState(false);
  const [reviewExternalReloadVersion, setReviewExternalReloadVersion] = useState(0);
  const [cardBusy, setCardBusy] = useState(false);
  const [error, setError] = useState<CapabilityError | null>(null);
  const [retryKind, setRetryKind] = useState<RetryKind>(null);
  const [feedback, setFeedback] = useState<TransientFeedback | null>(() => {
    const message = locationState?.recoveryNotice;
    return message === null || message === undefined
      ? null
      : { id: 0, message, tone: "success" };
  });
  const [feedbackClosing, setFeedbackClosing] = useState(false);
  const feedbackIdRef = useRef(0);
  const [sidebarCollapsed, setSidebarCollapsed] = useState(
    () => window.localStorage.getItem(SIDEBAR_PREFERENCE_KEY) === "true",
  );
  const [sidebarWidth, setSidebarWidth] = useState(
    readSidebarWidthPreference,
  );
  const workspaceShellRef = useRef<HTMLDivElement>(null);
  const compactWindow = useCompactWindow();
  const effectiveSidebarCollapsed = sidebarCollapsed || compactWindow;
  const [watchStatus, setWatchStatus] =
    useState<WatchStatus | null>(null);
  const [pending, setPending] = useState<PendingItem[]>([]);
  const [pendingLoading, setPendingLoading] = useState(false);
  const [pendingError, setPendingError] = useState<CapabilityError | null>(null);
  // Per-day markers for the today/review mini-calendar (the month containing
  // `selectedDate`). Derived from `listRange` so we only read the visible
  // month, never the whole history.
  const [miniScheduleDates, setMiniScheduleDates] = useState<Set<string>>(
    () => new Set(),
  );
  const [miniReviewDates, setMiniReviewDates] = useState<Set<string>>(
    () => new Set(),
  );
  const miniMonthRequestRef = useRef(0);
  const [scheduleOpen, setScheduleOpen] = useState(false);
  const [editingSchedule, setEditingSchedule] =
    useState<ScheduleItem | null>(null);
  const [pendingOpen, setPendingOpen] = useState(false);
  // 侧栏折叠时的内嵌知识库请求打开登录/云同步设置（计数器信号）
  const [openAuthRequest, setOpenAuthRequest] = useState(0);
  const [openSyncRequest, setOpenSyncRequest] = useState(0);
  const [deleteTarget, setDeleteTarget] = useState<DeleteTarget | null>(null);
  const [focusTarget, setFocusTarget] = useState<ScheduleItem | null>(null);
  const initialQuery = useMemo(() => new URLSearchParams(location.search), [location.search]);
  const activeDocumentRef = useMemo(
    () => getDocumentRef(location.search),
    [location.search],
  );
  const activeFilePath = useMemo(
    () => new URLSearchParams(location.search).get("path"),
    [location.search],
  );
  const [calendarMode, setCalendarMode] = useState<UnifiedMode>(() => {
    const requested = initialQuery.get("mode") ?? initialQuery.get("kind");
    return requested === "day" || requested === "week" || requested === "month" || requested === "year"
      ? requested
      : "week";
  });
  // 今日页两种模式由 URL 驱动（v0.6 R-168）：无 mode/kind → 今日模式；有 → 日历模式。
  const pageMode: "today" | "calendar" = initialQuery.has("mode") || initialQuery.has("kind")
    ? "calendar"
    : "today";
  const commitSidebarWidth = useCallback((width: number): void => {
    setSidebarWidth(width);
    window.localStorage.setItem(SIDEBAR_WIDTH_PREFERENCE_KEY, String(width));
  }, []);
  const [calendarDate, setCalendarDate] = useState(
    () => initialQuery.get("date") ?? today,
  );
  const [calendarRange, setCalendarRange] = useState<ReviewRange | null>(null);
  const [calendarEditRecord, setCalendarEditRecord] =
    useState<DailyRecord | null>(null);
  const [calendarEditLoading, setCalendarEditLoading] = useState(false);
  const [calendarLoading, setCalendarLoading] = useState(false);
  // R-107-5: delay loading indicator to avoid flicker on fast loads (<50ms).
  const showCalendarLoading = useDelayedLoading(calendarLoading);
  const [calendarError, setCalendarError] =
    useState<CapabilityError | null>(null);
  const calendarRequestRef = useRef(0);
  const calendarEditRequestRef = useRef(0);
  const calendarEditLoadKeyRef = useRef<string | null>(null);
  const calendarEditRouteActiveRef = useRef(false);
  const [reportBusy, setReportBusy] = useState(false);
  const [overwriteKind, setOverwriteKind] = useState<ReportKind | null>(null);
  const selectedDateRef = useRef(selectedDate);
  selectedDateRef.current = selectedDate;
  const recoveryAttemptedRef = useRef(new Set<string>());
  const [searchOpen, setSearchOpen] = useState(false);
  useSearchPaletteHotkey(() => {
    if (vault !== null) {
      setSearchOpen(true);
    }
  });

  const showFeedback = useCallback(
    (message: string, tone: TransientFeedback["tone"] = "success"): void => {
      feedbackIdRef.current += 1;
      setFeedbackClosing(false);
      setFeedback({ id: feedbackIdRef.current, message, tone });
    },
    [],
  );

  const openKnowledge = useCallback(
    (path?: string): void => {
      navigate(
        path === undefined
          ? "/knowledge"
          : `/knowledge?path=${encodeURIComponent(path)}`,
      );
    },
    [navigate],
  );

  useEffect(() => {
    if (feedback === null) {
      return undefined;
    }
    const feedbackId = feedback.id;
    const exitTimer = window.setTimeout(() => {
      setFeedbackClosing(true);
    }, FEEDBACK_VISIBLE_MS);
    const removeTimer = window.setTimeout(() => {
      setFeedback((current) =>
        current?.id === feedbackId ? null : current,
      );
    }, FEEDBACK_VISIBLE_MS + FEEDBACK_EXIT_MS);
    return () => {
      window.clearTimeout(exitTimer);
      window.clearTimeout(removeTimer);
    };
  }, [feedback]);

  const loadWorkspace = useCallback(
    async (date: string): Promise<void> => {
      setLoading(true);
      setError(null);
      setRetryKind(null);
      const vaultResult = await services.vault.getCurrent();
      if (!vaultResult.ok) {
        setError(vaultResult.error);
        setRetryKind("load");
        setLoading(false);
        return;
      }
      if (vaultResult.value === null) {
        navigate("/", { replace: true });
        return;
      }
      const currentVault = vaultResult.value;
      setVault(currentVault);
      const result = await services.dailyRecords.load(currentVault.id, date);
      setLoading(false);
      if (!result.ok) {
        setError(result.error);
        setRetryKind("load");
        return;
      }
      setWorkspace(result.value);
      setSelectedDate(date);
    },
    [navigate, services.dailyRecords, services.vault],
  );

  const refreshPending = useCallback(async (): Promise<void> => {
    if (vault === null) {
      return;
    }
    setPendingLoading(true);
    setPendingError(null);
    const result = await services.dailyRecords.listPending(vault.id, today);
    setPendingLoading(false);
    if (!result.ok) {
      setPendingError(result.error);
      return;
    }
    setPending(result.value);
  }, [services.dailyRecords, today, vault]);

  // Load the visible month's per-day markers (has-schedule / has-review) for
  // the mini-calendar. Re-runs only when the year-month of `selectedDate`
  // or the vault changes.
  useEffect(() => {
    if (vault === null) {
      return;
    }
    const anchor = new Date(`${selectedDate}T12:00:00`);
    const start = new Date(anchor.getFullYear(), anchor.getMonth(), 1, 12);
    const end = new Date(anchor.getFullYear(), anchor.getMonth() + 1, 0, 12);
    const startKey = toIsoDate(start);
    const endKey = toIsoDate(end);
    const requestId = miniMonthRequestRef.current + 1;
    miniMonthRequestRef.current = requestId;
    void (async () => {
      const result = await services.dailyRecords.listRange(
        vault.id,
        startKey,
        endKey,
      );
      if (miniMonthRequestRef.current !== requestId) {
        return;
      }
      if (!result.ok) {
        return;
      }
      const schedules = new Set<string>();
      const reviews = new Set<string>();
      for (const record of result.value) {
        if (record.schedules.length > 0) {
          schedules.add(record.date);
        }
        if (record.review.content.trim().length > 0) {
          reviews.add(record.date);
        }
      }
      setMiniScheduleDates(schedules);
      setMiniReviewDates(reviews);
    })();
  }, [services.dailyRecords, selectedDate, vault]);

  const refreshCalendar = useCallback(async (): Promise<void> => {
    if (vault === null) {
      return;
    }
    // 年档无回顾数据（历史侧原本无年档），直接清空回顾范围。
    if (calendarMode === "year") {
      setCalendarRange(null);
      return;
    }
    const requestId = calendarRequestRef.current + 1;
    calendarRequestRef.current = requestId;
    setCalendarLoading(true);
    setCalendarError(null);
    // 日档左栏是大月历网格（v0.6 对称布局），按整月加载以获得每日状态点；
    // 周/月档维持各自周期范围。
    const range = reviewRangeForCalendarMode(
      calendarDate,
      calendarMode === "day" ? "month" : calendarMode,
    );
    const result = await services.calendarReview.loadRange({
      vaultId: vault.id,
      startDate: range.start,
      endDate: range.end,
    });
    if (calendarRequestRef.current !== requestId) {
      return;
    }
    setCalendarLoading(false);
    if (!result.ok) {
      setCalendarError(result.error);
      return;
    }
    setCalendarRange(result.value);
  }, [
    calendarDate,
    calendarMode,
    services.calendarReview,
    vault,
  ]);

  const beginCalendarEdit = useCallback(
    async (date: string): Promise<void> => {
      if (vault === null) {
        return;
      }
      const loadKey = `${vault.id}:${date}`;
      if (calendarEditLoadKeyRef.current === loadKey) {
        return;
      }
      calendarEditLoadKeyRef.current = loadKey;
      const requestId = calendarEditRequestRef.current + 1;
      calendarEditRequestRef.current = requestId;
      setCalendarEditLoading(true);
      setCalendarError(null);
      const result = await services.dailyRecords.load(vault.id, date);
      if (calendarEditRequestRef.current !== requestId) {
        return;
      }
      setCalendarEditLoading(false);
      if (!result.ok) {
        calendarEditLoadKeyRef.current = null;
        setCalendarError(result.error);
        return;
      }
      setCalendarDate(date);
      setCalendarMode("day");
      setCalendarEditRecord(result.value);
      navigate(`/today?mode=day&date=${date}&edit=1`, { replace: true });
    },
    [navigate, services.dailyRecords, vault],
  );

  const resetCalendarEdit = useCallback((): void => {
    calendarEditRequestRef.current += 1;
    calendarEditLoadKeyRef.current = null;
    calendarEditRouteActiveRef.current = false;
    setCalendarEditLoading(false);
    setCalendarEditRecord(null);
  }, []);

  const closeCalendarEdit = useCallback((): void => {
    resetCalendarEdit();
    const query = new URLSearchParams(location.search);
    query.delete("edit");
    navigate(`/today?${query.toString()}`, { replace: true });
  }, [location.search, navigate, resetCalendarEdit]);

  const cardSyncing =
    workspace?.status === "formalized" &&
    workspace.projectionStatus === "pending";

  useEffect(() => {
    void loadWorkspace(today);
  }, [loadWorkspace, today]);

  useEffect(() => {
    if (vault === null) {
      return;
    }
    let cancelled = false;
    const isCancelled = (): boolean => cancelled;
    void (async () => {
      for (const item of pending) {
        if (item.status !== "pending_update") {
          continue;
        }
        const key = `${item.vaultId}:${item.date}`;
        if (recoveryAttemptedRef.current.has(key)) {
          continue;
        }
        recoveryAttemptedRef.current.add(key);
        const result = await services.dailyRecords.retryProjection(
          item.vaultId,
          item.date,
        );
        if (isCancelled()) {
          return;
        }
        if (
          result.ok &&
          selectedDateRef.current === result.value.date
        ) {
          setWorkspace(result.value);
        }
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [pending, services.dailyRecords, vault]);

  const refreshPendingRef = useRef(refreshPending);
  refreshPendingRef.current = refreshPending;
  const refreshCalendarRef = useRef(refreshCalendar);
  refreshCalendarRef.current = refreshCalendar;
  const currentViewRef = useRef(view);
  currentViewRef.current = view;
  const pageModeRef = useRef(pageMode);
  pageModeRef.current = pageMode;
  const activeVaultId = vault?.id ?? null;

  useEffect(() => {
    if (activeVaultId === null) {
      return;
    }
    void refreshPendingRef.current();
    // v0.1.5: watch status comes from the file watcher (FileWatchPort), not
    // the deleted daily-external-sync channel. External edits to daily cards
    // arrive as file-change events; the load command's cache validation picks
    // them up automatically on next read.
    void services.watch.getStatus().then((result) => {
      if (result.ok) {
        setWatchStatus(result.value);
      }
    });
  }, [activeVaultId, services.watch]);

  useEffect(() => {
    if (vault === null || workspace === null) {
      return;
    }
    const activePath = workspace.artifactPath.replace(/\\/g, "/");
    const unsubscribe = services.watch.subscribe((change) => {
      if (
        change.path.replace(/\\/g, "/") !== activePath ||
        change.origin === "lifescale" ||
        change.kind === "deleted"
      ) {
        return;
      }
      const activeDate = workspaceRef.current?.date;
      if (activeDate === undefined) return;
      void services.dailyRecords.load(vault.id, activeDate).then((result) => {
        if (!result.ok || workspaceRef.current?.date !== activeDate) return;
        const hasLocalDraft =
          currentViewRef.current === "today" &&
          reviewDraftRef.current.date === activeDate &&
          reviewDraftRef.current.dirty;
        if (hasLocalDraft || saveQueueTaskRef.current !== null) {
          reviewSavePausedRef.current = true;
          setReviewConflict(result.value);
          setReviewConflictOpen(true);
          return;
        }
        workspaceRef.current = result.value;
        setWorkspace(result.value);
      });
    });
    return unsubscribe;
  }, [services.dailyRecords, services.watch, vault, workspace]);

  useEffect(() => {
    if (view !== "today" || pageMode !== "calendar") {
      return;
    }
    void refreshCalendar();
  }, [pageMode, refreshCalendar, view, workspace?.revision]);

  useEffect(() => {
    if (view !== "today") {
      if (calendarEditLoadKeyRef.current !== null) {
        resetCalendarEdit();
      }
      return;
    }
    const query = new URLSearchParams(location.search);
    const requestedMode = query.get("mode") ?? query.get("kind");
    const requestedDate = query.get("date");
    if (
      requestedMode === "day" ||
      requestedMode === "week" ||
      requestedMode === "month" ||
      requestedMode === "year"
    ) {
      setCalendarMode(requestedMode);
    }
    if (requestedDate !== null && /^\d{4}-\d{2}-\d{2}$/.test(requestedDate)) {
      setCalendarDate(requestedDate);
    }
    if (pageMode !== "calendar") {
      if (calendarEditLoadKeyRef.current !== null) {
        resetCalendarEdit();
      }
      return;
    }
    const shouldEdit =
      query.get("edit") === "1" &&
      requestedMode === "day" &&
      requestedDate !== null;
    if (shouldEdit) {
      calendarEditRouteActiveRef.current = true;
      void beginCalendarEdit(requestedDate);
    } else if (calendarEditRouteActiveRef.current) {
      resetCalendarEdit();
    }
  }, [
    beginCalendarEdit,
    location.search,
    pageMode,
    resetCalendarEdit,
    view,
  ]);

  function startSaveQueue(): Promise<DailyRecord | null> {
    if (saveQueueTaskRef.current !== null) {
      return saveQueueTaskRef.current;
    }
    const task = (async (): Promise<DailyRecord | null> => {
      setSaving(true);
      setError(null);
      setRetryKind(null);
      let lastSaved: DailyRecord | null = null;
      while (pendingSaveOperationsRef.current.length > 0) {
        const current = workspaceRef.current;
        if (current === null) {
          pendingSaveOperationsRef.current = [];
          break;
        }
        const pendingOperations = pendingSaveOperationsRef.current.splice(0);
        const result = await services.dailyRecords.apply({
          vaultId: current.vaultId,
          date: current.date,
          expectedRevision: current.revision,
          operations: pendingOperations,
        });
        if (!result.ok) {
          if (result.error.code === "stale_entity") {
            const disk = await services.dailyRecords.load(current.vaultId, current.date);
            if (disk.ok) {
              reviewSavePausedRef.current = true;
              setReviewConflict(disk.value);
              setReviewConflictOpen(true);
            }
          }
          setError(result.error);
          pendingSaveOperationsRef.current = [];
          break;
        }
        lastSaved = result.value;
        workspaceRef.current = result.value;
        setWorkspace(result.value);
        setFeedback(null);
        const projectionError = projectionFailure(result.value);
        if (projectionError !== null) {
          setError(projectionError);
          setRetryKind("update");
        }
      }
      setSaving(false);
      if (lastSaved !== null) {
        void refreshPending();
        if (pageModeRef.current === "calendar" && currentViewRef.current === "today") {
          void refreshCalendarRef.current();
        }
      }
      return lastSaved;
    })();
    saveQueueTaskRef.current = task;
    void task.finally(() => {
      if (saveQueueTaskRef.current === task) {
        saveQueueTaskRef.current = null;
      }
      // An input event can enqueue a newer draft after the drain loop's last
      // check but before this promise settles. Start another drain instead of
      // leaving that latest version stranded.
      if (pendingSaveOperationsRef.current.length > 0) {
        void startSaveQueue();
      }
    });
    return task;
  }

  async function saveCandidate(
    candidate: DailyWorkspace,
  ): Promise<DailyRecord | null> {
    const base = workspaceRef.current;
    if (base === null || base.date !== candidate.date) {
      return null;
    }
    const operations = recordOperations(base, candidate);
    if (operations.length === 0) {
      return base;
    }
    pendingSaveOperationsRef.current.push(...operations);
    latestSaveCandidateRef.current = candidate;
    return startSaveQueue();
  }

  const handleReviewDraftStateChange = useCallback(
    (content: string, dirty: boolean): void => {
      reviewDraftRef.current = {
        date: workspaceRef.current?.date ?? selectedDateRef.current,
        content,
        dirty,
      };
    },
    [],
  );

  function reloadExternalReview(): void {
    if (reviewConflict === null) return;
    workspaceRef.current = reviewConflict;
    setWorkspace(reviewConflict);
    reviewDraftRef.current = {
      date: reviewConflict.date,
      content: reviewConflict.review.content,
      dirty: false,
    };
    reviewSavePausedRef.current = false;
    pendingSaveOperationsRef.current = [];
    latestSaveCandidateRef.current = null;
    setError(null);
    setReviewConflict(null);
    setReviewConflictOpen(false);
    setReviewOverwriteOpen(false);
    setReviewExternalReloadVersion((version) => version + 1);
  }

  function keepCurrentReview(): void {
    reviewSavePausedRef.current = true;
    setReviewConflictOpen(false);
  }

  async function overwriteExternalReview(): Promise<void> {
    if (reviewConflict === null) return;
    const attempted = latestSaveCandidateRef.current;
    const localContent = reviewDraftRef.current.content;
    workspaceRef.current = reviewConflict;
    setWorkspace(reviewConflict);
    pendingSaveOperationsRef.current = [];
    reviewSavePausedRef.current = false;
    setError(null);
    setReviewConflict(null);
    setReviewConflictOpen(false);
    setReviewOverwriteOpen(false);
    await saveCandidate(
      attempted === null
        ? {
            ...reviewConflict,
            review: { ...reviewConflict.review, content: localContent },
          }
        : {
            ...reviewConflict,
            schedules: attempted.schedules,
            quickNotes: attempted.quickNotes,
            review: {
              ...attempted.review,
              content:
                reviewDraftRef.current.date === reviewConflict.date
                  ? localContent
                  : attempted.review.content,
            },
          },
    );
  }

  function toggleScheduleCompleted(item: ScheduleItem): void {
    if (workspace === null) {
      return;
    }
    void saveCandidate({
      ...workspace,
      schedules: workspace.schedules.map((current) =>
        current.id === item.id
          ? { ...current, completed: !current.completed }
          : current,
      ),
    });
  }

  function persistScheduleFocus(item: ScheduleItem): void {
    if (workspace === null) {
      return;
    }
    void saveCandidate({
      ...workspace,
      schedules: workspace.schedules.map((current) =>
        current.id === item.id
          ? { ...current, isFocus: !current.isFocus }
          : current,
      ),
    });
  }

  function toggleScheduleFocus(item: ScheduleItem): void {
    if (
      workspace !== null &&
      !item.isFocus &&
      workspace.schedules.filter((current) => current.isFocus).length >= 3
    ) {
      setFocusTarget(item);
      return;
    }
    persistScheduleFocus(item);
  }

  async function saveSchedule(draft: ScheduleDraft): Promise<boolean> {
    if (workspace === null) {
      return false;
    }
    const scheduleId = editingSchedule?.id ?? createEntityId("schedule");
    const scheduleBase = {
      id: scheduleId,
      content: draft.content,
      category: draft.category,
      kind: draft.kind,
      // Records are never completable or focusable (R103-4).
      completed: draft.kind === "record" ? false : (editingSchedule?.completed ?? false),
      isFocus: draft.kind === "record" ? false : (editingSchedule?.isFocus ?? false),
    };
    const crossesMidnight =
      !draft.time.endsAtDayBoundary &&
      draft.time.end < draft.time.start;
    if (crossesMidnight) {
      const rangeTime = draft.time;
      const followingDate = nextDate(workspace.date);
      setSaving(true);
      setError(null);
      setRetryKind(null);
      const nextWorkspaceResult = await services.dailyRecords.load(
        workspace.vaultId,
        followingDate,
      );
      if (!nextWorkspaceResult.ok) {
        setSaving(false);
        setError(nextWorkspaceResult.error);
        return false;
      }
      const currentPart: ScheduleItem = {
        ...scheduleBase,
        time: {
          mode: "range",
          start: rangeTime.start,
          end: "00:00",
          endsAtDayBoundary: true,
        },
      };
      const nextPart: ScheduleItem = {
        ...scheduleBase,
        id: createEntityId("schedule"),
        time: {
          mode: "range",
          start: "00:00",
          end: rangeTime.end,
          endsAtDayBoundary: false,
        },
      };
      const currentSchedules =
        editingSchedule === null
          ? [...workspace.schedules, currentPart]
          : workspace.schedules.map((item) =>
              item.id === editingSchedule.id ? currentPart : item,
            );
      const nextWorkspace = nextWorkspaceResult.value;
      const currentCandidate = { ...workspace, schedules: currentSchedules };
      const nextCandidate = {
        ...nextWorkspace,
        schedules: [...nextWorkspace.schedules, nextPart],
      };
      const result = await services.dailyRecords.applyBatch([
        {
          vaultId: workspace.vaultId,
          date: workspace.date,
          expectedRevision: workspace.revision,
          operations: recordOperations(workspace, currentCandidate),
        },
        {
          vaultId: nextWorkspace.vaultId,
          date: nextWorkspace.date,
          expectedRevision: nextWorkspace.revision,
          operations: recordOperations(nextWorkspace, nextCandidate),
        },
      ]);
      setSaving(false);
      if (!result.ok) {
        setError(result.error);
        return false;
      }
      const currentSaved = result.value.find(
        (candidate) => candidate.date === workspace.date,
      );
      if (currentSaved !== undefined) {
        setWorkspace(currentSaved);
      }
      showFeedback(`日程已拆分保存到 ${workspace.date} 和 ${followingDate}`);
      void refreshPending();
      return true;
    }
    const schedules =
      editingSchedule === null
        ? [
            ...workspace.schedules,
            {
              ...scheduleBase,
              time: draft.time,
            },
          ]
        : workspace.schedules.map((item) =>
            item.id === editingSchedule.id
              ? { ...item, ...scheduleBase, time: draft.time }
              : item,
          );
    const saved = await saveCandidate({ ...workspace, schedules });
    return saved !== null;
  }

  async function addQuickNote(content: string): Promise<boolean> {
    if (workspace === null) {
      return false;
    }
    const saved = await saveCandidate({
      ...workspace,
      quickNotes: [
        {
          id: createEntityId("note"),
          content,
          createdAt: services.clock.now(),
        },
        ...workspace.quickNotes,
      ],
    });
    return saved !== null;
  }

  async function persistReview(
    review: ReviewProgress,
  ): Promise<DailyRecord | null> {
    if (workspace === null || reviewSavePausedRef.current) {
      return null;
    }
    return saveCandidate({ ...workspace, review });
  }

  async function completeReview(
    savedWorkspace: DailyWorkspace,
  ): Promise<boolean> {
    if (workspace === null || workspace.status !== "draft") {
      return true;
    }
    if (cardBusy) {
      return false;
    }
    setCardBusy(true);
    setError(null);
    setRetryKind(null);
    const result = await services.dailyRecords.formalize({
      vaultId: workspace.vaultId,
      date: workspace.date,
      expectedRevision: savedWorkspace.revision,
    });
    setCardBusy(false);
    if (!result.ok) {
      setError(result.error);
      setRetryKind("generate");
      return false;
    }
    setWorkspace(result.value);
    const projectionError = projectionFailure(result.value);
    if (projectionError !== null) {
      setError(projectionError);
      setRetryKind("update");
    }
    void refreshPending();
    return true;
  }

  function openDocument(ref: DocumentRef): void {
    const path = encodeURIComponent(ref.path);
    if (ref.kind === "knowledge_note") {
      navigate(`/knowledge?path=${path}`);
    } else {
      navigate(`/document?path=${path}`);
    }
  }

  async function generateReport(
    kind: ReportKind,
    overwrite: boolean,
  ): Promise<void> {
    if (vault === null || reportBusy) {
      return;
    }
    setReportBusy(true);
    setCalendarError(null);
    const result = await services.calendarReview.generateReport({
      vaultId: vault.id,
      kind,
      anchorDate: calendarDate,
      overwrite,
    });
    setReportBusy(false);
    if (!result.ok) {
      setCalendarError(result.error);
      return;
    }
    setOverwriteKind(null);
    showFeedback(result.value.message);
    openDocument(result.value.report);
  }

  async function confirmDelete(): Promise<void> {
    if (workspace === null || deleteTarget === null) {
      return;
    }
    let candidate: DailyWorkspace;
    switch (deleteTarget.kind) {
      case "schedule":
        candidate = {
          ...workspace,
          schedules: workspace.schedules.filter(
            ({ id }) => id !== deleteTarget.item.id,
          ),
        };
        break;
      case "note":
        candidate = {
          ...workspace,
          quickNotes: workspace.quickNotes.filter(
            ({ id }) => id !== deleteTarget.item.id,
          ),
        };
    }
    const saved = await saveCandidate(candidate);
    if (saved !== null) {
      setDeleteTarget(null);
    }
  }

  function openPendingItem(item: PendingItem): void {
    setPendingOpen(false);
    // 跳转到日历模式并定位到该日期（mode=day + edit=1 打开编辑，与日历"编辑这一天"同一入口）。
    navigate(`/today?mode=day&date=${item.date}&edit=1`);
  }

  function retry(): void {
    switch (retryKind) {
      case "load":
        void loadWorkspace(selectedDate);
        break;
      case "pending":
        void refreshPending();
        break;
      case "generate":
        if (workspace !== null) {
          void completeReview(workspace);
        }
        break;
      case "update":
        if (workspace !== null) {
          setError(null);
          setRetryKind(null);
          void services.dailyRecords
            .retryProjection(workspace.vaultId, workspace.date)
            .then((result) => {
              if (result.ok) {
                setWorkspace(result.value);
                void refreshPending();
              } else {
                setError(result.error);
                setRetryKind("update");
              }
            });
        }
        break;
      case null:
        break;
    }
  }

  const deleteTargetName = useMemo(() => {
    switch (deleteTarget?.kind) {
      case "schedule":
        return "日程";
      case "note":
        return "快速记录";
      case undefined:
        return "内容";
    }
  }, [deleteTarget]);

  if (loading && workspace === null) {
    return (
      <main className={styles.loadingPage}>
        <div className={styles.loadingPanel}>
          <LoaderCircle aria-hidden="true" />
          <strong>正在读取当天工作态</strong>
          <span>正在准备你的工作台。</span>
        </div>
      </main>
    );
  }

  if (workspace === null || vault === null) {
    return (
      <main className={styles.blockedPage}>
        {error !== null ? (
          <ErrorBanner
            error={error}
            onRetry={retryKind === null ? undefined : retry}
            onSecondary={() => {
              navigate("/");
            }}
            secondaryLabel="返回仓库首页"
          />
        ) : null}
      </main>
    );
  }

  return (
    <SyncRunnerProvider
      vaultId={vault.id}
      syncPort={services.sync}
      syncLocal={services.syncLocal}
      watchPort={services.watch}
    >
    <div
      className={`${styles.workspaceShell} ${
        effectiveSidebarCollapsed ? styles.workspaceShellCollapsed : ""
      }`}
      ref={workspaceShellRef}
      style={
        {
          "--workspace-sidebar-preferred-width": `${sidebarWidth}px`,
        } as CSSProperties
      }
    >
      <WorkspaceSidebar
        activeView={view}
        collapsed={effectiveSidebarCollapsed}
        collapseLocked={compactWindow}
        openAuthRequest={openAuthRequest}
        openSyncRequest={openSyncRequest}
        onNavigate={(nextView) => {
          navigate(`/${nextView}`);
        }}
        onOpenPending={() => {
          setPendingOpen(true);
          void refreshPending();
        }}
        onReturnHome={() => {
          navigate("/");
        }}
        onToggleCollapsed={() => {
          setSidebarCollapsed((collapsed) => {
            const next = !collapsed;
            window.localStorage.setItem(
              SIDEBAR_PREFERENCE_KEY,
              String(next),
            );
            return next;
          });
        }}
        onRequestGlobalExpand={() => {
          setSidebarCollapsed(false);
          window.localStorage.setItem(SIDEBAR_PREFERENCE_KEY, "false");
        }}
        onOpenKnowledge={openKnowledge}
        onOpenSearch={() => {
          setSearchOpen(true);
        }}
        pendingCount={pending.length}
        vault={vault}
      />
      <SidebarResizeHandle
        collapsed={effectiveSidebarCollapsed}
        onWidthCommit={commitSidebarWidth}
        preferredWidth={sidebarWidth}
        shellRef={workspaceShellRef}
      />
      <main className={styles.workspaceMain}>
        {feedback !== null ? (
          <div
            aria-live="polite"
            className={`${styles.toastViewport} ${
              feedbackClosing ? styles.toastViewportClosing : ""
            }`}
            role="status"
          >
            <Notice className={styles.toastNotice ?? ""} tone={feedback.tone}>
              {feedback.message}
            </Notice>
            <button
              aria-label="关闭提示"
              className={styles.toastClose}
              onClick={() => {
                setFeedback(null);
              }}
              type="button"
            >
              <X aria-hidden="true" />
            </button>
          </div>
        ) : null}
        <div aria-live="polite" className={styles.bannerStack} role="status">
          {watchStatus !== null &&
          watchStatus.health !== "healthy" &&
          watchStatus.message !== null ? (
            <Notice tone="warning">{watchStatus.message}</Notice>
          ) : null}
          {error !== null ? (
            <ErrorBanner
              error={error}
              onRetry={retryKind === null ? undefined : retry}
            />
          ) : null}
          {reviewConflict !== null && !reviewConflictOpen ? (
            <div>
              <Notice tone="warning">
                文件内容已在外部程序更改，自动保存已暂停。
              </Notice>
              <Button
                onClick={reloadExternalReview}
                variant="secondary"
              >
                重新载入
              </Button>
              <Button
                onClick={() => {
                  setReviewOverwriteOpen(true);
                }}
                variant="danger"
              >
                覆盖磁盘版本
              </Button>
            </div>
          ) : null}
        </div>

        {view === "today" && pageMode === "calendar" ? (
          <UnifiedCalendar
            editingRecord={calendarEditRecord}
            editLoading={calendarEditLoading}
            error={calendarError}
            loading={showCalendarLoading}
            mode={calendarMode}
            onGenerateReport={(kind, overwrite) => {
              if (overwrite) {
                setOverwriteKind(kind);
              } else {
                void generateReport(kind, false);
              }
            }}
            onCloseEdit={closeCalendarEdit}
            onEditDate={(date) => {
              void beginCalendarEdit(date);
            }}
            onEditRecordChange={(record) => {
              setCalendarEditRecord(record);
              if (record.date === selectedDateRef.current) {
                setWorkspace(record);
              }
              void refreshCalendar();
              void refreshPending();
            }}
            range={calendarRange}
            reportBusy={reportBusy}
            onModeChange={(mode, date) => {
              resetCalendarEdit();
              setCalendarMode(mode);
              if (date !== undefined) {
                setCalendarDate(date);
              }
              navigate(`/today?mode=${mode}&date=${date ?? calendarDate}`, {
                replace: true,
              });
            }}
            onOpenDocument={openDocument}
            onRetry={() => {
              void refreshCalendar();
            }}
            onReturnToday={() => {
              resetCalendarEdit();
              setCalendarDate(today);
              navigate(`/today?mode=${calendarMode}&date=${today}`, {
                replace: true,
              });
            }}
            onReturnToTodayPage={() => {
              resetCalendarEdit();
              navigate("/today", { replace: true });
            }}
            onSelectDate={(date) => {
              resetCalendarEdit();
              setCalendarDate(date);
              navigate(`/today?mode=${calendarMode}&date=${date}`, {
                replace: true,
              });
            }}
            onShift={(amount) => {
              const shifted = shiftedUnifiedDate(calendarDate, calendarMode, amount);
              resetCalendarEdit();
              setCalendarDate(shifted);
              navigate(`/today?mode=${calendarMode}&date=${shifted}`, {
                replace: true,
              });
            }}
            selectedDate={calendarDate}
            today={today}
            vaultId={vault.id}
          />
        ) : view === "today" ? (
          <div className={styles.todayWithReview}>
          <TodayView
            autoSavePaused={reviewSavePausedRef.current}
            cardBusy={cardBusy}
            externalReloadVersion={reviewExternalReloadVersion}
            onAddQuickNote={addQuickNote}
            onAddSchedule={() => {
              setEditingSchedule(null);
              setScheduleOpen(true);
            }}
            onCompleteReview={completeReview}
            onDeleteSchedule={(item) => {
              setDeleteTarget({ kind: "schedule", item });
            }}
            onDeleteQuickNote={(item) => {
              setDeleteTarget({ kind: "note", item });
            }}
            onEditSchedule={(item) => {
              setEditingSchedule(item);
              setScheduleOpen(true);
            }}
            onOpenCalendar={() => {
              navigate(`/today?mode=${calendarMode}&date=${calendarDate}`, {
                replace: true,
              });
            }}
            onReviewDraftStateChange={handleReviewDraftStateChange}
            onSaveReview={persistReview}
            onSelectDate={(date) => {
              void loadWorkspace(date);
            }}
            today={today}
            onSelectToday={() => {
              void loadWorkspace(today);
            }}
            onToggleScheduleCompleted={toggleScheduleCompleted}
            onToggleScheduleFocus={toggleScheduleFocus}
            reviewDates={miniReviewDates}
            scheduleDates={miniScheduleDates}
            syncing={cardSyncing}
            saving={saving}
            workspace={workspace}
          />
          </div>
        ) : view === "document" ? (
          activeDocumentRef !== null ? (
            <DocumentWorkspace
              documentRef={activeDocumentRef}
              onBack={() => { navigate("/today"); }}
              onOpenDocument={openDocument}
              vaultId={vault.id}
            />
          ) : activeFilePath !== null ? (
            <GenericFilePreview
              vaultId={vault.id}
              path={activeFilePath}
              onBack={() => { navigate("/today"); }}
            />
          ) : (
            <div className={v011Styles.knowledgeLanding}>
              <div>
                <h1>文档</h1>
                <p>文档不存在或已被移除。</p>
              </div>
            </div>
          )
        ) : activeDocumentRef !== null ? (
          <DocumentWorkspace
            documentRef={activeDocumentRef}
            onBack={() => { navigate("/knowledge"); }}
            onOpenDocument={openDocument}
            vaultId={vault.id}
          />
        ) : activeFilePath !== null ? (
          <GenericFilePreview
            vaultId={vault.id}
            path={activeFilePath}
            onBack={() => { navigate("/knowledge"); }}
          />
        ) : effectiveSidebarCollapsed ? (
          <div className={v011Styles.knowledgeInlinePanel}>
            <KnowledgeSidebar
              active
              collapsed={false}
              onOpen={openKnowledge}
              onOpenAuth={() => {
                setOpenAuthRequest((n) => n + 1);
              }}
              onOpenSyncSettings={() => {
                setOpenSyncRequest((n) => n + 1);
              }}
              onRequestGlobalExpand={() => {
                setSidebarCollapsed(false);
                window.localStorage.setItem(SIDEBAR_PREFERENCE_KEY, "false");
              }}
              vault={vault}
            />
          </div>
        ) : (
          <section className={v011Styles.knowledgeLanding}>
            <div>
              <h1>知识库</h1>
              <p>从左侧短文件树选择笔记，或右键空白区域创建内容。</p>
            </div>
          </section>
        )}
      </main>

      <ScheduleDialog
        item={editingSchedule}
        loading={saving}
        onClose={() => {
          setScheduleOpen(false);
        }}
        onSave={saveSchedule}
        open={scheduleOpen}
      />
      <PendingDrawer
        error={pendingError}
        items={pending}
        loading={pendingLoading}
        onClose={() => {
          setPendingOpen(false);
        }}
        onOpenItem={openPendingItem}
        onRetry={() => {
          setRetryKind("pending");
          void refreshPending();
        }}
        open={pendingOpen}
      />
      <ConfirmDeleteDialog
        loading={saving}
        onCancel={() => {
          setDeleteTarget(null);
        }}
        onConfirm={() => {
          void confirmDelete();
        }}
        open={deleteTarget !== null}
        targetName={deleteTargetName}
      />
      <FocusLimitDialog
        loading={saving}
        onCancel={() => {
          setFocusTarget(null);
        }}
        onConfirm={() => {
          if (focusTarget !== null) {
            persistScheduleFocus(focusTarget);
          }
          setFocusTarget(null);
        }}
        open={focusTarget !== null}
      />
      <Modal
        description="重新生成会覆盖当前报告内容；失败时保留原报告。"
        onClose={() => { setOverwriteKind(null); }}
        open={overwriteKind !== null}
        title={`重新生成${overwriteKind === "week" ? "周" : "月"}报？`}
        width="compact"
      >
        <div className={v011Styles.dialogActions}>
          <Button disabled={reportBusy} onClick={() => { setOverwriteKind(null); }} variant="ghost">
            取消
          </Button>
          <Button
            loading={reportBusy}
            onClick={() => overwriteKind !== null && void generateReport(overwriteKind, true)}
            variant="danger"
          >
            确认重新生成
          </Button>
        </div>
      </Modal>
      <Modal
        blocking
        description="当前复盘还有未保存内容。重新载入会采用磁盘版本，并可立即按 Ctrl+Z 恢复刚才的草稿；保留当前内容会暂停自动保存。"
        onClose={keepCurrentReview}
        open={reviewConflictOpen && reviewConflict !== null}
        title="文件内容已在外部程序更改"
        width="normal"
      >
        <div className={v011Styles.dialogActions}>
          <Button onClick={keepCurrentReview} variant="secondary">
            保留当前内容
          </Button>
          <Button onClick={reloadExternalReview} variant="primary">
            重新载入
          </Button>
        </div>
      </Modal>
      <Modal
        description="此操作会明确使用当前草稿覆盖磁盘上的外部版本。"
        onClose={() => {
          setReviewOverwriteOpen(false);
        }}
        open={reviewOverwriteOpen && reviewConflict !== null}
        title="覆盖磁盘版本？"
        width="compact"
      >
        <div className={v011Styles.dialogActions}>
          <Button
            onClick={() => {
              setReviewOverwriteOpen(false);
            }}
            variant="ghost"
          >
            取消
          </Button>
          <Button onClick={() => void overwriteExternalReview()} variant="danger">
            覆盖磁盘版本
          </Button>
        </div>
      </Modal>
      <SearchPalette
        onClose={() => {
          setSearchOpen(false);
        }}
        open={searchOpen}
      />
    </div>
    </SyncRunnerProvider>
  );
}

function getDocumentRef(search: string): DocumentRef | null {
  const path = new URLSearchParams(search).get("path");
  if (path === null || !path.toLowerCase().endsWith(".md")) {
    return null;
  }
  const kind: DocumentRef["kind"] = path.startsWith("我的记录/周报/")
    ? "weekly_report"
    : path.startsWith("我的记录/月报/")
      ? "monthly_report"
      : path.startsWith("我的记录/每日卡片/")
        ? "daily_card"
        : "knowledge_note";
  return { path, kind };
}

function reviewRangeForCalendarMode(
  date: string,
  mode: CalendarMode,
): { start: string; end: string } {
  if (mode !== "month") {
    return rangeForCalendarMode(date, mode);
  }
  const value = new Date(`${date}T12:00:00`);
  const year = value.getFullYear();
  const month = value.getMonth();
  const key = (candidate: Date): string =>
    `${candidate.getFullYear()}-${String(candidate.getMonth() + 1).padStart(2, "0")}-${String(candidate.getDate()).padStart(2, "0")}`;
  return {
    start: key(new Date(year, month, 1, 12)),
    end: key(new Date(year, month + 1, 0, 12)),
  };
}

function shiftedUnifiedDate(
  date: string,
  mode: UnifiedMode,
  amount: number,
): string {
  if (mode === "year") {
    const year = Number(date.slice(0, 4)) + amount;
    return `${year}${date.slice(4)}`;
  }
  return shiftedCalendarDate(date, mode, amount);
}
