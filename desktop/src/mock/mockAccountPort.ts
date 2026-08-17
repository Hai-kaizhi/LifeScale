import {
  errAccount,
  okAccount,
  type AccountResult,
} from "../domain/errors";
import type {
  AccountErrorCode,
  EmailChangeConfirmRequest,
  EmailChangeRequest,
  LoginRequest,
  LoginResponse,
  PasswordChangeRequest,
  PasswordResetConfirmRequest,
  PasswordResetRequest,
  PasswordResetSentResponse,
  PhoneUpdateRequest,
  ProfileUpdateRequest,
  RefreshRequest,
  RefreshResponse,
  RegisterRequest,
  RegisterResponse,
  SendCodeRequest,
  SendCodeResponse,
  SessionItem,
  UserinfoResponse,
} from "../domain/model";
import type { AccountPort } from "../domain/ports";

const MOCK_LATENCY_MS = 220;

/**
 * Magic verification code the mock accepts as "correct". Any other value is
 * treated as a wrong code (40903) so tests can drive the failure path without
 * extra setup. The value is stable so the registration page can complete a
 * full happy-path flow in the mock.
 */
export const MOCK_VALID_CODE = "123456";

/** Backend error messages surfaced verbatim to the UI through `AccountError`. */
const ERROR_MESSAGES: Record<AccountErrorCode, string> = {
  40002: "提交的字段不合法，请检查邮箱、手机号或密码格式。",
  40101: "账号或密码错误",
  40102: "访问令牌无效",
  40103: "访问令牌已过期",
  40901: "该邮箱已注册，请直接登录。",
  40902: "内测码无效或已不可用。",
  40903: "邮箱验证失败，验证码可能已过期，请重新获取。",
  40904: "验证码发送过频，请稍后再试。",
  40905: "验证邮件发送失败，请稍后重试。",
  40908: "账号已锁定，请稍后重试",
  40909: "账号已禁用，请联系管理员",
  40910: "新密码不能与当前密码相同",
  40911: "重置链接已失效，请重新申请",
  40912: "原密码错误，密码未修改",
  40920: "该手机号已绑定其他账号",
};

function delay(): Promise<void> {
  return new Promise((resolve) => {
    window.setTimeout(resolve, MOCK_LATENCY_MS);
  });
}

/**
 * Deterministic rules the mock uses to trigger each backend error code:
 * - email containing `registered`      → 40901 邮箱已注册
 * - betaCode === `INVALID`             → 40902 内测码无效
 * - code !== `123456` (in register)    → 40903 验证码错
 * - email containing `ratelimit`       → 40904 限频
 * - email containing `mailfail`        → 40905 邮件失败
 *
 * Everything else returns success with a fixed fake token + user, so the
 * happy path is fully exercisable without a running backend.
 */
function ruleBasedError(
  email: string,
  betaCode: string,
  scope: "send" | "register",
  code: string | null,
): AccountErrorCode | null {
  if (email.toLowerCase().includes("registered")) {
    return 40901;
  }
  if (betaCode === "INVALID") {
    return 40902;
  }
  if (scope === "send") {
    if (email.toLowerCase().includes("ratelimit")) {
      return 40904;
    }
    if (email.toLowerCase().includes("mailfail")) {
      return 40905;
    }
    return null;
  }
  if (code !== null && code !== MOCK_VALID_CODE) {
    return 40903;
  }
  return null;
}

/**
 * Mock `AccountPort` for browser dev and the `?mockScenario=` demos. Mirrors
 * the backend's `{code, message, data}` envelope by returning a typed
 * `AccountResult`, including each documented error code. No network is
 * touched — the whole flow runs against fixed rules.
 */
export class MockAccountPort implements AccountPort {
  async sendRegisterCode(
    req: SendCodeRequest,
  ): Promise<AccountResult<SendCodeResponse>> {
    await delay();
    const code = ruleBasedError(req.email, req.betaCode, "send", null);
    if (code !== null) {
      return errAccount<SendCodeResponse>({
        code,
        message: ERROR_MESSAGES[code],
      });
    }
    return okAccount<SendCodeResponse>({ expireIn: 600 });
  }

  async register(
    req: RegisterRequest,
  ): Promise<AccountResult<RegisterResponse>> {
    await delay();
    const code = ruleBasedError(
      req.email,
      req.betaCode,
      "register",
      req.code,
    );
    if (code !== null) {
      return errAccount<RegisterResponse>({
        code,
        message: ERROR_MESSAGES[code],
      });
    }
    const user: UserinfoResponse = {
      userCode: `mock-${req.email.toLowerCase()}`,
      email: req.email,
      phone: req.phone,
      phoneVerified: false,
      nickname: req.email.split("@")[0] ?? "LifeScale 用户",
      status: "active",
    };
    return okAccount<RegisterResponse>({
      accessToken: `mock-access-${Math.random().toString(36).slice(2)}`,
      refreshToken: `mock-refresh-${Math.random().toString(36).slice(2)}`,
      refreshTokenTtl: 2_592_000,
      tokenType: "Bearer",
      user,
    });
  }

  // ===== v0.3.1 登录/刷新/退出/密码（mock 行为，便于离线演示）=====

  async login(req: LoginRequest): Promise<AccountResult<LoginResponse>> {
    await delay();
    if (req.password.toLowerCase().includes("wrong")) {
      return errAccount<LoginResponse>({
        code: 40101,
        message: ERROR_MESSAGES[40101],
      });
    }
    const isPhone = /^\+?\d{7,}$/.test(req.identifier);
    const user: UserinfoResponse = {
      userCode: `mock-${req.identifier.toLowerCase()}`,
      email: isPhone ? "mobile-user@example.com" : req.identifier,
      phone: isPhone ? req.identifier : "+8613800000000",
      phoneVerified: false,
      nickname: isPhone ? "手机用户" : (req.identifier.split("@")[0] ?? "LifeScale 用户"),
      status: "active",
    };
    return okAccount<LoginResponse>({
      accessToken: `mock-access-${Math.random().toString(36).slice(2)}`,
      refreshToken: `mock-refresh-${Math.random().toString(36).slice(2)}`,
      refreshTokenTtl: 2_592_000,
      tokenType: "Bearer",
      user,
    });
  }

  async refresh(req: RefreshRequest): Promise<AccountResult<RefreshResponse>> {
    await delay();
    if (req.refreshToken.includes("replay")) {
      return errAccount<RefreshResponse>({
        code: 40101,
        message: "登录状态已失效，请重新登录",
      });
    }
    return okAccount<RefreshResponse>({
      accessToken: `mock-access-${Math.random().toString(36).slice(2)}`,
      refreshToken: `mock-refresh-${Math.random().toString(36).slice(2)}`,
      refreshTokenTtl: 2_592_000,
      tokenType: "Bearer",
    });
  }

  async logout(): Promise<AccountResult<undefined>> {
    await delay();
    return okAccount<undefined>(undefined);
  }

  async requestPasswordReset(
    req: PasswordResetRequest,
  ): Promise<AccountResult<PasswordResetSentResponse>> {
    void req;
    await delay();
    // 防账号枚举：统一返回相同结果
    return okAccount<PasswordResetSentResponse>({
      expireIn: 600,
      message:
        "若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。",
    });
  }

  async confirmPasswordReset(
    req: PasswordResetConfirmRequest,
  ): Promise<AccountResult<undefined>> {
    await delay();
    if (req.resetToken === "INVALID" || req.resetToken.length < 8) {
      return errAccount<undefined>({
        code: 40911,
        message: ERROR_MESSAGES[40911],
      });
    }
    return okAccount<undefined>(undefined);
  }

  async changePassword(
    _accessToken: string,
    req: PasswordChangeRequest,
  ): Promise<AccountResult<undefined>> {
    void _accessToken;
    await delay();
    if (req.oldPassword.toLowerCase().includes("wrong")) {
      return errAccount<undefined>({
        code: 40912,
        message: ERROR_MESSAGES[40912],
      });
    }
    if (req.oldPassword === req.newPassword) {
      return errAccount<undefined>({
        code: 40910,
        message: ERROR_MESSAGES[40910],
      });
    }
    return okAccount<undefined>(undefined);
  }

  async getCurrentUser(
    _accessToken: string,
  ): Promise<AccountResult<UserinfoResponse>> {
    void _accessToken;
    await delay();
    return okAccount<UserinfoResponse>({
      userCode: "mock-current",
      email: "current@example.com",
      phone: "",
      phoneVerified: false,
      nickname: "LifeScale 用户",
      status: "active",
    });
  }

  // ===== v0.3.2 资料/手机号/会话（mock 占位）=====

  async updateProfile(
    _accessToken: string,
    req: ProfileUpdateRequest,
  ): Promise<AccountResult<UserinfoResponse>> {
    await delay();
    return okAccount<UserinfoResponse>({
      userCode: "mock-current",
      email: "current@example.com",
      phone: "",
      phoneVerified: false,
      nickname: req.nickname ?? "LifeScale 用户",
      status: "active",
    });
  }

  async requestEmailChange(
    _accessToken: string,
    _req: EmailChangeRequest,
  ): Promise<AccountResult<number>> {
    void _accessToken;
    void _req;
    await delay();
    return okAccount<number>(600);
  }

  async confirmEmailChange(
    _accessToken: string,
    req: EmailChangeConfirmRequest,
  ): Promise<AccountResult<UserinfoResponse>> {
    await delay();
    if (req.code !== MOCK_VALID_CODE) {
      return errAccount<UserinfoResponse>({ code: 40903, message: "验证码错误" });
    }
    return okAccount<UserinfoResponse>({
      userCode: "mock-current",
      email: req.newEmail,
      phone: "",
      phoneVerified: false,
      nickname: "LifeScale 用户",
      status: "active",
    });
  }

  async updatePhone(
    _accessToken: string,
    req: PhoneUpdateRequest,
  ): Promise<AccountResult<UserinfoResponse>> {
    void _accessToken;
    await delay();
    return okAccount<UserinfoResponse>({
      userCode: "mock-current",
      email: "current@example.com",
      phone: req.phone,
      phoneVerified: false,
      nickname: "LifeScale 用户",
      status: "active",
    });
  }

  async listSessions(
    _accessToken: string,
  ): Promise<AccountResult<SessionItem[]>> {
    void _accessToken;
    await delay();
    return okAccount<SessionItem[]>([
      {
        jti: "mock-current-jti",
        deviceId: "当前设备",
        platform: "DESKTOP",
        clientIp: "127.0.0.1",
        status: "ACTIVE",
        gmtActive: new Date().toISOString(),
        gmtCreate: new Date().toISOString(),
        isCurrent: true,
      },
      {
        jti: "mock-other-jti",
        deviceId: "Android 设备",
        platform: "ANDROID",
        clientIp: "192.168.1.5",
        status: "ACTIVE",
        gmtActive: new Date().toISOString(),
        gmtCreate: new Date().toISOString(),
        isCurrent: false,
      },
    ]);
  }

  async revokeSession(
    _accessToken: string,
    _jti: string,
  ): Promise<AccountResult<undefined>> {
    void _accessToken;
    void _jti;
    await delay();
    return okAccount<undefined>(undefined);
  }

  async revokeOtherSessions(
    _accessToken: string,
  ): Promise<AccountResult<number>> {
    void _accessToken;
    await delay();
    return okAccount<number>(1);
  }

  /** 注销账号（v0.4.1 R-154 mock 桩）。 */
  async deleteAccount(_accessToken: string): Promise<AccountResult<undefined>> {
    void _accessToken;
    await delay();
    return okAccount<undefined>(undefined);
  }
}
