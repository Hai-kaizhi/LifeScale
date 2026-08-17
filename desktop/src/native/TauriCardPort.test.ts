import { beforeEach, describe, expect, it, vi } from "vitest";

const invokeMock = vi.fn<(command: string, args?: unknown) => unknown>();
vi.mock("@tauri-apps/api/core", () => ({
  invoke: (command: string, args?: unknown) => invokeMock(command, args),
}));

import { TauriCardPort } from "./TauriCardPort";

describe("TauriCardPort", () => {
  beforeEach(() => invokeMock.mockReset());

  it("openOriginal forwards the artifact path and returns the message", async () => {
    invokeMock.mockResolvedValueOnce("已在系统默认编辑器中打开 我的记录/每日卡片/x.md");
    const port = new TauriCardPort();
    const result = await port.openOriginal("我的记录/每日卡片/2026/07/2026-07-25.md");
    expect(invokeMock).toHaveBeenCalledWith("open_original_cmd", {
      artifactPath: "我的记录/每日卡片/2026/07/2026-07-25.md",
    });
    expect(result.ok).toBe(true);
    if (result.ok) {
      expect(result.value).toContain("已");
    }
  });

  it("translates a hard native rejection into err", async () => {
    invokeMock.mockRejectedValueOnce({
      code: "card_missing",
      title: "t",
      message: "m",
      nextAction: "a",
      retryable: false,
    });
    const port = new TauriCardPort();
    const result = await port.openOriginal("我的记录/每日卡片/2026/07/2026-07-25.md");
    expect(result.ok).toBe(false);
    if (!result.ok) {
      expect(result.error.code).toBe("card_missing");
    }
  });
});
