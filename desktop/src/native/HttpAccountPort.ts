import {
  errAccount,
  okAccount,
  type AccountResult,
} from "../domain/errors";
import type {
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

/**
 * Dev backend base URL. The desktop shell talks to the local lifescale-backend
 * HTTP server; in dev this is `http://localhost:18080`. In a packaged build the
 * value can be overridden via `VITE_LIFESCALE_API_BASE` baked at build time.
 */
const DEFAULT_API_BASE = "http://localhost:18080";
const DESKTOP_PLATFORM = "DESKTOP";
const AUTH_FAILURE_CODES = new Set([40101, 40102, 40103]);

export interface HttpAccountSessionStore {
  getSession(): { accessToken: string; refreshToken: string } | null;
  updateTokens(accessToken: string, refreshToken: string): void;
  clearSession(): void;
}

export interface HttpAccountPortOptions {
  baseUrl?: string;
  getDeviceId?: () => Promise<string | undefined>;
  sessionStore?: HttpAccountSessionStore;
}

function resolveApiBase(): string {
  const injected = import.meta.env.VITE_LIFESCALE_API_BASE as
    | string
    | undefined;
  if (typeof injected === "string" && injected.length > 0) {
    return injected;
  }
  return DEFAULT_API_BASE;
}

/** Normalised envelope returned by every backend endpoint. */
interface ApiEnvelope<T> {
  code: number;
  message: string;
  data: T | null;
}

/**
 * 原始请求的内部结果：业务码 + AccountResult（成功/失败二选一）。
 * 成功时携带 data（可能为 null，对应 void 接口如退出/重置确认）。
 */
interface RawOutcome<T> {
  code: number;
  result: AccountResult<T>;
}

/**
 * Production `AccountPort` adapter. Talks to the remote lifescale-backend over
 * HTTP `fetch`. The backend always answers with `{code, message, data}`; a
 * non-zero `code` is projected into an `AccountError` so the UI can map precise
 * numeric codes onto Chinese messages. Network failures also surface as an
 * `AccountError` (generic code) so the page degrades gracefully.
 *
 * v0.3.1 扩展：登录/刷新/退出/密码重置/修改/当前用户；受保护接口注入
 * `Authorization: Bearer`。本地能力与账号解耦：网络失败只返回错误，不影响本地仓库。
 */
export class HttpAccountPort implements AccountPort {
  private readonly baseUrl: string;
  private readonly getDeviceId: (() => Promise<string | undefined>) | undefined;
  private readonly sessionStore: HttpAccountSessionStore | undefined;
  private refreshInFlight: Promise<string | null> | null = null;

  constructor(options?: string | HttpAccountPortOptions) {
    const normalized = typeof options === "string" ? { baseUrl: options } : options;
    this.baseUrl = normalized?.baseUrl ?? resolveApiBase();
    this.getDeviceId = normalized?.getDeviceId;
    this.sessionStore = normalized?.sessionStore;
  }

  async sendRegisterCode(
    req: SendCodeRequest,
  ): Promise<AccountResult<SendCodeResponse>> {
    return this.postJson<SendCodeResponse>("/auth/register/send-code", req);
  }

  async register(
    req: RegisterRequest,
  ): Promise<AccountResult<RegisterResponse>> {
    return this.postJson<RegisterResponse>("/auth/register", await this.withDevice(req));
  }

  async login(req: LoginRequest): Promise<AccountResult<LoginResponse>> {
    return this.postJson<LoginResponse>("/auth/login", await this.withDevice(req));
  }

  async refresh(req: RefreshRequest): Promise<AccountResult<RefreshResponse>> {
    return this.postJson<RefreshResponse>("/auth/refresh", await this.withDevice(req));
  }

  async logout(accessToken: string): Promise<AccountResult<undefined>> {
    return this.authedRequest<undefined>("/auth/logout", "POST", accessToken, null);
  }

  async requestPasswordReset(
    req: PasswordResetRequest,
  ): Promise<AccountResult<PasswordResetSentResponse>> {
    return this.postJson<PasswordResetSentResponse>(
      "/auth/password/reset/request",
      req,
    );
  }

  async confirmPasswordReset(
    req: PasswordResetConfirmRequest,
  ): Promise<AccountResult<undefined>> {
    return this.postJson<undefined>("/auth/password/reset", req);
  }

  async changePassword(
    accessToken: string,
    req: PasswordChangeRequest,
  ): Promise<AccountResult<undefined>> {
    return this.authedRequest<undefined>(
      "/auth/password/change",
      "POST",
      accessToken,
      req,
    );
  }

  async getCurrentUser(
    accessToken: string,
  ): Promise<AccountResult<UserinfoResponse>> {
    return this.authedRequest<UserinfoResponse>(
      "/users/me",
      "GET",
      accessToken,
      null,
    );
  }

  // ===== v0.3.2 资料/手机号/会话 =====

  async updateProfile(
    accessToken: string,
    req: ProfileUpdateRequest,
  ): Promise<AccountResult<UserinfoResponse>> {
    return this.authedRequest<UserinfoResponse>(
      "/users/me/profile",
      "POST",
      accessToken,
      req,
    );
  }

  async requestEmailChange(
    accessToken: string,
    req: EmailChangeRequest,
  ): Promise<AccountResult<number>> {
    return this.authedRequest<number>(
      "/users/me/email-change/request",
      "POST",
      accessToken,
      req,
    );
  }

  async confirmEmailChange(
    accessToken: string,
    req: EmailChangeConfirmRequest,
  ): Promise<AccountResult<UserinfoResponse>> {
    return this.authedRequest<UserinfoResponse>(
      "/users/me/email-change/confirm",
      "POST",
      accessToken,
      req,
    );
  }

  async updatePhone(
    accessToken: string,
    req: PhoneUpdateRequest,
  ): Promise<AccountResult<UserinfoResponse>> {
    return this.authedRequest<UserinfoResponse>(
      "/users/me/phone",
      "POST",
      accessToken,
      req,
    );
  }

  async listSessions(
    accessToken: string,
  ): Promise<AccountResult<SessionItem[]>> {
    return this.authedRequest<SessionItem[]>(
      "/users/me/sessions",
      "GET",
      accessToken,
      null,
    );
  }

  async revokeSession(
    accessToken: string,
    jti: string,
  ): Promise<AccountResult<undefined>> {
    return this.authedRequest<undefined>(
      `/users/me/sessions/${encodeURIComponent(jti)}/revoke`,
      "POST",
      accessToken,
      null,
    );
  }

  async revokeOtherSessions(
    accessToken: string,
  ): Promise<AccountResult<number>> {
    return this.authedRequest<number>(
      "/users/me/sessions/revoke-others",
      "POST",
      accessToken,
      null,
    );
  }

  /** 注销账号并清除云端数据（v0.4.1 R-154，本地文件保留）。 */
  async deleteAccount(accessToken: string): Promise<AccountResult<undefined>> {
    return this.authedRequest<undefined>(
      "/users/me/delete",
      "POST",
      accessToken,
      null,
    );
  }

  /**
   * 受保护请求：注入 Authorization。当前返回原始结果；401（访问令牌过期）由
   * 上层 sessionStore/组装层负责以刷新令牌轮换重试（避免与 sessionStore 循环依赖）。
   */
  private async authedRequest<T>(
    path: string,
    method: "GET" | "POST",
    accessToken: string,
    body: unknown,
  ): Promise<AccountResult<T>> {
    const outcome = await this.rawRequest<T>(path, method, accessToken, body);
    if (!AUTH_FAILURE_CODES.has(outcome.code) || this.sessionStore === undefined) {
      return outcome.result;
    }

    const latest = this.sessionStore.getSession();
    if (latest === null) {
      return outcome.result;
    }
    const retryToken = latest.accessToken !== accessToken
      ? latest.accessToken
      : await this.refreshAccessToken();
    if (retryToken === null) {
      return errAccount<T>({
        code: 40101,
        message: "登录状态已失效，请重新登录。",
      });
    }
    return (await this.rawRequest<T>(path, method, retryToken, body)).result;
  }

  private async withDevice<T extends { platform?: string; deviceId?: string }>(req: T): Promise<T> {
    const deviceId = req.deviceId ?? await this.getDeviceId?.();
    return {
      ...req,
      platform: req.platform ?? DESKTOP_PLATFORM,
      ...(deviceId === undefined ? {} : { deviceId }),
    };
  }

  private async refreshAccessToken(): Promise<string | null> {
    this.refreshInFlight ??= this.performRefresh().finally(() => {
      this.refreshInFlight = null;
    });
    return this.refreshInFlight;
  }

  private async performRefresh(): Promise<string | null> {
    const session = this.sessionStore?.getSession();
    if (session === null || session === undefined) {
      return null;
    }
    const request = await this.withDevice<RefreshRequest>({ refreshToken: session.refreshToken });
    const outcome = await this.rawRequest<RefreshResponse>(
      "/auth/refresh",
      "POST",
      null,
      request,
    );
    if (!outcome.result.ok) {
      this.sessionStore?.clearSession();
      return null;
    }
    this.sessionStore?.updateTokens(
      outcome.result.value.accessToken,
      outcome.result.value.refreshToken,
    );
    return outcome.result.value.accessToken;
  }

  /** 底层 JSON 请求（无鉴权），返回统一结果。 */
  private async postJson<T>(
    path: string,
    body: unknown,
  ): Promise<AccountResult<T>> {
    const outcome = await this.rawRequest<T>(path, "POST", null, body);
    return outcome.result;
  }

  private async rawRequest<T>(
    path: string,
    method: "GET" | "POST",
    accessToken: string | null,
    body: unknown,
  ): Promise<RawOutcome<T>> {
    const headers: Record<string, string> = {
      "Content-Type": "application/json",
    };
    if (accessToken) {
      headers["Authorization"] = `Bearer ${accessToken}`;
    }
    const serialized =
      body === null || body === undefined ? null : JSON.stringify(body);

    let response: Response;
    try {
      response = await fetch(`${this.baseUrl}${path}`, {
        method,
        headers,
        body: serialized,
      });
    } catch {
      return {
        code: 0,
        result: errAccount<T>({
          code: 0,
          message: "无法连接到 LifeScale 服务，请检查网络后重试。",
        }),
      };
    }

    let envelope: ApiEnvelope<T>;
    try {
      envelope = (await response.json()) as ApiEnvelope<T>;
    } catch {
      return {
        code: 0,
        result: errAccount<T>({
          code: 0,
          message: "服务返回了无法识别的内容，请稍后重试。",
        }),
      };
    }

    // code=0：成功（data 可为 null，对应 void 接口）
    if (envelope.code === 0) {
      return {
        code: 0,
        result: okAccount((envelope.data ?? null) as T),
      };
    }
    return {
      code: envelope.code,
      result: errAccount<T>({
        code: envelope.code,
        message:
          envelope.message.length > 0
            ? envelope.message
            : "请求未完成，请稍后重试。",
      }),
    };
  }
}
