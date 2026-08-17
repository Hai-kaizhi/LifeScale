import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lifescale_mobile/core/providers.dart';
import 'package:lifescale_mobile/core/service/api_client.dart';
import 'package:lifescale_mobile/core/storage/prefs_store.dart';
import 'package:lifescale_mobile/core/storage/secure_token_store.dart';
import 'package:lifescale_mobile/features/sync/data/sync_model.dart';
import 'package:lifescale_mobile/features/sync/data/sync_repository.dart';
import 'package:lifescale_mobile/features/sync/presentation/sync_settings_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 可注入的假 SyncRepository：getManifest/getStatus 返回可控数据，
/// 其余方法不会在未登录/未开启场景被调用。
class _FakeSyncRepository extends SyncRepository {
  _FakeSyncRepository({this.manifest, this.failManifest = false})
    : super(ApiClient(baseUrl: 'http://localhost:0'));

  final SyncManifest? manifest;
  final bool failManifest;

  @override
  Future<SyncManifest?> getManifest({required String accessToken}) async =>
      failManifest ? null : manifest;

  @override
  Future<SyncCloudStatus?> getStatus({required String accessToken}) async =>
      const SyncCloudStatus(
        accountState: 'CLOUD_READY',
        cloudInitialized: true,
        currentDeviceEnabled: true,
        enabledDeviceCount: 2,
        vaultId: 'vault',
        vaultStatus: null,
        quotaUsed: 0,
        quotaLimit: 0,
      );
}

/// 云同步设置页登录态与云端文件区（R-INF-210 / R-144 / R-151）。
Future<Widget> _testApp({
  Map<String, Object> prefs = const {},
  InMemorySecureTokenStore? tokenStore,
  SyncManifest? manifest,
  bool failManifest = false,
}) async {
  SharedPreferences.setMockInitialValues({
    'lifescale.device.id': 'widget-device-test',
    ...prefs,
  });
  final prefsStore = PrefsStore(await SharedPreferences.getInstance());
  return ProviderScope(
    overrides: [
      secureTokenStoreProvider.overrideWithValue(
        tokenStore ?? InMemorySecureTokenStore(),
      ),
      prefsStoreProvider.overrideWithValue(prefsStore),
      syncRepositoryProvider.overrideWithValue(
        _FakeSyncRepository(manifest: manifest, failManifest: failManifest),
      ),
    ],
    child: const MaterialApp(home: SyncSettingsPage()),
  );
}

/// connectivity_plus 在测试环境无插件，mock 为无网络（不影响未开启场景）。
void _mockConnectivity() {
  const methodChannel = MethodChannel('dev.fluttercommunity.plus/connectivity');
  const eventChannel = EventChannel('dev.fluttercommunity.plus/connectivity/status');
  final messenger = TestDefaultBinaryMessengerBinding
      .instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(methodChannel, (call) async {
    return <String>['none'];
  });
  messenger.setMockStreamHandler(
    eventChannel,
    MockStreamHandler.inline(
      onListen: (arguments, events) {
        // 静默：不推任何连接事件
      },
    ),
  );
}

void _setViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    _mockConnectivity();
  });

  testWidgets('未登录时即使本地残留开启偏好也不显示"已同步"', (tester) async {
    _setViewport(tester);

    // 模拟"曾开启云同步后登出"：token 已清空，但偏好仍为 enabled=true
    await tester.pumpWidget(await _testApp(prefs: {
      'lifescale_sync_enabled': true,
    }));
    await tester.pumpAndSettle();

    expect(find.text('云同步未开启'), findsOneWidget);
    expect(
      find.text('登录账号后可开启云同步，安全备份你的本地数据。'),
      findsOneWidget,
    );
    // 未登录时不应出现"已开启/已同步"类文案与徽标
    expect(find.text('已同步'), findsNothing);
    expect(find.text('云同步已开启'), findsNothing);
    expect(find.text('自动同步运行中（每 60 秒检查一次）'), findsNothing);
    expect(find.text('空闲'), findsNothing);
    // 未登录时不显示云端文件区
    expect(find.textContaining('云端文件'), findsNothing);
  });

  testWidgets('未登录且从未开启时显示未开启提示', (tester) async {
    _setViewport(tester);

    await tester.pumpWidget(await _testApp());
    await tester.pumpAndSettle();

    expect(find.text('云同步未开启'), findsOneWidget);
    expect(find.text('已同步'), findsNothing);
  });

  testWidgets('已开启且登录时云端文件区显示空态', (tester) async {
    _setViewport(tester);
    final tokenStore = InMemorySecureTokenStore();
    await tokenStore.saveTokens(accessToken: 'mock-token', refreshToken: 'r');

    await tester.pumpWidget(await _testApp(
      prefs: {'lifescale_sync_enabled': true},
      tokenStore: tokenStore,
      manifest: const SyncManifest(headRev: 0, files: [], directories: []),
    ));
    await tester.pumpAndSettle();

    expect(find.text('云同步已开启'), findsOneWidget);
    expect(find.textContaining('云端文件'), findsOneWidget);
    expect(find.text('云端还没有文件'), findsOneWidget);
    expect(
      find.text('开启云同步后，知识库文件会自动备份到这里'),
      findsOneWidget,
    );
  });

  testWidgets('已开启且登录时云端文件区显示文件列表', (tester) async {
    _setViewport(tester);
    final tokenStore = InMemorySecureTokenStore();
    await tokenStore.saveTokens(accessToken: 'mock-token', refreshToken: 'r');

    final manifest = SyncManifest(
      headRev: 5,
      files: [
        ManifestFileEntry(
          objectId: 'o1',
          versionNo: 2,
          path: '我的记录/每日卡片/2026-08-10.md',
          contentHash: 'h',
          size: 2300,
          mediaType: 'text/markdown',
          updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
        ),
        ManifestFileEntry(
          objectId: 'o2',
          versionNo: 1,
          path: 'b.md',
          contentHash: 'h2',
          size: 150,
          mediaType: 'text/markdown',
          updatedAt: DateTime.now().subtract(const Duration(days: 1)),
        ),
      ],
      directories: const ['我的记录/'],
    );
    await tester.pumpWidget(await _testApp(
      prefs: {'lifescale_sync_enabled': true},
      tokenStore: tokenStore,
      manifest: manifest,
    ));
    await tester.pumpAndSettle();

    // 摘要：2 个文件 · 2.4 KB（2300+150=2450 B → 2.4 KB）
    expect(find.textContaining('2 个文件'), findsOneWidget);
    // 根目录：目录在前（我的记录）、文件 b.md 在后
    expect(find.text('我的记录'), findsOneWidget);
    expect(find.text('b.md'), findsOneWidget);
    expect(find.text('2.3 KB · 2小时前'), findsNothing); // 子目录文件不在根
  });

  testWidgets('已开启且登录时云端文件读取失败显示错误态', (tester) async {
    _setViewport(tester);
    final tokenStore = InMemorySecureTokenStore();
    await tokenStore.saveTokens(accessToken: 'mock-token', refreshToken: 'r');

    await tester.pumpWidget(await _testApp(
      prefs: {'lifescale_sync_enabled': true},
      tokenStore: tokenStore,
      failManifest: true,
    ));
    await tester.pumpAndSettle();

    expect(find.textContaining('云端文件读取失败'), findsOneWidget);
    expect(find.text('重试'), findsOneWidget);
  });
}
