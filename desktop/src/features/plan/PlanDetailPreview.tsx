import { useEffect, useRef, useState } from "react";
import { Check, GripVertical, Pencil, Trash2 } from "lucide-react";
import { Popconfirm } from "antd";
import { DragDropProvider, DragOverlay, type DragEndEvent, type DragOverEvent, type DragStartEvent } from "@dnd-kit/react";
import { useSortable } from "@dnd-kit/react/sortable";
import { PointerActivationConstraints, PointerSensor } from "@dnd-kit/dom";
import { move } from "@dnd-kit/helpers";
import type { PlanDocument } from "../../domain/model";
import { planChecklistItems, type PlanChecklistItem } from "./planFormat";
import styles from "./period.module.css";

interface PlanDetailPreviewProps {
  document: PlanDocument;
  onDelete: (lineNumber: number) => void;
  onEdit: (item: PlanChecklistItem) => void;
  onReorder: (orderedLineNumbers: number[]) => void;
  onToggleCheckbox: (lineNumber: number) => void;
}

// 拖拽手柄外（勾选/编辑/删除等交互元素）不触发拖拽。
const PLAN_POINTER_SENSOR = PointerSensor.configure({
  activationConstraints: [
    new PointerActivationConstraints.Distance({ value: 5 }),
  ],
  preventActivation: (event) =>
    event.target instanceof Element &&
    event.target.closest("[data-no-drag]") !== null,
});

const SORTABLE_GROUP = "plan-checklist";
const SORTABLE_TRANSITION = {
  duration: 180,
  easing: "cubic-bezier(0.2, 0.8, 0.2, 1)",
  idle: true,
};

interface SortablePlanRowProps {
  item: PlanChecklistItem;
  index: number;
  onDelete: (lineNumber: number) => void;
  onEdit: (item: PlanChecklistItem) => void;
  onToggleCheckbox: (lineNumber: number) => void;
}

function SortablePlanRow({
  index,
  item,
  onDelete,
  onEdit,
  onToggleCheckbox,
}: SortablePlanRowProps): JSX.Element {
  const { ref, isDragging } = useSortable({
    id: item.lineNumber,
    index,
    group: SORTABLE_GROUP,
    transition: SORTABLE_TRANSITION,
  });
  const isRecord = item.kind === "record";
  return (
    <div
      className={`${styles.planCheckRow} ${isDragging ? styles.planCheckRowDragging : ""}`}
      ref={ref}
    >
      <span aria-hidden="true" className={styles.planDragHandle}>
        <GripVertical />
      </span>
      {isRecord ? (
        <span aria-hidden="true" className={styles.planRecordDot} />
      ) : (
        <button
          aria-label={item.checked ? "标记为未完成" : "标记为完成"}
          className={item.checked ? styles.planCheckDone : styles.planCheck}
          data-no-drag
          onClick={() => {
            onToggleCheckbox(item.lineNumber);
          }}
          type="button"
        >
          {item.checked ? <Check aria-hidden="true" /> : null}
        </button>
      )}
      <div className={`${styles.planRowContent} ${item.checked ? styles.planRowContentDone : ""}`}>
        <strong>{item.text}</strong>
      </div>
      <button
        aria-label={`编辑计划：${item.text}`}
        className={styles.planRowAction}
        data-no-drag
        onClick={() => {
          onEdit(item);
        }}
        type="button"
      >
        <Pencil aria-hidden="true" />
      </button>
      <Popconfirm
        cancelText="取消"
        okText="删除"
        onConfirm={() => {
          onDelete(item.lineNumber);
        }}
        title="删除这条计划？"
      >
        <button
          aria-label={`删除计划：${item.text}`}
          className={styles.planRowAction}
          data-no-drag
          type="button"
        >
          <Trash2 aria-hidden="true" />
        </button>
      </Popconfirm>
    </div>
  );
}

/**
 * 计划详情：与今日页「日程清单」同风格的纯清单，周/月/年完全一致。
 * 任务条目 = 勾选钮（可打勾），记录条目 = 圆点；每行统一编辑/删除图标，
 * 并支持拖动排序（顺序写回 md 后立即入队保存）。
 */
export default function PlanDetailPreview({
  document,
  onDelete,
  onEdit,
  onReorder,
  onToggleCheckbox,
}: PlanDetailPreviewProps): JSX.Element {
  const [itemsById, setItemsById] = useState<Map<number, PlanChecklistItem>>(
    () => new Map(planChecklistItems(document).map((item) => [item.lineNumber, item])),
  );
  const [orderedIds, setOrderedIds] = useState<number[]>(
    () => planChecklistItems(document).map((item) => item.lineNumber),
  );
  const [activeItem, setActiveItem] = useState<PlanChecklistItem | null>(null);
  const orderedRef = useRef<number[]>(orderedIds);

  // md 保存成功后同步派生数据；拖动过程中本地先行排序。
  useEffect(() => {
    const next = planChecklistItems(document);
    setItemsById(new Map(next.map((item) => [item.lineNumber, item])));
    setOrderedIds(next.map((item) => item.lineNumber));
    orderedRef.current = next.map((item) => item.lineNumber);
  }, [document]);

  const handleDragOver = (event: DragOverEvent): void => {
    setOrderedIds((prev) => {
      const next = move(prev, event);
      orderedRef.current = next;
      return next;
    });
  };
  const handleDragStart = (event: DragStartEvent): void => {
    const id = Number(event.operation.source?.id);
    setActiveItem(itemsById.get(id) ?? null);
  };
  const handleDragEnd = (event: DragEndEvent): void => {
    setActiveItem(null);
    if (event.canceled) return;
    onReorder(orderedRef.current);
  };

  const items = orderedIds
    .map((lineNumber) => itemsById.get(lineNumber))
    .filter((item): item is PlanChecklistItem => item !== undefined);

  if (items.length === 0) {
    return (
      <p className={styles.planListEmptyHint}>
        还没有计划条目，点击右上角「新建计划」添加。
      </p>
    );
  }

  return (
    <DragDropProvider
      onDragEnd={handleDragEnd}
      onDragOver={handleDragOver}
      onDragStart={handleDragStart}
      sensors={(defaults) => [
        ...defaults.filter((sensor) => sensor !== PointerSensor),
        PLAN_POINTER_SENSOR,
      ]}
    >
      <div className={styles.planDetail}>
        <div className={styles.planChecklist}>
          {items.map((item, index) => (
            <SortablePlanRow
              index={index}
              item={item}
              key={item.lineNumber}
              onDelete={onDelete}
              onEdit={onEdit}
              onToggleCheckbox={onToggleCheckbox}
            />
          ))}
        </div>
      </div>
      <DragOverlay className={styles.planDragOverlay ?? ""} dropAnimation={{ duration: 150 }}>
        {activeItem === null ? null : (
          <div className={styles.planDragPreview}>
            <GripVertical aria-hidden="true" />
            {activeItem.kind === "record" ? (
              <span aria-hidden="true" className={styles.planRecordDot} />
            ) : (
              <span aria-hidden="true" className={styles.planCheck} />
            )}
            <strong>{activeItem.text}</strong>
          </div>
        )}
      </DragOverlay>
    </DragDropProvider>
  );
}
