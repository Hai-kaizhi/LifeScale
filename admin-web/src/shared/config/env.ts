/**
 * 全局环境配置（RINF208-6）。
 *
 * baseURL 优先取 `import.meta.env.VITE_API_BASE_URL`，未配置时回退到本地开发默认值，
 * 这样即便忘记写 .env 也能在开发期跑通。
 */
const DEFAULT_API_BASE_URL = 'http://localhost:18080'

function readApiBaseUrl(): string {
  const fromEnv = import.meta.env.VITE_API_BASE_URL
  if (typeof fromEnv === 'string' && fromEnv.trim().length > 0) {
    return fromEnv.trim()
  }
  return DEFAULT_API_BASE_URL
}

export const ENV = {
  apiBaseUrl: readApiBaseUrl(),
  mockEnabled: import.meta.env.MODE === 'mock',
} as const

export type AppEnv = typeof ENV
