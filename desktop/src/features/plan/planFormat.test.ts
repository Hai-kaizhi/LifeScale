import { describe, expect, it } from "vitest";
import type { PlanDocument } from "../../domain/model";
import {
  appendPlanItem,
  periodFor,
  periodLabel,
  planChecklistItems,
  planDocumentTemplate,
  removeLine,
  reorderPlanItems,
  replacePlanItem,
  toggleCheckboxLine,
  weekRangeLabel,
} from "./planFormat";

describe("v0.5 planFormat", () => {
  it("toggles a checked checkbox back to unchecked (1-based line, indented)", () => {
    const source = "## 计划\n\n  - [x] 写方案\n- [ ] 复审\n";
    expect(toggleCheckboxLine(source, 3)).toBe("## 计划\n\n  - [ ] 写方案\n- [ ] 复审\n");
  });

  it("toggles an unchecked checkbox to checked and keeps CRLF line endings", () => {
    const source = "## 计划\r\n\r\n- [ ] 写方案\r\n";
    expect(toggleCheckboxLine(source, 3)).toBe("## 计划\r\n\r\n- [x] 写方案\r\n");
  });

  it("returns null for out-of-range or non-checkbox lines", () => {
    const source = "- [ ] 唯一项\n";
    expect(toggleCheckboxLine(source, 2)).toBeNull();
    expect(toggleCheckboxLine(source, 0)).toBeNull();
    expect(toggleCheckboxLine("纯文本行\n", 1)).toBeNull();
  });

  it("removes a line and keeps the rest", () => {
    const source = "- [ ] 一\n- [x] 二\n- [ ] 三\n";
    expect(removeLine(source, 2)).toBe("- [ ] 一\n- [ ] 三\n");
    expect(removeLine(source, 5)).toBeNull();
  });

  it("replaces an item's text and kind while keeping the checked state", () => {
    const source = "- [x] [任务] 旧内容\n";
    expect(replacePlanItem(source, 1, "record", " 新内容 ")).toBe("- [x] [记录] 新内容\n");
    expect(replacePlanItem(source, 2, "task", "越界")).toBeNull();
    expect(replacePlanItem("纯文本\n", 1, "task", "不是复选框")).toBeNull();
    // CRLF 行尾保留
    expect(replacePlanItem("- [ ] [任务] 旧\r\n", 1, "task", "新")).toBe("- [ ] [任务] 新\r\n");
  });

  it("derives ISO week identity across the calendar-year boundary", () => {
    expect(periodFor("week", "2024-12-30")).toEqual({ kind: "week", key: "2025-W01" });
    expect(periodFor("month", "2026-08-12").key).toBe("2026-08");
    expect(periodFor("year", "2026-08-12").key).toBe("2026");
  });

  it("formats week ranges within and across months", () => {
    expect(weekRangeLabel("2026-W33")).toBe("8月10日–16日");
    expect(weekRangeLabel("2026-W36")).toBe("8月31日–9月6日");
  });

  it("formats period labels for week, month and year", () => {
    expect(periodLabel({ kind: "week", key: "2026-W33" })).toBe("2026年第33周 · 8月10日–16日");
    expect(periodLabel({ kind: "month", key: "2026-08" })).toBe("2026年8月");
    expect(periodLabel({ kind: "year", key: "2026" })).toBe("2026年");
  });

  it("creates a skeleton document with the 计划 section", () => {
    expect(planDocumentTemplate({ kind: "week", key: "2026-W33" })).toBe(
      "# 2026-W33 本周计划\n\n## 计划\n",
    );
  });

  it("appends a plain item to an existing document", () => {
    const source = "# 2026-W33 本周计划\n\n## 计划\n\n- [ ] 旧条目\n";
    expect(appendPlanItem({ kind: "week", key: "2026-W33" }, source, "task", " 新条目 ")).toBe(
      "# 2026-W33 本周计划\n\n## 计划\n\n- [ ] 旧条目\n- [ ] [任务] 新条目\n",
    );
  });

  it("creates the skeleton when appending to an empty document", () => {
    expect(appendPlanItem({ kind: "month", key: "2026-08" }, "", "task", "完成月报")).toBe(
      "# 2026-08 本月计划\n\n## 计划\n- [ ] [任务] 完成月报\n",
    );
  });

  it("parses checklist items with and without kind prefixes", () => {
    const source = [
      "- [x] [任务] 完成需求分析",
      "- [ ] [记录] 整理了会议纪要",
      "- [ ] 没有前缀的条目",
    ].join("\n");
    const document: PlanDocument = {
      path: "计划/周/2026-W33.md",
      period: { kind: "week", key: "2026-W33" },
      source,
      headings: [],
      checkboxes: [
        { checked: true, text: "[任务] 完成需求分析", lineNumber: 1, heading: null },
        { checked: false, text: "[记录] 整理了会议纪要", lineNumber: 2, heading: null },
        { checked: false, text: "没有前缀的条目", lineNumber: 3, heading: null },
      ],
      links: [],
    };

    const items = planChecklistItems(document);
    expect(items).toEqual([
      { lineNumber: 1, checked: true, text: "完成需求分析", kind: "task" },
      { lineNumber: 2, checked: false, text: "整理了会议纪要", kind: "record" },
      { lineNumber: 3, checked: false, text: "没有前缀的条目", kind: null },
    ]);
  });

  it("hides empty-text items left by the legacy template", () => {
    const document: PlanDocument = {
      path: "计划/月/2026-08.md",
      period: { kind: "month", key: "2026-08" },
      source: "## 目标\n\n- [ ] \n\n- [ ] 有效条目\n",
      headings: [],
      checkboxes: [
        { checked: false, text: "", lineNumber: 3, heading: null },
        { checked: false, text: "有效条目", lineNumber: 5, heading: null },
      ],
      links: [],
    };
    const items = planChecklistItems(document);
    expect(items).toHaveLength(1);
    expect(items[0]?.text).toBe("有效条目");
  });

  it("reorders checkbox lines while keeping other lines in place", () => {
    const source = [
      "# 2026-W33 本周计划",
      "",
      "## 计划",
      "",
      "- [x] 第一项",
      "- [ ] 第二项",
      "",
      "一段说明。",
      "",
      "- [ ] [记录] 第三项",
    ].join("\n");
    // 原复选框行号：5、6、10 → 新顺序：10、5、6（把第三项挪到最前）
    const next = reorderPlanItems(source, [10, 5, 6]);
    expect(next).toBe(
      [
        "# 2026-W33 本周计划",
        "",
        "## 计划",
        "",
        "- [ ] [记录] 第三项",
        "- [x] 第一项",
        "",
        "一段说明。",
        "",
        "- [ ] 第二项",
      ].join("\n"),
    );
  });

  it("rejects reorder input that is not the full checkbox set", () => {
    const source = "- [x] 甲\n- [ ] 乙\n";
    expect(reorderPlanItems(source, [1])).toBeNull();
    expect(reorderPlanItems(source, [1, 1])).toBeNull();
    expect(reorderPlanItems(source, [1, 2, 3])).toBeNull();
    expect(reorderPlanItems(source, [1, 2])).toBe("- [x] 甲\n- [ ] 乙\n");
  });
});
