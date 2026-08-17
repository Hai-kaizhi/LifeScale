import '../../../core/service/api_client.dart';
import '../../../core/service/api_exception.dart';
import '../domain/register_state.dart';

/// 发送注册验证码的结果（sealed，供 controller 穷举分支）。
sealed class SendCodeResult {
  const SendCodeResult();
}

class SendCodeSuccess extends SendCodeResult {
  const SendCodeSuccess({required this.expireIn});
  final int expireIn;
}

class SendCodeError extends SendCodeResult {
  const SendCodeError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 注册结果（sealed，供 controller 穷举分支）。
sealed class RegisterResult {
  const RegisterResult();
}

class RegisterSuccess extends RegisterResult {
  const RegisterSuccess({required this.user, required this.tokens});
  final UserInfo user;
  final AuthTokens tokens;
}

class RegisterError extends RegisterResult {
  const RegisterError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 登录结果（R-132）。
sealed class LoginResult {
  const LoginResult();
}

class LoginSuccess extends LoginResult {
  const LoginSuccess({required this.user, required this.tokens});
  final UserInfo user;
  final AuthTokens tokens;
}

class LoginError extends LoginResult {
  const LoginError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 刷新结果（R-133）。
sealed class RefreshResult {
  const RefreshResult();
}

class RefreshSuccess extends RefreshResult {
  const RefreshSuccess({required this.tokens});
  final AuthTokens tokens;
}

class RefreshError extends RefreshResult {
  const RefreshError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 单纯成功/失败结果（退出/重置确认/修改密码，R-134/R-135/R-136）。
sealed class SimpleResult {
  const SimpleResult();
}

class SimpleSuccess extends SimpleResult {
  const SimpleSuccess({this.message});
  final String? message;
}

class SimpleError extends SimpleResult {
  const SimpleError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 密码重置请求结果（防账号枚举：统一文案 + expireIn）。
class ResetSentResult extends SimpleSuccess {
  const ResetSentResult({required this.expireIn, required this.displayMessage})
    : super(message: displayMessage);
  final int expireIn;
  final String displayMessage;
}

/// 资料/手机号/会话结果（v0.3.2，复用 UserInfo + 会话列表）。
sealed class ProfileResult {
  const ProfileResult();
}

class ProfileSuccess extends ProfileResult {
  const ProfileSuccess({required this.user});
  final UserInfo user;
}

class ProfileError extends ProfileResult {
  const ProfileError({required this.code, required this.message});
  final int code;
  final String message;
}

/// 会话列表项（R-139，不含令牌）。
class SessionItem {
  const SessionItem({
    required this.jti,
    required this.deviceId,
    required this.platform,
    required this.status,
    required this.gmtActive,
    required this.isCurrent,
  });
  final String jti;
  final String deviceId;
  final String platform;
  final String status;
  final String gmtActive;
  final bool isCurrent;
}

/// 账号仓储端口（解耦 controller 与实现，便于 mock 测试）。
abstract interface class AccountRepositoryPort {
  Future<SendCodeResult> sendRegisterCode({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
  });

  Future<RegisterResult> register({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
    required String code,
    String? deviceId,
  });

  // ===== v0.3.1 登录/刷新/退出/密码 =====
  Future<LoginResult> login({
    required String identifier,
    required String password,
    String? deviceId,
  });

  Future<RefreshResult> refresh({required String refreshToken});

  Future<SimpleResult> logout({required String accessToken});

  Future<ResetSentResult> requestPasswordReset({required String email});

  Future<SimpleResult> confirmPasswordReset({
    required String resetToken,
    required String newPassword,
  });

  Future<SimpleResult> changePassword({
    required String accessToken,
    required String oldPassword,
    required String newPassword,
  });

  Future<LoginResult> getCurrentUser({required String accessToken});

  // ===== v0.3.2 资料/手机号/会话 =====
  Future<ProfileResult> updateProfile({
    required String accessToken,
    required String nickname,
  });

  Future<ProfileResult> requestEmailChange({
    required String accessToken,
    required String newEmail,
  });

  Future<ProfileResult> confirmEmailChange({
    required String accessToken,
    required String newEmail,
    required String code,
  });

  Future<ProfileResult> updatePhone({
    required String accessToken,
    required String phone,
  });

  Future<List<SessionItem>> listSessions({required String accessToken});

  Future<SimpleResult> revokeSession({
    required String accessToken,
    required String jti,
  });

  Future<SimpleResult> revokeOtherSessions({required String accessToken});
}

/// 账号仓储（R-130 注册：与后端 HTTP 契约对接）。
///
/// 设计：注入 [ApiClient]，仅做协议层映射（DTO ↔ domain），
/// 不持有状态、不耦合 UI。controller 通过端口 mock 此仓储做单测。
class AccountRepository implements AccountRepositoryPort {
  AccountRepository(this._api);

  final ApiClient _api;

  /// 发送注册验证码。
  ///
  /// 调用 `POST /auth/register/send-code`，成功返回
  /// [SendCodeSuccess]（含 expireIn），失败返回 [SendCodeError]。
  @override
  Future<SendCodeResult> sendRegisterCode({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
  }) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/auth/register/send-code',
        body: <String, dynamic>{
          'email': email,
          'phone': phone,
          'password': password,
          'betaCode': betaCode,
        },
      );
      final expireIn = (data != null && data['expireIn'] is int)
          ? data['expireIn'] as int
          : (int.tryParse(data?['expireIn']?.toString() ?? '') ?? 600);
      return SendCodeSuccess(expireIn: expireIn);
    } on ApiException catch (e) {
      return SendCodeError(code: e.code, message: e.message);
    }
  }

  /// 完成注册。
  ///
  /// 调用 `POST /auth/register`，platform 固定 `ANDROID`。
  /// 成功返回 [RegisterSuccess]（含 user 与 tokens），失败返回 [RegisterError]。
  @override
  Future<RegisterResult> register({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
    required String code,
    String? deviceId,
  }) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/auth/register',
        body: <String, dynamic>{
          'email': email,
          'phone': phone,
          'password': password,
          'betaCode': betaCode,
          'code': code,
          'platform': 'ANDROID',
          if (deviceId != null && deviceId.isNotEmpty) 'deviceId': deviceId,
        },
      );
      if (data == null) {
        return const RegisterError(
          code: ResultCode.unknown,
          message: '注册响应异常，请稍后重试',
        );
      }
      final userJson = data['user'];
      if (userJson is! Map) {
        return const RegisterError(
          code: ResultCode.unknown,
          message: '注册响应异常，请稍后重试',
        );
      }
      final user = UserInfo.fromJson(Map<String, dynamic>.from(userJson));
      final tokens = AuthTokens.fromJson(data);
      return RegisterSuccess(user: user, tokens: tokens);
    } on ApiException catch (e) {
      return RegisterError(code: e.code, message: e.message);
    }
  }

  // ===== v0.3.1 登录/刷新/退出/密码 =====

  /// 邮箱或手机号 + 密码登录。
  @override
  Future<LoginResult> login({
    required String identifier,
    required String password,
    String? deviceId,
  }) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/auth/login',
        body: <String, dynamic>{
          'identifier': identifier,
          'password': password,
          'platform': 'ANDROID',
          if (deviceId != null && deviceId.isNotEmpty) 'deviceId': deviceId,
        },
      );
      if (data == null || data['user'] is! Map) {
        return const LoginError(
          code: ResultCode.unknown,
          message: '登录响应异常，请稍后重试',
        );
      }
      final user = UserInfo.fromJson(
        Map<String, dynamic>.from(data['user'] as Map),
      );
      final tokens = AuthTokens.fromJson(data);
      return LoginSuccess(user: user, tokens: tokens);
    } on ApiException catch (e) {
      return LoginError(code: e.code, message: e.message);
    }
  }

  /// 访问令牌刷新（R-133 滚动轮换）。
  @override
  Future<RefreshResult> refresh({required String refreshToken}) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/auth/refresh',
        body: <String, dynamic>{'refreshToken': refreshToken},
      );
      if (data == null) {
        return const RefreshError(
          code: ResultCode.unknown,
          message: '登录状态已失效，请重新登录',
        );
      }
      final tokens = AuthTokens.fromJson(data);
      return RefreshSuccess(tokens: tokens);
    } on ApiException catch (e) {
      return RefreshError(code: e.code, message: e.message);
    }
  }

  /// 退出当前会话（R-134）。
  @override
  Future<SimpleResult> logout({required String accessToken}) async {
    try {
      await _api.authedPost('/auth/logout', accessToken: accessToken);
      return const SimpleSuccess();
    } on ApiException catch (e) {
      // 退出幂等：网络异常也不阻断本地清除（调用方负责清 token）
      return SimpleError(code: e.code, message: e.message);
    }
  }

  /// 请求密码重置邮件（R-135，防账号枚举统一文案）。
  @override
  Future<ResetSentResult> requestPasswordReset({required String email}) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/auth/password/reset/request',
        body: <String, dynamic>{'email': email},
      );
      final expireIn =
          (data != null && data['expireIn'] is int)
          ? data['expireIn'] as int
          : 600;
      final message =
          (data != null && data['message'] is String)
          ? data['message'] as String
          : '若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。';
      return ResetSentResult(expireIn: expireIn, displayMessage: message);
    } on ApiException {
      // 防枚举：即便后端报错也返回统一文案（与后端防枚举口径一致）
      return const ResetSentResult(
        expireIn: 600,
        displayMessage: '若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。',
      );
    }
  }

  /// 确认密码重置（R-135 凭令牌设置新密码）。
  @override
  Future<SimpleResult> confirmPasswordReset({
    required String resetToken,
    required String newPassword,
  }) async {
    try {
      await _api.post<Map<String, dynamic>>(
        '/auth/password/reset',
        body: <String, dynamic>{
          'resetToken': resetToken,
          'newPassword': newPassword,
        },
      );
      return const SimpleSuccess(message: '密码已重置，请使用新密码登录');
    } on ApiException catch (e) {
      return SimpleError(code: e.code, message: e.message);
    }
  }

  /// 修改密码（R-136 校验原密码）。
  @override
  Future<SimpleResult> changePassword({
    required String accessToken,
    required String oldPassword,
    required String newPassword,
  }) async {
    try {
      await _api.authedPost(
        '/auth/password/change',
        accessToken: accessToken,
        body: <String, dynamic>{
          'oldPassword': oldPassword,
          'newPassword': newPassword,
        },
      );
      return const SimpleSuccess(message: '密码修改成功，其他设备需重新登录');
    } on ApiException catch (e) {
      return SimpleError(code: e.code, message: e.message);
    }
  }

  /// 获取当前用户资料（/users/me，供已登录态刷新资料）。
  @override
  Future<LoginResult> getCurrentUser({required String accessToken}) async {
    try {
      final data = await _api.authedGet(
        '/users/me',
        accessToken: accessToken,
      );
      if (data == null) {
        return const LoginError(
          code: ResultCode.unknown,
          message: '获取用户资料失败',
        );
      }
      final user = UserInfo.fromJson(Map<String, dynamic>.from(data));
      // getCurrentUser 不返回新令牌；用空 tokens 占位，调用方忽略
      return LoginSuccess(
        user: user,
        tokens: const AuthTokens(
          accessToken: '',
          refreshToken: '',
          refreshTokenTtl: 0,
          tokenType: 'Bearer',
        ),
      );
    } on ApiException catch (e) {
      return LoginError(code: e.code, message: e.message);
    }
  }

  // ===== v0.3.2 资料/手机号/会话 =====

  @override
  Future<ProfileResult> updateProfile({
    required String accessToken,
    required String nickname,
  }) async {
    try {
      final data = await _api.authedPost(
        '/users/me/profile',
        accessToken: accessToken,
        body: <String, dynamic>{'nickname': nickname},
      );
      if (data == null) {
        return const ProfileError(code: ResultCode.unknown, message: '修改失败');
      }
      return ProfileSuccess(
        user: UserInfo.fromJson(Map<String, dynamic>.from(data)),
      );
    } on ApiException catch (e) {
      return ProfileError(code: e.code, message: e.message);
    }
  }

  @override
  Future<ProfileResult> requestEmailChange({
    required String accessToken,
    required String newEmail,
  }) async {
    try {
      await _api.authedPost(
        '/users/me/email-change/request',
        accessToken: accessToken,
        body: <String, dynamic>{'newEmail': newEmail},
      );
      return const ProfileSuccess(
        user: UserInfo(
          userCode: '',
          email: '',
          phone: '',
          phoneVerified: false,
          nickname: '',
          status: '',
        ),
      );
    } on ApiException catch (e) {
      return ProfileError(code: e.code, message: e.message);
    }
  }

  @override
  Future<ProfileResult> confirmEmailChange({
    required String accessToken,
    required String newEmail,
    required String code,
  }) async {
    try {
      final data = await _api.authedPost(
        '/users/me/email-change/confirm',
        accessToken: accessToken,
        body: <String, dynamic>{'newEmail': newEmail, 'code': code},
      );
      if (data == null) {
        return const ProfileError(code: ResultCode.unknown, message: '验证失败');
      }
      return ProfileSuccess(
        user: UserInfo.fromJson(Map<String, dynamic>.from(data)),
      );
    } on ApiException catch (e) {
      return ProfileError(code: e.code, message: e.message);
    }
  }

  @override
  Future<ProfileResult> updatePhone({
    required String accessToken,
    required String phone,
  }) async {
    try {
      final data = await _api.authedPost(
        '/users/me/phone',
        accessToken: accessToken,
        body: <String, dynamic>{'phone': phone},
      );
      if (data == null) {
        return const ProfileError(code: ResultCode.unknown, message: '修改失败');
      }
      return ProfileSuccess(
        user: UserInfo.fromJson(Map<String, dynamic>.from(data)),
      );
    } on ApiException catch (e) {
      return ProfileError(code: e.code, message: e.message);
    }
  }

  @override
  Future<List<SessionItem>> listSessions({required String accessToken}) async {
    try {
      // /users/me/sessions 返回数组；authedGet 返回 envelope 的 data 部分。
      // 静态类型为 Map?，但会话数组运行时为 List，用 dynamic 接收再判断。
      final dynamic data = await _api.authedGet(
        '/users/me/sessions',
        accessToken: accessToken,
      );
      if (data is List) {
        return _parseSessions(data);
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<SimpleResult> revokeSession({
    required String accessToken,
    required String jti,
  }) async {
    try {
      await _api.authedPost(
        '/users/me/sessions/$jti/revoke',
        accessToken: accessToken,
      );
      return const SimpleSuccess(message: '已撤销该设备登录状态');
    } on ApiException catch (e) {
      return SimpleError(code: e.code, message: e.message);
    }
  }

  @override
  Future<SimpleResult> revokeOtherSessions({required String accessToken}) async {
    try {
      await _api.authedPost(
        '/users/me/sessions/revoke-others',
        accessToken: accessToken,
      );
      return const SimpleSuccess(message: '已撤销全部其他设备会话');
    } on ApiException catch (e) {
      return SimpleError(code: e.code, message: e.message);
    }
  }

  List<SessionItem> _parseSessions(List<dynamic> list) {
    return list.map((e) {
      final m = Map<String, dynamic>.from(e as Map);
      return SessionItem(
        jti: m['jti']?.toString() ?? '',
        deviceId: m['deviceId']?.toString() ?? '',
        platform: m['platform']?.toString() ?? '',
        status: m['status']?.toString() ?? '',
        gmtActive: m['gmtActive']?.toString() ?? '',
        isCurrent: m['isCurrent'] == true,
      );
    }).toList();
  }
}
