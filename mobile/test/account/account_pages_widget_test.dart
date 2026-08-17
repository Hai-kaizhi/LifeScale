import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:lifescale_mobile/core/providers.dart';
import 'package:lifescale_mobile/core/storage/prefs_store.dart';
import 'package:lifescale_mobile/core/storage/secure_token_store.dart';
import 'package:lifescale_mobile/features/account/data/mock_account_repository.dart';
import 'package:lifescale_mobile/features/account/presentation/forgot_password_page.dart';
import 'package:lifescale_mobile/features/account/presentation/login_page.dart';
import 'package:lifescale_mobile/features/account/presentation/register_page.dart';
import 'package:lifescale_mobile/features/mine/mine_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Widget> _testApp(String initialLocation) async {
  SharedPreferences.setMockInitialValues({
    'lifescale.device.id': 'widget-device-test',
  });
  final prefsStore = PrefsStore(await SharedPreferences.getInstance());
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      GoRoute(path: '/mine', builder: (_, __) => const MinePage()),
      GoRoute(path: '/account/login', builder: (_, __) => const LoginPage()),
      GoRoute(
        path: '/account/register',
        builder: (_, __) => const RegisterPage(),
      ),
      GoRoute(
        path: '/account/forgot-password',
        builder: (_, __) => const ForgotPasswordPage(),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      accountRepositoryProvider.overrideWithValue(MockAccountRepository()),
      secureTokenStoreProvider.overrideWithValue(InMemorySecureTokenStore()),
      prefsStoreProvider.overrideWithValue(prefsStore),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void _setViewport(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  testWidgets('Mine 未登录时显示账号卡和本地功能分组', (tester) async {
    _setViewport(tester, const Size(412, 915));

    await tester.pumpWidget(await _testApp('/mine'));
    await tester.pumpAndSettle();

    expect(find.text('登录 LifeScale'), findsOneWidget);
    expect(find.text('账号与安全'), findsNothing);
    expect(find.text('本地数据'), findsOneWidget);
    expect(find.text('其他'), findsOneWidget);
  });

  testWidgets('Login 使用邮箱或手机号并提供找回和注册路由', (tester) async {
    _setViewport(tester, const Size(360, 800));
    await tester.pumpWidget(await _testApp('/account/login'));
    await tester.pumpAndSettle();

    expect(find.text('欢迎回来'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(2));
    expect(find.text('name@example.com / 13812345678'), findsOneWidget);
    expect(find.text('忘记密码？'), findsOneWidget);
    expect(find.text('去注册'), findsOneWidget);
  });

  testWidgets('Register 显示两步进度、全部必填字段和手机号用途', (tester) async {
    _setViewport(tester, const Size(360, 800));
    await tester.pumpWidget(await _testApp('/account/register'));
    await tester.pumpAndSettle();

    expect(find.text('账号信息'), findsOneWidget);
    expect(find.text('邮箱验证'), findsOneWidget);
    expect(find.byType(TextFormField), findsNWidgets(4));
    expect(find.textContaining('手机号 + 密码登录'), findsOneWidget);
    expect(find.text('已有账号？'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);
  });

  testWidgets('ForgotPassword 明确只通过已验证注册邮箱恢复', (tester) async {
    _setViewport(tester, const Size(412, 915));
    await tester.pumpWidget(await _testApp('/account/forgot-password'));
    await tester.pumpAndSettle();

    expect(find.text('找回密码'), findsWidgets);
    expect(find.textContaining('已验证的注册邮箱'), findsWidgets);
    expect(find.textContaining('即使你使用手机号登录'), findsOneWidget);
    expect(find.text('发送'), findsOneWidget);
  });
}
