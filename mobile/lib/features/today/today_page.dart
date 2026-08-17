import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/app_shell.dart';
import '../../core/contract/model.dart';
import '../../core/contract/paths.dart';
import '../../core/providers.dart';
import '../../core/service/private_vault_service.dart';
import '../../core/theme/design_tokens.dart';
import '../../core/theme/theme_providers.dart';
import '../../core/util/date_util.dart';
import '../calendar/unified_calendar_page.dart';
import '../calendar_review/presentation/calendar_review_controller.dart';
import '../plan/presentation/plan_controller.dart';
import 'domain/today_state.dart';
import 'presentation/today_controller.dart';
import 'presentation/widgets/overview_section.dart';
import 'presentation/widgets/quick_notes_section.dart';
import 'presentation/widgets/review_section.dart';
import 'presentation/widgets/schedule_section.dart';
import 'presentation/widgets/today_widgets.dart';
import '../data_export/presentation/file_picker_page.dart';

/// 今日页（v0.2.1 今日记录闭环 R-112~R-115；v0.6 R-168 增加「日历」模式）。
///
/// 在 v0.2.0 工程基础（私有仓库初始化 + 文件契约 + 内核）上，落地四段式今日记录：
/// 今日重点 / 今日日程 / 快速记录 / 今日复盘。v0.6 起头部「今日 | 日历」切换，
/// 日历模式 = 统一日历（计划/历史折叠进来）。
///
/// 关键交互保护：
/// - [WidgetsBindingObserver]：进入后台时冲刷待保存草稿（R-115）。
/// - 冲突以对话框确认，不抢输入焦点（R113-6 / R114-2）。
/// - SnackBar 消费一次性提示。
class TodayPage extends ConsumerStatefulWidget {
  const TodayPage({super.key, this.initialDate});

  /// 回看页"编辑这天"跳转时携带的目标日期（YYYY-MM-DD）；首屏据此切换。
  final String? initialDate;

  @override
  ConsumerState<TodayPage> createState() => _TodayPageState();
}

class _TodayPageState extends ConsumerState<TodayPage>
    with WidgetsBindingObserver {
  bool _initStarted = false;
  bool _conflictShown = false;

  /// 今日页模式：false=今日（四段式），true=日历（统一日历）。
  bool _calendarMode = false;

  /// 创建菜单（ActionSheet）是否已打开：防止重复信号导致多个 Sheet 叠加弹出。
  bool _createSheetOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // R-115：进入后台/被回收前冲刷待保存草稿。
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      ref.read(todayControllerProvider.notifier).flushOnBackground();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final todayState = ref.watch(todayControllerProvider);
    final controller = ref.read(todayControllerProvider.notifier);

    // 首帧触发私有仓库初始化（R-110），完成后加载当日记录。
    if (!_initStarted) {
      _initStarted = true;
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await _initVault();
        // 回看页"编辑这天"跳转携带的目标日期：首屏切换到该日期（问题3）。
        final target = widget.initialDate;
        if (target != null &&
            target.isNotEmpty &&
            target != DateUtil.todayIso()) {
          await controller.load(target);
        } else {
          await controller.load();
        }
      });
    }

    // 一次性 SnackBar 消费 + 保存成功后失效回看页缓存。
    ref.listen<TodayState>(todayControllerProvider, (prev, next) {
      final message = next.message;
      if (message != null && message.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(message)));
        Future<void>.microtask(controller.clearTransient);
      }
      // 冲突确认对话框（只弹一次，pending 期间不重复弹）。
      if (next.conflict.isPending && !_conflictShown) {
        _conflictShown = true;
        _showConflictDialog(controller);
      }
      // 保存成功（dirty: true→false）后失效该日的回看缓存，
      // 使切到回看页时重新读盘、标记点（已复盘/有内容）及时更新。
      if (prev != null && prev.dirty && !next.dirty && !next.saving) {
        ref
            .read(calendarReviewControllerProvider.notifier)
            .invalidateDay(next.date);
      }
    });

    // v0.6 R-168：跨页跳转信号驱动今日/日历模式切换。
    // goToToday → 回今日模式并定位日期；goToCalendar → 切日历模式并定位日期。
    ref.listen<AppShellNav>(appShellNavProvider, (previous, next) {
      final todayDate = next.todayDate;
      if (todayDate != null && todayDate != previous?.todayDate) {
        setState(() => _calendarMode = false);
      }
      final calendarDate = next.calendarDate;
      if (calendarDate != null && calendarDate != previous?.calendarDate) {
        ref
            .read(planControllerProvider.notifier)
            .selectCalendarDate(DateTime.parse(calendarDate));
        setState(() => _calendarMode = true);
      }
    });

    if (_calendarMode) {
      return const UnifiedCalendarPage();
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      // 与知识库页同款右下角「+」：点开底部创建菜单（分享也在其中）。
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          if (!_createSheetOpen) {
            _showCreateActionSheet(context, controller);
          }
        },
        backgroundColor: tokens.primary,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: SafeArea(
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
              sliver: SliverToBoxAdapter(
                child: _Header(
                  tokens: tokens,
                  date: todayState.date,
                  onModeChanged: (calendar) {
                    // 清掉可能残留的跨页定位信号（如上次 goToToday 携带的日期）。
                    // 否则日历页再点「今日」时日期相同、AppShellNav 监听器不触发，
                    // 会卡在日历模式回不去。
                    ref
                        .read(appShellNavProvider.notifier)
                        .selectTab(AppTab.today);
                    setState(() => _calendarMode = calendar);
                  },
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 28),
              sliver: SliverToBoxAdapter(
                child: _Body(tokens: tokens, todayState: todayState),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _initVault() async {
    final service = ref.read(privateVaultServiceProvider);
    final result = await service.initialize();
    if (!mounted) return;
    if (result is InitFailure) {
      final tokens = ref.read(currentTokensProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_failureMessage(result.reason)),
          backgroundColor: tokens.error,
        ),
      );
    }
  }

  String _failureMessage(FailureReason reason) {
    switch (reason) {
      case FailureReason.noSpace:
        return '存储空间不足，请释放空间后重试';
      case FailureReason.firstWriteFailed:
        return '私有仓库初始化失败，请重试';
    }
  }

  void _showConflictDialog(TodayController controller) {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('文件已被外部修改'),
        content: const Text('检测到今日记录文件在外部被改动。请选择保留你的修改，或载入磁盘最新版本。'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              controller.resolveConflictLoadDisk();
              _conflictShown = false;
            },
            child: const Text('载入最新版'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              controller.resolveConflictKeepDraft();
              _conflictShown = false;
            },
            child: const Text('保留我的修改'),
          ),
        ],
      ),
    );
  }

  /// 今日页创建菜单：① 新增日程 ② 快速记录 ③ 填写复盘 ④ 分享（v0.6）。
  /// 实体背景（surface），每项圆角容器 + 主色图标底，清晰易点。
  ///
  /// 选中后**等菜单关闭动画走完再打开下一个 Sheet**（避免 pop+push 连续
  /// 模态转场造成的卡顿感——丝滑过渡）。
  void _showCreateActionSheet(
    BuildContext context,
    TodayController controller,
  ) {
    _createSheetOpen = true;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: DesignTokens.surface,
      // 无论用户选了某项还是直接关闭（下滑/点外部），菜单关闭后都重置守卫。
      // （_runAfterSheetClosed 会在选中时先 pop 再重置，这里兜底用户取消的情况。）
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ① 新增日程
              _CreateItem(
                icon: Icons.add_task_outlined,
                title: '新增日程',
                subtitle: '添加任务或记录',
                onTap: () => _runAfterSheetClosed(
                  sheetCtx,
                  () => _showScheduleEditor(context, controller, null),
                ),
              ),
              const SizedBox(height: 8),
              // ② 快速记录
              _CreateItem(
                icon: Icons.edit_note_outlined,
                title: '快速记录',
                subtitle: '写入今天的快速记录段',
                onTap: () => _runAfterSheetClosed(
                  sheetCtx,
                  () => _showQuickNoteSheet(context, controller),
                ),
              ),
              const SizedBox(height: 8),
              // ③ 填写复盘
              _CreateItem(
                icon: Icons.nightlight_round,
                title: '填写复盘',
                subtitle: '回顾今天、沉淀收获',
                onTap: () => _runAfterSheetClosed(
                  sheetCtx,
                  () => _showReviewSheet(context, controller),
                ),
              ),
              const SizedBox(height: 8),
              // ④ 分享今日记录
              _CreateItem(
                icon: Icons.share_outlined,
                title: '分享今日记录',
                subtitle: '把这篇每日卡片分享出去',
                onTap: () => _runAfterSheetClosed(
                  sheetCtx,
                  () => _shareTodayCard(controller),
                ),
              ),
            ],
          ),
        ),
      ),
    ).whenComplete(() {
      // 菜单彻底关闭后重置守卫，允许下次「+」再次弹出。
      _createSheetOpen = false;
    });
  }

  /// 分享当前查看日期的每日卡片（先冲刷草稿；有未保存草稿时停止并提示）。
  Future<void> _shareTodayCard(TodayController controller) async {
    await controller.flushOnBackground();
    if (!mounted) return;
    if (controller.hasDirtyDraft) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('草稿尚未保存，已停止分享')),
      );
      return;
    }
    await showFileShareOptions(
      context,
      ref,
      dailyCardPath(controller.currentDate),
    );
  }

  /// 先 pop 当前 Sheet，等其关闭转场结束（约一帧+短延时）再执行 [next]，
  /// 避免两次连续模态转场造成的卡顿感。
  Future<void> _runAfterSheetClosed(
    BuildContext sheetCtx,
    VoidCallback next,
  ) async {
    Navigator.pop(sheetCtx);
    // 等待关闭动画基本完成（BottomSheet 默认 ~250ms）。
    await Future<void>.delayed(const Duration(milliseconds: 260));
    if (!mounted) return;
    next();
  }

  /// 打开快记新增 Sheet。
  void _showQuickNoteSheet(BuildContext context, TodayController controller) {
    final tokens = ref.read(currentTokensProvider);
    showQuickNoteSheet(
      context: context,
      tokens: tokens,
      onSubmit: (content) async {
        await controller.addQuickNote(content);
      },
    );
  }

  /// 打开日程编辑 Sheet（新增时 initial=null）。
  void _showScheduleEditor(
    BuildContext context,
    TodayController controller,
    ScheduleItem? initial,
  ) {
    showScheduleEditorSheet(
      context: context,
      initial: initial,
      onSave: (draft) async {
        if (initial == null) {
          await controller.addSchedule(draft);
        } else {
          await controller.updateSchedule(
            draft.copyWith(id: initial.id, isFocus: initial.isFocus),
          );
        }
      },
      onDelete: initial == null
          ? null
          : () => controller.deleteSchedule(initial.id),
    );
  }

  /// 打开复盘编辑 Sheet。
  void _showReviewSheet(BuildContext context, TodayController controller) {
    final tokens = ref.read(currentTokensProvider);
    final initial =
        ref.read(todayControllerProvider).draft?.review.content ?? '';
    showReviewSheet(
      context: context,
      tokens: tokens,
      initial: initial,
      onSubmit: (text) => controller.setReview(text),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.tokens,
    required this.date,
    required this.onModeChanged,
  });

  final ToneTokens tokens;

  /// 当前查看的日期（YYYY-MM-DD）。回看页"编辑这天"跳转后会变成目标日期，
  /// 头部据此显示对应日期，让用户确认正在编辑哪一天。
  final String date;

  /// 「今日 | 日历」模式切换回调（true=日历）。
  final ValueChanged<bool> onModeChanged;

  @override
  Widget build(BuildContext context) {
    // 左上：时段问候（凌晨/早晨/上午/中午/下午/晚上）+ 日期。
    final greeting = GreetingPeriod.greetingForNow();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 问候语（大、加粗、主文本色）—— 视觉主角。
              Text(
                greeting,
                style: TextStyle(
                  color: tokens.text,
                  fontSize: DesignTokens.fsH2,
                  fontWeight: FontWeight.w900,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: 4),
              // 日期（小、细、弱化）—— 辅助信息。
              // 用 state.date 而非 todayIso()，回看页"编辑这天"跳转后头部显示对应日期。
              Text(
                DateUtil.dailyTitleFor(date),
                style: TextStyle(
                  color: tokens.muted,
                  fontSize: DesignTokens.fsSm,
                  fontWeight: FontWeight.w500,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
        // 「今日 | 日历」切换（v0.6 R-168）：头部唯一动作，与日历页同款对称。
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('今日')),
            ButtonSegment(value: true, label: Text('日历')),
          ],
          selected: const {false},
          onSelectionChanged: (value) => onModeChanged(value.first),
          style: SegmentedButton.styleFrom(
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(
              fontSize: DesignTokens.fsSm,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

/// 今日页创建菜单的单个项目（圆角容器 + 主色图标底，清晰易点）。
class _CreateItem extends StatelessWidget {
  const _CreateItem({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
        decoration: BoxDecoration(
          color: DesignTokens.surfaceWarm,
          borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
          border: Border.all(color: DesignTokens.border),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: DesignTokens.primarySoft,
                borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
              ),
              child: Icon(icon, color: DesignTokens.primary, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: DesignTokens.text,
                      fontSize: DesignTokens.fsH4,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      color: DesignTokens.textMuted,
                      fontSize: DesignTokens.fsXs,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right,
              color: DesignTokens.textMuted,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.tokens, required this.todayState});

  final ToneTokens tokens;
  final TodayState todayState;

  @override
  Widget build(BuildContext context) {
    switch (todayState.status) {
      case TodayStatus.loading:
        return SkeletonCards(tokens: tokens);
      case TodayStatus.error:
        return StatePanel(
          tokens: tokens,
          icon: Icons.error_outline,
          title: '今日记录加载失败',
          message: todayState.error ?? '请稍后重试',
          actionLabel: '重试',
          onAction: () {
            // 通过 ProviderContainer 读取 controller 重试。
            // 这里用 context find 既保持无状态又避免引入 Consumer 复杂度。
            ProviderScope.containerOf(
              context,
            ).read(todayControllerProvider.notifier).load();
          },
        );
      case TodayStatus.ready:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            OverviewSection(state: todayState),
            ScheduleSection(state: todayState),
            QuickNotesSection(state: todayState),
            ReviewSection(state: todayState),
          ],
        );
    }
  }
}
