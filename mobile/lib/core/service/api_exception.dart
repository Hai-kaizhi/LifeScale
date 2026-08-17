/// API 请求异常（R-130 注册接入后端 HTTP 契约）。
///
/// 后端统一响应为 `{code:int,message:string,data:T|null}`：`code=0` 成功，
/// 其余为业务错误。本类封装业务错误码与消息，供 UI 层映射友好文案。
class ApiException implements Exception {
  const ApiException({required this.code, required this.message});

  /// 业务错误码（见 [ResultCode]）；网络异常等非业务错误用 -1。
  final int code;

  /// 错误消息（来自后端 message 或本地包装文案）。
  final String message;

  @override
  String toString() => 'ApiException($code): $message';
}

/// 后端业务结果码常量（与第 2 批契约 + v0.3.1 登录/会话/密码契约对齐）。
///
/// `success=0` 表示成功；其余为业务错误。本地网络异常等非业务错误
/// 用 [unknown]=-1 统一包装，避免与真实业务码混淆。
abstract final class ResultCode {
  /// 成功。
  static const int success = 0;

  /// 字段错误（请求参数不合法）。
  static const int fieldInvalid = 40002;

  /// 未登录或登录已过期（v0.3.1）。
  static const int unauthorized = 40101;

  /// 访问令牌无效（v0.3.1）。
  static const int tokenInvalid = 40102;

  /// 访问令牌已过期（v0.3.1）。
  static const int tokenExpired = 40103;

  /// 邮箱已注册。
  static const int emailAlreadyRegistered = 40901;

  /// 内测码无效或已不可用。
  static const int betaCodeInvalid = 40902;

  /// 验证码错误。
  static const int codeInvalid = 40903;

  /// 验证码发送过频（限流）。
  static const int rateLimited = 40904;

  /// 验证邮件发送失败。
  static const int emailSendFailed = 40905;

  /// 账号已锁定（R-132 失败 5 次锁定 15 分钟）。
  static const int loginLocked = 40908;

  /// 账号已禁用（R-132）。
  static const int accountDisabled = 40909;

  /// 新密码不能与当前密码相同（R-135/R-136）。
  static const int passwordSameAsCurrent = 40910;

  /// 重置令牌无效/过期/已用（R-135）。
  static const int resetTokenInvalid = 40911;

  /// 修改密码时原密码错误（R-136）。
  static const int oldPasswordWrong = 40912;

  /// 手机号已绑定其他账号。
  static const int phoneAlreadyUsed = 40920;

  /// 本地未知错误（网络异常、解析失败等非业务错误统一包装）。
  static const int unknown = -1;
}
