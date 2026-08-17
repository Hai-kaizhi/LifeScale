import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_shell.dart';
import 'router.dart';
import '../core/storage/app_paths.dart';
import '../core/storage/derivative_cache.dart';
import '../core/theme/design_tokens.dart';
import '../core/theme/theme_providers.dart';
import '../core/theme/tone_theme_extension.dart';
import '../core/operation/repository_read_port.dart';
import '../features/data_export/data/cache_rebuild_service.dart';
import '../features/data_export/data/vault_export_service.dart';

/// 应用根 widget（MaterialApp.router + 时段色调）。
///
/// 复用旧移动端 LifeScaleApp 模式：色调由 ThemeController 驱动，Material 组件自动跟随。
class LifeScaleApp extends ConsumerWidget {
  const LifeScaleApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ref.watch(currentTokensProvider);
    final isDark = tokens.isDark;
    return MaterialApp.router(
      title: 'LifeScale',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: isDark ? Brightness.dark : Brightness.light,
        colorScheme: ColorScheme(
          brightness: isDark ? Brightness.dark : Brightness.light,
          primary: tokens.primary,
          onPrimary: _onColorOf(tokens.primary),
          secondary: tokens.secondary,
          onSecondary: _onColorOf(tokens.secondary),
          error: tokens.error,
          onError: _onColorOf(tokens.error),
          surface: tokens.card,
          onSurface: tokens.text,
        ),
        scaffoldBackgroundColor: Colors.transparent,
        extensions: [ToneThemeExtension(tokens)],
      ),
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('zh')],
      routerConfig: buildRouter(),
      builder: (context, child) {
        // 奶油纯色背景（对齐桌面端 #fafaf7，去蓝紫渐变）。
        return Container(color: DesignTokens.bg, child: child);
      },
    );
  }

  /// 按亮度返回前景色（黑/白）。
  Color _onColorOf(Color bg) {
    return bg.computeLuminance() > 0.5 ? const Color(0xFF1A1A1A) : Colors.white;
  }
}

/// bootstrap 完成后的结果，供 main.dart 决定渲染正常 App 还是错误页。
class BootstrapResult {
  BootstrapResult({this.error, this.cache, this.cacheRebuild});
  final String? error;

  /// 预热的衍生缓存实例（搜索/回收站等依赖，避免首屏未就绪崩溃）。
  final DerivativeCache? cache;
  final CacheRebuildService? cacheRebuild;
  bool get ok => error == null;
}

/// 应用 bootstrap：初始化路径 + 预热衍生缓存（替代旧移动端的 SQLite 初始化）。
///
/// 任何失败都返回非 null error；main.dart 据此渲染可见错误页（不白屏）。
Future<BootstrapResult> bootstrap() async {
  try {
    await AppPaths.init();
    await VaultExportService.cleanupInterruptedOperations();
    // 预热衍生缓存：搜索/回收站首屏即用，避免 cache 未就绪崩溃。
    // 私有仓库初始化在 TodayPage 首帧触发（避免阻塞首屏）。
    final cache = await DerivativeCache.open();
    final rebuild = CacheRebuildService(
      cache,
      const FileSystemRepositoryReadPort(),
    );
    unawaited(rebuild.rebuild());
    return BootstrapResult(cache: cache, cacheRebuild: rebuild);
  } catch (e, st) {
    return BootstrapResult(error: '$e\n$st');
  }
}

/// 供 AppShell 引用的占位（避免循环导入）：实际类型在 app_shell.dart。
typedef AppTabAlias = AppTab;
