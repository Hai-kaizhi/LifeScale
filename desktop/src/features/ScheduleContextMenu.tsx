import { Dropdown, type MenuProps } from "antd";
import {
  CheckCircle2,
  Circle,
  Pencil,
  Star,
  StarOff,
  Trash2,
} from "lucide-react";
import {
  forwardRef,
  useCallback,
  useEffect,
  useImperativeHandle,
  useMemo,
  useRef,
  useState,
} from "react";
import type { ScheduleItem } from "../domain/model";
import styles from "./workspace-redesign.module.css";

export interface ScheduleContextMenuHandle {
  close: () => void;
  open: (item: ScheduleItem, point: { x: number; y: number }) => void;
}

interface ScheduleContextMenuProps {
  disabled: boolean;
  onDelete: (item: ScheduleItem) => void;
  onEdit: (item: ScheduleItem) => void;
  onToggleCompleted: (item: ScheduleItem) => void;
  onToggleFocus: (item: ScheduleItem) => void;
}

interface MenuContext {
  item: ScheduleItem;
  x: number;
  y: number;
}

export const ScheduleContextMenu = forwardRef<
  ScheduleContextMenuHandle,
  ScheduleContextMenuProps
>(function ScheduleContextMenu(
  {
    disabled,
    onDelete,
    onEdit,
    onToggleCompleted,
    onToggleFocus,
  },
  ref,
): JSX.Element {
  const [context, setContext] = useState<MenuContext | null>(null);
  const popupRef = useRef<HTMLDivElement>(null);

  const close = useCallback(() => {
    setContext(null);
  }, []);

  useImperativeHandle(
    ref,
    () => ({
      close,
      open: (item, point) => {
        setContext({ item, x: point.x, y: point.y });
      },
    }),
    [close],
  );

  useEffect(() => {
    if (context === null) {
      return undefined;
    }

    const closeOnViewportChange = () => {
      close();
    };
    const closeOnEscape = (event: KeyboardEvent) => {
      if (event.key === "Escape") {
        close();
      }
    };
    const closeOnOutsidePointerDown = (event: PointerEvent) => {
      const target = event.target;
      if (
        target instanceof Node &&
        popupRef.current?.contains(target) === true
      ) {
        return;
      }
      close();
    };

    document.addEventListener("pointerdown", closeOnOutsidePointerDown, true);
    window.addEventListener("resize", closeOnViewportChange);
    window.addEventListener("scroll", closeOnViewportChange, true);
    window.addEventListener("keydown", closeOnEscape);
    return () => {
      document.removeEventListener(
        "pointerdown",
        closeOnOutsidePointerDown,
        true,
      );
      window.removeEventListener("resize", closeOnViewportChange);
      window.removeEventListener("scroll", closeOnViewportChange, true);
      window.removeEventListener("keydown", closeOnEscape);
    };
  }, [close, context]);

  const items = useMemo<NonNullable<MenuProps["items"]>>(() => {
    const item = context?.item;
    if (item === undefined) {
      return [];
    }

    const isTask = item.kind !== "record";
    return [
      {
        disabled,
        icon: <Pencil aria-hidden="true" />,
        key: "edit",
        label: "编辑日程",
      },
      // R103-6: completion toggle and focus only apply to tasks, not records.
      ...(isTask
        ? [
            {
              disabled,
              icon: item.completed ? (
                <Circle aria-hidden="true" />
              ) : (
                <CheckCircle2 aria-hidden="true" />
              ),
              key: "toggle-completed",
              label: item.completed ? "标记为未完成" : "标记为完成",
            } as const,
            {
              disabled,
              icon: item.isFocus ? (
                <StarOff aria-hidden="true" />
              ) : (
                <Star aria-hidden="true" />
              ),
              key: "toggle-focus",
              label: item.isFocus ? "取消今日重点" : "设为今日重点",
            } as const,
          ]
        : []),
      { type: "divider" as const },
      {
        danger: true,
        disabled,
        icon: <Trash2 aria-hidden="true" />,
        key: "delete",
        label: "删除日程…",
      },
    ];
  }, [context?.item, disabled]);

  const handleMenuClick = useCallback<NonNullable<MenuProps["onClick"]>>(
    ({ key }) => {
      const item = context?.item;
      if (item === undefined || disabled) {
        return;
      }

      close();
      switch (key) {
        case "edit":
          onEdit(item);
          break;
        case "toggle-completed":
          onToggleCompleted(item);
          break;
        case "toggle-focus":
          onToggleFocus(item);
          break;
        case "delete":
          onDelete(item);
          break;
      }
    },
    [
      close,
      context?.item,
      disabled,
      onDelete,
      onEdit,
      onToggleCompleted,
      onToggleFocus,
    ],
  );

  return (
    <Dropdown
      autoAdjustOverflow
      autoFocus
      classNames={{ root: styles.scheduleContextMenu ?? "" }}
      destroyOnHidden
      getPopupContainer={() => document.body}
      menu={{ items, onClick: handleMenuClick }}
      onOpenChange={(open) => {
        if (!open) {
          close();
        }
      }}
      open={context !== null}
      placement="bottomLeft"
      popupRender={(menu) => (
        <div className={styles.scheduleContextMenuSurface} ref={popupRef}>
          {menu}
        </div>
      )}
      trigger={[]}
    >
      <span
        aria-hidden="true"
        className={styles.scheduleContextMenuAnchor}
        style={{
          left: context?.x ?? 0,
          top: context?.y ?? 0,
        }}
      />
    </Dropdown>
  );
});
