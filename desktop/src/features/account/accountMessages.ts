/**
 * 账号域错误码 → 中文友好文案（v0.3.1 登录/密码场景）。
 *
 * 对齐 PRD（小版本）v0.3.1 反馈与异常表的中文文案。未列出的码用后端 message 或兜底文案。
 */

/** 登录场景错误码映射（R-132）。 */
export function mapLoginErrorMessage(code: number, fallback: string): string {
  switch (code) {
    case 40101:
      return "账号或密码错误";
    case 40908:
      return "账号已锁定，请稍后重试";
    case 40909:
      return "账号已禁用，请联系管理员";
    case 0:
      return "无法连接到 LifeScale 服务，请检查网络后重试";
    default:
      return fallback.length > 0 ? fallback : "登录失败，请稍后重试";
  }
}

export function mapProfileErrorMessage(code: number, fallback: string): string {
  if (code === 40920) {
    return "该手机号已绑定其他账号";
  }
  return fallback.length > 0 ? fallback : "保存失败，请稍后重试";
}

/** 修改密码场景错误码映射（R-136）。 */
export function mapChangePasswordErrorMessage(
  code: number,
  fallback: string,
): string {
  switch (code) {
    case 40910:
      return "新密码不能与当前密码相同";
    case 40912:
      return "原密码错误，密码未修改";
    case 40101:
      return "登录已过期，请重新登录后再修改密码";
    default:
      return fallback.length > 0 ? fallback : "修改失败，请稍后重试";
  }
}

/** 忘记密码场景错误码映射（R-135）。 */
export function mapResetPasswordErrorMessage(
  code: number,
  fallback: string,
): string {
  switch (code) {
    case 40911:
      return "重置链接已失效，请重新申请";
    case 40910:
      return "新密码不能与当前密码相同";
    default:
      return fallback.length > 0 ? fallback : "重置失败，请稍后重试";
  }
}
