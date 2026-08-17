import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../../../core/service/sync_service.dart';
import '../../../core/storage/prefs_store.dart';
import '../../../core/storage/secure_token_store.dart';
import '../data/account_repository.dart';
import '../domain/login_state.dart';

/// 登录控制器依赖的账号仓储端口（便于测试注入 fake）。
typedef LoginRepositoryLike = AccountRepositoryPort;

/// 登录控制器依赖的令牌存储端口。
typedef LoginTokenStoreLike = SecureTokenStorePort;

/// 登录表单数据。
class LoginForm {
  const LoginForm({
    required this.identifier,
    required this.password,
    this.deviceId,
  });

  final String identifier;
  final String password;
  final String? deviceId;
}

/// 登录控制器（R-132，仿 register_controller 模式：StateNotifier + status + message）。
///
/// 负责：
/// - 调用 [AccountRepositoryPort.login]；
/// - 成功后将 token 写入 [SecureTokenStorePort]（Android Keystore）；
/// - 维护 [LoginState]：status 流转 + 一次性 message。
class LoginController extends StateNotifier<LoginState> {
  LoginController(
    this._repository,
    this._tokenStore,
    this._prefsStore, {
    this.onSessionStarted,
  }) : super(const LoginState());

  final LoginRepositoryLike _repository;
  final LoginTokenStoreLike _tokenStore;
  final PrefsStore _prefsStore;

  /// 登录成功后的回调（R7）：重启 SyncEngine 等会话级收尾。
  final Future<void> Function(String accessToken)? onSessionStarted;

  /// 提交登录。
  Future<void> login(LoginForm form) async {
    state = state.copyWith(status: LoginStatus.loggingIn, clearMessage: true);
    final result = await _repository.login(
      identifier: form.identifier,
      password: form.password,
      deviceId: form.deviceId ?? _prefsStore.getOrCreateDeviceId(),
    );
    switch (result) {
      case LoginSuccess(:final user, :final tokens):
        await SyncService.instance.prepareForAccessToken(
          tokens.accessToken,
          fallbackAccountKey: 'user-code:${user.userCode}',
        );
        try {
          await _tokenStore.saveTokens(
            accessToken: tokens.accessToken,
            refreshToken: tokens.refreshToken,
          );
        } catch (_) {
          // 持久化失败不阻断 UI 展示账号资料
        }
        // 更新内存缓存 token，供 SyncEngine 增量同步使用
        updateCachedAccessToken(tokens.accessToken);
        // R7：登出时引擎被 stop，重新登录后若本地已开启云同步则重启引擎
        await onSessionStarted?.call(tokens.accessToken);
        state = state.copyWith(
          status: LoginStatus.success,
          loggedInUser: user,
          message: '登录成功',
        );
      case LoginError(:final code):
        state = state.copyWith(
          status: LoginStatus.error,
          message: friendlyMessageForLoginResultCode(code),
        );
    }
  }

  /// 一次性消息消费。
  void resetMessage() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
  }

  void reset() {
    state = const LoginState();
  }
}

/// 登录控制器 provider（依赖 accountRepositoryProvider 与 secureTokenStoreProvider）。
final loginControllerProvider =
    StateNotifierProvider<LoginController, LoginState>((ref) {
      final repository = ref.watch(accountRepositoryProvider);
      final tokenStore = ref.watch(secureTokenStoreProvider);
      final prefsStore = ref.watch(prefsStoreProvider);
      return LoginController(
        repository,
        tokenStore,
        prefsStore,
        onSessionStarted: (accessToken) =>
            restartSyncEngineForSession(ref, accessToken),
      );
    });
