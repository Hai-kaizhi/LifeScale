import { beforeEach, describe, expect, it, vi } from "vitest";
import { clearSession, getCurrentUser, saveSession, subscribeSession, updateCurrentUser } from "./sessionStore";
import type { UserinfoResponse } from "../../domain/model";

const user = (nickname: string): UserinfoResponse => ({
  userCode: "7jPeaa9R",
  email: "user@example.com",
  phone: "13812345678",
  phoneVerified: false,
  nickname,
  status: "ACTIVE",
});

describe("sessionStore profile reconciliation", () => {
  beforeEach(() => window.localStorage.clear());

  it("replaces stale cached nickname without changing tokens", () => {
    saveSession({ accessToken: "access", refreshToken: "refresh", user: user("LifeScale用户1") });
    const listener = vi.fn();
    const unsubscribe = subscribeSession(listener);

    updateCurrentUser(user("LifeScale用户2"));

    expect(getCurrentUser()?.nickname).toBe("LifeScale用户2");
    expect(listener).toHaveBeenCalledWith(expect.objectContaining({
      accessToken: "access", refreshToken: "refresh",
      user: expect.objectContaining({ nickname: "LifeScale用户2" }),
    }));
    unsubscribe();
  });

  it("does not write user info when no access token exists", () => {
    // 未登录（无令牌）时校准资料不应把 USER_KEY 写回，
    // 否则会形成"有用户资料、无令牌"的半登录僵尸态。
    updateCurrentUser(user("LifeScale用户2"));

    expect(getCurrentUser()).toBeNull();
  });

  it("does not resurrect user info after session is cleared (late profile response)", () => {
    saveSession({ accessToken: "access", refreshToken: "refresh", user: user("LifeScale用户1") });
    // 模拟竞态：/users/me 请求期间令牌被清除（401 刷新失败 / 登出），
    // 晚到的资料回写必须被丢弃，不得恢复 USER_KEY。
    clearSession();

    updateCurrentUser(user("LifeScale用户2"));

    expect(getCurrentUser()).toBeNull();
  });
});
