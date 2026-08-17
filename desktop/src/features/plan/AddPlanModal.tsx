import { useEffect, useState } from "react";
import { Button, DatePicker, Modal } from "antd";
import dayjs from "dayjs";
import { CalendarDays, CalendarRange, CalendarSearch } from "lucide-react";
import type { PlanKind } from "../../domain/model";
import { periodFor, periodLabel, type PlanChecklistItem, type PlanItemKind } from "./planFormat";
import styles from "./period.module.css";

interface AddPlanModalProps {
  open: boolean;
  anchor: string;
  defaultKind: PlanKind;
  /** 编辑模式：非空时为编辑既有条目（不显示周期选择） */
  item: PlanChecklistItem | null;
  onClose: () => void;
  onAdd: (kind: PlanKind, itemKind: PlanItemKind, text: string, date: string) => void;
  onEdit: (lineNumber: number, itemKind: PlanItemKind, text: string) => void;
}

const KIND_OPTIONS = [
  {
    kind: "week" as const,
    icon: CalendarDays,
    title: "周规划",
    description: "本周目标与执行清单",
  },
  {
    kind: "month" as const,
    icon: CalendarRange,
    title: "月规划",
    description: "本月方向与目标",
  },
  {
    kind: "year" as const,
    icon: CalendarSearch,
    title: "年规划",
    description: "年度主题与方向",
  },
];

const TYPE_OPTIONS: Array<{ kind: PlanItemKind; label: string }> = [
  { kind: "task", label: "任务" },
  { kind: "record", label: "记录" },
];

/** 新建/编辑计划条目弹窗：布局参考今日页「新增日程」。 */
export default function AddPlanModal({
  anchor,
  defaultKind,
  item,
  onAdd,
  onClose,
  onEdit,
  open,
}: AddPlanModalProps): JSX.Element {
  const editing = item !== null;
  const [kind, setKind] = useState<PlanKind>(defaultKind);
  const [date, setDate] = useState(anchor);
  const [itemKind, setItemKind] = useState<PlanItemKind>("task");
  const [text, setText] = useState("");
  const [error, setError] = useState<string | null>(null);

  // 每次打开重置表单：编辑模式预填既有条目。
  useEffect(() => {
    if (open) {
      setKind(defaultKind);
      setDate(anchor);
      setItemKind(item?.kind ?? "task");
      setText(item?.text ?? "");
      setError(null);
    }
  }, [anchor, defaultKind, item, open]);

  const submit = (): void => {
    const normalized = text.trim();
    if (!normalized) {
      setError("计划内容不能为空");
      return;
    }
    if (editing) {
      onEdit(item.lineNumber, itemKind, normalized);
      return;
    }
    onAdd(kind, itemKind, normalized, date);
  };

  const target = periodFor(kind, date);

  return (
    <Modal
      destroyOnHidden
      footer={null}
      onCancel={onClose}
      open={open}
      title={editing ? "编辑计划" : "新建计划"}
      width={560}
    >
      <div className={styles.addPlanForm}>
        {editing ? null : (
          <>
            <div className={styles.createKindGrid}>
              {KIND_OPTIONS.map(({ description, icon: Icon, kind: value, title }) => (
                <button
                  aria-pressed={kind === value}
                  className={`${styles.createKindCard} ${kind === value ? styles.createKindCardActive : ""}`}
                  key={value}
                  onClick={() => {
                    setKind(value);
                  }}
                  type="button"
                >
                  <Icon aria-hidden="true" />
                  <strong>{title}</strong>
                  <span>{description}</span>
                </button>
              ))}
            </div>
            <label className={styles.addPlanField}>
              <span>时间</span>
              <DatePicker
                allowClear={false}
                className={styles.addPlanDatePicker ?? ""}
                format={kind === "week" ? "YYYY-[W]WW" : kind === "month" ? "YYYY年M月" : "YYYY年"}
                inputReadOnly
                onChange={(value) => {
                  if (value) setDate(value.format("YYYY-MM-DD"));
                }}
                picker={kind === "week" ? "week" : kind === "month" ? "month" : "year"}
                value={dayjs(date)}
              />
              <small>{periodLabel(target)}</small>
            </label>
          </>
        )}
        <fieldset className={styles.addPlanFieldset}>
          <legend>类型</legend>
          <div className={styles.typeChoices}>
            {TYPE_OPTIONS.map(({ kind: value, label }) => (
              <button
                aria-pressed={itemKind === value}
                key={value}
                onClick={() => {
                  setItemKind(value);
                }}
                type="button"
              >
                {label}
              </button>
            ))}
          </div>
        </fieldset>
        <label className={`${styles.addPlanField} ${styles.addPlanContentField}`}>
          <span>
            计划内容 <em>*</em>
          </span>
          <textarea
            autoFocus
            onChange={(event) => {
              setText(event.target.value);
            }}
            placeholder="要计划什么？"
            rows={3}
            value={text}
          />
          <small className={styles.addPlanCharCount}>{text.length} 字</small>
        </label>
        {error !== null ? (
          <p className={styles.addPlanError} role="alert">{error}</p>
        ) : null}
        <div className={styles.addPlanActions}>
          <Button onClick={onClose}>取消</Button>
          <Button onClick={submit} type="primary">{editing ? "保存" : "添加计划"}</Button>
        </div>
      </div>
    </Modal>
  );
}
