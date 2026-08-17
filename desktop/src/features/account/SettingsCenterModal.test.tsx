import { App as AntdApp } from "antd";
import { render, screen, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { beforeEach, describe, expect, it, vi } from "vitest";
import { okAccount } from "../../domain/errors";
import type { SessionItem, UserinfoResponse, Vault } from "../../domain/model";
import { MockAccountPort } from "../../mock/mockAccountPort";
import { saveSession } from "./sessionStore";
import { SettingsCenterModal } from "./SettingsCenterModal";

const user: UserinfoResponse = {
  userCode: "u-1",
  email: "user@example.com",
  phone: "+8613812345678",
  phoneVerified: false,
  nickname: "旧昵称",
  status: "ACTIVE",
};

const vault: Vault = { id: "v-1", name: "Daily", path: "C:\\Daily" };

function renderSettings(accountPort = new MockAccountPort()) {
  render(
    <AntdApp>
      <SettingsCenterModal
        accountAvailable
        accountPort={accountPort}
        loggedIn
        onChangeVault={vi.fn()}
        onClose={vi.fn()}
        onLogout={vi.fn()}
        onOpenAuth={vi.fn()}
        open
        user={user}
        vault={vault}
      />
    </AntdApp>,
  );
  return accountPort;
}

beforeEach(() => {
  window.localStorage.clear();
  saveSession({ accessToken: "access", refreshToken: "refresh", user });
});

describe("SettingsCenterModal", () => {
  it("places the settings title in the sidebar and edits nickname in place", async () => {
    const account = renderSettings();
    const update = vi.spyOn(account, "updateProfile").mockResolvedValue(okAccount({ ...user, nickname: "新昵称" }));

    expect(screen.getByRole("heading", { name: "设置中心" })).toBeInTheDocument();
    const dialog = screen.getByRole("dialog", { name: "设置中心" });
    expect(dialog).toBeInTheDocument();
    expect(document.querySelector(".ant-modal-container")).toHaveStyle({
      height: "min(600px, calc(100vh - 48px))",
    });

    await userEvent.click(screen.getByRole("button", { name: "个人资料" }));
    expect(screen.queryByText("编辑个人资料")).not.toBeInTheDocument();
    expect(screen.queryByText("修改手机号")).not.toBeInTheDocument();
    await userEvent.click(screen.getByRole("button", { name: "编辑昵称" }));
    const input = screen.getByRole("textbox", { name: "新昵称" });
    await userEvent.clear(input);
    await userEvent.type(input, "  新昵称  ");
    await userEvent.click(screen.getByRole("button", { name: "保存昵称" }));

    expect(update).toHaveBeenCalledWith("access", { nickname: "新昵称" });
    expect(screen.queryByRole("textbox", { name: "新昵称" })).not.toBeInTheDocument();
  });

  it("shows active and historical device records with actions only for active others", async () => {
    const account = new MockAccountPort();
    const records: SessionItem[] = [
      { jti: "current", deviceId: "desktop-abcdef", platform: "DESKTOP", clientIp: null, status: "ACTIVE", gmtActive: "2026-08-09T12:00:00", gmtCreate: "2026-08-08T10:00:00", isCurrent: true },
      { jti: "android", deviceId: "android-123456", platform: "ANDROID", clientIp: null, status: "ACTIVE", gmtActive: "2026-08-09T11:00:00", gmtCreate: "2026-08-07T10:00:00", isCurrent: false },
      { jti: "old", deviceId: null, platform: "DESKTOP", clientIp: null, status: "REVOKED", gmtActive: "2026-08-01T10:00:00", gmtCreate: "2026-08-01T09:00:00", isCurrent: false },
    ];
    vi.spyOn(account, "listSessions").mockResolvedValue(okAccount(records));
    renderSettings(account);

    await userEvent.click(screen.getByRole("button", { name: "登录设备" }));
    expect(await screen.findByText("Windows 桌面端 · ABCDEF")).toBeInTheDocument();
    expect(screen.getByText("Android 设备 · 123456")).toBeInTheDocument();
    expect(screen.getByText("Windows 桌面端 · 旧版记录")).toBeInTheDocument();
    expect(screen.getByText("已退出")).toBeInTheDocument();
    expect(screen.getAllByRole("button", { name: "退出此设备" })).toHaveLength(1);
    expect(within(screen.getByRole("dialog")).queryByText(/IP/)).not.toBeInTheDocument();
  });

  it("renders a retryable error instead of an empty device state", async () => {
    const account = new MockAccountPort();
    vi.spyOn(account, "listSessions").mockResolvedValue({
      ok: false,
      error: { code: 0, message: "网络暂不可用" },
    });
    renderSettings(account);

    await userEvent.click(screen.getByRole("button", { name: "登录设备" }));
    expect(await screen.findByText("登录设备加载失败")).toBeInTheDocument();
    expect(screen.getByText("网络暂不可用")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: /重\s*试/ })).toBeInTheDocument();
    expect(screen.queryByText("暂无登录设备记录")).not.toBeInTheDocument();
  });
});
