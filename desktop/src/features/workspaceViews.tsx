import {
  AlertTriangle,
  CalendarCheck2,
  CalendarDays,
  CheckCircle2,
  Clock3,
  FileText,
  ListChecks,
  LoaderCircle,
  NotebookPen,
  PanelLeftClose,
  PanelLeftOpen,
  Plus,
  Save,
  Search,
  Settings,
  Trash2,
  UserRound,
  MessageSquareText,
  type LucideIcon,
} from "lucide-react";
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type KeyboardEvent,
} from "react";
import { useServices } from "../app/ServicesContext";
import { AccountAuthModal, type AuthMode } from "./account/AccountAuthModal";
import { ForgotPasswordModal } from "./account/ForgotPasswordModal";
import { SettingsCenterModal } from "./account/SettingsCenterModal";
import {
  clearSession,
  getAccessToken,
  getCurrentUser,
  subscribeSession,
  updateCurrentUser,
} from "./account/sessionStore";
import { TodayCalendarSwitch } from "./todayCalendarSwitch";
import type {
  DailyWorkspace,
  QuickNote,
  ReviewProgress,
  ScheduleItem,
  Vault,
} from "../domain/model";
import { Button, Modal } from "../shared/ui";
import { ScheduleDayOverview } from "./scheduleDayOverview";
import { TodayReviewPanel } from "./todayReviewPanel";
import { useReviewEditor } from "./useReviewEditor";
import { KnowledgeSidebar } from "./KnowledgeSidebar";
import styles from "./workspace-redesign.module.css";

export type WorkspaceView = "today" | "knowledge" | "document";

const WEEKDAY_LABELS = ["一", "二", "三", "四", "五", "六", "日"];

function parseDate(date: string): Date {
  return new Date(`${date}T12:00:00`);
}

function toDateKey(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

function dateLabel(date: string): string {
  const value = parseDate(date);
  return `${value.getFullYear()}年${value.getMonth() + 1}月${value.getDate()}日`;
}

function weekdayLabel(date: string): string {
  return `周${"日一二三四五六"[parseDate(date).getDay()]}`;
}

function statusText(workspace: DailyWorkspace, syncing: boolean): string {
  if (syncing) {
    return "正在同步";
  }
  if (workspace.artifactStatus === "generated") {
    return "已同步";
  }
  if (workspace.artifactStatus === "pending_update") {
    return "同步未完成";
  }
  return "已保存草稿";
}

interface WorkspaceSyncIndicatorProps {
  workspace: DailyWorkspace;
  saving: boolean;
  syncing: boolean;
}

function WorkspaceSyncIndicator({
  saving,
  syncing,
  workspace,
}: WorkspaceSyncIndicatorProps): JSX.Element {
  const pending = !saving && !syncing && workspace.artifactStatus === "pending_update";
  const active = saving || syncing;
  const Icon = active
    ? LoaderCircle
    : pending
      ? AlertTriangle
      : workspace.artifactStatus === "generated"
        ? CheckCircle2
        : Save;
  return (
    <div
      aria-live="polite"
      className={`${styles.workspaceSyncStatus} ${
        pending ? styles.workspaceSyncStatusPending : ""
      }`}
      role="status"
    >
      <Icon
        aria-hidden="true"
        className={active ? styles.workspaceSyncStatusSpinning : undefined}
      />
      <span>{saving ? "正在保存" : statusText(workspace, syncing)}</span>
    </div>
  );
}

interface WorkspaceSidebarProps {
  activeView: WorkspaceView;
  collapsed: boolean;
  collapseLocked: boolean;
  pendingCount: number;
  vault: Vault;
  openAuthRequest?: number;
  openSyncRequest?: number;
  onNavigate: (view: WorkspaceView) => void;
  onOpenPending: () => void;
  onOpenSearch: () => void;
  onReturnHome: () => void;
  onToggleCollapsed: () => void;
  onRequestGlobalExpand: () => void;
  onOpenKnowledge: (path?: string) => void;
}

export function WorkspaceSidebar({
  activeView,
  collapsed,
  collapseLocked,
  onNavigate,
  onOpenPending,
  onOpenSearch,
  onReturnHome,
  onToggleCollapsed,
  onRequestGlobalExpand,
  onOpenKnowledge,
  openAuthRequest,
  openSyncRequest,
  pendingCount,
  vault,
}: WorkspaceSidebarProps): JSX.Element {
  const [settingsOpen, setSettingsOpen] = useState(false);
  const [settingsInitialPane, setSettingsInitialPane] = useState<"overview" | "sync">("overview");
  const [authModalOpen, setAuthModalOpen] = useState(false);
  const [authMode, setAuthMode] = useState<AuthMode>("login");
  const [forgotModalOpen, setForgotModalOpen] = useState(false);
  const [, setAuthTick] = useState(0);
  const services = useServices();
  // Account port is optional; the login entry only renders when
  // an adapter is wired (dev mock or production HTTP). v0.3.1：登录/退出/改密真实化。
  const hasAccountPort = services.account !== undefined;
  // 外部（侧栏折叠时的内嵌知识库）通过递增计数器请求打开登录/设置弹窗
  useEffect(() => {
    if ((openAuthRequest ?? 0) > 0) setAuthModalOpen(true);
  }, [openAuthRequest]);
  useEffect(() => {
    if ((openSyncRequest ?? 0) > 0) {
      setSettingsInitialPane("sync");
      setSettingsOpen(true);
    }
  }, [openSyncRequest]);
  const handleOpenAuth = useCallback((mode: AuthMode): void => {
    setSettingsOpen(false);
    setAuthMode(mode);
    setAuthModalOpen(true);
  }, []);
  // 订阅 sessionStore 变化以刷新登录态展示（登录/退出/改密后菜单即时更新）
  useEffect(() => {
    return subscribeSession(() => {
      setAuthTick((n) => n + 1);
    });
  }, []);
  const accountPort = services.account;
  // localStorage 只是离线缓存；服务端用户资料是昵称等账号字段的唯一事实来源。
  // 启动及重新回到前台时校准，避免令牌轮换长期保留旧昵称。
  useEffect(() => {
    if (!accountPort) return;
    let cancelled = false;
    let refreshing = false;
    const refreshProfile = async (): Promise<void> => {
      const token = getAccessToken();
      if (!token || refreshing) return;
      refreshing = true;
      try {
        const result = await accountPort.getCurrentUser(token);
        // 竞态防御：请求期间令牌可能已被清除（401 刷新失败 / 他处登出），
        // 此时丢弃晚到的资料回写，避免恢复"有资料、无令牌"的半登录僵尸态。
        if (!cancelled && result.ok && getAccessToken() !== null) {
          updateCurrentUser(result.value);
        }
      } finally {
        refreshing = false;
      }
    };
    const onFocus = (): void => { void refreshProfile(); };
    const onVisibility = (): void => {
      if (document.visibilityState === "visible") void refreshProfile();
    };
    void refreshProfile();
    window.addEventListener("focus", onFocus);
    document.addEventListener("visibilitychange", onVisibility);
    return () => {
      cancelled = true;
      window.removeEventListener("focus", onFocus);
      document.removeEventListener("visibilitychange", onVisibility);
    };
  }, [accountPort]);
  const loggedIn = getAccessToken() !== null;
  // 用户资料展示以登录为前提：令牌已清除时即使 localStorage 残留旧资料
  // 也不展示（与设置中心的登录判定保持一致，避免"侧栏像已登录、设置中心
  // 却未登录"的矛盾展示）。
  const currentUser = loggedIn ? getCurrentUser() : null;
  // v0.6（R-168）：导航收敛为「今日」，计划/历史入口并入今日页日历模式。
  const navigation = [
    { id: "today" as const, label: "今日", icon: CalendarCheck2 },
  ];

  return (
    <aside
      className={`${styles.workspaceSidebar} ${
        collapsed ? styles.workspaceSidebarCollapsed : ""
      }`}
    >
      <div className={styles.workspaceSidebarBody}>
        <div className={styles.workspaceBrand}>
          <span className={styles.workspaceBrandIcon}>
            <FileText aria-hidden="true" />
          </span>
          <div className={styles.sidebarText}>
            <strong>LifeScale</strong>
            <small>把每天，留在自己的时间里</small>
          </div>
        </div>
        <button
          className={styles.searchTrigger}
          onClick={onOpenSearch}
          title={collapsed ? "搜索 (Ctrl+K)" : undefined}
          type="button"
        >
          <Search aria-hidden="true" />
          <span className={styles.sidebarText}>搜索</span>
          {!collapsed ? <kbd className={styles.searchKbd}>Ctrl K</kbd> : null}
        </button>
        <nav aria-label="工作台导航" className={styles.workspaceNavigation}>
          {navigation.map(({ icon: Icon, id, label }) => (
            <button
              aria-current={activeView === id ? "page" : undefined}
              className={activeView === id ? styles.workspaceNavActive : undefined}
              key={id}
              onClick={() => {
                onNavigate(id);
              }}
              type="button"
              title={collapsed ? label : undefined}
            >
              <Icon aria-hidden="true" />
              <span className={styles.sidebarText}>{label}</span>
            </button>
          ))}
        </nav>
        <KnowledgeSidebar
          active={activeView === "knowledge"}
          collapsed={collapsed}
          onOpen={onOpenKnowledge}
          onOpenAuth={handleOpenAuth}
          onOpenSyncSettings={() => {
            setSettingsInitialPane("sync");
            setSettingsOpen(true);
          }}
          onRequestGlobalExpand={onRequestGlobalExpand}
          vault={vault}
        />
        {pendingCount > 0 ? (
          <button
            className={styles.pendingLink}
            onClick={onOpenPending}
            type="button"
          >
            跨日待处理
            <span>{pendingCount}</span>
          </button>
        ) : null}
      </div>
      <div className={styles.sidebarFooter}>
        <div className={styles.sidebarFooterRow}>
          <button
            aria-expanded={settingsOpen}
            aria-haspopup="dialog"
            aria-label="打开设置中心"
            className={styles.userState}
            onClick={() => {
              setSettingsOpen(true);
            }}
            title={collapsed ? "设置中心" : undefined}
            type="button"
          >
            <span className={styles.userAvatar}>
              {currentUser ? (currentUser.nickname || currentUser.email).slice(0, 1).toUpperCase() : <UserRound aria-hidden="true" />}
            </span>
            <span className={`${styles.userStateCopy} ${styles.sidebarText}`}>
              <strong>{currentUser?.nickname || (loggedIn ? "LifeScale 用户" : hasAccountPort ? "登录 / 注册" : "本地模式")}</strong>
              <small>{currentUser?.email || (hasAccountPort ? "管理账号与设备" : "账号服务未配置")}</small>
            </span>
            <Settings aria-hidden="true" className={styles.sidebarText} />
          </button>
          {collapseLocked ? null : (
            <button
              aria-label={collapsed ? "展开侧栏" : "收起侧栏"}
              className={styles.sidebarCollapseButton}
              onClick={onToggleCollapsed}
              title={collapsed ? "展开侧栏" : "收起侧栏"}
              type="button"
            >
              {collapsed ? (
                <PanelLeftOpen aria-hidden="true" />
              ) : (
                <PanelLeftClose aria-hidden="true" />
              )}
            </button>
          )}
        </div>
      </div>
      <SettingsCenterModal
        accountAvailable={hasAccountPort}
        accountPort={accountPort}
        initialPane={settingsInitialPane}
        syncPort={services.sync}
        syncLocal={services.syncLocal}
        watchPort={services.watch}
        loggedIn={loggedIn}
        onChangeVault={() => {
          setSettingsOpen(false);
          onReturnHome();
        }}
        onClose={() => { setSettingsOpen(false); }}
        onLogout={() => {
          void (async () => {
            const token = getAccessToken();
            if (token && accountPort) {
              await accountPort.logout(token);
            }
            clearSession();
            setSettingsOpen(false);
          })();
        }}
        onOpenAuth={handleOpenAuth}
        open={settingsOpen}
        user={currentUser}
        vault={vault}
      />
      <AccountAuthModal
        accountPort={accountPort}
        initialMode={authMode}
        onClose={() => {
          setAuthModalOpen(false);
        }}
        onForgotPassword={() => {
          setAuthModalOpen(false);
          setForgotModalOpen(true);
        }}
        open={authModalOpen}
      />
      <ForgotPasswordModal
        accountPort={accountPort}
        onClose={() => {
          setForgotModalOpen(false);
        }}
        open={forgotModalOpen}
      />
    </aside>
  );
}

interface MiniCalendarProps {
  selectedDate: string;
  scheduleDates?: Set<string>;
  reviewDates?: Set<string>;
  /** 提供时禁选未来日期（R-166：今日页不向前）。 */
  today?: string;
  onSelectDate?: (date: string) => void;
  onSelectToday?: (() => void) | undefined;
}

export function MiniCalendar({
  onSelectDate,
  onSelectToday,
  reviewDates = new Set<string>(),
  scheduleDates = new Set<string>(),
  selectedDate,
  today,
}: MiniCalendarProps): JSX.Element {
  const selected = parseDate(selectedDate);
  const first = new Date(selected.getFullYear(), selected.getMonth(), 1, 12);
  const leading = first.getDay() === 0 ? 6 : first.getDay() - 1;
  const days = new Date(
    selected.getFullYear(),
    selected.getMonth() + 1,
    0,
    12,
  ).getDate();
  return (
    <section className={styles.miniCalendar}>
      <header>
        <strong>
          {selected.getFullYear()}年{selected.getMonth() + 1}月
        </strong>
        <button
          className={styles.miniTodayButton}
          disabled={onSelectToday === undefined}
          onClick={() => {
            onSelectToday?.();
          }}
          type="button"
        >
          今天
        </button>
      </header>
      <div className={styles.miniWeekdays}>
        {WEEKDAY_LABELS.map((weekday) => (
          <span key={weekday}>{weekday}</span>
        ))}
      </div>
      <div className={styles.miniDays}>
        {Array.from({ length: leading }, (_, index) => (
          <span className={styles.miniMuted} key={`leading-${index}`} />
        ))}
        {Array.from({ length: days }, (_, index) => {
          const day = index + 1;
          const key = toDateKey(
            new Date(selected.getFullYear(), selected.getMonth(), day, 12),
          );
          const hasSchedule = scheduleDates.has(key);
          const hasReview = reviewDates.has(key);
          const isFuture = today !== undefined && key > today;
          return (
            <button
              className={key === selectedDate ? styles.miniSelected : isFuture ? styles.miniMuted : undefined}
              disabled={isFuture}
              key={key}
              onClick={() => {
                onSelectDate?.(key);
              }}
              type="button"
            >
              {day}
              {hasSchedule || hasReview ? (
                <span className={styles.miniDots}>
                  {hasSchedule ? <i /> : null}
                  {hasReview ? <i className={styles.dotGrayMark} /> : null}
                </span>
              ) : null}
            </button>
          );
        })}
      </div>
      <footer>
        <span>
          <i className={styles.dotOrange} /> 日程
        </span>
        <span>
          <i className={styles.dotGray} /> 复盘
        </span>
      </footer>
    </section>
  );
}

interface TodayViewProps {
  workspace: DailyWorkspace;
  saving: boolean;
  syncing: boolean;
  /** 今天（YYYY-MM-DD）：迷你日历据此禁选未来日期（R-166）。 */
  today: string;
  scheduleDates: Set<string>;
  reviewDates: Set<string>;
  onSelectDate: (date: string) => void;
  onSelectToday: () => void;
  /** 今日页「今日 ↔ 日历」模式切换（v0.6 R-168）。 */
  onOpenCalendar?: () => void;
  onAddSchedule: () => void;
  onEditSchedule: (item: ScheduleItem) => void;
  onToggleScheduleCompleted: (item: ScheduleItem) => void;
  onToggleScheduleFocus: (item: ScheduleItem) => void;
  onDeleteSchedule: (item: ScheduleItem) => void;
  onAddQuickNote: (content: string) => Promise<boolean>;
  onDeleteQuickNote: (item: QuickNote) => void;
  /** Review props for the compact 今日复盘 module under the checklist. */
  cardBusy: boolean;
  autoSavePaused: boolean;
  externalReloadVersion: number;
  onSaveReview: (review: ReviewProgress) => Promise<DailyWorkspace | null>;
  onCompleteReview: (workspace: DailyWorkspace) => Promise<boolean>;
  onReviewDraftStateChange: (content: string, dirty: boolean) => void;
}

export function TodayView({
  onAddQuickNote,
  onAddSchedule,
  onDeleteSchedule,
  onDeleteQuickNote,
  onEditSchedule,
  onOpenCalendar = () => undefined,
  onSelectDate,
  onSelectToday,
  onToggleScheduleCompleted,
  onToggleScheduleFocus,
  reviewDates,
  saving,
  scheduleDates,
  syncing,
  today,
  workspace,
  cardBusy,
  autoSavePaused,
  externalReloadVersion,
  onSaveReview,
  onCompleteReview,
  onReviewDraftStateChange,
}: TodayViewProps): JSX.Element {
  const [noteDraft, setNoteDraft] = useState("");
  const [noteComposerOpen, setNoteComposerOpen] = useState(false);
  const [showAllNotes, setShowAllNotes] = useState(false);
  const noteInputRef = useRef<HTMLTextAreaElement>(null);
  const visibleQuickNotes = showAllNotes
    ? workspace.quickNotes
    : workspace.quickNotes.slice(0, 3);

  useEffect(() => {
    if (noteComposerOpen) {
      noteInputRef.current?.focus();
    }
  }, [noteComposerOpen]);

  async function submitNote(): Promise<void> {
    const content = noteDraft.trim();
    if (content.length === 0) {
      return;
    }
    if (await onAddQuickNote(content)) {
      setNoteDraft("");
      setNoteComposerOpen(false);
    }
  }

  function noteKeyDown(event: KeyboardEvent<HTMLTextAreaElement>): void {
    if (event.key === "Enter" && (event.ctrlKey || event.metaKey)) {
      event.preventDefault();
      void submitNote();
    }
    if (event.key === "Escape") {
      event.preventDefault();
      setNoteComposerOpen(false);
    }
  }

  return (
    <div className={styles.todayPage}>
      <header className={styles.pageHeading}>
        <div>
          <h1>今日</h1>
          <p>
            {dateLabel(workspace.date)} · {weekdayLabel(workspace.date)}
          </p>
          <span>
            <strong>早安 👋</strong>
            专注当下，重视行动，让每一天都成为进步的刻度。
          </span>
        </div>
        <TodayCalendarSwitch
          active="today"
          onSelectCalendar={onOpenCalendar}
          onSelectToday={() => undefined}
        />
      </header>

      <div className={styles.todayColumns}>
        <section className={styles.scheduleBoard}>
          <header className={styles.panelTitle}>
            <span>
              <CalendarDays aria-hidden="true" />
              <strong>今日日程</strong>
            </span>
            <Button
              className={styles.newScheduleButton}
              onClick={onAddSchedule}
              variant="primary"
            >
              <Plus aria-hidden="true" />
              新建日程
            </Button>
          </header>
          <ScheduleDayOverview
            onDeleteSchedule={onDeleteSchedule}
            onEditSchedule={onEditSchedule}
            onToggleScheduleCompleted={onToggleScheduleCompleted}
            onToggleScheduleFocus={onToggleScheduleFocus}
            reviewPanel={
              <TodayReviewPanel
                autoSavePaused={autoSavePaused}
                cardBusy={cardBusy}
                externalReloadVersion={externalReloadVersion}
                onComplete={onCompleteReview}
                onDraftStateChange={onReviewDraftStateChange}
                onSave={onSaveReview}
                saving={saving}
                syncing={syncing}
                workspace={workspace}
              />
            }
            saving={saving}
            schedules={workspace.schedules}
          />
        </section>

        <aside className={styles.todayRail}>
          <MiniCalendar
            onSelectDate={onSelectDate}
            onSelectToday={onSelectToday}
            reviewDates={reviewDates}
            scheduleDates={scheduleDates}
            selectedDate={workspace.date}
            today={today}
          />
          <section className={styles.quickPanel}>
            <header>
              <strong>快速记录</strong>
              {workspace.quickNotes.length > 3 ? (
                <button
                  onClick={() => {
                    setShowAllNotes((current) => !current);
                  }}
                  type="button"
                >
                  {showAllNotes ? "收起" : "查看全部"}
                </button>
              ) : null}
            </header>
            {noteComposerOpen ? (
              <div className={styles.quickComposer}>
                <textarea
                  aria-label="快速记录内容"
                  disabled={saving}
                  onChange={(event) => {
                    setNoteDraft(event.target.value);
                  }}
                  onInput={(event) => {
                    event.currentTarget.style.height = "auto";
                    event.currentTarget.style.height = `${Math.min(
                      event.currentTarget.scrollHeight,
                      180,
                    )}px`;
                  }}
                  onKeyDown={noteKeyDown}
                  placeholder="记录此刻的想法，Enter 换行"
                  ref={noteInputRef}
                  rows={3}
                  value={noteDraft}
                />
                <footer>
                  <button
                    onClick={() => {
                      setNoteComposerOpen(false);
                    }}
                    type="button"
                  >
                    收起
                  </button>
                  <button
                    disabled={noteDraft.trim().length === 0 || saving}
                    onClick={() => {
                      void submitNote();
                    }}
                    type="button"
                  >
                    <Save aria-hidden="true" />
                    {saving ? "保存中" : "保存"}
                  </button>
                </footer>
              </div>
            ) : (
              <button
                className={styles.quickStartButton}
                onClick={() => {
                  setNoteComposerOpen(true);
                }}
                type="button"
              >
                <NotebookPen aria-hidden="true" />
                快速记录
              </button>
            )}
            <div className={styles.quickList}>
              {visibleQuickNotes.map((item) => (
                <article key={item.id}>
                  <time>{item.createdAt.slice(11, 16)}</time>
                  <p>{item.content}</p>
                  <button
                    aria-label="删除快速记录"
                    onClick={() => {
                      onDeleteQuickNote(item);
                    }}
                    type="button"
                  >
                    <Trash2 aria-hidden="true" />
                  </button>
                </article>
              ))}
              {workspace.quickNotes.length === 0 ? (
                <div className={styles.quickEmpty}>
                  <NotebookPen aria-hidden="true" />
                  <strong>还没有快速记录</strong>
                  <span>把突然想到的灵感、提醒或会议结论先放在这里。</span>
                </div>
              ) : null}
            </div>
          </section>
        </aside>
      </div>
      <WorkspaceSyncIndicator
        saving={saving}
        syncing={syncing}
        workspace={workspace}
      />
    </div>
  );
}

interface ReviewViewProps {
  workspace: DailyWorkspace;
  saving: boolean;
  syncing: boolean;
  cardBusy: boolean;
  scheduleDates: Set<string>;
  reviewDates: Set<string>;
  onSelectDate: (date: string) => void;
  onSelectToday: () => void;
  onSave: (review: ReviewProgress) => Promise<DailyWorkspace | null>;
  onComplete: (workspace: DailyWorkspace) => Promise<boolean>;
  onOpenOriginal: () => void;
  onDraftStateChange?: (content: string, dirty: boolean) => void;
  externalReloadVersion?: number;
  autoSavePaused?: boolean;
}

export function ReviewView({
  cardBusy,
  onComplete,
  onOpenOriginal,
  onDraftStateChange,
  onSave,
  onSelectDate,
  onSelectToday,
  reviewDates,
  saving,
  scheduleDates,
  syncing,
  workspace,
  externalReloadVersion = 0,
  autoSavePaused = false,
}: ReviewViewProps): JSX.Element {
  const [confirmOpen, setConfirmOpen] = useState(false);
  const editor = useReviewEditor({
    workspace,
    onSave: (content, completed) => onSave({ content, completed }),
    onDraftStateChange,
    externalReloadVersion,
    autoSavePaused,
  });
  const { content, handleChange, handleKeyDown, justSaved, textareaRef } =
    editor;

  async function complete(): Promise<boolean> {
    const saved = await onSave({ content, completed: true });
    if (saved === null) {
      return false;
    }
    return onComplete(saved);
  }

  // Manual "保存修改": save then acknowledge so the user sees it worked.
  async function saveAndAck(): Promise<void> {
    const saved = await editor.saveDraft();
    if (saved !== null) {
      editor.flashSaved();
    }
  }

  const taskCount = workspace.schedules.length;
  const completedCount = workspace.schedules.filter(
    (item) => item.completed,
  ).length;
  return (
    <div className={styles.reviewPage}>
      <header className={styles.pageHeading}>
        <div>
          <h1>今日复盘</h1>
          <p>
            {dateLabel(workspace.date)} · {weekdayLabel(workspace.date)}
          </p>
          <span>回顾今天的完成情况、整理收获，并明确明天最重要的一件事。</span>
        </div>
      </header>
      <div className={styles.reviewColumns}>
        <main>
          <section className={styles.reviewStats}>
            {([
              ["今日任务", taskCount, ListChecks],
              ["已完成", completedCount, CheckCircle2],
              ["未完成", taskCount - completedCount, Clock3],
              ["快速记录", workspace.quickNotes.length, NotebookPen],
            ] satisfies Array<[string, number, LucideIcon]>).map(
              ([label, value, Icon]) => (
              <div key={label}>
                <Icon aria-hidden="true" />
                <span>
                  <small>{label}</small>
                  <strong>{value}</strong> 项
                </span>
              </div>
              ),
            )}
          </section>
          <section className={styles.reviewForm}>
            <header>
              <span>
                <MessageSquareText aria-hidden="true" />
                <strong>自由复盘</strong>
              </span>
              <em>可以按提示书写，也可以完全自由发挥</em>
            </header>
            <label className={styles.reviewEditor}>
              <textarea
                aria-label="今日复盘内容"
                ref={textareaRef}
                onChange={(event) => {
                  handleChange(event.target.value);
                }}
                onKeyDown={handleKeyDown}
                placeholder={
                  "今天最有价值的事：\n\n遇到的问题：\n\n今天的收获或想法：\n\n明天最重要的一件事："
                }
                rows={16}
                value={content}
              />
            </label>
            <footer>
              <span className={justSaved ? styles.savedAck : undefined}>
                {justSaved ? (
                  <>
                    <CheckCircle2 aria-hidden="true" />
                    已保存
                  </>
                ) : saving ? (
                  <>
                    <Save aria-hidden="true" />
                    正在保存…
                  </>
                ) : (
                  <>
                    <Save aria-hidden="true" />
                    输入会自动保存到当前工作态
                  </>
                )}
              </span>
              <div>
                {workspace.review.completed ? (
                  <Button
                    loading={saving}
                    onClick={() => {
                      void saveAndAck();
                    }}
                    variant="primary"
                  >
                    <Save aria-hidden="true" />
                    保存修改
                  </Button>
                ) : (
                  <Button
                    loading={saving || cardBusy}
                    onClick={() => {
                      setConfirmOpen(true);
                    }}
                    variant="primary"
                  >
                    完成复盘
                  </Button>
                )}
              </div>
            </footer>
          </section>
        </main>
        <aside className={styles.reviewRail}>
          <MiniCalendar
            onSelectDate={onSelectDate}
            onSelectToday={onSelectToday}
            reviewDates={reviewDates}
            scheduleDates={scheduleDates}
            selectedDate={workspace.date}
          />
          <section>
            <h2>当天素材</h2>
            <div className={styles.materialBlock}>
              <strong>日程 {workspace.schedules.length}</strong>
              {workspace.schedules.slice(0, 4).map((item) => (
                <span key={item.id}>{item.content}</span>
              ))}
            </div>
            <div className={styles.materialBlock}>
              <strong>快速记录 {workspace.quickNotes.length}</strong>
              {workspace.quickNotes.slice(0, 3).map((item) => (
                <span key={item.id}>{item.content}</span>
              ))}
            </div>
          </section>
          <section className={styles.reviewStatus}>
            <h2>复盘状态</h2>
            <strong
              className={
                workspace.review.completed
                  ? styles.reviewComplete
                  : styles.reviewIncomplete
              }
            >
              {workspace.review.completed ? "已复盘" : "未复盘"}
            </strong>
            <Button
              disabled={workspace.artifactStatus === "draft"}
              onClick={onOpenOriginal}
              variant="secondary"
            >
              查看 Markdown 文档
            </Button>
          </section>
        </aside>
      </div>
      <WorkspaceSyncIndicator
        saving={saving}
        syncing={syncing}
        workspace={workspace}
      />
      <Modal
        blocking
        description="今天辛苦了。完成后将正式归档这一天，生成每日卡片。之后的每一天，这里都会陪你慢慢长出来。"
        onClose={() => {
          if (!saving && !cardBusy) setConfirmOpen(false);
        }}
        open={confirmOpen}
        title="完成这一天的复盘？"
        width="compact"
      >
        <div className={styles.dialogActions}>
          <Button
            disabled={saving || cardBusy}
            onClick={() => {
              setConfirmOpen(false);
            }}
            variant="ghost"
          >
            再想想
          </Button>
          <Button
            loading={saving || cardBusy}
            onClick={() => {
              void complete().then((ok) => {
                if (ok) {
                  setConfirmOpen(false);
                }
              });
            }}
            variant="primary"
          >
            完成归档
          </Button>
        </div>
      </Modal>
    </div>
  );
}
