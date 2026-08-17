import { httpClient } from '../../shared/http/httpClient'

/**
 * 中台管理员认证 API（账号密码一步登录）。
 */

export interface AdminLoginResponse {
  accessToken: string
  tokenType: string
  expiresIn: number
  username: string
}

export function adminLogin(username: string, password: string): Promise<AdminLoginResponse> {
  return httpClient.post<AdminLoginResponse>('/admin/auth/login', { username, password })
}
