import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/providers.dart';
import '../core/contract/fingerprint.dart';
import '../core/service/sync_service.dart';
import '../features/mine/mine_page.dart';
import '../features/notes/notes_page.dart';
import '../features/knowledge_base/presentation/knowledge_base_controller.dart';
import '../features/today/presentation/today_controller.dart';
import '../features/today/today_page.dart';
import '../core/theme/theme_providers.dart';
import '../features/sync/data/sync_model.dart';
import '../features/sync/data/sync_repository.dart';

/// 底部导航 tab 枚举（v0.6 R-168：计划/历史折叠进今日页「日历」模式）。
enum AppTab { today, notes, mine }

/// Shell 导航意图（R-167）：跨页跳转不经路由重建，直接驱动 IndexedStack 切换
/// 并给目标页定位日期，保持页面常驻。v0.6：历史入口并入今日页日历模式。
class AppShellNav {
  const AppShellNav({required this.tab, this.todayDate, this.calendarDate});

  final AppTab tab;

  /// 今日页定位日期（YYYY-MM-DD）。
  final String? todayDate;

  /// 今日页「日历」模式定位日期（YYYY-MM-DD）。
  final String? calendarDate;
}

class AppShellNavController extends StateNotifier<AppShellNav> {
  AppShellNavController() : super(const AppShellNav(tab: AppTab.today));

  void selectTab(AppTab tab) => state = AppShellNav(tab: tab);

  /// 跳到今日页并定位指定日期（R-167 日视图「去今日页编辑」）。
  void goToToday(String date) =>
      state = AppShellNav(tab: AppTab.today, todayDate: date);

  /// 切到今日页「日历」模式并定位指定日期（v0.6 R-168，替代 goToHistory）。
  void goToCalendar(String date) =>
      state = AppShellNav(tab: AppTab.today, calendarDate: date);
}

final appShellNavProvider =
    StateNotifierProvider<AppShellNavController, AppShellNav>((ref) {
  return AppShellNavController();
});

/// 应用外壳：5-tab IndexedStack，页面常驻不销毁。
///
/// 复用旧移动端 AppShell 模式，移除 sync 相关的 didChangeAppLifecycleState hook（v0.2 无同步）。
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key, this.initialTab = AppTab.today, this.initialDate});

  final AppTab initialTab;

  /// 回看页"编辑这天"跳转时携带的目标日期（YYYY-MM-DD）；TodayPage 首屏据此切换。
  final String? initialDate;

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with WidgetsBindingObserver {
  late int _index = widget.initialTab.index;
  final Set<int> _seenCloudConflicts = <int>{};
  VoidCallback? _unsubscribeSync;
  bool _conflictDialogOpen = false;
  bool _loadingConflicts = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 启动时检测：若已开启云同步且有登录令牌，启动 SyncEngine 增量循环。
    // （首次开启在 FirstSyncPage 里启动；这里覆盖"已开启后重启 App"的场景）
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeStartSyncEngine(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unsubscribeSync?.call();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _seenCloudConflicts.clear();
      _refreshCloudConflicts();
      // R2：恢复前台立即触发一次同步循环。后台期间系统会挂起 Dart 定时器，
      // 若只等下一个 60s tick，用户看到的会是其他端几十分钟前的旧内容。
      ref.read(syncEngineProvider).runOnce();
    }
  }

  Future<void> _maybeStartSyncEngine() async {
    try {
      final syncService = SyncService.instance;
      final tokenStore = ref.read(secureTokenStoreProvider);
      final token = await tokenStore.getAccessToken();
      debugPrint(
        '[AppShell] token present=${token != null && token.isNotEmpty}',
      );
      if (token == null || token.isEmpty) return;
      await syncService.prepareForAccessToken(token);
      final state = await syncService.loadState();
      debugPrint(
        '[AppShell] sync enabled=${state.enabled}, cursor=${state.cursor}',
      );
      if (!state.enabled) return;
      updateCachedAccessToken(token);
      final engine = ref.read(syncEngineProvider);
      engine.updateAccessToken(token);
      engine.start();
      _unsubscribeSync ??= engine.subscribe((status) {
        if (status.conflictCount > 0 && mounted) _refreshCloudConflicts();
      });
      debugPrint('[AppShell] SyncEngine.start() invoked');
    } catch (e) {
      debugPrint('[AppShell] _maybeStartSyncEngine error: $e');
    }
  }

  Future<void> _refreshCloudConflicts({bool force = false}) async {
    if (_loadingConflicts || _conflictDialogOpen || !mounted) return;
    _loadingConflicts = true;
    try {
      final token = await ref.read(secureTokenStoreProvider).getAccessToken();
      if (token == null || token.isEmpty || !mounted) return;
      final response = await ref
          .read(syncRepositoryProvider)
          .listConflicts(accessToken: token);
      if (!mounted || response == null || response.conflicts.isEmpty) return;
      ConflictEntry? selected;
      for (final conflict in response.conflicts) {
        if (force || !_seenCloudConflicts.contains(conflict.id)) {
          selected = conflict;
          break;
        }
      }
      if (selected == null) return;
      _seenCloudConflicts.add(selected.id);
      await _showCloudConflict(selected, token);
    } finally {
      _loadingConflicts = false;
    }
  }

  Future<void> _showCloudConflict(ConflictEntry conflict, String token) async {
    if (!mounted) return;
    _conflictDialogOpen = true;
    final action = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        final deleteEdit = conflict.conflictType == 'DELETE_EDIT';
        final pathConflict = conflict.conflictType == 'PATH';
        return AlertDialog(
          title: Text(
            deleteEdit
                ? '删除与编辑冲突'
                : pathConflict
                ? '文件路径冲突'
                : '文件冲突',
          ),
          content: Text(
            deleteEdit
                ? '此文件在另一设备被删除、在本设备被修改。\n\n${conflict.path}'
                : pathConflict
                ? '目标路径已有文件。为避免覆盖，双方内容都将保留。\n\n${conflict.path}'
                : '文件冲突。有人正在编辑该文档，覆盖保存将导致他人编辑内容成为历史版本。\n\n${conflict.path}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('取消'),
            ),
            if (deleteEdit) ...[
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, 'ACCEPT_DELETE'),
                child: const Text('确认删除'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, 'KEEP_EDITED'),
                child: const Text('保留编辑内容'),
              ),
            ] else if (pathConflict)
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, 'SAVE_AS'),
                child: const Text('使用安全路径保留双方'),
              )
            else ...[
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, 'SAVE_AS'),
                child: const Text('另存为'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, 'OVERWRITE'),
                child: const Text('覆盖保存'),
              ),
            ],
          ],
        );
      },
    );
    _conflictDialogOpen = false;
    if (action == null || !mounted) return;
    final result = await ref
        .read(syncRepositoryProvider)
        .resolveConflict(
          accessToken: token,
          conflictId: conflict.id,
          action: action,
        );
    if (!mounted) return;
    if (result is ConflictResolveError) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
      return;
    }
    await _applyConflictResolution(
      conflict,
      (result as ConflictResolveSuccess).info,
      token,
    );
  }

  Future<void> _applyConflictResolution(
    ConflictEntry conflict,
    ConflictResolutionInfo info,
    String token,
  ) async {
    final service = ref.read(syncServiceProvider);
    try {
      if (info.action == 'ACCEPT_DELETE') {
        await service.applyRemoteChange(kind: 'DELETE', path: conflict.path);
        await service.removeBaseline(conflict.path);
      } else if (conflict.conflictType != 'PATH' && info.versionNo != null) {
        final copyBytes = await ref
            .read(syncRepositoryProvider)
            .downloadContent(
              accessToken: token,
              objectId: info.objectId,
              versionNo: info.versionNo,
            );
        final copyHash = info.contentHash?.isNotEmpty == true
            ? info.contentHash!
            : fnv1a64Hex(copyBytes);
        await service.applyRemoteChange(
          kind: 'UPSERT',
          path: info.path,
          contentBytes: copyBytes,
          contentHash: copyHash,
        );
        await service.upsertBaseline(
          SyncFileBaseline(
            normalizedPath: info.path,
            objectId: info.objectId,
            serverVersion: info.versionNo!,
            baselineHash: copyHash,
          ),
        );
        if (info.action == 'SAVE_AS' &&
            conflict.objectId.isNotEmpty &&
            conflict.remoteVersion != null) {
          final originalBytes = await ref
              .read(syncRepositoryProvider)
              .downloadContent(
                accessToken: token,
                objectId: conflict.objectId,
                versionNo: conflict.remoteVersion,
              );
          final originalHash = fnv1a64Hex(originalBytes);
          await service.applyRemoteChange(
            kind: 'UPSERT',
            path: conflict.path,
            contentBytes: originalBytes,
            contentHash: originalHash,
          );
          await service.upsertBaseline(
            SyncFileBaseline(
              normalizedPath: conflict.path,
              objectId: conflict.objectId,
              serverVersion: conflict.remoteVersion!,
              baselineHash: originalHash,
            ),
          );
        }
      }
      await service.confirmConflictsForPath(conflict.path);
      await ref.read(syncEngineProvider).runOnce();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('冲突已处理')));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('云端裁决已完成，本机刷新失败，请点击立即同步重试')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(cloudConflictOpenSignalProvider, (_, __) {
      _refreshCloudConflicts(force: true);
    });
    final tokens = ref.watch(currentTokensProvider);
    ref.listen<AppShellNav>(appShellNavProvider, (previous, next) {
      if (previous?.tab != next.tab) {
        setState(() => _index = next.tab.index);
      }
      final todayDate = next.todayDate;
      if (todayDate != null && todayDate != previous?.todayDate) {
        // 今日页日期切换走控制器（冲刷草稿后加载），TodayPage 保持常驻。
        ref.read(todayControllerProvider.notifier).changeDate(todayDate);
      }
    });
    final onToday = _index == AppTab.today.index;
    return PopScope(
      // 今日页是应用内的根页；只有在这里才把系统返回权交还
      // Android，其他 tab 和知识库子目录都先在应用内消化返回。
      canPop: onToday,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || onToday) return;
        if (_index == AppTab.notes.index) {
          final moved = await ref
              .read(knowledgeBaseControllerProvider.notifier)
              .navigateUp();
          if (moved || !mounted) return;
        }
        setState(() => _index = AppTab.today.index);
      },
      child: Scaffold(
        body: IndexedStack(
          index: _index,
          children: [
            TodayPage(initialDate: widget.initialDate),
            const NotesPage(),
            const MinePage(),
          ],
        ),
        bottomNavigationBar: _BottomNav(
          tokens: tokens,
          current: AppTab.values[_index],
          index: _index,
          onTap: (i) => setState(() => _index = i),
        ),
      ),
    );
  }
}

/// 底部导航栏：今日 / 知识库 / 我的（v0.6 R-168：计划/历史入口移除）。
class _BottomNav extends StatelessWidget {
  const _BottomNav({
    required this.tokens,
    required this.current,
    required this.index,
    required this.onTap,
  });

  final dynamic tokens; // ToneTokens
  final AppTab current;
  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 64,
      padding: const EdgeInsets.fromLTRB(4, 6, 4, 10),
      decoration: BoxDecoration(
        color: tokens.bottomNav,
        border: Border(top: BorderSide(color: tokens.bottomNavBorder)),
      ),
      child: Row(
        children: [
          Expanded(child: _tab(context, AppTab.today, 0)),
          Expanded(child: _tab(context, AppTab.notes, 1)),
          Expanded(child: _tab(context, AppTab.mine, 2)),
        ],
      ),
    );
  }

  Widget _tab(BuildContext context, AppTab tab, int itemIndex) {
    final active = tab == current;
    final (icon, activeIcon, label) = switch (tab) {
      AppTab.today => (Icons.today_outlined, Icons.today, '今日'),
      AppTab.notes => (Icons.menu_book_outlined, Icons.menu_book, '知识库'),
      AppTab.mine => (Icons.person_outline, Icons.person, '我的'),
    };
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onTap(itemIndex),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            active ? activeIcon : icon,
            size: 22,
            color: active ? tokens.primary : tokens.muted,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              color: active ? tokens.primary : tokens.muted,
              fontSize: 11,
              fontWeight: active ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}
