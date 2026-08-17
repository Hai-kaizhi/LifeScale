import { cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { SyncPort } from "../../domain/ports";
import type { AnalysisResponse } from "../../domain/model";
import { FirstSyncWizard } from "./FirstSyncWizard";

const mergeAnalysis: AnalysisResponse = {
  summary: { localCount: 3, remoteCount: 3, localOnly: 1, remoteOnly: 1, same: 1, conflict: 1 },
  conflicts: [{ path: "notes/shared.md", localHash: "aaa", remoteHash: "bbb", conflictType: "CONTENT" }],
  suggestedPath: "MERGE",
  options: { upload: true, restore: true, merge: true },
};

const cloudEmptyAnalysis: AnalysisResponse = {
  summary: { localCount: 2, remoteCount: 0, localOnly: 2, remoteOnly: 0, same: 0, conflict: 0 },
  conflicts: [],
  suggestedPath: "UPLOAD",
  options: { upload: true, restore: false, merge: false },
};

function mockSyncPort(analysis: AnalysisResponse): SyncPort {
  return {
    getVault: vi.fn().mockResolvedValue({ ok: true, value: { vaultId: "vlt_1", status: "EMPTY", cursor: "", quotaUsed: 0, quotaLimit: 0 } }),
    analyze: vi.fn().mockResolvedValue({ ok: true, value: analysis }),
    presignUpload: vi.fn(),
    commitObject: vi.fn(),
    presignDownload: vi.fn(),
    commitBaseline: vi.fn().mockResolvedValue({ ok: true, value: undefined }),
  } as unknown as SyncPort;
}

describe("FirstSyncWizard", () => {
  afterEach(cleanup);

  it("renders three path options with recommend tag on suggested path (MERGE)", async () => {
    const user = userEvent.setup();
    const port = mockSyncPort(mergeAnalysis);
    render(
      <FirstSyncWizard
        open
        syncPort={port}
        accessToken="token"
        localEntries={[
          { path: "a.md", contentHash: "x", size: 1, mediaType: "text/markdown", deleted: false },
        ]}
        onClose={() => {}}
        onConfirm={vi.fn()}
      />,
    );

    // 同意并开始分析
    await user.click(screen.getByRole("button", { name: /同意并开始分析/ }));

    await waitFor(() => {
      expect(screen.getByText("合并双方内容")).toBeInTheDocument();
    });

    // 三选项均渲染
    expect(screen.getByText("上传本机仓库")).toBeInTheDocument();
    expect(screen.getByText("从云端恢复")).toBeInTheDocument();
    expect(screen.getByText("合并双方内容")).toBeInTheDocument();

    // 推荐标签出现在 MERGE
    expect(screen.getAllByText("推荐").length).toBeGreaterThan(0);

    // 统计行渲染冲突数
    expect(screen.getByText("冲突")).toBeInTheDocument();
  });

  it("only enables upload when cloud is empty (RESTORE/MERGE disabled)", async () => {
    const user = userEvent.setup();
    const port = mockSyncPort(cloudEmptyAnalysis);
    render(
      <FirstSyncWizard
        open
        syncPort={port}
        accessToken="token"
        localEntries={[]}
        onClose={() => {}}
        onConfirm={vi.fn()}
      />,
    );

    await user.click(screen.getByRole("button", { name: /同意并开始分析/ }));

    await waitFor(() => {
      expect(screen.getByText("上传本机仓库")).toBeInTheDocument();
    });

    // 从云端恢复 / 合并双方内容 应被禁用
    const restoreBtn = screen.getByText("从云端恢复").closest("button");
    const mergeBtn = screen.getByText("合并双方内容").closest("button");
    expect(restoreBtn).toBeDisabled();
    expect(mergeBtn).toBeDisabled();

    // 上传可选
    const uploadBtn = screen.getByText("上传本机仓库").closest("button");
    expect(uploadBtn).not.toBeDisabled();
  });

  it("shows safety notice stating server can read and restore data", async () => {
    const port = mockSyncPort(mergeAnalysis);
    render(
      <FirstSyncWizard
        open
        syncPort={port}
        accessToken="token"
        localEntries={[]}
        onClose={() => {}}
        onConfirm={vi.fn()}
      />,
    );

    // 同意页的安全声明
    expect(screen.getByText(/服务端具备读取和恢复数据的能力/)).toBeInTheDocument();
  });
});
