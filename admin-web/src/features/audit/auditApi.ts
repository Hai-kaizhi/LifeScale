import { httpClient } from '../../shared/http/httpClient'

/**
 * 中台安全审计 API（v0.3.2 R-143）。
 */

export interface AdminAuthEventSummary {
  id: number
  eventType: string
  userId: number | null
  email: string | null
  clientIp: string | null
  result: string
  detail: string | null
  gmtCreate: string
}

export interface AdminActionSummary {
  id: number
  adminId: number
  action: string
  target: string | null
  reason: string | null
  result: string
  clientIp: string | null
  gmtCreate: string
}

export function queryAuthEvents(params: {
  userId?: number
  eventType?: string
  startTime?: string
  endTime?: string
}): Promise<AdminAuthEventSummary[]> {
  return httpClient.get<AdminAuthEventSummary[]>('/admin/audit/events', params)
}

export function queryAdminActions(params: {
  adminId?: number
  action?: string
  startTime?: string
  endTime?: string
}): Promise<AdminActionSummary[]> {
  return httpClient.get<AdminActionSummary[]>('/admin/audit/admin-actions', params)
}

export function forceRevokeSession(jti: string, reason: string): Promise<void> {
  return httpClient.post<undefined>(`/admin/sessions/${encodeURIComponent(jti)}/revoke?reason=${encodeURIComponent(reason)}`, null)
}
