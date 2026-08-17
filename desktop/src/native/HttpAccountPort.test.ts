import { afterEach, describe, expect, it, vi } from "vitest";
import { HttpAccountPort, type HttpAccountSessionStore } from "./HttpAccountPort";

function jsonResponse(code: number, data: unknown = null, message = ""): Response {
  return new Response(JSON.stringify({ code, data, message }), {
    headers: { "Content-Type": "application/json" },
    status: 200,
  });
}

function requestUrl(input: RequestInfo | URL): string {
  if (typeof input === "string") return input;
  return input instanceof URL ? input.toString() : input.url;
}

function sessionStore(): HttpAccountSessionStore & {
  clearSession: ReturnType<typeof vi.fn>;
  updateTokens: ReturnType<typeof vi.fn>;
} {
  return {
    getSession: () => ({ accessToken: "old-access", refreshToken: "refresh-1" }),
    clearSession: vi.fn(),
    updateTokens: vi.fn(),
  };
}

afterEach(() => {
  vi.unstubAllGlobals();
});

describe("HttpAccountPort account session recovery", () => {
  it("adds the stable device ID to login requests", async () => {
    const fetchMock = vi.fn((input: RequestInfo | URL, init?: RequestInit) => {
      void input;
      void init;
      return Promise.resolve(jsonResponse(0, {
        accessToken: "access",
        refreshToken: "refresh",
        refreshTokenTtl: 60,
        tokenType: "Bearer",
        user: {},
      }));
    });
    vi.stubGlobal("fetch", fetchMock);
    const port = new HttpAccountPort({
      baseUrl: "http://test",
      getDeviceId: () => Promise.resolve("install-123"),
    });

    await port.login({ identifier: "user@example.com", password: "secret", platform: "DESKTOP" });

    const init = fetchMock.mock.calls[0]?.[1];
    expect(init).toBeDefined();
    expect(JSON.parse(init?.body as string)).toMatchObject({
      deviceId: "install-123",
      platform: "DESKTOP",
    });
  });

  it("refreshes once and retries concurrent protected requests", async () => {
    const store = sessionStore();
    let refreshCount = 0;
    vi.stubGlobal("fetch", vi.fn((input: RequestInfo | URL, init?: RequestInit) => {
      const url = requestUrl(input);
      if (url.endsWith("/auth/refresh")) {
        refreshCount += 1;
        return Promise.resolve(jsonResponse(0, {
          accessToken: "new-access",
          refreshToken: "refresh-2",
          refreshTokenTtl: 60,
          tokenType: "Bearer",
        }));
      }
      const authorization = (init?.headers as Record<string, string> | undefined)?.Authorization;
      if (authorization === "Bearer old-access") {
        return Promise.resolve(jsonResponse(40103, null, "访问令牌已过期"));
      }
      if (url.endsWith("/users/me/sessions")) return Promise.resolve(jsonResponse(0, []));
      return Promise.resolve(jsonResponse(0, {
        userCode: "u1",
        email: "user@example.com",
        phone: "",
        phoneVerified: false,
        nickname: "User",
        status: "ACTIVE",
      }));
    }));
    const port = new HttpAccountPort({
      baseUrl: "http://test",
      getDeviceId: () => Promise.resolve("install-123"),
      sessionStore: store,
    });

    const [sessions, user] = await Promise.all([
      port.listSessions("old-access"),
      port.getCurrentUser("old-access"),
    ]);

    expect(sessions.ok).toBe(true);
    expect(user.ok).toBe(true);
    expect(refreshCount).toBe(1);
    expect(store.updateTokens).toHaveBeenCalledWith("new-access", "refresh-2");
    expect(store.clearSession).not.toHaveBeenCalled();
  });

  it("clears stale account state when refresh fails", async () => {
    const store = sessionStore();
    vi.stubGlobal("fetch", vi.fn((input: RequestInfo | URL) =>
      Promise.resolve(requestUrl(input).endsWith("/auth/refresh")
        ? jsonResponse(40101, null, "会话已撤销")
        : jsonResponse(40103, null, "访问令牌已过期")),
    ));
    const port = new HttpAccountPort({ baseUrl: "http://test", sessionStore: store });

    const result = await port.listSessions("old-access");

    expect(result).toEqual({
      ok: false,
      error: { code: 40101, message: "登录状态已失效，请重新登录。" },
    });
    expect(store.clearSession).toHaveBeenCalledOnce();
  });
});
