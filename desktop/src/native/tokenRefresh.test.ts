import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

vi.mock("./TauriDeviceIdentity", () => ({
  getInstallDeviceId: vi.fn().mockResolvedValue("device-test"),
}));

import { refreshAccessTokenShared } from "./tokenRefresh";

function createStore() {
  let session: { accessToken: string; refreshToken: string } | null = {
    accessToken: "access-old",
    refreshToken: "refresh-old",
  };
  return {
    getSession: () => session,
    updateTokens: vi.fn((accessToken: string, refreshToken: string) => {
      session = { accessToken, refreshToken };
    }),
    clearSession: vi.fn(() => {
      session = null;
    }),
  };
}

/** handler 返回信封对象，包装成带 json() 的 Response 形状。 */
function mockFetchOnce(handler: () => Promise<{ code: number; data: unknown }>) {
  const fetchMock = vi.fn(async () => ({
    json: async () => await handler(),
  }));
  vi.stubGlobal("fetch", fetchMock);
  return fetchMock;
}

/** 手动控制响应时机的 fetch mock（并发测试用）。 */
function mockFetchDeferred() {
  let resolveEnvelope: (value: { code: number; data: unknown }) => void = () => {};
  let resolveWhenCalled: () => void = () => {};
  const called = new Promise<void>((resolve) => {
    resolveWhenCalled = resolve;
  });
  const fetchMock = vi.fn(() => {
    resolveWhenCalled();
    return new Promise((resolve) => {
      resolveEnvelope = (value) => {
        resolve({ json: async () => value });
      };
    });
  });
  vi.stubGlobal("fetch", fetchMock);
  return {
    fetchMock,
    called,
    respond: (value: { code: number; data: unknown }) => resolveEnvelope(value),
  };
}

describe("refreshAccessTokenShared 全局单飞", () => {
  beforeEach(() => {
    vi.unstubAllGlobals();
    vi.useRealTimers();
  });

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("并发调用只发出一次 /auth/refresh（避免双端口刷新撞重放检测）", async () => {
    const { fetchMock, called, respond } = mockFetchDeferred();
    const store = createStore();

    // 两个"端口"在同一时刻各自触发 401 刷新
    const first = refreshAccessTokenShared(store);
    const second = refreshAccessTokenShared(store);

    // 等 fetch 真正发出后再放行响应
    await called;
    respond({
      code: 0,
      data: { accessToken: "access-new", refreshToken: "refresh-new" },
    });
    const [firstToken, secondToken] = await Promise.all([first, second]);

    expect(fetchMock).toHaveBeenCalledTimes(1);
    const firstCallUrl = (fetchMock.mock.calls as unknown as [string][])
      .at(0)?.[0];
    expect(firstCallUrl).toContain("/auth/refresh");
    expect(firstToken).toBe("access-new");
    expect(secondToken).toBe("access-new");
    expect(store.updateTokens).toHaveBeenCalledTimes(1);
    expect(store.updateTokens).toHaveBeenCalledWith("access-new", "refresh-new");
  });

  it("前一次刷新结束后，下一次 401 会发起新的刷新", async () => {
    const fetchMock = mockFetchOnce(async () => ({
      code: 0,
      data: { accessToken: "access-a", refreshToken: "refresh-a" },
    }));
    const store = createStore();

    const first = await refreshAccessTokenShared(store);
    const second = await refreshAccessTokenShared(store);

    expect(first).toBe("access-a");
    expect(second).toBe("access-a");
    // 第二次调用时会话已被更新，仍会再次刷新（新令牌的主动轮换由调用方决定）
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it("刷新失败（业务码非 0）清除会话并返回 null", async () => {
    mockFetchOnce(async () => ({ code: 40101, data: null }));
    const store = createStore();

    const token = await refreshAccessTokenShared(store);

    expect(token).toBeNull();
    expect(store.clearSession).toHaveBeenCalled();
    expect(store.updateTokens).not.toHaveBeenCalled();
  });

  it("未登录（无会话）直接返回 null，不发请求", async () => {
    const fetchMock = mockFetchOnce(async () => ({ code: 0, data: {} }));
    const store = createStore();
    store.clearSession();

    const token = await refreshAccessTokenShared(store);

    expect(token).toBeNull();
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it("携带 deviceId 与 DESKTOP 平台标识", async () => {
    const fetchMock = mockFetchOnce(async () => ({
      code: 0,
      data: { accessToken: "access-new", refreshToken: "refresh-new" },
    }));
    const store = createStore();

    await refreshAccessTokenShared(store);

    const [, init] = (fetchMock.mock.calls as unknown as [string, RequestInit][])
      .at(0) ?? ["", {}];
    const body = JSON.parse(init.body as string) as Record<string, string>;
    expect(body.platform).toBe("DESKTOP");
    expect(body.deviceId).toBe("device-test");
    expect(body.refreshToken).toBe("refresh-old");
  });
});
