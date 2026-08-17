import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'core/providers.dart';
import 'core/storage/derivative_cache.dart';
import 'core/storage/prefs_store.dart';
import 'features/data_export/data/cache_rebuild_service.dart';
import 'features/data_export/data_export_providers.dart';

/// 应用入口（复用旧移动端的 runZonedGuarded + 可见错误页 bootstrap 模式）。
///
/// 任何 bootstrap 失败都渲染红色可选中文本错误页（不白屏）。
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  String? bootErr;
  PrefsStore? prefs;

  // 1. 初始化 SharedPreferences（冷启动偏好）。
  try {
    prefs = PrefsStore(await SharedPreferences.getInstance());
  } catch (e, st) {
    bootErr = 'SharedPreferences 初始化失败：$e\n$st';
  }

  // 2. 应用 bootstrap（路径 + 私有仓库准备 + 衍生缓存预热）。
  DerivativeCache? prewarmedCache;
  CacheRebuildService? prewarmedRebuild;
  if (bootErr == null) {
    try {
      final result = await bootstrap();
      if (!result.ok) {
        bootErr = result.error;
      } else {
        prewarmedCache = result.cache;
        prewarmedRebuild = result.cacheRebuild;
      }
    } catch (e, st) {
      bootErr = 'Bootstrap 失败：$e\n$st';
    }
  }

  // 3. 渲染：错误页 or 正常 App。
  runApp(
    ProviderScope(
      overrides: [
        if (prefs != null) prefsStoreProvider.overrideWithValue(prefs),
        if (prewarmedCache != null)
          derivativeCacheProvider.overrideWith((ref) async => prewarmedCache!),
        if (prewarmedRebuild != null)
          cacheRebuildServiceProvider.overrideWith(
            (ref) async => prewarmedRebuild!,
          ),
      ],
      child: bootErr == null
          ? const LifeScaleApp()
          : _BootstrapErrorApp(bootErr),
    ),
  );
  // 4. runZonedGuarded 捕获未处理的异步异常（兜底）。
}

/// 可见错误页（红底、可选中文本、长按复制）。
class _BootstrapErrorApp extends StatelessWidget {
  const _BootstrapErrorApp(this.error);

  final String error;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        backgroundColor: const Color(0xFFB00020),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SelectionArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '应用启动失败',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Text(
                        error,
                        style: const TextStyle(
                          color: Colors.white,
                          fontFamily: 'monospace',
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
