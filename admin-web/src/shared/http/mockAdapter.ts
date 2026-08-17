import type { AxiosAdapter, AxiosResponse } from 'axios'
import { ResultCode, type ApiResult } from '../types/api'

const MOCK_DELAY_MS = 180

function response<T>(config: Parameters<AxiosAdapter>[0], data: ApiResult<T>): AxiosResponse {
  return {
    data,
    status: 200,
    statusText: 'OK',
    headers: {},
    config,
  }
}

/**
 * 中台开发期 Mock 传输层。v0.3.0 只有工程骨架，因此先提供健康响应和
 * 明确的未实现响应；后续中台接口只需在这里按 URL 扩展固定场景。
 */
export const adminMockAdapter: AxiosAdapter = async (config) => {
  await new Promise<void>((resolve) => window.setTimeout(resolve, MOCK_DELAY_MS))
  const url = config.url ?? ''
  if (url.endsWith('/actuator/health')) {
    return response(config, { code: ResultCode.SUCCESS, message: 'OK', data: { status: 'UP' } })
  }
  return response(config, {
    code: ResultCode.RESOURCE_NOT_FOUND,
    message: `Mock 接口尚未配置：${config.method?.toUpperCase() ?? 'GET'} ${url}`,
    data: null,
  })
}
