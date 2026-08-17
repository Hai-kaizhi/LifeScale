import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/account/data/account_repository.dart';
import '../features/account/data/mock_account_repository.dart';
import '../features/sync/data/sync_repository.dart';
import '../features/sync/domain/network_guard.dart';
import '../features/sync/domain/sync_engine.dart';
import 'service/api_client.dart';
import 'service/file_kernel_service.dart';
import 'service/private_vault_service.dart';
import 'service/sync_service.dart';
import 'operation/draft_flush_registry.dart';
import 'operation/repository_read_port.dart';
import 'operation/vault_operation_coordinator.dart';
import 'storage/derivative_cache.dart';
import 'storage/prefs_store.dart';
import 'storage/secure_token_store.dart';
import 'storage/vault_storage.dart';

/// Riverpod 根 providers（v0.2 本地优先；R-130 起新增账号/网络 provider）。
///
/// 文件真相模型下 SQLite 仅作衍生缓存（R-INF-204）；账号体系为可选叠加层，
/// 注册成功后 token 存 Keystore，本地记录不依赖账号。

/// 非敏感本地偏好（deviceId + 主题）。main.dart 用 override 注入实例。
final prefsStoreProvider = Provider<PrefsStore>((ref) {
  throw UnimplementedError('prefsStoreProvider 未在 main.dart override');
});

final draftFlushRegistryProvider = Provider<DraftFlushRegistry>(
  (ref) => globalDraftFlushRegistry,
);

final vaultOperationCoordinatorProvider = Provider<VaultOperationCoordinator>(
  (ref) => globalVaultOperationCoordinator,
);

final repositoryReadPortProvider = Provider<RepositoryReadPort>(
  (ref) => const FileSystemRepositoryReadPort(),
);

/// 文件真相读写内核服务。
final fileKernelServiceProvider = Provider<FileKernelService>(
  (ref) => FileKernelService(),
);

/// 私有仓库初始化服务。
final privateVaultServiceProvider = Provider<PrivateVaultService>(
  (ref) => PrivateVaultService(),
);

/// 衍生缓存（FTS5 可重建）。延迟初始化：首次访问时 open。
final derivativeCacheProvider = FutureProvider<DerivativeCache>((ref) async {
  return DerivativeCache.open();
});

/// VaultStorage 便捷访问（静态方法集合，provider 仅作占位便于测试替换）。
final vaultStorageProvider = Provider<VaultStorageHandle>((ref) {
  return VaultStorageHandle();
});

/// VaultStorage 句柄（静态方法的包装，便于 mock 测试）。
class VaultStorageHandle {
  Future<String?> readDaily(String date) => VaultStorage.readDaily(date);
  Future<String> writeDaily(String date, String md) =>
      VaultStorage.writeDaily(date, md);
  Future<String?> readVaultFile(String path) =>
      VaultStorage.readVaultFile(path);
  Future<String> writeVaultFile(String path, String content) =>
      VaultStorage.writeVaultFile(path, content);
  Future<bool> exists(String path) => VaultStorage.exists(path);
  Future<List<String>> listDailyNames() => VaultStorage.listDailyNames();
}

// —— R-130 账号/网络 provider（可选叠加层，不破坏本地优先）——

/// 后端 API 基址。
///
/// 通过 `--dart-define=LIFESCALE_API_BASE=...` 注入，便于在模拟器、真机、测试环境间切换：
/// - Android 模拟器默认 `http://10.0.2.2:18080`（10.0.2.2 是模拟器访问宿主机的标准地址）。
/// - 真机调试时传宿主机局域网 IP，如 `http://192.168.x.x:18080`。
/// - 生产环境由打包流程注入 HTTPS 网关地址。
const String _apiBase = String.fromEnvironment(
  'LIFESCALE_API_BASE',
  defaultValue: 'http://10.0.2.2:18080',
);

/// 后端 HTTP 客户端单例。
final apiClientProvider = Provider<ApiClient>(
  (ref) => ApiClient(baseUrl: _apiBase),
);

/// 安全令牌存储（Android Keystore）。
const bool _mockEnabled = bool.fromEnvironment('LIFESCALE_MOCK');

final secureTokenStoreProvider = Provider<SecureTokenStorePort>(
  (ref) => _mockEnabled ? InMemorySecureTokenStore() : SecureTokenStore(),
);

/// 账号仓储（注入 [apiClientProvider]，可 mock 可真实）。
final accountRepositoryProvider = Provider<AccountRepositoryPort>(
  (ref) => _mockEnabled
      ? MockAccountRepository()
      : AccountRepository(ref.watch(apiClientProvider)),
);

// —— v0.4.0 云同步 provider（R-INF-209 / R-144）——

/// 本地同步引擎单例（队列持久化 + 清单扫描）。
final syncServiceProvider = Provider<SyncService>((ref) => SyncService.instance);

/// 云同步远端仓储（注入 [apiClientProvider]）。
final syncRepositoryProvider = Provider<SyncRepository>(
  (ref) => SyncRepository(ref.watch(apiClientProvider)),
);

// —— v0.4.1 增量同步闭环 provider（R-145/R-147）——

/// 网络可用性门控单例（蜂窝、Wi-Fi、以太网均可同步）。
final networkGuardProvider = Provider<NetworkGuard>((ref) => NetworkGuard());

/// 同步运行循环单例（增量上传/拉取发动机）。
/// token 由 controller 在同步启用时通过 updateAccessToken 注入刷新。
final syncEngineProvider = Provider<SyncEngine>(
  (ref) => SyncEngine(
    repository: ref.watch(syncRepositoryProvider),
    syncService: SyncService.instance,
    networkGuard: ref.watch(networkGuardProvider),
    getAccessToken: () => _cachedAccessToken,
  ),
);

/// 手动重新打开云端冲突列表的信号（同步状态页/文件预览共用）。
final cloudConflictOpenSignalProvider = StateProvider<int>((ref) => 0);

/// 内存缓存的访问令牌（由登录/刷新时更新，供 SyncEngine 同步读取）。
String? _cachedAccessToken;

/// 更新内存缓存的访问令牌（登录/刷新/开启同步时调用）。
void updateCachedAccessToken(String? token) {
  _cachedAccessToken = token;
}

/// 登录/注册成功后重启同步引擎（R7）。
///
/// 登出（MinePage._logout）会 stop 引擎；重新登录后若本地已开启云同步，
/// 必须重新 start，否则同步会静默停止直到重启 App。
Future<void> restartSyncEngineForSession(Ref ref, String accessToken) async {
  try {
    final syncService = SyncService.instance;
    await syncService.prepareForAccessToken(accessToken);
    final state = await syncService.loadState();
    if (!state.enabled) return;
    updateCachedAccessToken(accessToken);
    final engine = ref.read(syncEngineProvider);
    engine.updateAccessToken(accessToken);
    engine.start();
  } catch (_) {
    // 重启失败不阻断登录成功；下一次周期/前台恢复会再尝试
  }
}
