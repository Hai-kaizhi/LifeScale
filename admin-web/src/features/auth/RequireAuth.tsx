import type { PropsWithChildren, ReactElement } from 'react'
import { Navigate, useLocation } from 'react-router-dom'
import { useAdminSession } from '../../shared/auth/useAdminSession'

/**
 * 路由级登录守卫（RINF208-3）。
 *
 * 未登录时重定向到 `/login`，并通过 `location.state.from` 携带原始路径，
 * 登录成功后可跳回用户最初想访问的页面。
 *
 * 注意：本批次鉴权逻辑为骨架，`isAuthenticated` 仅依赖本地令牌是否存在，
 * 真实令牌校验与刷新将在 v0.3.3 接入。
 */
export function RequireAuth({ children }: PropsWithChildren): ReactElement {
  const location = useLocation()
  if (!useAdminSession.isAuthenticated()) {
    return <Navigate to="/login" replace state={{ from: location }} />
  }
  return <>{children}</>
}

/** 登录后回跳的目标路径类型（LoginPage 读取 location.state.from 时使用）。 */
export interface FromLocationState {
  readonly from?: { readonly pathname: string }
}
