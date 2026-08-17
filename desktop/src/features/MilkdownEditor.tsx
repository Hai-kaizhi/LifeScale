import {
  Crepe,
  CrepeFeature,
  type CrepeConfig,
} from "@milkdown/crepe";
import { editorViewCtx } from "@milkdown/kit/core";
import { TextSelection } from "@milkdown/kit/prose/state";
import { replaceAll } from "@milkdown/kit/utils";
import { Milkdown, MilkdownProvider, useEditor } from "@milkdown/react";
import { useEffect, useRef } from "react";
import "@milkdown/crepe/theme/common/style.css";
import "@milkdown/crepe/theme/frame.css";
import styles from "./v011.module.css";

interface MilkdownEditorProps {
  value: string;
  onChange: (value: string) => void;
  onOpenLink?: (href: string) => void;
}

export const CREPE_FEATURE_CONFIGS = {
  [CrepeFeature.BlockEdit]: {
    textGroup: {
      label: "文本",
      text: { label: "正文" },
      h1: { label: "一级标题" },
      h2: { label: "二级标题" },
      h3: { label: "三级标题" },
      h4: null,
      h5: null,
      h6: null,
      quote: { label: "引用" },
      divider: { label: "分割线" },
    },
    listGroup: {
      label: "列表",
      bulletList: { label: "无序列表" },
      orderedList: { label: "有序列表" },
      taskList: { label: "任务列表" },
    },
    advancedGroup: {
      label: "插入",
      image: null,
      codeBlock: { label: "代码块" },
      table: { label: "表格" },
      math: null,
    },
  },
  [CrepeFeature.CodeMirror]: {
    copyText: "复制",
    noResultText: "没有匹配的语言",
    previewLabel: "预览",
    previewLoading: "正在生成预览…",
    previewToggleText: (previewOnlyMode: boolean) =>
      previewOnlyMode ? "编辑" : "隐藏预览",
    searchPlaceholder: "搜索代码语言",
  },
  [CrepeFeature.Cursor]: {
    color: "var(--lifescale-editor-cursor)",
    virtual: true,
    width: 3,
  },
  [CrepeFeature.LinkTooltip]: {
    inputPlaceholder: "粘贴或输入链接…",
  },
  [CrepeFeature.Placeholder]: {
    mode: "block",
    text: "开始记录，或输入 / 插入标题、列表等内容",
  },
} satisfies NonNullable<CrepeConfig["featureConfigs"]>;

function CrepeEditor({
  onChange,
  value,
}: Pick<MilkdownEditorProps, "onChange" | "value">): JSX.Element {
  const onChangeRef = useRef(onChange);
  const crepeRef = useRef<Crepe | null>(null);
  const lastValueRef = useRef(value);
  const applyingExternalRef = useRef(false);
  const composingRef = useRef(false);
  const pendingExternalRef = useRef<string | null>(null);
  const applyExternalRef = useRef<(nextValue: string) => void>(() => undefined);
  onChangeRef.current = onChange;

  useEditor(
    (root) => {
      root.addEventListener("compositionstart", () => {
        composingRef.current = true;
      });
      root.addEventListener("compositionend", () => {
        composingRef.current = false;
        const pending = pendingExternalRef.current;
        if (pending !== null) {
          pendingExternalRef.current = null;
          queueMicrotask(() => {
            applyExternalRef.current(pending);
          });
        }
      });
      const crepe = new Crepe({
        root,
        defaultValue: value,
        features: {
          [CrepeFeature.AI]: false,
          [CrepeFeature.ImageBlock]: false,
          [CrepeFeature.Latex]: false,
        },
        featureConfigs: CREPE_FEATURE_CONFIGS,
      });
      crepe.on((listener) => {
        listener.markdownUpdated((_context, markdown) => {
          lastValueRef.current = markdown;
          if (applyingExternalRef.current) {
            return;
          }
          onChangeRef.current(markdown);
        });
      });
      queueMicrotask(() => {
        crepeRef.current = crepe;
      });
      return crepe;
    },
    [],
  );

  useEffect(() => {
    applyExternalRef.current = (nextValue: string) => {
      const crepe = crepeRef.current;
      if (crepe === null || nextValue === lastValueRef.current) {
        return;
      }
      if (composingRef.current) {
        pendingExternalRef.current = nextValue;
        return;
      }
      applyingExternalRef.current = true;
      crepe.editor.action((context) => {
        const view = context.get(editorViewCtx);
        const { from, to } = view.state.selection;
        const wasFocused = view.hasFocus();
        const scrollContainer = view.dom.closest<HTMLElement>("[data-mode]");
        const scrollTop = scrollContainer?.scrollTop ?? 0;
        replaceAll(nextValue)(context);
        const maxPosition = view.state.doc.content.size;
        const selection = TextSelection.between(
          view.state.doc.resolve(Math.min(from, maxPosition)),
          view.state.doc.resolve(Math.min(to, maxPosition)),
        );
        view.dispatch(
          view.state.tr.setSelection(selection).setMeta("addToHistory", false),
        );
        if (scrollContainer !== null) {
          scrollContainer.scrollTop = scrollTop;
        }
        if (wasFocused) {
          view.focus();
        }
      });
      lastValueRef.current = nextValue;
      queueMicrotask(() => {
        applyingExternalRef.current = false;
      });
    };
    applyExternalRef.current(value);
  }, [value]);

  return <Milkdown />;
}

export default function MilkdownEditor({
  onChange,
  onOpenLink,
  value,
}: MilkdownEditorProps): JSX.Element {
  return (
    <div
      className={styles.milkdownShell}
      onClick={(event) => {
        const link = (event.target as HTMLElement).closest("a");
        const href = link?.getAttribute("href");
        if (href !== null && href !== undefined && /\.md(?:[#?].*)?$/i.test(href)) {
          event.preventDefault();
          onOpenLink?.(href);
        }
      }}
    >
      <MilkdownProvider>
        <CrepeEditor onChange={onChange} value={value} />
      </MilkdownProvider>
    </div>
  );
}
