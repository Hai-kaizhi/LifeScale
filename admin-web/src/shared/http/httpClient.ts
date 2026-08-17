import axios, { type AxiosInstance, type InternalAxiosRequestConfig } from 'axios'
import { ENV } from '../config/env'
import { BizError, ResultCode, type ApiResult } from '../types/api'
import { useAdminSession } from '../auth/useAdminSession'
import { adminMockAdapter } from './mockAdapter'

/**
 * 中台 HTTP 客户端（RINF208-4 + v0.3.2 R-140 真实鉴权）。
 *
 * - 请求拦截器：注入中台鉴权头 `Authorization: Bearer <token>`（v0.3.2 统一为 Bearer，
 *   与桌面/移动端对齐；v0.3.0 的 X-Admin-Token 已废弃）。
 * - 响应拦截器：解析后端统一封装体 `{ code, message, data }`；
 *   - `code === 0` 视为成功，调用方只拿到 `data`；
 *   - `code !== 0` 抛出 `BizError`（携带 code / message）；
 *   - HTTP 401（未登录或令牌失效）清除本地凭证并跳转登录页。
 */

const instance: AxiosInstance = axios.create({
  baseURL: ENV.apiBaseUrl,
  ...(ENV.mockEnabled ? { adapter: adminMockAdapter } : {}),
  timeout: 15000,
  headers: {
    Accept: 'application/json',
    'Content-Type': 'application/json',
  },
})

instance.interceptors.request.use((config: InternalAxiosRequestConfig) => {
  const token = useAdminSession.getToken()
  if (token !== null) {
    config.headers.set('Authorization', `Bearer ${token}`)
  }
  return config
})

function redirectToLogin(): void {
  if (typeof window === 'undefined') return
  // 避免在登录页死循环跳转。
  if (window.location.pathname.startsWith('/login')) return
  window.location.assign('/login')
}

/**
 * 运行时判定响应体是否为后端统一封装体 `{ code, message, data }`。
 *
 * axios 默认把 `response.data` 推断为 `any`，这里收窄为 `unknown` 后逐字段校验，
 * 避免对非业务接口（二进制 / 纯文本）误判。
 */
function parseApiResult(raw: unknown): ApiResult<unknown> | null {
  if (typeof raw !== 'object' || raw === null) {
    return null
  }
  const obj = raw as Record<string, unknown>
  const code = obj['code']
  const message = obj['message']
  if (typeof code !== 'number' || typeof message !== 'string') {
    return null
  }
  return { code, message, data: obj['data'] ?? null }
}

instance.interceptors.response.use(
  (response) => {
    // 非业务接口（例如直接返回二进制 / 纯文本）原样透传，调用方自行处理。
    const payload = parseApiResult(response.data)
    if (payload === null) {
      return response
    }
    const code = payload.code
    const message = payload.message
    if (code === ResultCode.SUCCESS) {
      // 成功：把 data 提到顶层，调用方只关心 data。
      response.data = payload.data
      return response
    }
    // 业务失败：HTTP 层正常但 code 非 0，抛出业务错误。
    if (
      code === ResultCode.UNAUTHORIZED ||
      code === ResultCode.TOKEN_INVALID ||
      code === ResultCode.TOKEN_EXPIRED
    ) {
      useAdminSession.clearToken()
      redirectToLogin()
    }
    throw new BizError(code, message.length > 0 ? message : '请求失败')
  },
  (error: unknown) => {
    // 网络层或 HTTP 状态码错误。
    if (axios.isAxiosError(error)) {
      const status = error.response?.status
      if (status === 401) {
        useAdminSession.clearToken()
        redirectToLogin()
        throw new BizError(ResultCode.UNAUTHORIZED, '未登录或登录已过期')
      }
      const upstreamPayload = parseApiResult(error.response?.data)
      const upstreamMessage =
        upstreamPayload?.message ?? (typeof error.message === 'string' ? error.message : '')
      throw new BizError(
        status !== undefined ? status : ResultCode.INTERNAL_ERROR,
        upstreamMessage.length > 0 ? upstreamMessage : '请求异常',
      )
    }
    throw error
  },
)

/**
 * 类型安全的请求方法，调用方直接拿到 `data` 部分（响应拦截器已剥离封装体）。
 *
 * 每个方法显式声明 `Promise<T>` 返回类型，并用 `.then(r => r.data)` 取出负载，
 * 避免把 axios 内部的 AxiosResponse / 不可访问的 symbol 类型泄漏到调用方。
 */
export const httpClient = {
  get: <T>(url: string, params?: Record<string, unknown>): Promise<T> =>
    instance.get(url, { params }).then((r) => r.data as T),
  post: <T>(url: string, body?: unknown): Promise<T> =>
    instance.post(url, body).then((r) => r.data as T),
  put: <T>(url: string, body?: unknown): Promise<T> =>
    instance.put(url, body).then((r) => r.data as T),
  patch: <T>(url: string, body?: unknown): Promise<T> =>
    instance.patch(url, body).then((r) => r.data as T),
  delete: <T>(url: string): Promise<T> =>
    instance.delete(url).then((r) => r.data as T),
}

export { instance as adminHttpInstance }
