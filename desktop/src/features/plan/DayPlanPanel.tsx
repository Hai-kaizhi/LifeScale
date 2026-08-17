import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { CalendarPlus, Pencil, Trash2 } from "lucide-react";
import { Button, Modal, Popconfirm } from "antd";
import type {
  DailyRecord,
  DailyRecordOperation,
  ScheduleItem,
} from "../../domain/model";
import { useServices } from "../../app/ServicesContext";
import { ScheduleDialog, type ScheduleDraft } from "../overlays";
import styles from "./period.module.css";

type TimeDirection = "future" | "today" | "past";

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
  return `${value.getFullYear()}-${String(value.getMonth() + 1).padStart(2, "0")}-${String(value.getDate()).padStart(2, "0")}`;
}

function timeLabel(item: ScheduleItem): string | null {
  if (item.time.mode === "range") {
    const end = item.time.endsAtDayBoundary
      ? "24:00"
      : item.time.end === "00:00"
        ? "24:00"
        : item.time.end;
    return `${item.time.start} - ${end}`;
  }
  if (item.time.mode === "point") return item.time.at;
  return null;
}

const CATEGORY_LABELS: Record<ScheduleItem["category"], string> = {
  work: "工作",
  study: "学习",
  life: "生活",
};

/**
 * 计划页「日」粒度面板（R-167）：日程 = 日计划，数据落对应日期的每日卡片。
 * 按时间方向分流——未来日可新增/编辑/删除日程（不可标记完成）；
 * 今天/过去只读展示并跳转各自入口，每一天的编辑入口唯一。
 */
export default function DayPlanPanel({
  vaultId,
  date,
  today,
}: {
  vaultId: string;
  date: string;
  today: string;
}): JSX.Element {
  const services = useServices();
  const navigate = useNavigate();
  const direction: TimeDirection = date > today ? "future" : date === today ? "today" : "past";
  const editable = direction === "future";

  const [record, setRecord] = useState<DailyRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [dialogOpen, setDialogOpen] = useState(false);
  const [editing, setEditing] = useState<ScheduleItem | null>(null);
  const [conflictOpen, setConflictOpen] = useState(false);
  const pendingSaveRef = useRef<null | (() => Promise<void>)>(null);
  const requestRef = useRef(0);

  const load = useCallback(async (): Promise<void> => {
    const request = ++requestRef.current;
    setLoading(true);
    const result = await services.dailyRecords.load(vaultId, date);
    if (request !== requestRef.current) return;
    setLoading(false);
    if (result.ok) {
      setRecord(result.value);
    }
  }, [date, services.dailyRecords, vaultId]);

  useEffect(() => {
    void load();
  }, [load]);

  const schedules = useMemo(() => record?.schedules ?? [], [record]);

  // 保存通道：一次性 apply（对齐 HistoricalDayEditor 范式），整卡 revision 乐观锁。
  const applyOperations = useCallback(
    async (operations: DailyRecordOperation[]): Promise<boolean> => {
      if (record === null) return false;
      setSaving(true);
      const result = await services.dailyRecords.apply({
        vaultId,
        date,
        expectedRevision: record.revision,
        operations,
      });
      setSaving(false);
      if (!result.ok) {
        if (result.error.code === "stale_entity") {
          pendingSaveRef.current = async () => {
            await applyOperations(operations);
          };
          setConflictOpen(true);
        }
        return false;
      }
      setRecord(result.value);
      return true;
    },
    [date, record, services.dailyRecords, vaultId],
  );

  const saveDraft = useCallback(
    async (draft: ScheduleDraft): Promise<boolean> => {
      if (record === null) return false;
      const scheduleBase = {
        id: editing?.id ?? createEntityId("schedule"),
        content: draft.content,
        category: draft.category,
        kind: draft.kind,
        // 未来规划不标记完成（R167-5）；记录永不勾选（R103-4）。
        completed: false,
        isFocus: false,
      };
      const crossesMidnight =
        !draft.time.endsAtDayBoundary && draft.time.end < draft.time.start;
      if (crossesMidnight) {
        // 跨午夜：拆分成本日（到 24:00）与次日（从 00:00）两条，批量落两天。
        const followingDate = nextDate(date);
        setSaving(true);
        const nextResult = await services.dailyRecords.load(vaultId, followingDate);
        if (!nextResult.ok) {
          setSaving(false);
          return false;
        }
        const nextRecord = nextResult.value;
        const currentPart: ScheduleItem = {
          ...scheduleBase,
          time: { mode: "range", start: draft.time.start, end: "00:00", endsAtDayBoundary: true },
        };
        const nextPart: ScheduleItem = {
          ...scheduleBase,
          id: createEntityId("schedule"),
          time: { mode: "range", start: "00:00", end: draft.time.end, endsAtDayBoundary: false },
        };
        const result = await services.dailyRecords.applyBatch([
          {
            vaultId,
            date,
            expectedRevision: record.revision,
            operations: editing === null
              ? [{ kind: "upsert_schedule", schedule: currentPart }]
              : [{ kind: "delete_schedule", scheduleId: editing.id }, { kind: "upsert_schedule", schedule: currentPart }],
          },
          {
            vaultId,
            date: followingDate,
            expectedRevision: nextRecord.revision,
            operations: [{ kind: "upsert_schedule", schedule: nextPart }],
          },
        ]);
        setSaving(false);
        if (!result.ok) {
          if (result.error.code === "stale_entity") {
            pendingSaveRef.current = async () => {
              await saveDraft(draft);
            };
            setConflictOpen(true);
          }
          return false;
        }
        const saved = result.value.find((item) => item.date === date);
        if (saved !== undefined) setRecord(saved);
        return true;
      }
      const operations: DailyRecordOperation[] =
        editing === null
          ? [{ kind: "upsert_schedule", schedule: { ...scheduleBase, time: draft.time } }]
          : [
              { kind: "delete_schedule", scheduleId: editing.id },
              { kind: "upsert_schedule", schedule: { ...scheduleBase, time: draft.time } },
            ];
      return applyOperations(operations);
    },
    [applyOperations, date, editing, record, services.dailyRecords, vaultId],
  );

  const reloadFromDisk = useCallback(async (): Promise<void> => {
    setConflictOpen(false);
    await load();
  }, [load]);

  const overwriteDisk = useCallback(async (): Promise<void> => {
    setConflictOpen(false);
    const pending = pendingSaveRef.current;
    pendingSaveRef.current = null;
    if (pending != null) {
      // 覆盖 = 以磁盘最新 revision 重试本方操作。
      await load();
      await pending();
    }
  }, [load]);

  return (
    <div className={styles.dayPanel}>
      <div className={styles.dayPanelHeader}>
        <span className={styles.dayPanelTitle}>
          {direction === "future" ? "这天安排" : "当天日程"}
        </span>
        {direction === "today" ? (
          <Button
            onClick={() => {
              navigate(`/today?date=${date}`);
            }}
            size="small"
          >
            去今日页编辑
          </Button>
        ) : null}
        {direction === "past" ? (
          <Button
            onClick={() => {
              navigate(`/today?mode=day&date=${date}&edit=1`);
            }}
            size="small"
          >
            去日历编辑
          </Button>
        ) : null}
      </div>
      {loading ? (
        <p className={styles.dayPanelHint}>读取中…</p>
      ) : schedules.length === 0 ? (
        <div className={styles.dayPanelEmpty}>
          <p>{direction === "future" ? "这一天还没有日程" : "当天没有日程记录"}</p>
          {editable ? (
            <Button
              icon={<CalendarPlus aria-hidden="true" />}
              onClick={() => {
                setEditing(null);
                setDialogOpen(true);
              }}
              type="primary"
            >
              添加日程
            </Button>
          ) : null}
        </div>
      ) : (
        <ul className={styles.dayScheduleList}>
          {schedules.map((item) => (
            <li className={styles.dayScheduleRow} key={item.id}>
              <span className={item.kind === "record" ? styles.dayScheduleDot : styles.dayScheduleCheck}>
                {item.kind === "task" ? "☐" : "•"}
              </span>
              <span className={styles.dayScheduleContent}>{item.content}</span>
              {timeLabel(item) ? (
                <span className={styles.dayScheduleTime}>{timeLabel(item)}</span>
              ) : null}
              <span className={styles.dayScheduleCategory}>
                {CATEGORY_LABELS[item.category]}
              </span>
              {editable ? (
                <>
                  <button
                    aria-label={`编辑日程：${item.content}`}
                    className={styles.dayScheduleAction}
                    onClick={() => {
                      setEditing(item);
                      setDialogOpen(true);
                    }}
                    type="button"
                  >
                    <Pencil aria-hidden="true" size={14} />
                  </button>
                  <Popconfirm
                    cancelText="取消"
                    okText="删除"
                    onConfirm={() => {
                      void applyOperations([{ kind: "delete_schedule", scheduleId: item.id }]);
                    }}
                    title="删除这条日程？"
                  >
                    <button
                      aria-label={`删除日程：${item.content}`}
                      className={styles.dayScheduleAction}
                      type="button"
                    >
                      <Trash2 aria-hidden="true" size={14} />
                    </button>
                  </Popconfirm>
                </>
              ) : null}
            </li>
          ))}
        </ul>
      )}
      {editable && schedules.length > 0 ? (
        <Button
          className={styles.dayPanelAdd ?? ""}
          icon={<CalendarPlus aria-hidden="true" />}
          onClick={() => {
            setEditing(null);
            setDialogOpen(true);
          }}
        >
          添加日程
        </Button>
      ) : null}
      <ScheduleDialog
        item={editing}
        loading={saving}
        onClose={() => {
          setDialogOpen(false);
          setEditing(null);
        }}
        onSave={saveDraft}
        open={dialogOpen}
      />
      <Modal
        cancelText="重新载入"
        closable={false}
        footer={[
          <Button key="reload" onClick={() => void reloadFromDisk()}>
            重新载入
          </Button>,
          <Button danger key="overwrite" onClick={() => void overwriteDisk()} type="primary">
            覆盖磁盘版本
          </Button>,
        ]}
        keyboard={false}
        maskClosable={false}
        open={conflictOpen}
        title="该日卡片已在外部修改"
      >
        <p>保存已暂停。你可以重新载入磁盘版本后重试，或以最新版本为基础覆盖。</p>
      </Modal>
    </div>
  );
}
