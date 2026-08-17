import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 安全令牌存储端口（解耦 controller 与实现，便于 mock 测试）。
abstract interface class SecureTokenStorePort {
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  });

  Future<String?> getAccessToken();

  Future<String?> getRefreshToken();

  Future<void> clear();
}

/// 安全令牌存储（R-130 注册成功后存 token）。
///
/// 在 Android 上使用 Keystore（`flutter_secure_storage` 默认实现），
/// key 统一加 `lifescale_user_` 前缀，与中台/旧账号体系隔离。
class SecureTokenStore implements SecureTokenStorePort {
  SecureTokenStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// access token 存储键。
  static const String _accessKey = 'lifescale_user_access_token';

  /// refresh token 存储键。
  static const String _refreshKey = 'lifescale_user_refresh_token';

  /// 保存登录令牌（注册/登录成功后调用）。
  ///
  /// 任意一个为空字符串则不写入对应字段（避免用空串覆盖旧值）。
  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    if (accessToken.isNotEmpty) {
      await _storage.write(key: _accessKey, value: accessToken);
    }
    if (refreshToken.isNotEmpty) {
      await _storage.write(key: _refreshKey, value: refreshToken);
    }
  }

  /// 读取 access token（未登录或被清除时返回 null）。
  @override
  Future<String?> getAccessToken() async {
    return _storage.read(key: _accessKey);
  }

  /// 读取 refresh token（未登录或被清除时返回 null）。
  @override
  Future<String?> getRefreshToken() async {
    return _storage.read(key: _refreshKey);
  }

  /// 清除全部令牌（登出/切换账号时调用）。
  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }
}

/// Mock 模式使用的进程内令牌存储，不接触 Android Keystore。
class InMemorySecureTokenStore implements SecureTokenStorePort {
  String? _accessToken;
  String? _refreshToken;

  @override
  Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    _accessToken = accessToken;
    _refreshToken = refreshToken;
  }

  @override
  Future<String?> getAccessToken() async => _accessToken;

  @override
  Future<String?> getRefreshToken() async => _refreshToken;

  @override
  Future<void> clear() async {
    _accessToken = null;
    _refreshToken = null;
  }
}
