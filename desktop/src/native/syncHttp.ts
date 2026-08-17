import type { SyncError } from "../domain/model";

/**
 * 共享的 sync 远端 HTTP 基础（v0.4.0）。
 *
 * 与 HttpAccountPort 同构：解析 {code,message,data} 信封、注入 Bearer、
 * 401 单飞刷新。独立实现以避免改动既有 HttpAccountPort（回归风险最小）。
 *
 * sync 端点复用账号令牌鉴权（SecurityConfig /sync/** hasRole USER），
 * 因此令牌获取/刷新完全复用 sessionStore。
 */

/** 后端统一信封。 */
export interface ApiEnvelope<T> {
  code: number;
  message: string;
  data: T | null;
}

/** sync 域失败结果类型（与 AccountError 同构）。 */
export type SyncOutcome<T> = { ok: true; value: T } | { ok: false; error: SyncError };

/** 鉴权失败业务码（命中时触发刷新重试）。 */
const AUTH_FAILURE_CODES = new Set([40101, 40102, 40103]);

/** 默认后端基地址（与 HttpAccountPort 一致）。 */
const DEFAULT_API_BASE = "http://localhost:18080";

export function resolveApiBase(): string {
  const injected = import.meta.env.VITE_LIFESCALE_API_BASE as string | undefined;
  if (typeof injected === "string" && injected.length > 0) {
    return injected;
  }
  return DEFAULT_API_BASE;
}

/**
 * 会话存储契约（与 HttpAccountPort 的 HttpAccountSessionStore 一致）。
 * 复用 features/account/sessionStore，避免重复实现。
 */
export interface SyncSessionStore {
  getSession(): { accessToken: string; refreshToken: string } | null;
  updateTokens(accessToken: string, refreshToken: string): void;
  clearSession(): void;
}

export interface SyncHttpOptions {
  baseUrl?: string;
  sessionStore?: SyncSessionStore;
}

/**
 * 发起一次带鉴权的 sync 请求，自动处理 401 刷新重试。
 *
 * 与 HttpAccountPort.authedRequest 同构：命中 401 时单飞刷新令牌后重试一次。
 */
export async function syncAuthedRequest<T>(
  path: string,
  method: "GET" | "POST" | "PUT" | "DELETE",
  body: unknown,
  options: SyncHttpOptions,
  refreshInFlightRef: { current: Promise<string | null> | null },
): Promise<SyncOutcome<T>> {
  const baseUrl = options.baseUrl ?? resolveApiBase();
  const store = options.sessionStore;
  const session = store?.getSession() ?? null;
  if (session === null) {
    return syncErr<T>({ code: 40101, message: "请先登录后再使用云同步。" });
  }

  const first = await rawRequest<T>(baseUrl, path, method, session.accessToken, body);
  if (!AUTH_FAILURE_CODES.has(first.code) || store === undefined) {
    return first.outcome;
  }

  // 401：尝试刷新（单飞防并发）
  const retryToken = await refreshOnce(store, refreshInFlightRef);
  if (retryToken === null) {
    return syncErr<T>({ code: 40101, message: "登录状态已失效，请重新登录。" });
  }
  return (await rawRequest<T>(baseUrl, path, method, retryToken, body)).outcome;
}

async function refreshOnce(
  store: SyncSessionStore,
  ref: { current: Promise<string | null> | null },
): Promise<string | null> {
  ref.current ??= performRefresh(store).finally(() => {
    ref.current = null;
  });
  return ref.current;
}

async function performRefresh(store: SyncSessionStore): Promise<string | null> {
  const session = store.getSession();
  if (session === null) {
    return null;
  }
  const baseUrl = resolveApiBase();
  const outcome = await rawRequest<{ accessToken: string; refreshToken: string }>(
    baseUrl,
    "/auth/refresh",
    "POST",
    null,
    { refreshToken: session.refreshToken, platform: "DESKTOP" },
  );
  if (!outcome.outcome.ok) {
    store.clearSession();
    return null;
  }
  store.updateTokens(outcome.outcome.value.accessToken, outcome.outcome.value.refreshToken);
  return outcome.outcome.value.accessToken;
}

interface RawResult<T> {
  code: number;
  outcome: SyncOutcome<T>;
}

async function rawRequest<T>(
  baseUrl: string,
  path: string,
  method: "GET" | "POST" | "PUT" | "DELETE",
  accessToken: string | null,
  body: unknown,
): Promise<RawResult<T>> {
  const headers: Record<string, string> = { "Content-Type": "application/json" };
  if (accessToken) {
    headers["Authorization"] = `Bearer ${accessToken}`;
  }
  const serialized = body === null || body === undefined ? null : JSON.stringify(body);

  let response: Response;
  try {
    response = await fetch(`${baseUrl}${path}`, { method, headers, body: serialized });
  } catch {
    return {
      code: 0,
      outcome: syncErr<T>({ code: 0, message: "无法连接到 LifeScale 服务，请检查网络后重试。" }),
    };
  }

  let envelope: ApiEnvelope<T>;
  try {
    envelope = (await response.json()) as ApiEnvelope<T>;
  } catch {
    return {
      code: 0,
      outcome: syncErr<T>({ code: 0, message: "服务返回了无法识别的内容，请稍后重试。" }),
    };
  }

  if (envelope.code === 0) {
    return { code: 0, outcome: syncOk((envelope.data ?? null) as T) };
  }
  return {
    code: envelope.code,
    outcome: syncErr<T>({
      code: envelope.code,
      message: envelope.message.length > 0 ? envelope.message : "请求未完成，请稍后重试。",
    }),
  };
}

function syncOk<T>(value: T): SyncOutcome<T> {
  return { ok: true, value };
}

function syncErr<T>(error: SyncError): SyncOutcome<T> {
  return { ok: false, error };
}

// ===== v0.4.1 流式中转支持（R-145 上传正文 / R-147 下载正文）=====

/**
 * 带鉴权的 raw body 请求（流式上传用）：body 为 ArrayBuffer，响应仍解析 JSON 信封。
 * 用于本地存储模式的 POST /sync/objects/{id}/content（body=文件字节，参数走 query string）。
 */
export async function syncAuthedRaw<T>(
  path: string,
  method: "POST" | "PUT",
  body: ArrayBuffer | Uint8Array,
  options: SyncHttpOptions,
  refreshInFlightRef: { current: Promise<string | null> | null },
): Promise<SyncOutcome<T>> {
  const baseUrl = options.baseUrl ?? resolveApiBase();
  const store = options.sessionStore;
  const session = store?.getSession() ?? null;
  if (session === null) {
    return syncErr<T>({ code: 40101, message: "请先登录后再使用云同步。" });
  }
  const first = await rawRequestBytes<T>(baseUrl, path, method, session.accessToken, body);
  if (!AUTH_FAILURE_CODES.has(first.code) || store === undefined) {
    return first.outcome;
  }
  const retryToken = await refreshOnce(store, refreshInFlightRef);
  if (retryToken === null) {
    return syncErr<T>({ code: 40101, message: "登录状态已失效，请重新登录。" });
  }
  return (await rawRequestBytes<T>(baseUrl, path, method, retryToken, body)).outcome;
}

async function rawRequestBytes<T>(
  baseUrl: string,
  path: string,
  method: "POST" | "PUT",
  accessToken: string | null,
  body: ArrayBuffer | Uint8Array,
): Promise<RawResult<T>> {
  const headers: Record<string, string> = { "Content-Type": "application/octet-stream" };
  if (accessToken) {
    headers["Authorization"] = `Bearer ${accessToken}`;
  }
  const rawBody: BodyInit = body instanceof Uint8Array
    ? (body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength) as ArrayBuffer)
    : (body as ArrayBuffer);
  let response: Response;
  try {
    response = await fetch(`${baseUrl}${path}`, { method, headers, body: rawBody });
  } catch {
    return {
      code: 0,
      outcome: syncErr<T>({ code: 0, message: "无法连接到 LifeScale 服务，请检查网络后重试。" }),
    };
  }
  let envelope: ApiEnvelope<T>;
  try {
    envelope = (await response.json()) as ApiEnvelope<T>;
  } catch {
    return {
      code: 0,
      outcome: syncErr<T>({ code: 0, message: "服务返回了无法识别的内容，请稍后重试。" }),
    };
  }
  if (envelope.code === 0) {
    return { code: 0, outcome: syncOk((envelope.data ?? null) as T) };
  }
  return {
    code: envelope.code,
    outcome: syncErr<T>({
      code: envelope.code,
      message: envelope.message.length > 0 ? envelope.message : "上传失败，请稍后重试。",
    }),
  };
}

/**
 * 带鉴权的二进制下载（流式下载用）：响应为 ArrayBuffer（对象正文），不走 JSON 信封。
 * 用于 GET /sync/objects/{id}/content。
 */
export async function syncAuthedDownload(
  path: string,
  options: SyncHttpOptions,
  refreshInFlightRef: { current: Promise<string | null> | null },
): Promise<{ ok: true; value: ArrayBuffer } | { ok: false; error: SyncError }> {
  const baseUrl = options.baseUrl ?? resolveApiBase();
  const store = options.sessionStore;
  const session = store?.getSession() ?? null;
  if (session === null) {
    return { ok: false, error: { code: 40101, message: "请先登录后再使用云同步。" } };
  }
  const first = await rawDownload(baseUrl, path, session.accessToken);
  if (first.status !== 401 || store === undefined) {
    return first.outcome;
  }
  const retryToken = await refreshOnce(store, refreshInFlightRef);
  if (retryToken === null) {
    return { ok: false, error: { code: 40101, message: "登录状态已失效，请重新登录。" } };
  }
  return (await rawDownload(baseUrl, path, retryToken)).outcome;
}

async function rawDownload(
  baseUrl: string,
  path: string,
  accessToken: string,
): Promise<{ status: number; outcome: { ok: true; value: ArrayBuffer } | { ok: false; error: SyncError } }> {
  try {
    const response = await fetch(`${baseUrl}${path}`, {
      method: "GET",
      headers: { Authorization: `Bearer ${accessToken}` },
    });
    if (!response.ok) {
      let code = 50303;
      let message = "下载失败，请稍后重试。";
      // 尝试解析错误信封（后端错误仍是 JSON）
      try {
        const env = (await response.json()) as ApiEnvelope<unknown>;
        if (env.code) { code = env.code; message = env.message || message; }
      } catch { /* binary 或非 JSON 响应，用默认文案 */ }
      return { status: response.status, outcome: { ok: false, error: { code, message } } };
    }
    const buf = await response.arrayBuffer();
    return { status: 200, outcome: { ok: true, value: buf } };
  } catch {
    return {
      status: 0,
      outcome: { ok: false, error: { code: 0, message: "无法连接到 LifeScale 服务，请检查网络后重试。" } },
    };
  }
}
