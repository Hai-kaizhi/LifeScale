import { describe, expect, it } from "vitest";
import { normalizeReviewProgress } from "./model";

describe("normalizeReviewProgress", () => {
  it("keeps free-form content unchanged", () => {
    expect(
      normalizeReviewProgress({
        content: "第一段\n\n第二段",
        completed: true,
      }),
    ).toEqual({
      content: "第一段\n\n第二段",
      completed: true,
    });
  });

  it("converts legacy answers in their original order", () => {
    const review = normalizeReviewProgress({
      answers: [
        { questionId: "value", answer: "完成迁移", skipped: false },
        { questionId: "blocker", answer: null, skipped: true },
        { questionId: "learning", answer: "保留长文", skipped: false },
      ],
      currentIndex: 3,
      completed: true,
    });

    expect(review.completed).toBe(true);
    expect(review.content).toBe(
      "**今天最有价值的事** 完成迁移\n\n**收获** 保留长文",
    );
  });

  it("uses a safe empty draft for malformed data", () => {
    expect(normalizeReviewProgress(null)).toEqual({
      content: "",
      completed: false,
    });
  });
});
