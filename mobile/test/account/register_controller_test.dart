import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/service/api_exception.dart';
import 'package:lifescale_mobile/core/storage/prefs_store.dart';
import 'package:lifescale_mobile/core/storage/secure_token_store.dart';
import 'package:lifescale_mobile/features/account/data/account_repository.dart';
import 'package:lifescale_mobile/features/account/domain/login_state.dart';
import 'package:lifescale_mobile/features/account/domain/register_state.dart';
import 'package:lifescale_mobile/features/account/presentation/login_controller.dart';
import 'package:lifescale_mobile/features/account/presentation/register_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 单元测试：RegisterController（R-130 注册流程状态流转与错误码映射）。
///
/// 用 [_FakeRepo] 替换真实仓储、[_NoopTokenStore] 替换 Keystore，
/// 聚焦 controller 业务规则：sendCode 成功→awaitingCode、register 成功→
/// success + user、各错误码→error + 友好文案。

const _baseForm = RegisterForm(
  email: 'ka@example.com',
  phone: '13800000000',
  password: 'Abcdef1234',
  betaCode: 'BETA-001',
  code: '123456',
);

void main() {
  late _FakeRepo repo;
  late _NoopTokenStore tokenStore;
  late PrefsStore prefsStore;
  late RegisterController controller;

  setUp(() async {
    SharedPreferences.setMockInitialValues({
      'lifescale.device.id': 'device-test-1',
    });
    repo = _FakeRepo();
    tokenStore = _NoopTokenStore();
    prefsStore = PrefsStore(await SharedPreferences.getInstance());
    controller = RegisterController(repo, tokenStore, prefsStore);
  });

  group('sendCode', () {
    test('成功→status=awaitingCode + expireIn + 提示', () async {
      repo.sendResult = const SendCodeSuccess(expireIn: 600);
      await controller.sendCode(_baseForm);
      expect(controller.state.status, RegisterStatus.awaitingCode);
      expect(controller.state.expireIn, 600);
      expect(controller.state.message, contains('验证码已发送'));
    });

    test('邮箱已注册(40901)→status=error + 友好文案', () async {
      repo.sendResult = const SendCodeError(
        code: ResultCode.emailAlreadyRegistered,
        message: 'email exists',
      );
      await controller.sendCode(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, '该邮箱已注册，请直接登录');
    });

    test('内测码无效(40902)→status=error + 友好文案', () async {
      repo.sendResult = const SendCodeError(
        code: ResultCode.betaCodeInvalid,
        message: 'bad beta',
      );
      await controller.sendCode(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, '内测码无效或已不可用');
    });

    test('限频(40904)→status=error + 友好文案', () async {
      repo.sendResult = const SendCodeError(
        code: ResultCode.rateLimited,
        message: 'too frequent',
      );
      await controller.sendCode(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, '验证码发送过频，请稍后再试');
    });

    test('邮件失败(40905)→status=error + 友好文案', () async {
      repo.sendResult = const SendCodeError(
        code: ResultCode.emailSendFailed,
        message: 'smtp down',
      );
      await controller.sendCode(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, '验证邮件发送失败，请稍后重试');
    });

    test('网络异常(-1)→status=error + 网络文案', () async {
      repo.sendResult = const SendCodeError(
        code: ResultCode.unknown,
        message: 'network',
      );
      await controller.sendCode(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, contains('网络异常'));
    });
  });

  group('register', () {
    test('成功→status=success + user 资料且 token 已落地', () async {
      repo.registerResult = const RegisterSuccess(
        user: UserInfo(
          userCode: 'u-1',
          email: 'ka@example.com',
          phone: '13800000000',
          phoneVerified: false,
          nickname: 'ka',
          status: 'ACTIVE',
        ),
        tokens: AuthTokens(
          accessToken: 'at-xxx',
          refreshToken: 'rt-yyy',
          refreshTokenTtl: 2592000,
          tokenType: 'Bearer',
        ),
      );
      await controller.register(_baseForm);
      expect(controller.state.status, RegisterStatus.success);
      expect(controller.state.registeredUser, isNotNull);
      expect(controller.state.registeredUser!.userCode, 'u-1');
      expect(controller.state.registeredUser!.phoneVerified, isFalse);
      expect(tokenStore.savedAccess, 'at-xxx');
      expect(tokenStore.savedRefresh, 'rt-yyy');
      expect(controller.state.message, contains('注册成功'));
      expect(repo.registerDeviceId, 'device-test-1');
    });

    test('验证码错(40903)→status=error + 友好文案', () async {
      repo.registerResult = const RegisterError(
        code: ResultCode.codeInvalid,
        message: 'wrong code',
      );
      await controller.register(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, '邮箱验证失败，验证码可能已过期，请重新获取');
    });

    test('邮箱已注册(40901)→status=error + 友好文案', () async {
      repo.registerResult = const RegisterError(
        code: ResultCode.emailAlreadyRegistered,
        message: 'dup',
      );
      await controller.register(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, '该邮箱已注册，请直接登录');
    });

    test('网络异常(-1)→status=error + 网络文案', () async {
      repo.registerResult = const RegisterError(
        code: ResultCode.unknown,
        message: 'net',
      );
      await controller.register(_baseForm);
      expect(controller.state.status, RegisterStatus.error);
      expect(controller.state.message, contains('网络异常'));
    });
  });

  group('resetMessage', () {
    test('消费后 message 清空但 status/user 保留', () async {
      repo.registerResult = const RegisterSuccess(
        user: UserInfo(
          userCode: 'u-1',
          email: 'a@b.com',
          phone: '13800000000',
          phoneVerified: false,
          nickname: 'a',
          status: 'ACTIVE',
        ),
        tokens: AuthTokens(
          accessToken: 'at',
          refreshToken: 'rt',
          refreshTokenTtl: 1,
          tokenType: 'Bearer',
        ),
      );
      await controller.register(_baseForm);
      controller.resetMessage();
      expect(controller.state.message, isNull);
      expect(controller.state.status, RegisterStatus.success);
      expect(controller.state.registeredUser, isNotNull);
    });
  });

  group('device identity', () {
    test('登录与注册自动上报同一个安装级设备 ID', () async {
      repo.loginResult = const LoginSuccess(
        user: UserInfo(
          userCode: 'u-1',
          email: 'ka@example.com',
          phone: '13800000000',
          phoneVerified: false,
          nickname: 'ka',
          status: 'ACTIVE',
        ),
        tokens: AuthTokens(
          accessToken: 'login-at',
          refreshToken: 'login-rt',
          refreshTokenTtl: 1,
          tokenType: 'Bearer',
        ),
      );
      repo.registerResult = const RegisterError(
        code: ResultCode.codeInvalid,
        message: 'stop after request capture',
      );

      final loginController = LoginController(repo, tokenStore, prefsStore);
      await loginController.login(
        const LoginForm(identifier: 'ka@example.com', password: 'password'),
      );
      await controller.register(_baseForm);

      expect(loginController.state.status, LoginStatus.success);
      expect(repo.loginDeviceId, 'device-test-1');
      expect(repo.registerDeviceId, repo.loginDeviceId);
    });

    test('应用数据清除后生成新的设备 ID', () async {
      final originalId = prefsStore.getOrCreateDeviceId();
      SharedPreferences.setMockInitialValues({});
      final reinstalledStore = PrefsStore(
        await SharedPreferences.getInstance(),
      );

      final reinstalledId = reinstalledStore.getOrCreateDeviceId();
      expect(reinstalledId, isNotEmpty);
      expect(reinstalledId, isNot(originalId));
      expect(reinstalledStore.getOrCreateDeviceId(), reinstalledId);
    });
  });
}

class _FakeRepo implements AccountRepositoryPort {
  SendCodeResult sendResult = const SendCodeSuccess(expireIn: 600);
  RegisterResult registerResult = const RegisterError(
    code: ResultCode.unknown,
    message: 'unset',
  );
  LoginResult loginResult = const LoginError(
    code: ResultCode.unknown,
    message: 'unset',
  );
  String? registerDeviceId;
  String? loginDeviceId;

  @override
  Future<RegisterResult> register({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
    required String code,
    String? deviceId,
  }) async {
    registerDeviceId = deviceId;
    return registerResult;
  }

  @override
  Future<SendCodeResult> sendRegisterCode({
    required String email,
    required String phone,
    required String password,
    required String betaCode,
  }) async {
    return sendResult;
  }

  // ===== v0.3.1 占位实现（本测试只覆盖注册流程，新接口返回安全默认值）=====

  @override
  Future<LoginResult> login({
    required String identifier,
    required String password,
    String? deviceId,
  }) async {
    loginDeviceId = deviceId;
    return loginResult;
  }

  @override
  Future<RefreshResult> refresh({required String refreshToken}) async {
    return const RefreshError(code: ResultCode.unknown, message: 'not used');
  }

  @override
  Future<SimpleResult> logout({required String accessToken}) async {
    return const SimpleSuccess();
  }

  @override
  Future<ResetSentResult> requestPasswordReset({required String email}) async {
    return const ResetSentResult(expireIn: 600, displayMessage: 'not used');
  }

  @override
  Future<SimpleResult> confirmPasswordReset({
    required String resetToken,
    required String newPassword,
  }) async {
    return const SimpleSuccess();
  }

  @override
  Future<SimpleResult> changePassword({
    required String accessToken,
    required String oldPassword,
    required String newPassword,
  }) async {
    return const SimpleSuccess();
  }

  @override
  Future<LoginResult> getCurrentUser({required String accessToken}) async {
    return const LoginError(code: ResultCode.unknown, message: 'not used');
  }

  // v0.3.2 占位（本测试不覆盖）
  @override
  Future<ProfileResult> updateProfile({
    required String accessToken,
    required String nickname,
  }) async {
    return const ProfileError(code: ResultCode.unknown, message: 'not used');
  }

  @override
  Future<ProfileResult> requestEmailChange({
    required String accessToken,
    required String newEmail,
  }) async {
    return const ProfileError(code: ResultCode.unknown, message: 'not used');
  }

  @override
  Future<ProfileResult> confirmEmailChange({
    required String accessToken,
    required String newEmail,
    required String code,
  }) async {
    return const ProfileError(code: ResultCode.unknown, message: 'not used');
  }

  @override
  Future<ProfileResult> updatePhone({
    required String accessToken,
    required String phone,
  }) async {
    return const ProfileError(code: ResultCode.unknown, message: 'not used');
  }

  @override
  Future<List<SessionItem>> listSessions({required String accessToken}) async {
    return const [];
  }

  @override
  Future<SimpleResult> revokeSession({
    required String accessToken,
    required String jti,
  }) async {
    return const SimpleSuccess();
  }

  @override
  Future<SimpleResult> revokeOtherSessions({
    required String accessToken,
  }) async {
    return const SimpleSuccess();
  }
}

class _NoopTokenStore implements SecureTokenStorePort {
  String? savedAccess;
  String? savedRefresh;

  @override
  Future<void> clear() async {
    savedAccess = null;
    savedRefresh = null;
  }

  @override
  Future<String?> getAccessToken() async => savedAccess;

  @override
  Future<String?> getRefreshToken() async => savedRefresh;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    savedAccess = accessToken;
    savedRefresh = refreshToken;
  }
}
