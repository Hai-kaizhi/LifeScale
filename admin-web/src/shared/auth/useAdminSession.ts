/**
 * 中台会话存储（RINF208-5 + v0.3.2 管理员资料持久化）。
 *
 * 所有 localStorage key 统一使用 `lifescale_admin_` 前缀，与桌面端 / 移动端隔离。
 * v0.3.2 扩展：登录成功后持久化管理员资料（用户名 + 角色），供右上角头像/角色显示。
 */
const STORAGE_KEY = 'lifescale_admin_token'
const PROFILE_KEY = 'lifescale_admin_profile'

/** 当前管理员资料（持久化，供右上角头像/角色显示）。 */
export interface AdminProfile {
  username: string
  role: string
}

function readToken(): string | null {
  try {
    const value = window.localStorage.getItem(STORAGE_KEY)
    if (typeof value === 'string' && value.trim().length > 0) {
      return value
    }
    return null
  } catch {
    return null
  }
}

function writeToken(token: string): void {
  try {
    window.localStorage.setItem(STORAGE_KEY, token)
  } catch {
    inMemoryToken = token
  }
}

function removeToken(): void {
  inMemoryToken = null
  try {
    window.localStorage.removeItem(STORAGE_KEY)
  } catch {
    // ignore
  }
}

function readProfile(): AdminProfile | null {
  try {
    const raw = window.localStorage.getItem(PROFILE_KEY)
    if (raw === null) return null
    const parsed = JSON.parse(raw) as Partial<AdminProfile>
    if (typeof parsed.username === 'string' && typeof parsed.role === 'string') {
      return { username: parsed.username, role: parsed.role }
    }
    return null
  } catch {
    return null
  }
}

function writeProfile(profile: AdminProfile): void {
  try {
    window.localStorage.setItem(PROFILE_KEY, JSON.stringify(profile))
  } catch {
    inMemoryProfile = profile
  }
}

function removeProfile(): void {
  inMemoryProfile = null
  try {
    window.localStorage.removeItem(PROFILE_KEY)
  } catch {
    // ignore
  }
}

let inMemoryToken: string | null = null
let inMemoryProfile: AdminProfile | null = null

/**
 * 中台会话工具集合。
 *
 * 命名为 `useAdminSession` 以保持与 feature 层命名风格一致；它本身是纯函数模块，
 * 路由守卫与 HTTP 拦截器都通过 `isAuthenticated` / `getToken` 读取状态。
 */
export const useAdminSession = {
  /** 读取当前令牌，未登录返回 null。 */
  getToken(): string | null {
    return readToken() ?? inMemoryToken
  },
  /** 写入令牌（登录成功后调用）。 */
  setToken(token: string): void {
    writeToken(token)
  },
  /** 清除令牌（登出 / 401 时调用）。 */
  clearToken(): void {
    removeToken()
    removeProfile()
  },
  /** 是否已登录。 */
  isAuthenticated(): boolean {
    return this.getToken() !== null
  },
  /** 读取当前管理员资料（用户名 + 角色）。 */
  getProfile(): AdminProfile | null {
    return readProfile() ?? inMemoryProfile
  },
  /** 写入管理员资料（登录成功后调用）。 */
  setProfile(profile: AdminProfile): void {
    writeProfile(profile)
  },
}

/** localStorage key 暴露，便于 HTTP 拦截器直接读取鉴权头来源。 */
export const ADMIN_TOKEN_STORAGE_KEY = STORAGE_KEY
