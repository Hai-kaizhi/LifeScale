import { getInstallDeviceId } from "./TauriDeviceIdentity";

/**
 * 跨端口共享的访问令牌刷新（全局单飞）。
 *
 * 背景（2026-08-17 线上问题）：HttpAccountPort 与 sync 域 HTTP 请求各自维护
 * 独立的"单飞刷新"，应用启动恢复会话时两个端口并发 401 会同时发出两个
 * /auth/refresh。第一个请求成功轮换会话（旧 refresh token 作废），第二个请求
 * 携带同一旧 token 撞上服务端重放检测（R133-4）返回 40101，其失败路径执行
 * clearSession，把第一个请求刚保存的新令牌一并清除——表现为"重启后总要求
 * 重新登录"。
 *
 * 修复：模块级单例 promise。同一时刻全局至多一个 /auth/refresh 在途，
 * 所有端口的 401 重试共用同一次刷新结果。
 */

/** 会话存储契约（与 features/account/sessionStore 及各 HTTP 端口一致）。 */
export interface TokenSessionStore {
  getSession(): { accessToken: string; refreshToken: string } | null;
  updateTokens(accessToken: string, refreshToken: string): void;
  clearSession(): void;
}

const DEFAULT_API_BASE = "http://localhost:18080";

export function resolveApiBase(): string {
  const injected = import.meta.env.VITE_LIFESCALE_API_BASE as string | undefined;
  if (typeof injected === "string" && injected.length > 0) {
    return injected;
  }
  return DEFAULT_API_BASE;
}

let globalRefreshInFlight: Promise<string | null> | null = null;

/**
 * 刷新访问令牌（全局单飞）。返回新的 accessToken；失败（会话失效/网络异常
 * 导致信封不可解析）时清除会话并返回 null。所有调用方共享同一次在途刷新。
 */
export function refreshAccessTokenShared(
  store: TokenSessionStore,
): Promise<string | null> {
  if (globalRefreshInFlight) {
    return globalRefreshInFlight;
  }
  globalRefreshInFlight = (async () => {
    const session = store.getSession();
    if (session === null) {
      return null;
    }
    const body: Record<string, unknown> = {
      refreshToken: session.refreshToken,
      platform: "DESKTOP",
    };
    try {
      const deviceId = await getInstallDeviceId();
      if (deviceId !== undefined) {
        body.deviceId = deviceId;
      }
    } catch {
      /* 设备标识获取失败不阻断刷新 */
    }
    try {
      const response = await fetch(`${resolveApiBase()}/auth/refresh`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(body),
        // 全局单飞不容许永久挂起：超时后释放，让下一次 401 能重试
        signal: AbortSignal.timeout(15000),
      });
      const envelope = (await response.json()) as {
        code: number;
        data: { accessToken: string; refreshToken: string } | null;
      };
      if (envelope.code !== 0 || !envelope.data) {
        store.clearSession();
        return null;
      }
      store.updateTokens(envelope.data.accessToken, envelope.data.refreshToken);
      return envelope.data.accessToken;
    } catch {
      store.clearSession();
      return null;
    }
  })().finally(() => {
    globalRefreshInFlight = null;
  });
  return globalRefreshInFlight;
}
