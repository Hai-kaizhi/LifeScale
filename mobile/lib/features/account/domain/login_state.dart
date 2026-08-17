import '../../../core/service/api_exception.dart';
import 'register_state.dart';

/// 登录流程状态（R-132，仿 register_state 模式）。
enum LoginStatus { idle, loggingIn, success, error }

class LoginState {
  const LoginState({
    this.status = LoginStatus.idle,
    this.message,
    this.loggedInUser,
  });

  final LoginStatus status;

  /// 一次性消息（成功/失败提示，UI 用 SnackBar 消费后调 resetMessage 清除）。
  final String? message;

  /// 登录成功的用户资料（status=success 时非空）。
  final UserInfo? loggedInUser;

  LoginState copyWith({
    LoginStatus? status,
    String? message,
    UserInfo? loggedInUser,
    bool clearMessage = false,
    bool clearUser = false,
  }) {
    return LoginState(
      status: status ?? this.status,
      message: clearMessage ? null : (message ?? this.message),
      loggedInUser: clearUser ? null : (loggedInUser ?? this.loggedInUser),
    );
  }
}

/// 登录错误码 → 友好文案映射（对齐 PRD v0.3.1 R-132 反馈）。
String friendlyMessageForLoginResultCode(int code) {
  switch (code) {
    case ResultCode.unauthorized:
      return '账号或密码错误';
    case ResultCode.loginLocked:
      return '账号已锁定，请稍后重试';
    case ResultCode.accountDisabled:
      return '账号已禁用，请联系管理员';
    case ResultCode.unknown:
      return '网络异常，本地记录不受影响，请稍后重试';
    default:
      return '登录失败，请稍后重试';
  }
}
