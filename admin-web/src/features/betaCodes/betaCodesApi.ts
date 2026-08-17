import { httpClient } from '../../shared/http/httpClient'
import type { AdminUserSummary } from '../users/usersApi'

/**
 * 中台内测码管理 API。
 */

export interface AdminBetaCodeSummary {
  id: number | null
  code: string | null
  masked: boolean
  status: string
  maxUses: number | null
  usedCount: number | null
  gmtExpire: string | null
  gmtDisabled: string | null
  creator: string | null
  remark: string | null
  gmtCreate: string | null
}

export function generateBetaCodes(body: {
  count: number
  maxUses: number
  expireAt?: string
  remark?: string
}): Promise<AdminBetaCodeSummary[]> {
  return httpClient.post<AdminBetaCodeSummary[]>('/admin/beta-codes', body)
}

export function listBetaCodes(status?: string): Promise<AdminBetaCodeSummary[]> {
  return httpClient.get<AdminBetaCodeSummary[]>('/admin/beta-codes', status ? { status } : {})
}

export function listBetaCodeRegisteredUsers(id: number): Promise<AdminUserSummary[]> {
  return httpClient.get<AdminUserSummary[]>(`/admin/beta-codes/${id}/users`)
}

export function editBetaCode(id: number, body: {
  maxUses?: number
  expireAt?: string
  remark?: string
}): Promise<AdminBetaCodeSummary> {
  return httpClient.put<AdminBetaCodeSummary>(`/admin/beta-codes/${id}`, body)
}

export function disableBetaCode(id: number): Promise<void> {
  return httpClient.post<undefined>(`/admin/beta-codes/${id}/disable`, null)
}

export function enableBetaCode(id: number): Promise<void> {
  return httpClient.post<undefined>(`/admin/beta-codes/${id}/enable`, null)
}

export function deleteBetaCode(id: number): Promise<void> {
  return httpClient.delete<undefined>(`/admin/beta-codes/${id}`)
}
