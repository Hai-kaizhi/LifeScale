import '../../../core/service/api_exception.dart';

/// 注册账号后的用户资料（对齐后端 user 字段契约）。
class UserInfo {
  const UserInfo({
    required this.userCode,
    required this.email,
    required this.phone,
    required this.phoneVerified,
    required this.nickname,
    required this.status,
  });

  final String userCode;
  final String email;
  final String phone;
  final bool phoneVerified;
  final String nickname;
  final String status;

  /// 由后端 `data.user` 映射构造（容错：缺失字段给默认值）。
  factory UserInfo.fromJson(Map<String, dynamic> json) {
    return UserInfo(
      userCode: json['userCode']?.toString() ?? '',
      email: json['email']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      phoneVerified: json['phoneVerified'] == true,
      nickname: json['nickname']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
    );
  }
}

/// 注册成功返回的令牌集合（对齐后端 token 契约）。
class AuthTokens {
  const AuthTokens({
    required this.accessToken,
    required this.refreshToken,
    required this.refreshTokenTtl,
    required this.tokenType,
  });

  final String accessToken;
  final String refreshToken;
  final int refreshTokenTtl;
  final String tokenType;

  /// 由后端 `data`（顶层）映射构造。
  factory AuthTokens.fromJson(Map<String, dynamic> json) {
    return AuthTokens(
      accessToken: json['accessToken']?.toString() ?? '',
      refreshToken: json['refreshToken']?.toString() ?? '',
      refreshTokenTtl: (json['refreshTokenTtl'] is int)
          ? json['refreshTokenTtl'] as int
          : int.tryParse(json['refreshTokenTtl']?.toString() ?? '') ?? 0,
      tokenType: json['tokenType']?.toString() ?? 'Bearer',
    );
  }
}

/// 注册流程状态。
enum RegisterStatus {
  idle,
  sendingCode,
  awaitingCode,
  registering,
  success,
  error,
}

/// 注册控制器状态（仿 search_controller 模式：status + message + copyWith）。
class RegisterState {
  const RegisterState({
    this.status = RegisterStatus.idle,
    this.message,
    this.expireIn,
    this.registeredUser,
  });

  final RegisterStatus status;

  /// 一次性消息（成功/失败提示，UI 用 SnackBar 消费后调 resetMessage 清除）。
  final String? message;

  /// 验证码有效期（秒），发送验证码成功后填充。
  final int? expireIn;

  /// 注册成功的用户资料（status=success 时非空）。
  final UserInfo? registeredUser;

  RegisterState copyWith({
    RegisterStatus? status,
    String? message,
    int? expireIn,
    UserInfo? registeredUser,
    bool clearMessage = false,
    bool clearUser = false,
  }) {
    return RegisterState(
      status: status ?? this.status,
      message: clearMessage ? null : (message ?? this.message),
      expireIn: expireIn ?? this.expireIn,
      registeredUser: clearUser
          ? null
          : (registeredUser ?? this.registeredUser),
    );
  }
}

/// 注册错误码 → 友好文案映射（对齐 PRD 反馈）。
///
/// 网络异常（code=-1）与未列出的码用默认兜底文案。
String friendlyMessageForResultCode(int code) {
  switch (code) {
    case ResultCode.emailAlreadyRegistered:
      return '该邮箱已注册，请直接登录';
    case ResultCode.betaCodeInvalid:
      return '内测码无效或已不可用';
    case ResultCode.codeInvalid:
      return '邮箱验证失败，验证码可能已过期，请重新获取';
    case ResultCode.rateLimited:
      return '验证码发送过频，请稍后再试';
    case ResultCode.emailSendFailed:
      return '验证邮件发送失败，请稍后重试';
    case ResultCode.phoneAlreadyUsed:
      return '该手机号已绑定其他账号';
    case ResultCode.fieldInvalid:
      return '信息填写有误，请检查后再试';
    case ResultCode.unknown:
      return '网络异常，本地记录不受影响，请稍后重试';
    default:
      return '请求失败，请稍后重试';
  }
}
