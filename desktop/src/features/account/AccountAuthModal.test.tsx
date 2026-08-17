import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { App as AntdApp } from "antd";
import { afterEach, describe, expect, it, vi } from "vitest";
import { MockAccountPort } from "../../mock/mockAccountPort";
import { AppConfigProvider } from "../../shared/antdSetup";
import { AccountAuthModal } from "./AccountAuthModal";

describe("AccountAuthModal", () => {
  afterEach(() => {
    window.localStorage.clear();
  });

  it("uses one identifier field and sends a phone password login", async () => {
    const account = new MockAccountPort();
    const login = vi.spyOn(account, "login");
    const onClose = vi.fn();
    const user = userEvent.setup();

    render(
      <AppConfigProvider>
        <AntdApp>
          <AccountAuthModal
            accountPort={account}
            onClose={onClose}
            onForgotPassword={vi.fn()}
            open
          />
        </AntdApp>
      </AppConfigProvider>,
    );

    await user.type(screen.getByLabelText("邮箱或手机号"), "13800000000");
    await user.type(screen.getByLabelText("密码"), "Password123");
    await user.click(screen.getByRole("button", { name: "登录" }));

    await waitFor(() => {
      expect(login).toHaveBeenCalledWith({
        identifier: "13800000000",
        password: "Password123",
        platform: "DESKTOP",
      });
      expect(onClose).toHaveBeenCalledTimes(1);
    });
    expect(screen.queryByText("首版请使用邮箱登录")).not.toBeInTheDocument();
  });

  it("keeps forgot password next to the login form", async () => {
    const onForgotPassword = vi.fn();
    const user = userEvent.setup();
    render(
      <AppConfigProvider>
        <AntdApp>
          <AccountAuthModal
            accountPort={new MockAccountPort()}
            onClose={vi.fn()}
            onForgotPassword={onForgotPassword}
            open
          />
        </AntdApp>
      </AppConfigProvider>,
    );

    await user.click(screen.getByRole("button", { name: "忘记密码？" }));
    expect(onForgotPassword).toHaveBeenCalledTimes(1);
  });
});
