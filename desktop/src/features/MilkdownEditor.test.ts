import { CrepeFeature } from "@milkdown/crepe";
import { describe, expect, it } from "vitest";
import { CREPE_FEATURE_CONFIGS } from "./MilkdownEditor";

describe("Milkdown editor localization", () => {
  it("uses a Chinese document placeholder and a compact Chinese slash menu", () => {
    expect(CREPE_FEATURE_CONFIGS).toMatchObject({
      [CrepeFeature.Placeholder]: {
        mode: "block",
        text: "开始记录，或输入 / 插入标题、列表等内容",
      },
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
    });
  });

  it("configures high-contrast cursors and Chinese auxiliary prompts", () => {
    expect(CREPE_FEATURE_CONFIGS).toMatchObject({
      [CrepeFeature.Cursor]: {
        color: "var(--lifescale-editor-cursor)",
        virtual: true,
        width: 3,
      },
      [CrepeFeature.LinkTooltip]: {
        inputPlaceholder: "粘贴或输入链接…",
      },
      [CrepeFeature.CodeMirror]: {
        copyText: "复制",
        noResultText: "没有匹配的语言",
        previewLabel: "预览",
        previewLoading: "正在生成预览…",
        searchPlaceholder: "搜索代码语言",
      },
    });
  });
});
