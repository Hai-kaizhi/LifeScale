import { cleanup, render, screen } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import { App as AntdApp } from "antd";
import type { SyncPort } from "../../domain/ports";
import { DisableSyncModal } from "./DisableSyncModal";

function mockSyncPort(): SyncPort {
  return {
    getVault: vi.fn(),
    analyze: vi.fn(),
    presignUpload: vi.fn(),
    commitObject: vi.fn(),
    presignDownload: vi.fn(),
    commitBaseline: vi.fn(),
    disableSync: vi.fn().mockResolvedValue({ ok: true, value: { status: "PAUSED", cleared: false } }),
  } as unknown as SyncPort;
}

function renderModal(props: Partial<Parameters<typeof DisableSyncModal>[0]> = {}) {
  return render(
    <AntdApp>
      <DisableSyncModal
        open
        syncPort={mockSyncPort()}
        accessToken="token"
        onClose={() => {}}
        onDisabled={() => {}}
        {...props}
      />
    </AntdApp>,
  );
}

describe("DisableSyncModal", () => {
  afterEach(cleanup);

  it("默认选中「仅停止同步」，提交按钮可点", () => {
    renderModal();
    expect(screen.getByText("仅停止同步")).toBeInTheDocument();
    expect(screen.getByText("停止同步")).not.toBeDisabled();
  });

  it("切换到「清除」时，需勾选二次确认才可提交", async () => {
    const user = userEvent.setup();
    renderModal();
    await user.click(screen.getByText("停止并清除云端数据"));
    // 此时确认按钮应禁用（未勾选）—— antd Button 文案在 span 内，需 closest 定位 button
    const confirmBtnDisabled = screen.getByText("确认清除并关闭").closest("button");
    expect(confirmBtnDisabled).toBeDisabled();
    // 勾选二次确认
    await user.click(screen.getByText(/我确认清除云端全部数据/));
    const confirmBtnEnabled = screen.getByText("确认清除并关闭").closest("button");
    expect(confirmBtnEnabled).not.toBeDisabled();
  });

  it("停止同步成功后调用 onDisabled(false)", async () => {
    const user = userEvent.setup();
    const onDisabled = vi.fn();
    renderModal({ onDisabled });
    const btn = screen.getByRole("button", { name: "停止同步" });
    await user.click(btn);
    // onDisabled 应在 disableSync 成功后被调用
    await vi.waitFor(() => expect(onDisabled).toHaveBeenCalledWith(false));
  });
});
