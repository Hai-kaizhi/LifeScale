import { httpClient } from '../../shared/http/httpClient'

/**
 * 中台用户管理 API（v0.3.2 R-141）。
 *
 * ⚠️ 毕业条件 6：用户摘要不含正文/文件列表/内容搜索入口字段。
 */

export interface AdminUserSummary {
  /** 数据库内部主键（不对外展示，仅作 rowKey） */
  id: number
  /** 对外用户码（8 位字母数字，不可变标识） */
  userCode: string
  email: string | null
  phone: string | null
  phoneVerified: boolean
  nickname: string | null
  status: string
  gmtCreate: number | null
  // 账号级云端生命周期与设备级开关必须分开展示。
  syncAccountState: 'NEVER_ENABLED' | 'CLOUD_READY' | 'CLEARED' | 'DELETION_PENDING'
  syncEnabledDeviceCount: number
  vaultId: string | null
  vaultStatus: string | null
  quotaUsed: number
  quotaLimit: number
  quotaOverride: number | null
}

export interface AdminSyncDeviceSummary {
  deviceId: string
  platform: string
  enabled: boolean
  enabledAt: number | null
  disabledAt: number | null
  lastSeenAt: number | null
}

export interface AdminUserDetail {
  user: AdminUserSummary
  syncDevices: AdminSyncDeviceSummary[]
}

export interface AdminUserCreateBody {
  email: string
  phone: string
  password: string
  nickname?: string
}

export interface AdminUserUpdateBody {
  nickname?: string
  phone?: string
  newPassword?: string
}

export function searchUsers(params: { userCode?: string; email?: string; phone?: string }): Promise<AdminUserSummary[]> {
  return httpClient.get<AdminUserSummary[]>('/admin/users', params)
}

export function getUserDetail(id: number): Promise<AdminUserDetail> {
  return httpClient.get<AdminUserDetail>(`/admin/users/${id}`)
}

export function createUser(body: AdminUserCreateBody): Promise<AdminUserSummary> {
  return httpClient.post<AdminUserSummary>('/admin/users', body)
}

export function updateUser(id: number, body: AdminUserUpdateBody): Promise<AdminUserSummary> {
  return httpClient.put<AdminUserSummary>(`/admin/users/${id}`, body)
}

export function deleteUser(id: number, reason: string): Promise<void> {
  return httpClient.delete<undefined>(`/admin/users/${id}?reason=${encodeURIComponent(reason)}`)
}

export function disableUser(id: number, reason: string): Promise<void> {
  return httpClient.post<undefined>(`/admin/users/${id}/disable?reason=${encodeURIComponent(reason)}`, null)
}

export function enableUser(id: number, reason: string): Promise<void> {
  return httpClient.post<undefined>(`/admin/users/${id}/enable?reason=${encodeURIComponent(reason)}`, null)
}

export function unlockUser(id: number, reason: string): Promise<void> {
  return httpClient.post<undefined>(`/admin/users/${id}/unlock?reason=${encodeURIComponent(reason)}`, null)
}
