import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/service/api_client.dart';
import 'package:lifescale_mobile/core/service/sync_service.dart';
import 'package:lifescale_mobile/features/sync/data/sync_repository.dart';
import 'package:lifescale_mobile/features/sync/domain/network_guard.dart';
import 'package:lifescale_mobile/features/sync/domain/sync_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// SyncEngine 手动同步语义（R6）与网络门控行为。
///
/// 依赖 connectivity_plus 的 method/event channel 在测试环境默认不可用，
/// 这里 mock 为"无网络"（ConnectivityResult.none），正好覆盖网络门控分支。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const methodChannel = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const eventChannel = EventChannel('dev.fluttercommunity.plus/connectivity/status');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(methodChannel, (call) async {
      return <String>['none'];
    });
    messenger.setMockStreamHandler(
      eventChannel,
      MockStreamHandler.inline(
        onListen: (arguments, events) {
          // 保持静默：connectivity 事件流在测试中不推任何事件
        },
      ),
    );
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(methodChannel, null);
    messenger.setMockStreamHandler(eventChannel, null);
  });

  SyncEngine buildEngine({String? Function()? getAccessToken}) {
    final apiClient = ApiClient(baseUrl: 'http://localhost:0');
    return SyncEngine(
      repository: SyncRepository(apiClient),
      syncService: SyncService.instance,
      networkGuard: NetworkGuard(),
      getAccessToken: getAccessToken ?? () => null,
    );
  }

  test('runOnce 无 token 返回 false，不再假成功（R6）', () async {
    final engine = buildEngine(getAccessToken: () => null);

    expect(await engine.runOnce(), isFalse);
  });

  test('runOnce 有 token 但网络被门控返回 false（R6）', () async {
    final engine = buildEngine(getAccessToken: () => 'mock-token');

    expect(await engine.runOnce(), isFalse);
    expect(engine.status.phase, 'waiting-network');
  });
}
