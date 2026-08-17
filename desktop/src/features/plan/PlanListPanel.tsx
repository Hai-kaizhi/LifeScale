import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Alert, Button, Empty, Modal } from "antd";
import { ListChecks, Plus } from "lucide-react";
import type { FileFingerprint, PlanFile, PlanKind, PlanPeriod } from "../../domain/model";
import { useServices } from "../../app/ServicesContext";
import AddPlanModal from "./AddPlanModal";
import PlanDetailPreview from "./PlanDetailPreview";
import WeekTools from "./WeekTools";
import {
  appendPlanItem,
  dateKey,
  periodFor,
  planChecklistItems,
  removeLine,
  reorderPlanItems,
  replacePlanItem,
  toggleCheckboxLine,
  weekMonday,
  type PlanChecklistItem,
  type PlanItemKind,
} from "./planFormat";
import styles from "./period.module.css";

/**
 * 计划清单面板（周/月/年）：被计划页与统一日历复用。
 * 负责按周期加载计划文件、串行保存、冲突处理与新建/编辑/排序/勾选，
 * 以及周视图的复盘/滚动工具（WeekTools）。粒度切换与日期选择由调用方控制。
 */
interface PlanListPanelProps {
  vaultId: string;
  kind: Exclude<PlanKind, "day">;
  anchor: string;
  /** 跨周期添加时跳转目标周期（日历模式同样生效）。 */
  onAnchorChange: (kind: PlanKind, date: string) => void;
}

export default function PlanListPanel({
  vaultId,
  kind,
  anchor,
  onAnchorChange,
}: PlanListPanelProps): JSX.Element {
  const services = useServices();
  const period = useMemo(() => periodFor(kind, anchor), [anchor, kind]);
  const [file, setFile] = useState<PlanFile | null>(null);
  const [source, setSource] = useState("");
  const [message, setMessage] = useState<string | null>(null);
  const [conflict, setConflict] = useState<PlanFile | null>(null);
  const [addOpen, setAddOpen] = useState(false);
  const [editItem, setEditItem] = useState<PlanChecklistItem | null>(null);
  const requestRef = useRef(0);
  const pendingAddRef = useRef<{ period: PlanPeriod; itemKind: PlanItemKind; text: string } | null>(null);
  const saveInFlightRef = useRef(false);
  const pendingSaveRef = useRef<{ period: PlanPeriod; source: string; fingerprint: FileFingerprint | null } | null>(null);
  const savedSourceRef = useRef("");
  const sourceRef = useRef(source);
  const fileRef = useRef(file);
  const conflictRef = useRef(conflict);
  const periodRef = useRef(period);
  sourceRef.current = source;
  fileRef.current = file;
  conflictRef.current = conflict;
  periodRef.current = period;

  // 串行保存队列：单飞 + 最新草稿合并（对齐今日页 startSaveQueue）。
  // 快速连点自动合并为最后一次内容；保存在飞时的新草稿排队续写，不丢弃。
  const runSaveQueue = useCallback(async (): Promise<void> => {
    if (saveInFlightRef.current) return;
    saveInFlightRef.current = true;
    // 同周期连续快速操作时，后续任务入队用的指纹可能早于在飞保存——
    // 用最近一次成功保存的指纹续写，避免把"自己的上一次保存"误判为外部冲突。
    let lastSaved: { period: PlanPeriod; fingerprint: FileFingerprint } | null = null;
    try {
      while (pendingSaveRef.current) {
        let job = pendingSaveRef.current;
        pendingSaveRef.current = null;
        if (
          lastSaved != null &&
          job.period.kind === lastSaved.period.kind &&
          job.period.key === lastSaved.period.key
        ) {
          job = { ...job, fingerprint: lastSaved.fingerprint };
        }
        const result = await services.plan.save({
          vaultId,
          period: job.period,
          source: job.source,
          expectedFingerprint: job.fingerprint,
          mutationId: crypto.randomUUID(),
        });
        if (!result.ok) {
          setMessage(result.error.message);
          break;
        }
        if (result.value.kind === "external_conflict") {
          conflictRef.current = result.value.diskPlan;
          setConflict(result.value.diskPlan);
          break;
        }
        const plan = result.value.plan;
        lastSaved = { period: job.period, fingerprint: plan.fingerprint };
        // 仅当视图仍停留在此周期时回写 UI；已切走的周期只落盘。
        if (periodRef.current.kind === job.period.kind && periodRef.current.key === job.period.key) {
          fileRef.current = plan;
          setFile(plan);
          savedSourceRef.current = plan.document.source;
          if (sourceRef.current === job.source) {
            sourceRef.current = plan.document.source;
            setSource(plan.document.source);
          }
          setConflict(null);
        }
      }
    } finally {
      saveInFlightRef.current = false;
    }
  }, [services.plan, vaultId]);

  const queueSave = useCallback((p: PlanPeriod, value: string, fingerprint: FileFingerprint | null): void => {
    pendingSaveRef.current = { period: p, source: value, fingerprint };
    void runSaveQueue();
  }, [runSaveQueue]);

  // 草稿立即入队写盘：勾选/添加/编辑/删除都是离散操作，零防抖（对齐今日页）。
  const changeSource = useCallback((value: string): void => {
    sourceRef.current = value;
    setSource(value);
    if (value !== savedSourceRef.current) {
      queueSave(periodRef.current, value, fileRef.current?.fingerprint ?? null);
    }
  }, [queueSave]);

  const load = useCallback(async (): Promise<void> => {
    const request = ++requestRef.current;
    setMessage(null);
    setConflict(null);
    const result = await services.plan.load(vaultId, period);
    if (request !== requestRef.current) return;
    if (!result.ok) {
      setMessage(result.error.message);
      return;
    }
    const nextFile = result.value;
    fileRef.current = nextFile;
    setFile(nextFile);
    sourceRef.current = nextFile?.document.source ?? "";
    savedSourceRef.current = nextFile?.document.source ?? "";
    setSource(nextFile?.document.source ?? "");
    // 跨周期添加：加载完成后把新条目追加进目标周期（无文件则先建骨架）。
    if (pendingAddRef.current) {
      const pending = pendingAddRef.current;
      pendingAddRef.current = null;
      changeSource(appendPlanItem(period, nextFile?.document.source ?? "", pending.itemKind, pending.text));
    }
  }, [changeSource, period, services.plan, vaultId]);
  useEffect(() => {
    void load();
  }, [load]);

  const toggleCheckbox = useCallback((lineNumber: number): void => {
    const next = toggleCheckboxLine(sourceRef.current, lineNumber);
    if (next === null) {
      setMessage("该条目已变化，无法切换。");
      return;
    }
    changeSource(next);
  }, [changeSource]);
  const deleteItem = useCallback((lineNumber: number): void => {
    const next = removeLine(sourceRef.current, lineNumber);
    if (next === null) {
      setMessage("该条目已变化，无法删除。");
      return;
    }
    changeSource(next);
  }, [changeSource]);
  const handleReorder = useCallback((orderedLineNumbers: number[]): void => {
    const next = reorderPlanItems(sourceRef.current, orderedLineNumbers);
    if (next === null) {
      setMessage("条目已变化，无法排序。");
      return;
    }
    changeSource(next);
  }, [changeSource]);
  const handleEdit = useCallback((lineNumber: number, itemKind: PlanItemKind, text: string): void => {
    setAddOpen(false);
    setEditItem(null);
    const next = replacePlanItem(sourceRef.current, lineNumber, itemKind, text);
    if (next === null) {
      setMessage("该条目已变化，无法编辑。");
      return;
    }
    changeSource(next);
  }, [changeSource]);
  const handleAdd = useCallback((nextKind: PlanKind, itemKind: PlanItemKind, text: string, date: string): void => {
    setAddOpen(false);
    setEditItem(null);
    const target = periodFor(nextKind, date);
    if (target.kind === kind && target.key === period.key) {
      changeSource(appendPlanItem(period, fileRef.current?.document.source ?? "", itemKind, text));
      return;
    }
    pendingAddRef.current = { period: target, itemKind, text };
    const anchorDate = target.kind === "week"
      ? dateKey(weekMonday(target.key))
      : target.kind === "month"
        ? `${target.key}-01`
        : `${target.key}-01-01`;
    onAnchorChange(target.kind, anchorDate);
  }, [changeSource, kind, onAnchorChange, period]);

  const reloadDisk = (): void => {
    if (!conflictRef.current) return;
    const disk = conflictRef.current;
    fileRef.current = disk;
    sourceRef.current = disk.document.source;
    savedSourceRef.current = disk.document.source;
    setFile(disk);
    setSource(disk.document.source);
    conflictRef.current = null;
    setConflict(null);
  };
  const overwriteDisk = (): void => {
    if (!conflictRef.current) return;
    queueSave(periodRef.current, sourceRef.current, conflictRef.current.fingerprint);
    conflictRef.current = null;
    setConflict(null);
  };

  const items = useMemo(
    () => (file ? planChecklistItems(file.document) : []),
    [file],
  );
  // 记录条目是圆点型（不可勾选），完成数只统计任务条目——与今日「日程清单」口径一致。
  const taskItems = items.filter((item) => item.kind !== "record");
  const done = taskItems.filter((item) => item.checked).length;
  const total = taskItems.length;

  return (
    <section className={styles.panel}>
      <div className={styles.panelBody}>
        {file ? (
          <>
            <div className={styles.planListHeader}>
              <span className={styles.planListTitle}>
                <ListChecks aria-hidden="true" />
                计划清单
              </span>
              <span className={styles.planListSummary}>
                已完成 {done} / {total}
                <em className={styles.planCount}>{total}</em>
              </span>
              <Button
                className={styles.planListNew ?? ""}
                icon={<Plus aria-hidden="true" />}
                onClick={() => {
                  setEditItem(null);
                  setAddOpen(true);
                }}
                size="small"
                type="primary"
              >
                新建计划
              </Button>
            </div>
            {message !== null ? (
              <Alert
                className={styles.alert ?? ""}
                closable
                message={message}
                onClose={() => {
                  setMessage(null);
                }}
                showIcon
                type="warning"
              />
            ) : null}
            <PlanDetailPreview
              document={file.document}
              onDelete={deleteItem}
              onEdit={(item) => {
                setEditItem(item);
                setAddOpen(true);
              }}
              onReorder={handleReorder}
              onToggleCheckbox={toggleCheckbox}
            />
          </>
        ) : (
          <div className={styles.empty}>
            <Empty
              description={(
                <span>
                  还没有这份计划
                  <br />
                  添加第一条计划开始安排。
                </span>
              )}
              image={Empty.PRESENTED_IMAGE_SIMPLE}
            >
              <Button
                icon={<Plus aria-hidden="true" />}
                onClick={() => {
                  setEditItem(null);
                  setAddOpen(true);
                }}
                type="primary"
              >
                添加计划
              </Button>
            </Empty>
          </div>
        )}
      </div>
      {kind === "week" && file ? (
        <div className={styles.planFooter}>
          <WeekTools
            anchor={anchor}
            file={file}
            items={items}
            onMessage={setMessage}
            onRequestSave={(source) => {
              changeSource(source);
            }}
            period={period}
            vaultId={vaultId}
          />
        </div>
      ) : null}
      <AddPlanModal
        anchor={anchor}
        defaultKind={kind}
        item={editItem}
        onAdd={handleAdd}
        onClose={() => {
          setAddOpen(false);
          setEditItem(null);
        }}
        onEdit={handleEdit}
        open={addOpen}
      />
      <Modal
        closable={false}
        footer={[
          <Button key="reload" onClick={reloadDisk}>
            重新载入
          </Button>,
          <Button danger key="overwrite" onClick={overwriteDisk} type="primary">
            覆盖磁盘版本
          </Button>,
        ]}
        keyboard={false}
        mask={{ closable: false }}
        open={conflict !== null}
        title="计划已在外部修改"
      >
        <p>自动保存已暂停。你可以重新载入磁盘版本，或明确覆盖。</p>
      </Modal>
    </section>
  );
}
