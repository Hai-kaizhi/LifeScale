import { httpClient } from '../../shared/http/httpClient'

/**
 * 用户管理中的云同步配额 API（v0.4.1 R-156）。
 *
 * 本模块不提供用户仓库正文、冻结或人工重试入口。
 */

/** 账号云同步仓库配额视图（无正文） */
export interface AdminVaultQuota {
  userId: number
  vaultId: string
  status: string
  quotaUsed: number
  quotaOverride: number | null
  quotaLimit: number
  cursor: string
}

/** 查看账号仓库配额（GET /admin/sync/quota/{userId}） */
export function getVaultQuota(userId: number): Promise<AdminVaultQuota> {
  return httpClient.get<AdminVaultQuota>(`/admin/sync/quota/${userId}`)
}

/** 设置账号配额覆盖（PUT /admin/sync/quota/{userId}?quotaBytes=）。quotaBytes=null 清除覆盖 */
export function setVaultQuota(userId: number, quotaBytes: number | null): Promise<AdminVaultQuota> {
  const query = quotaBytes === null ? '' : `?quotaBytes=${quotaBytes}`
  return httpClient.put<AdminVaultQuota>(`/admin/sync/quota/${userId}${query}`, null)
}
