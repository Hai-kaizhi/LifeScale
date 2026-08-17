import 'dart:async';

import '../../../core/service/api_exception.dart';
import '../domain/register_state.dart';
import 'account_repository.dart';

/// 与桌面端一致的、可重复的注册 Mock。每次 App 进程启动都会创建新实例。
class MockAccountRepository implements AccountRepositoryPort {
  static const validCode = '123456';
  static const _latency = Duration(milliseconds: 220);

  int? _errorFor(
    String email,
    String betaCode, {
    required bool sending,
    String? code,
  }) {
    final normalized = email.toLowerCase();
    if (normalized.contains('registered')) {
      return ResultCode.emailAlreadyRegistered;
    }
    if (betaCode == 'INVALID') {
      return ResultCode.betaCodeInvalid;
    }
    if (sending && normalized.contains('ratelimit')) {
      return ResultCode.rateLimited;
    }
    if (sending && normalized.contains('mailfail')) {
      return ResultCode.emailSendFailed;
    }
    if (!sending && code != validCode) {
      return ResultCode.codeInvalid;
    }
    return null;
  }

  @override
  Future<SendCodeResult> sendRegisterCode({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
  }) async {
    await Future<void>.delayed(_latency);
    final error = _errorFor(email, betaCode, sending: true);
    return error == null
        ? const SendCodeSuccess(expireIn: 600)
        : SendCodeError(code: error, message: 'Mock error $error');
  }

  @override
  Future<RegisterResult> register({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
    required String code,
    String? deviceId,
  }) async {
    await Future<void>.delayed(_latency);
    final error = _errorFor(email, betaCode, sending: false, code: code);
    if (error != null) {
      return RegisterError(code: error, message: 'Mock error $error');
    }
    return RegisterSuccess(
      user: UserInfo(
        userCode: 'mock-${email.toLowerCase()}',
        email: email,
        phone: phone,
        phoneVerified: false,
        nickname: email.split('@').first,
        status: 'active',
      ),
      tokens: const AuthTokens(
        accessToken: 'mock-access-token',
        refreshToken: 'mock-refresh-token',
        refreshTokenTtl: 2592000,
        tokenType: 'Bearer',
      ),
    );
  }

  // ===== v0.3.1 mock：登录/刷新/退出/密码 =====

  @override
  Future<LoginResult> login({
    required String identifier,
    required String password,
    String? deviceId,
  }) async {
    await Future<void>.delayed(_latency);
    if (password.toLowerCase().contains('wrong')) {
      return const LoginError(
        code: ResultCode.unauthorized,
        message: '账号或密码错误',
      );
    }
    final isPhone = RegExp(r'^\+?\d{7,}$').hasMatch(identifier);
    return LoginSuccess(
      user: UserInfo(
        userCode: 'mock-${identifier.toLowerCase()}',
        email: isPhone ? 'mobile-user@example.com' : identifier,
        phone: isPhone ? identifier : '+8613800000000',
        phoneVerified: false,
        nickname: isPhone ? '手机用户' : identifier.split('@').first,
        status: 'active',
      ),
      tokens: const AuthTokens(
        accessToken: 'mock-access-token',
        refreshToken: 'mock-refresh-token',
        refreshTokenTtl: 2592000,
        tokenType: 'Bearer',
      ),
    );
  }

  @override
  Future<RefreshResult> refresh({required String refreshToken}) async {
    await Future<void>.delayed(_latency);
    if (refreshToken.contains('replay')) {
      return const RefreshError(
        code: ResultCode.unauthorized,
        message: '登录状态已失效，请重新登录',
      );
    }
    return const RefreshSuccess(
      tokens: AuthTokens(
        accessToken: 'mock-access-token',
        refreshToken: 'mock-refresh-token',
        refreshTokenTtl: 2592000,
        tokenType: 'Bearer',
      ),
    );
  }

  @override
  Future<SimpleResult> logout({required String accessToken}) async {
    await Future<void>.delayed(_latency);
    return const SimpleSuccess();
  }

  @override
  Future<ResetSentResult> requestPasswordReset({required String email}) async {
    await Future<void>.delayed(_latency);
    return const ResetSentResult(
      expireIn: 600,
      displayMessage: '若该邮箱已注册，重置邮件已发送，请查收（10 分钟内有效）。',
    );
  }

  @override
  Future<SimpleResult> confirmPasswordReset({
    required String resetToken,
    required String newPassword,
  }) async {
    await Future<void>.delayed(_latency);
    if (resetToken.length < 8) {
      return const SimpleError(
        code: ResultCode.resetTokenInvalid,
        message: '重置链接已失效，请重新申请',
      );
    }
    return const SimpleSuccess(message: '密码已重置，请使用新密码登录');
  }

  @override
  Future<SimpleResult> changePassword({
    required String accessToken,
    required String oldPassword,
    required String newPassword,
  }) async {
    await Future<void>.delayed(_latency);
    if (oldPassword.toLowerCase().contains('wrong')) {
      return const SimpleError(
        code: ResultCode.oldPasswordWrong,
        message: '原密码错误，密码未修改',
      );
    }
    if (oldPassword == newPassword) {
      return const SimpleError(
        code: ResultCode.passwordSameAsCurrent,
        message: '新密码不能与当前密码相同',
      );
    }
    return const SimpleSuccess(message: '密码修改成功，其他设备需重新登录');
  }

  @override
  Future<LoginResult> getCurrentUser({required String accessToken}) async {
    await Future<void>.delayed(_latency);
    return const LoginSuccess(
      user: UserInfo(
        userCode: 'mock-current',
        email: 'current@example.com',
        phone: '',
        phoneVerified: false,
        nickname: 'LifeScale 用户',
        status: 'active',
      ),
      tokens: AuthTokens(
        accessToken: '',
        refreshToken: '',
        refreshTokenTtl: 0,
        tokenType: 'Bearer',
      ),
    );
  }

  // ===== v0.3.2 资料/手机号/会话（mock 占位）=====

  @override
  Future<ProfileResult> updateProfile({
    required String accessToken,
    required String nickname,
  }) async {
    await Future<void>.delayed(_latency);
    return ProfileSuccess(
      user: UserInfo(
        userCode: 'mock-current',
        email: 'current@example.com',
        phone: '',
        phoneVerified: false,
        nickname: nickname,
        status: 'active',
      ),
    );
  }

  @override
  Future<ProfileResult> requestEmailChange({
    required String accessToken,
    required String newEmail,
  }) async {
    await Future<void>.delayed(_latency);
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
  }

  @override
  Future<ProfileResult> confirmEmailChange({
    required String accessToken,
    required String newEmail,
    required String code,
  }) async {
    await Future<void>.delayed(_latency);
    if (code != validCode) {
      return const ProfileError(code: ResultCode.codeInvalid, message: '验证码错误');
    }
    return ProfileSuccess(
      user: UserInfo(
        userCode: 'mock-current',
        email: newEmail,
        phone: '',
        phoneVerified: false,
        nickname: 'LifeScale 用户',
        status: 'active',
      ),
    );
  }

  @override
  Future<ProfileResult> updatePhone({
    required String accessToken,
    required String phone,
  }) async {
    await Future<void>.delayed(_latency);
    return ProfileSuccess(
      user: UserInfo(
        userCode: 'mock-current',
        email: 'current@example.com',
        phone: phone,
        phoneVerified: false,
        nickname: 'LifeScale 用户',
        status: 'active',
      ),
    );
  }

  @override
  Future<List<SessionItem>> listSessions({required String accessToken}) async {
    await Future<void>.delayed(_latency);
    return [
      const SessionItem(
        jti: 'mock-current-jti',
        deviceId: '当前设备',
        platform: 'ANDROID',
        status: 'ACTIVE',
        gmtActive: '',
        isCurrent: true,
      ),
      const SessionItem(
        jti: 'mock-other-jti',
        deviceId: '桌面设备',
        platform: 'DESKTOP',
        status: 'ACTIVE',
        gmtActive: '',
        isCurrent: false,
      ),
    ];
  }

  @override
  Future<SimpleResult> revokeSession({
    required String accessToken,
    required String jti,
  }) async {
    await Future<void>.delayed(_latency);
    return const SimpleSuccess(message: '已撤销该设备登录状态');
  }

  @override
  Future<SimpleResult> revokeOtherSessions({required String accessToken}) async {
    await Future<void>.delayed(_latency);
    return const SimpleSuccess(message: '已撤销全部其他设备会话');
  }
}
