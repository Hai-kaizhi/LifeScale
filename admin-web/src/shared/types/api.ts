/**
 * 后端统一响应封装体（RINF208-4），对应 Java `ApiResult<T>`。
 *
 * 结构：`{ code, message, data }`，成功 code 为 0。
 */
export interface ApiResult<T> {
  /** 业务码，0 表示成功，非 0 表示业务错误标识。 */
  code: number
  /** 提示信息。 */
  message: string
  /** 数据负载，失败时为 null。 */
  data: T | null
}

/**
 * 业务结果码常量（RINF208-4），与后端 `ResultCode` 枚举一一对应。
 *
 * 0 表示成功；4xx 表示客户端错误；5xx 表示服务端错误。
 */
export const ResultCode = {
  SUCCESS: 0,
  INVALID_PARAM: 40001,
  PARAM_FIELD_ERROR: 40002,
  UNAUTHORIZED: 40101,
  TOKEN_INVALID: 40102,
  TOKEN_EXPIRED: 40103,
  FORBIDDEN: 40301,
  RESOURCE_NOT_FOUND: 40401,
  EMAIL_ALREADY_REGISTERED: 40901,
  BETA_CODE_INVALID: 40902,
  VERIFICATION_CODE_INVALID: 40903,
  RATE_LIMITED: 40904,
  EMAIL_SEND_FAILED: 40905,
  CONFLICT_STATE: 40906,
  // v0.3.2 中台管理业务码
  USER_NOT_FOUND: 40913,
  BETA_CODE_NOT_FOUND: 40914,
  LAST_ADMIN_DISABLE: 40915,
  ADMIN_LOGIN_FAILED: 40916,
  ADMIN_LOCKED: 40917,
  ADMIN_TWO_FACTOR_INVALID: 40918,
  EMAIL_ALREADY_USED: 40919,
  INTERNAL_ERROR: 50001,
  SERVICE_UNAVAILABLE: 50301,
} as const

export type ResultCodeValue = (typeof ResultCode)[keyof typeof ResultCode]

/**
 * 业务错误：响应拦截器在 code !== 0 时抛出，调用方可通过 code 区分错误类型。
 */
export class BizError extends Error {
  readonly code: number
  constructor(code: number, message: string) {
    super(message)
    this.name = 'BizError'
    this.code = code
  }
}
