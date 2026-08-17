import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/account/presentation/register_page.dart';
import '../features/account/presentation/login_page.dart';
import '../features/account/presentation/forgot_password_page.dart';
import '../features/account/presentation/change_password_page.dart';
import '../features/account/presentation/profile_page.dart';
import '../features/account/presentation/session_manager_page.dart';
import '../features/notes/note_editor_page.dart';
import '../features/knowledge_base/presentation/trash_page.dart';
import '../features/knowledge_base/presentation/vault_file_preview_page.dart';
import '../features/search/presentation/search_page.dart';
import '../features/data_export/presentation/data_export_page.dart';
import '../features/data_export/presentation/file_picker_page.dart';
import '../features/sync/presentation/sync_settings_page.dart';
import '../features/sync/presentation/first_sync_page.dart';
import 'app_shell.dart';

/// 应用路由（v0.2.2 在 v0.2.1 基础上新增：知识库编辑器 / 搜索 / 回收站）。
GoRouter buildRouter() {
  return GoRouter(
    initialLocation: '/today',
    routes: [
      GoRoute(
        path: '/today',
        builder: (context, state) {
          final tab = state.uri.queryParameters['tab'];
          final date = state.uri.queryParameters['date'];
          return AppShell(initialTab: _parseTab(tab), initialDate: date);
        },
      ),
      // 知识库笔记编辑器（R-116）。path 为仓库相对路径。
      // 调用方用 Uri.encodeComponent 编码；go_router 解析 query 参数时已自动解码，
      // 这里不再二次 decode（否则对已解码的中文路径再 decode 会触发
      // "Illegal percent encoding in URI"）。
      GoRoute(
        path: '/notes/editor',
        builder: (context, state) {
          final path = state.uri.queryParameters['path'] ?? '';
          return NoteEditorPage(relativePath: path);
        },
      ),
      GoRoute(
        path: '/vault/preview',
        builder: (context, state) => VaultFilePreviewPage(
          relativePath: state.uri.queryParameters['path'] ?? '',
        ),
      ),
      // 全文搜索（R-118）。
      GoRoute(path: '/search', builder: (context, state) => const SearchPage()),
      // 回收站（R-123）。
      GoRoute(path: '/trash', builder: (context, state) => const TrashPage()),
      GoRoute(
        path: '/data-export',
        builder: (context, state) => const DataExportPage(),
      ),
      GoRoute(
        path: '/data-export/file-picker',
        builder: (context, state) => const VaultFilePickerPage(),
      ),
      // 云同步（v0.4.0 R-INF-209 / R-144）。
      GoRoute(
        path: '/settings/sync',
        builder: (context, state) => const SyncSettingsPage(),
      ),
      GoRoute(
        path: '/settings/sync/first',
        builder: (context, state) => const FirstSyncPage(),
      ),
      // 账号注册（R-130 Android 端注册 UI）。
      GoRoute(
        path: '/account/register',
        builder: (context, state) => const RegisterPage(),
      ),
      // 账号登录（R-132）。
      GoRoute(
        path: '/account/login',
        builder: (context, state) => const LoginPage(),
      ),
      // 忘记密码（R-135 邮箱重置）。
      GoRoute(
        path: '/account/forgot-password',
        builder: (context, state) => const ForgotPasswordPage(),
      ),
      // 修改密码（R-136 校验原密码）。
      GoRoute(
        path: '/account/change-password',
        builder: (context, state) => const ChangePasswordPage(),
      ),
      // 个人资料（R-137/R-138）。
      GoRoute(
        path: '/account/profile',
        builder: (context, state) => const ProfilePage(),
      ),
      // 登录设备管理（R-139）。
      GoRoute(
        path: '/account/sessions',
        builder: (context, state) => const SessionManagerPage(),
      ),
      GoRoute(
        path: '/theme',
        builder: (context, state) => const ThemePlaceholderPage(),
      ),
      GoRoute(
        path: '/about',
        builder: (context, state) => const AboutPlaceholderPage(),
      ),
    ],
  );
}

AppTab _parseTab(String? raw) {
  switch (raw) {
    // v0.6 R-168：旧「计划」「历史」入口并入今日页（日历模式），不再独立 tab。
    case 'calendar':
    case 'history':
    case 'period':
    case 'plan':
      return AppTab.today;
    case 'notes':
      return AppTab.notes;
    case 'mine':
      return AppTab.mine;
    default:
      return AppTab.today;
  }
}

/// 主题占位页（v0.2 主题切换，UI 由后续小版本细化）。
class ThemePlaceholderPage extends ConsumerWidget {
  const ThemePlaceholderPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text('主题')),
      body: const Center(child: Text('主题切换（v0.2 占位）')),
    );
  }
}

/// 关于占位页。
class AboutPlaceholderPage extends StatelessWidget {
  const AboutPlaceholderPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: const Center(child: Text('LifeScale v0.5.0（计划）')),
    );
  }
}
