import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/service/sync_service.dart';
import '../../../core/storage/prefs_store.dart';
import '../../../core/storage/secure_token_store.dart';
import '../data/account_repository.dart';
import '../domain/register_state.dart';

/// 注册控制器依赖的账号仓储端口（便于测试注入 fake）。
typedef AccountRepositoryLike = AccountRepositoryPort;

/// 注册控制器依赖的令牌存储端口（便于测试注入 fake）。
typedef SecureTokenStoreLike = SecureTokenStorePort;

/// 注册表单数据（步骤间共享，UI 提交时打包传入 controller）。
class RegisterForm {
  const RegisterForm({
    required this.email,
    required this.phone,
    required this.password,
    required this.betaCode,
    this.code = '',
    this.deviceId,
  });

  final String email;
  final String phone;
  final String password;
  final String betaCode;
  final String code;
  final String? deviceId;
}

/// 注册控制器（仿 search_controller 模式：StateNotifier + status + message）。
///
/// 负责：
/// - 调用 [AccountRepositoryPort] 发送验证码 / 完成注册。
/// - 注册成功后将 token 写入 [SecureTokenStorePort]（Android Keystore）。
/// - 维护 [RegisterState]：status 流转 + 一次性 message（UI SnackBar 消费）。
class RegisterController extends StateNotifier<RegisterState> {
  RegisterController(
    this._repository,
    this._tokenStore,
    this._prefsStore, {
    this.onSessionStarted,
  }) : super(const RegisterState());

  final AccountRepositoryLike _repository;
  final SecureTokenStoreLike _tokenStore;
  final PrefsStore _prefsStore;

  /// 注册（即登录）成功后的回调（R7）：重启 SyncEngine 等会话级收尾。
  final Future<void> Function(String accessToken)? onSessionStarted;

  /// 发送注册验证码。
  ///
  /// 成功 → status=awaitingCode，expireIn 填充，message 提示已发送。
  /// 失败 → status=error，message 为错误码对应的友好文案。
  Future<void> sendCode(RegisterForm form) async {
    state = state.copyWith(
      status: RegisterStatus.sendingCode,
      clearMessage: true,
    );
    final result = await _repository.sendRegisterCode(
      email: form.email,
      phone: form.phone,
      password: form.password,
      betaCode: form.betaCode,
    );
    switch (result) {
      case SendCodeSuccess(:final expireIn):
        state = state.copyWith(
          status: RegisterStatus.awaitingCode,
          expireIn: expireIn,
          message: '验证码已发送，10 分钟内有效',
        );
      case SendCodeError(:final code):
        state = state.copyWith(
          status: RegisterStatus.error,
          message: friendlyMessageForResultCode(code),
        );
    }
  }

  /// 完成注册。
  ///
  /// 成功 → status=success，registeredUser 填充，token 落地 Keystore，
  /// message 提示注册成功。
  /// 失败 → status=error，message 为错误码对应友好文案。
  Future<void> register(RegisterForm form) async {
    state = state.copyWith(
      status: RegisterStatus.registering,
      clearMessage: true,
    );
    final result = await _repository.register(
      email: form.email,
      phone: form.phone,
      password: form.password,
      betaCode: form.betaCode,
      code: form.code,
      deviceId: form.deviceId ?? _prefsStore.getOrCreateDeviceId(),
    );
    switch (result) {
      case RegisterSuccess(:final user, :final tokens):
        await SyncService.instance.prepareForAccessToken(
          tokens.accessToken,
          fallbackAccountKey: 'user-code:${user.userCode}',
        );
        // token 落地 Keystore（失败不阻断成功态，仅记录到 message）。
        try {
          await _tokenStore.saveTokens(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
          );
        } catch (_) {
          // 持久化失败不影响 UI 展示账号资料；下次启动未登录态会引导重登。
        }
        // 注册即登录：更新内存缓存 token，供 SyncEngine 增量同步使用
        updateCachedAccessToken(tokens.accessToken);
        // R7：若本地已开启云同步则重启引擎（冷启动恢复路径由 AppShell 负责）
        await onSessionStarted?.call(tokens.accessToken);
        state = state.copyWith(
          status: RegisterStatus.success,
          registeredUser: user,
          message: '注册成功，已登录',
        );
      case RegisterError(:final code):
        state = state.copyWith(
          status: RegisterStatus.error,
          message: friendlyMessageForResultCode(code),
        );
    }
  }

  /// 一次性消息消费（SnackBar 已展示后调用，避免重复弹出）。
  void resetMessage() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
  }
}

/// 注册控制器 provider。
///
/// 依赖 [accountRepositoryProvider] 与 [secureTokenStoreProvider]。
final registerControllerProvider =
    StateNotifierProvider<RegisterController, RegisterState>((ref) {
      final repository = ref.watch(accountRepositoryProvider);
      final tokenStore = ref.watch(secureTokenStoreProvider);
      final prefsStore = ref.watch(prefsStoreProvider);
      return RegisterController(
        repository,
        tokenStore,
        prefsStore,
        onSessionStarted: (accessToken) =>
            restartSyncEngineForSession(ref, accessToken),
      );
    });
