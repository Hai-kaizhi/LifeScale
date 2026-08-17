import { cleanup, render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { App as AntdApp } from "antd";
import { afterEach, describe, expect, it, vi } from "vitest";
import type { SyncPort } from "../../domain/ports";
import type { SyncManifest } from "../../domain/model";
import { CloudFilesSection } from "./CloudFilesSection";

function syncPort(manifest: SyncManifest | null, ok = true): SyncPort {
  return {
    getManifest: vi.fn().mockResolvedValue(
      ok ? { ok: true as const, value: manifest! } : { ok: false as const, error: { code: 500, message: "网络错误" } },
    ),
  } as unknown as SyncPort;
}

const manifestWithFiles: SyncManifest = {
  headRev: 10,
  files: [
    { objectId: "o1", versionNo: 2, path: "b.md", contentHash: "h1", size: 2300, mediaType: "text/markdown", sourceDeviceId: null, updatedAt: null },
    { objectId: "o2", versionNo: 1, path: "a/笔记.md", contentHash: "h2", size: 150, mediaType: "text/markdown", sourceDeviceId: null, updatedAt: new Date(Date.now() - 2 * 3_600_000).toISOString() },
  ],
  directories: ["a/"],
};

function renderSection(port: SyncPort, accessToken: string | null = "token"): void {
  render(
    <AntdApp>
      <CloudFilesSection accessToken={accessToken} syncPort={port} />
    </AntdApp>,
  );
}

describe("CloudFilesSection", () => {
  afterEach(() => cleanup());

  it("renders summary and file rows; folders are collapsed by default", async () => {
    renderSection(syncPort(manifestWithFiles));

    expect(await screen.findByText("云端文件")).toBeInTheDocument();
    await waitFor(() => {
      expect(screen.getByText("2 个文件 · 2.4 KB")).toBeInTheDocument();
    });
    // 根目录：目录 a 折叠显示，根文件 b.md 可见
    expect(await screen.findByText("a")).toBeInTheDocument();
    expect(screen.getByText("b.md")).toBeInTheDocument();
    // 默认折叠：a 目录下的文件不可见
    expect(screen.queryByText("笔记.md")).not.toBeInTheDocument();

    // 点击展开 a 目录后，子文件可见
    await userEvent.click(screen.getByText("a"));
    expect(await screen.findByText("笔记.md")).toBeInTheDocument();
    expect(screen.getByText("150 B · 2小时前")).toBeInTheDocument();
  });

  it("shows the empty state when the cloud has no files", async () => {
    renderSection(syncPort({ headRev: 0, files: [], directories: [] }));

    expect(await screen.findByText("云端还没有文件")).toBeInTheDocument();
    expect(screen.getByText("开启云同步后，知识库文件会自动备份到这里")).toBeInTheDocument();
  });

  it("shows an error state with retry when getManifest fails", async () => {
    const port = syncPort(null, false);
    renderSection(port);

    expect(await screen.findByText("网络错误")).toBeInTheDocument();
    // antd v6 会在中文双字按钮间插入空格（"重 试"）
    const retry = screen.getByText(/重\s*试/);
    await userEvent.click(retry);
    expect(vi.mocked(port.getManifest)).toHaveBeenCalledTimes(2);
  });
});
