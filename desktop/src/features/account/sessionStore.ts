import type { UserinfoResponse } from "../../domain/model";

/**
 * 桌面端用户端会话存储（v0.3.1）。
 *
 * 持久化 accessToken + refreshToken + 当前用户资料到 localStorage，沿用 v0.3.0 的
 * `lifescale_user_access_token` 命名空间（并新增 refresh token / user key）。
 * 提供轻量的订阅机制，便于登录态变化时刷新设置入口（登录/退出/修改密码）。
 *
 * 安全说明：桌面端令牌存储在浏览器 localStorage（Tauri webview 沙箱内）。
 * 生产加固可迁移到 OS keychain（tauri 规范 A3），但本批次沿用现有命名空间以保持一致。
 */
const ACCESS_TOKEN_KEY = "lifescale_user_access_token";
const REFRESH_TOKEN_KEY = "lifescale_user_refresh_token";
const USER_KEY = "lifescale_user_info";

export interface AccountSession {
  accessToken: string;
  refreshToken: string;
  user: UserinfoResponse;
}

type SessionListener = (session: AccountSession | null) => void;

const listeners = new Set<SessionListener>();

function readString(key: string): string | null {
  try {
    return window.localStorage.getItem(key);
  } catch {
    return null;
  }
}

function writeString(key: string, value: string): void {
  try {
    window.localStorage.setItem(key, value);
  } catch {
    /* localStorage 不可用时静默降级（本地功能不依赖登录态） */
  }
}

function removeKey(key: string): void {
  try {
    window.localStorage.removeItem(key);
  } catch {
    /* ignore */
  }
}

function notify(session: AccountSession | null): void {
  listeners.forEach((fn) => {
    fn(session);
  });
}

/** 保存登录会话（登录/注册成功后调用）。 */
export function saveSession(session: AccountSession): void {
  writeString(ACCESS_TOKEN_KEY, session.accessToken);
  writeString(REFRESH_TOKEN_KEY, session.refreshToken);
  writeString(USER_KEY, JSON.stringify(session.user));
  notify(session);
}

/** 用服务端 /users/me 的最新资料替换缓存，同时保留当前令牌。 */
export function updateCurrentUser(user: UserinfoResponse): void {
  // 会话不变式：用户资料仅在存在 access token 时写入。否则令牌已被清除
  // （登出 / 刷新失败）后，晚到的 /users/me 响应会把资料重新写回，形成
  // "有用户资料、无令牌"的半登录僵尸态（侧栏显示用户、设置中心判定未登录）。
  if (!getAccessToken()) {
    return;
  }
  writeString(USER_KEY, JSON.stringify(user));
  const accessToken = getAccessToken();
  const refreshToken = getRefreshToken();
  if (accessToken && refreshToken) {
    notify({ accessToken, refreshToken, user });
  }
}

/** 读取当前访问令牌（未登录返回 null）。 */
export function getAccessToken(): string | null {
  return readString(ACCESS_TOKEN_KEY);
}

/** 读取当前刷新令牌（未登录或无刷新令牌返回 null）。 */
export function getRefreshToken(): string | null {
  return readString(REFRESH_TOKEN_KEY);
}

/** 读取当前用户资料（未登录返回 null）。 */
export function getCurrentUser(): UserinfoResponse | null {
  const raw = readString(USER_KEY);
  if (!raw) {
    return null;
  }
  try {
    return JSON.parse(raw) as UserinfoResponse;
  } catch {
    return null;
  }
}

/** 读取完整会话（未登录返回 null）。 */
export function getSession(): AccountSession | null {
  const accessToken = getAccessToken();
  const refreshToken = getRefreshToken();
  const user = getCurrentUser();
  if (!accessToken || !refreshToken || !user) {
    return null;
  }
  return { accessToken, refreshToken, user };
}

/** 更新访问/刷新令牌（刷新成功后调用，保留用户资料不变）。 */
export function updateTokens(accessToken: string, refreshToken: string): void {
  writeString(ACCESS_TOKEN_KEY, accessToken);
  writeString(REFRESH_TOKEN_KEY, refreshToken);
  const user = getCurrentUser();
  if (user) {
    notify({ accessToken, refreshToken, user });
  }
}

/** 清除登录态（退出/令牌失效后调用）。本地仓库不受影响（本地能力解耦）。 */
export function clearSession(): void {
  removeKey(ACCESS_TOKEN_KEY);
  removeKey(REFRESH_TOKEN_KEY);
  removeKey(USER_KEY);
  notify(null);
}

/** 是否已登录。 */
export function isAuthenticated(): boolean {
  return getAccessToken() !== null;
}

/** 订阅登录态变化，返回取消订阅函数。 */
export function subscribeSession(listener: SessionListener): () => void {
  listeners.add(listener);
  return () => {
    listeners.delete(listener);
  };
}
