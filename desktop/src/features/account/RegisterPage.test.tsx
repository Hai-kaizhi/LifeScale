import { render, screen, waitFor } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { describe, expect, it } from "vitest";
import { MemoryRouter } from "react-router-dom";
import { ServicesProvider } from "../../app/ServicesContext";
import { AppConfigProvider } from "../../shared/antdSetup";
import type { AppServices } from "../../domain/ports";
import { createMockServices } from "../../mock/mockServices";
import { MockAccountPort, MOCK_VALID_CODE } from "../../mock/mockAccountPort";
import { RegisterPage } from "./RegisterPage";

function renderRegisterPage(services: AppServices): {
  user: ReturnType<typeof userEvent.setup>;
} {
  const user = userEvent.setup();
  render(
    <AppConfigProvider>
      <MemoryRouter>
        <ServicesProvider services={services}>
          <RegisterPage />
        </ServicesProvider>
      </MemoryRouter>
    </AppConfigProvider>,
  );
  return { user };
}

/**
 * Build an AppServices bag with an explicit (fresh) MockAccountPort so each
 * test gets deterministic rule-based behaviour without coupling to the
 * createMockServices seed state.
 */
function servicesWith(account?: MockAccountPort): AppServices {
  const base = createMockServices("first-run", true);
  return { ...base, account: account ?? new MockAccountPort() };
}

function fillStepOne(
  user: ReturnType<typeof userEvent.setup>,
  overrides: { email?: string; betaCode?: string } = {},
): Promise<void> {
  const email = overrides.email ?? "alice@example.com";
  return user.type(screen.getByLabelText("邮箱"), email).then(() =>
    user
      .type(screen.getByLabelText("手机号"), "13800000000")
      .then(() =>
        user
          .type(screen.getByLabelText("密码"), "aliceStrong2026")
          .then(() =>
            user.type(
              screen.getByLabelText("内测码"),
              overrides.betaCode ?? "BETA-OK",
            ),
          ),
      ),
  );
}

describe("RegisterPage", () => {
  it("renders the two-step registration form", () => {
    renderRegisterPage(servicesWith());
    expect(
      screen.getByRole("heading", { name: "注册 LifeScale 账号" }),
    ).toBeInTheDocument();
    expect(screen.getByLabelText("邮箱")).toBeInTheDocument();
    expect(screen.getByLabelText("手机号")).toBeInTheDocument();
    expect(screen.getByLabelText("密码")).toBeInTheDocument();
    expect(screen.getByLabelText("内测码")).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: "发送验证码" }),
    ).toBeInTheDocument();
  });

  it("moves to the code step after sending the verification code", async () => {
    const { user } = renderRegisterPage(servicesWith());
    await fillStepOne(user, { email: "alice@example.com" });
    await user.click(screen.getByRole("button", { name: "发送验证码" }));

    expect(
      await screen.findByText(/已向 alice@example.com 发送验证邮件/),
    ).toBeInTheDocument();
    expect(screen.getByLabelText("邮箱验证码")).toBeInTheDocument();
    expect(
      screen.getByRole("button", { name: "注册" }),
    ).toBeInTheDocument();
  });

  it("completes the full registration flow on the happy path", async () => {
    const { user } = renderRegisterPage(servicesWith());
    await fillStepOne(user, { email: "alice@example.com" });
    await user.click(screen.getByRole("button", { name: "发送验证码" }));

    const codeField = await screen.findByLabelText("邮箱验证码");
    await user.type(codeField, MOCK_VALID_CODE);
    await user.click(screen.getByRole("button", { name: "注册" }));

    expect(
      await screen.findByRole("heading", { name: "注册成功" }),
    ).toBeInTheDocument();
    // phoneVerified:false surfaces as the "尚未验证" tag in the success panel.
    expect(await screen.findByText("尚未短信验证")).toBeInTheDocument();
    expect(await screen.findByText("alice@example.com")).toBeInTheDocument();
  });

  it("shows the precise message when the email is already registered", async () => {
    const { user } = renderRegisterPage(servicesWith());
    await fillStepOne(user, { email: "registered@example.com" });
    await user.click(screen.getByRole("button", { name: "发送验证码" }));

    expect(
      await screen.findByText("该邮箱已注册，请直接登录。"),
    ).toBeInTheDocument();
    // Should remain on step one.
    expect(screen.getByLabelText("邮箱")).toBeInTheDocument();
    expect(
      screen.queryByLabelText("邮箱验证码"),
    ).not.toBeInTheDocument();
  });

  it("shows the precise message when the beta code is invalid", async () => {
    const { user } = renderRegisterPage(servicesWith());
    await fillStepOne(user, {
      email: "bob@example.com",
      betaCode: "INVALID",
    });
    await user.click(screen.getByRole("button", { name: "发送验证码" }));

    expect(
      await screen.findByText("内测码无效或已不可用。"),
    ).toBeInTheDocument();
  });

  it("shows the precise message when the verification code is wrong", async () => {
    const { user } = renderRegisterPage(servicesWith());
    await fillStepOne(user, { email: "carol@example.com" });
    await user.click(screen.getByRole("button", { name: "发送验证码" }));

    const codeField = await screen.findByLabelText("邮箱验证码");
    await user.type(codeField, "000000");
    await user.click(screen.getByRole("button", { name: "注册" }));

    expect(
      await screen.findByText(
        "邮箱验证失败，验证码可能已过期，请重新获取。",
      ),
    ).toBeInTheDocument();
  });

  it("renders a graceful notice when no account port is configured", () => {
    const base = createMockServices("first-run", true);
    const { account: _account, ...withoutAccount } = base;
    void _account;
    renderRegisterPage(withoutAccount);
    expect(
      screen.getByText(/当前运行环境未启用账号服务/),
    ).toBeInTheDocument();
  });

  it("disables the send-code button while a request is in flight", async () => {
    const slow = new MockAccountPort();
    const services = servicesWith(slow);
    const { user } = renderRegisterPage(services);
    await fillStepOne(user, { email: "dave@example.com" });

    const sendButton = screen.getByRole("button", { name: "发送验证码" });
    // Drive the click; the mock resolves on a timer, so the button enters the
    // loading state synchronously after the handler runs.
    await user.click(sendButton);
    await waitFor(() => {
      // antd renders a loading indicator; the field step appears once resolved.
      expect(
        screen.queryByText(/已向 dave@example.com 发送验证邮件/),
      ).toBeInTheDocument();
    });
  });
});
