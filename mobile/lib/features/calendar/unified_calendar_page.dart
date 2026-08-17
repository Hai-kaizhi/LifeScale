import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/app_shell.dart';
import '../../core/contract/model.dart';
import '../../core/contract/plan.dart';
import '../../core/theme/design_tokens.dart';
import '../../core/theme/theme_providers.dart';
import '../../core/util/date_util.dart';
import '../calendar_review/data/review_service.dart';
import '../calendar_review/presentation/calendar_review_controller.dart';
import '../plan/plan_format.dart';
import '../plan/presentation/day_plan_controller.dart';
import '../plan/presentation/day_plan_panel.dart';
import '../plan/presentation/period_page.dart';
import '../plan/presentation/plan_controller.dart';

/// 统一日历（v0.6 R-168）：计划与历史折叠进今日页「日历」模式。
///
/// 13 个月连续日历 + 日/周/月/年四档，按时间方向分流：
/// 未来 = 计划清单 / 未来日程（可编辑）；今天 = 跳今日页编辑；
/// 过去 = 只读回顾 + 周报/月报 + 「编辑这一天」。编辑入口唯一。
class UnifiedCalendarPage extends ConsumerStatefulWidget {
  const UnifiedCalendarPage({super.key});

  @override
  ConsumerState<UnifiedCalendarPage> createState() =>
      _UnifiedCalendarPageState();
}

class _UnifiedCalendarPageState extends ConsumerState<UnifiedCalendarPage> {
  final ScrollController _calendarController = ScrollController();
  String? _lastAnchorMonth;

  @override
  void initState() {
    super.initState();
    // 首次进入：若当前粒度是过去周期，预载回顾数据。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final state = ref.read(planControllerProvider);
      _loadReviewIfPast(state.kind, state.anchor);
    });
  }

  @override
  void dispose() {
    _calendarController.dispose();
    super.dispose();
  }

  /// 周期是否整体早于今天（全部过去 → 回顾侧）。
  bool _periodIsPast(PlanKind kind, DateTime anchor) {
    final today = DateUtil.todayIso();
    switch (kind) {
      case PlanKind.day:
        return dateKey(anchor).compareTo(today) < 0;
      case PlanKind.week:
        final monday = anchor.subtract(Duration(days: anchor.weekday - 1));
        return dateKey(monday.add(const Duration(days: 6))).compareTo(today) <
            0;
      case PlanKind.month:
        return dateKey(DateTime(anchor.year, anchor.month + 1, 0))
                .compareTo(today) <
            0;
      case PlanKind.year:
        return anchor.year < DateTime.now().year;
    }
  }

  void _loadReviewIfPast(PlanKind kind, DateTime anchor) {
    if (!_periodIsPast(kind, anchor)) return;
    final controller = ref.read(calendarReviewControllerProvider.notifier);
    if (kind == PlanKind.week) {
      final yw = isoYearWeek(anchor);
      controller.loadWeek(yw.year, yw.week);
    } else if (kind == PlanKind.month) {
      controller.loadMonth(anchor.year, anchor.month);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planControllerProvider);
    final controller = ref.read(planControllerProvider.notifier);
    final tokens = ref.watch(currentTokensProvider);
    final anchorMonth = dateKey(state.anchor).substring(0, 7);

    // 计划文件消息/冲突提示（对齐计划页）+ 日期/粒度变化时按方向预载回顾。
    ref.listen<PlanState>(planControllerProvider, (previous, next) {
      final message = next.message;
      if (message != null && message.isNotEmpty && message != previous?.message) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(message)));
        Future.microtask(controller.clearTransient);
      }
      if (previous?.conflict == null && next.conflict != null) {
        _showConflictDialog(controller);
      }
      if (previous?.kind != next.kind || previous?.anchor != next.anchor) {
        _loadReviewIfPast(next.kind, next.anchor);
      }
    });

    // 锚月/粒度/日期变化 → 日历定位 + 按方向预载回顾。
    if (_lastAnchorMonth != anchorMonth) {
      _lastAnchorMonth = anchorMonth;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_calendarController.hasClients) {
          _calendarController.jumpTo(6 * kPlanMonthCardHeight);
        }
      });
    }

    final past = _periodIsPast(state.kind, state.anchor);
    return Scaffold(
      backgroundColor: DesignTokens.bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Row(
                children: [
                  Text(
                    '日历',
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: 24,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const Spacer(),
                  OutlinedButton(
                    onPressed: controller.jumpToToday,
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('今天'),
                  ),
                  const SizedBox(width: 8),
                  // 「今日 | 日历」对称切换（v0.6 R-168）：与今日页头部同一控件、
                  // 同一样式；点「今日」经 AppShellNav 信号回今日模式。
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(value: false, label: Text('今日')),
                      ButtonSegment(value: true, label: Text('日历')),
                    ],
                    selected: const {true},
                    onSelectionChanged: (value) {
                      if (!value.first) {
                        ref
                            .read(appShellNavProvider.notifier)
                            .goToToday(DateUtil.todayIso());
                      }
                    },
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: const TextStyle(
                        fontSize: DesignTokens.fsSm,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _PeriodButton(
                  label: periodLabel(state.period),
                  onTap: () => _pickAnchorDate(state, controller),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SizedBox(
                height: kPlanCalendarPaneHeight,
                child: PlanCalendarPane(
                  anchor: dateKey(state.anchor),
                  anchorMonth: anchorMonth,
                  kind: state.kind,
                  period: state.period,
                  controller: _calendarController,
                  onSelectDate: controller.selectCalendarDate,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: SegmentedButton<PlanKind>(
                segments: const [
                  ButtonSegment(value: PlanKind.day, label: Text('日')),
                  ButtonSegment(value: PlanKind.week, label: Text('周')),
                  ButtonSegment(value: PlanKind.month, label: Text('月')),
                  ButtonSegment(value: PlanKind.year, label: Text('年')),
                ],
                selected: {state.kind},
                onSelectionChanged: (value) => controller.selectKind(value.first),
              ),
            ),
            Expanded(
              child: _body(state, controller, past, tokens),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(
    PlanState state,
    PlanController controller,
    bool past,
    ToneTokens tokens,
  ) {
    if (state.kind == PlanKind.day) {
      if (past) {
        return DayReview(
          date: state.anchor,
          onEdit: () => ref
              .read(appShellNavProvider.notifier)
              .goToToday(dateKey(state.anchor)),
        );
      }
      return DayPlanPanel(date: state.anchor);
    }
    if (past) {
      if (state.kind == PlanKind.year) {
        return const _YearReviewPlaceholder();
      }
      return PastPeriodReview(
        kind: state.kind,
        anchor: state.anchor,
        onOpenReport: (path) {
          context.push('/notes/editor?path=${Uri.encodeComponent(path)}');
        },
      );
    }
    return PlanListBody(
      state: state,
      controller: controller,
      tokens: tokens,
      onAdd: () => _openCreateSheet(state, controller),
      onEditItem: (item) => _openEditSheet(state, controller, item),
    );
  }

  Future<void> _pickAnchorDate(
    PlanState state,
    PlanController controller,
  ) async {
    final date = await showPlanDatePickerSheet(
      context: context,
      initial: state.anchor,
      kind: state.kind,
    );
    if (date != null && mounted) {
      controller.selectCalendarDate(date);
      _loadReviewIfPast(state.kind, date);
    }
  }

  Future<void> _openCreateSheet(
    PlanState state,
    PlanController controller,
  ) async {
    final input = await showPlanItemSheet(
      context: context,
      anchorDate: state.anchor,
      defaultKind: state.kind,
    );
    if (input != null && mounted) {
      controller.addPlan(input.kind, input.itemKind, input.text, input.date);
    }
  }

  Future<void> _openEditSheet(
    PlanState state,
    PlanController controller,
    PlanChecklistItem item,
  ) async {
    final input = await showPlanItemSheet(
      context: context,
      anchorDate: state.anchor,
      defaultKind: state.kind,
      item: item,
    );
    if (input != null && mounted) {
      controller.editItem(item.lineNumber, input.itemKind, input.text);
    }
  }

  Future<void> _showConflictDialog(PlanController controller) async {
    final choice = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('计划已在外部修改'),
        content: const Text('自动保存已暂停。你可以重新载入磁盘版本，或明确覆盖。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'reload'),
            child: const Text('重新载入'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'overwrite'),
            child: const Text('覆盖磁盘版本'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    if (choice == 'reload') {
      controller.reloadConflict();
    } else if (choice == 'overwrite') {
      controller.overwriteDisk();
    }
  }
}

/// 顶部周期按钮：当前周期标签 + 下箭头，点开日历选择 sheet。
class _PeriodButton extends StatelessWidget {
  const _PeriodButton({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: DesignTokens.surface,
          borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
          border: Border.all(color: DesignTokens.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: DesignTokens.text,
                  fontWeight: FontWeight.w700,
                  fontSize: DesignTokens.fsSm,
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.keyboard_arrow_down,
              size: 18,
              color: DesignTokens.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}

/// 过去日的只读回顾（移动端补齐「日」回顾档）：日程/快记/复盘摘要 + 编辑入口。
class DayReview extends ConsumerStatefulWidget {
  const DayReview({super.key, required this.date, required this.onEdit});

  final DateTime date;
  final VoidCallback onEdit;

  @override
  ConsumerState<DayReview> createState() => _DayReviewState();
}

class _DayReviewState extends ConsumerState<DayReview> {
  @override
  void initState() {
    super.initState();
    _loadDate();
  }

  @override
  void didUpdateWidget(covariant DayReview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.date != widget.date) {
      _loadDate();
    }
  }

  /// 日回顾日期写入 dayPlanController（riverpod 禁止在 build/initState 直接改
  /// provider，post-frame 延后执行；didUpdateWidget 同理由帧后统一触发）。
  void _loadDate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        ref.read(dayPlanControllerProvider.notifier).selectDate(widget.date);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(dayPlanControllerProvider);
    final record = state.record;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                '日回看',
                style: TextStyle(
                  fontSize: DesignTokens.fsH4,
                  fontWeight: FontWeight.w700,
                  color: DesignTokens.text,
                ),
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: widget.onEdit,
              icon: const Icon(Icons.edit_outlined, size: 16),
              label: const Text('编辑这一天'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (state.loading)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          )
        else if (record == null) ...[
          const SizedBox(height: 24),
          const Center(
            child: Text(
              '这一天没有记录',
              style: TextStyle(color: DesignTokens.textMuted),
            ),
          ),
        ] else ...[
          _DayReviewSection(
            title: '日程',
            count: record.schedules.length,
            child: record.schedules.isEmpty
                ? const _Muted('当天暂无日程安排。')
                : Column(
                    children: [
                      for (final item in record.schedules)
                        _row(item.content, _timeLabel(item)),
                    ],
                  ),
          ),
          _DayReviewSection(
            title: '快速记录',
            count: record.quickNotes.length,
            child: record.quickNotes.isEmpty
                ? const _Muted('当天暂无快速记录。')
                : Column(
                    children: [
                      for (final note in record.quickNotes) _row(note.content, null),
                    ],
                  ),
          ),
          _DayReviewSection(
            title: '复盘',
            count: record.review.content.trim().isEmpty ? 0 : 1,
            child: record.review.content.trim().isEmpty
                ? const _Muted('当天尚未填写复盘。')
                : _row(record.review.content.trim(), null),
          ),
        ],
      ],
    );
  }

  String? _timeLabel(ScheduleItem item) {
    final mode = item.time['mode'];
    if (mode == 'range') {
      final end = item.time['endsAtDayBoundary'] == true ||
              item.time['end'] == '00:00'
          ? '24:00'
          : item.time['end'] as String?;
      final start = item.time['start'] as String?;
      if (start == null) return null;
      return '$start - ${end ?? start}';
    }
    if (mode == 'point') return item.time['at'] as String?;
    return null;
  }

  Widget _row(String content, String? time) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (time != null) ...[
          Text(
            time,
            style: const TextStyle(
              fontSize: DesignTokens.fsXs,
              color: DesignTokens.textMuted,
            ),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Text(
            content,
            style: const TextStyle(
              fontSize: DesignTokens.fsBody,
              color: DesignTokens.text,
              height: 1.4,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Muted extends StatelessWidget {
  const _Muted(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(color: DesignTokens.textMuted),
  );
}

class _DayReviewSection extends StatelessWidget {
  const _DayReviewSection({
    required this.title,
    required this.count,
    required this.child,
  });

  final String title;
  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
        border: Border.all(color: DesignTokens.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: DesignTokens.fsH4,
                  fontWeight: FontWeight.w700,
                  color: DesignTokens.text,
                ),
              ),
              const Spacer(),
              Text(
                '$count 条',
                style: const TextStyle(
                  fontSize: DesignTokens.fsXs,
                  color: DesignTokens.textMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// 过去周/月的只读回顾：月网格 / 周列表 + 统计 + 周报/月报入口。
class PastPeriodReview extends ConsumerWidget {
  const PastPeriodReview({
    super.key,
    required this.kind,
    required this.anchor,
    required this.onOpenReport,
  });

  final PlanKind kind;
  final DateTime anchor;
  final ValueChanged<String> onOpenReport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(calendarReviewControllerProvider);
    if (kind == PlanKind.month) {
      final review = state.monthReview;
      if (review == null) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2));
      }
      return _MonthReviewGrid(
        review: review,
        tokens: tokens,
        onOpenReport: onOpenReport,
      );
    }
    final review = state.weekReview;
    if (review == null) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    }
    return _WeekReviewList(
      review: review,
      tokens: tokens,
      onOpenReport: onOpenReport,
    );
  }
}

/// 过去月的回顾网格：7 列日期格 + 状态点 + 本月统计 + 生成月报。
class _MonthReviewGrid extends ConsumerWidget {
  const _MonthReviewGrid({
    required this.review,
    required this.tokens,
    required this.onOpenReport,
  });

  final MonthReview review;
  final ToneTokens tokens;
  final ValueChanged<String> onOpenReport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final first = DateTime(review.year, review.month, 1);
    final leading = first.weekday - 1;
    final daysInMonth = DateTime(review.year, review.month + 1, 0).day;
    final cells = <String?>[
      for (var i = 0; i < leading; i += 1) null,
      for (var d = 1; d <= daysInMonth; d += 1)
        dateKey(DateTime(review.year, review.month, d)),
    ];
    // 补齐到完整周行，避免末尾行越界。
    while (cells.length % 7 != 0) {
      cells.add(null);
    }
    var contentDays = 0;
    var reviewedDays = 0;
    var quickNotes = 0;
    for (final day in review.days.values) {
      if (day.hasContent || day.reviewDone) contentDays += 1;
      if (day.reviewDone) reviewedDays += 1;
      quickNotes += day.quickNoteCount;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(
          children: [
            const Text(
              '本月概览',
              style: TextStyle(
                fontSize: DesignTokens.fsH4,
                fontWeight: FontWeight.w700,
                color: DesignTokens.text,
              ),
            ),
            const Spacer(),
            Text(
              '${review.year}年${review.month}月',
              style: const TextStyle(
                fontSize: DesignTokens.fsXs,
                color: DesignTokens.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            _stat('有内容', contentDays),
            _stat('已复盘', reviewedDays),
            _stat('快记', quickNotes),
          ],
        ),
        const SizedBox(height: 12),
        for (var row = 0; row * 7 < cells.length; row += 1)
          Row(
            children: [
              for (var column = 0; column < 7; column += 1)
                Expanded(child: _monthCell(cells[row * 7 + column])),
            ],
          ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () async {
            final notifier =
                ref.read(calendarReviewControllerProvider.notifier);
            final result = await notifier.generateMonthlyReport();
            if (!context.mounted) return;
            await _openReport(
              context,
              notifier,
              result,
              isWeek: false,
              onOpenReport: onOpenReport,
            );
          },
          icon: const Icon(Icons.article_outlined, size: 18),
          label: const Text('生成月报'),
        ),
      ],
    );
  }

  Widget _monthCell(String? date) {
    final status = date == null ? null : review.days[date];
    final dot = status == null
        ? DesignTokens.border
        : status.isCorrupt
        ? DesignTokens.border
        : status.reviewDone
        ? DesignTokens.success
        : status.hasContent
        ? DesignTokens.warning
        : DesignTokens.border;
    return Padding(
      padding: const EdgeInsets.all(2),
      child: Container(
        height: 40,
        decoration: BoxDecoration(
          color: DesignTokens.surface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: DesignTokens.border),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              date == null ? '' : '${int.parse(date.substring(8))}',
              style: const TextStyle(
                fontSize: DesignTokens.fsSm,
                color: DesignTokens.text,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
            ),
          ],
        ),
      ),
    );
  }

  Widget _stat(String label, int value) => Padding(
    padding: const EdgeInsets.only(right: 16),
    child: Text.rich(
      TextSpan(
        text: '$value ',
        style: const TextStyle(
          fontSize: DesignTokens.fsBody,
          fontWeight: FontWeight.w800,
          color: DesignTokens.text,
        ),
        children: [
          TextSpan(
            text: label,
            style: const TextStyle(
              fontSize: DesignTokens.fsXs,
              fontWeight: FontWeight.w500,
              color: DesignTokens.textMuted,
            ),
          ),
        ],
      ),
    ),
  );
}

/// 过去周的回顾列表：7 天摘要 + 本周统计 + 生成周报。
class _WeekReviewList extends ConsumerWidget {
  const _WeekReviewList({
    required this.review,
    required this.tokens,
    required this.onOpenReport,
  });

  final WeekReview review;
  final ToneTokens tokens;
  final ValueChanged<String> onOpenReport;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final keys = review.days.keys.toList()..sort();
    var contentDays = 0;
    var reviewedDays = 0;
    var quickNotes = 0;
    var totalTasks = 0;
    var doneTasks = 0;
    for (final day in review.days.values) {
      if (day.hasContent || day.reviewDone) contentDays += 1;
      if (day.reviewDone) reviewedDays += 1;
      quickNotes += day.quickNoteCount;
      totalTasks += day.taskTotal;
      doneTasks += day.taskCompleted;
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        Row(
          children: [
            const Text(
              '本周概览',
              style: TextStyle(
                fontSize: DesignTokens.fsH4,
                fontWeight: FontWeight.w700,
                color: DesignTokens.text,
              ),
            ),
            const Spacer(),
            Text(
              '${dateKey(review.startDate).replaceAll('-', '.')} – '
              '${dateKey(review.endDate).replaceAll('-', '.')}',
              style: const TextStyle(
                fontSize: DesignTokens.fsXs,
                color: DesignTokens.textMuted,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            _stat('有内容', contentDays),
            _stat('已复盘', reviewedDays),
            _stat('快记', quickNotes),
            _stat('任务', '$doneTasks/$totalTasks'),
          ],
        ),
        const SizedBox(height: 12),
        for (final date in keys)
          _weekDayCard(date, review.days[date]),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () async {
            final notifier =
                ref.read(calendarReviewControllerProvider.notifier);
            final result = await notifier.generateWeeklyReport();
            if (!context.mounted) return;
            await _openReport(
              context,
              notifier,
              result,
              isWeek: true,
              onOpenReport: onOpenReport,
            );
          },
          icon: const Icon(Icons.article_outlined, size: 18),
          label: const Text('生成周报'),
        ),
      ],
    );
  }

  Widget _weekDayCard(String date, DayStatus? status) {
    final summary = _daySummary(status);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
        border: Border.all(color: DesignTokens.border),
      ),
      child: Row(
        children: [
          Text(
            '${int.parse(date.substring(8))}日',
            style: const TextStyle(
              fontSize: DesignTokens.fsBody,
              fontWeight: FontWeight.w700,
              color: DesignTokens.text,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              summary,
              style: const TextStyle(
                fontSize: DesignTokens.fsSm,
                color: DesignTokens.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _daySummary(DayStatus? status) {
    if (status == null || (!status.hasContent && !status.reviewDone)) {
      return '无记录';
    }
    return '${status.taskCompleted}/${status.taskTotal} 任务 · '
        '${status.quickNoteCount} 快记${status.reviewDone ? ' · 已复盘' : ''}';
  }

  Widget _stat(String label, Object value) => Padding(
    padding: const EdgeInsets.only(right: 16),
    child: Text.rich(
      TextSpan(
        text: '$value ',
        style: const TextStyle(
          fontSize: DesignTokens.fsBody,
          fontWeight: FontWeight.w800,
          color: DesignTokens.text,
        ),
        children: [
          TextSpan(
            text: label,
            style: const TextStyle(
              fontSize: DesignTokens.fsXs,
              fontWeight: FontWeight.w500,
              color: DesignTokens.textMuted,
            ),
          ),
        ],
      ),
    ),
  );
}

Future<void> _openReport(
  BuildContext context,
  CalendarReviewController notifier,
  ReportGenerateResult result, {
  required bool isWeek,
  required ValueChanged<String> onOpenReport,
}) async {
  if (!context.mounted) return;
  switch (result.kind) {
    case ReportResultKind.generated:
      if (result.path != null) onOpenReport(result.path!);
    case ReportResultKind.alreadyExists:
      final regen = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(isWeek ? '周报已存在' : '月报已存在'),
          content: Text(
            isWeek
                ? '该周期周报已存在，已为你打开。如需重生成请确认覆盖。'
                : '该月月报已存在，已为你打开。如需重生成请确认覆盖。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('直接打开'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('重生成'),
            ),
          ],
        ),
      );
      if (!context.mounted) return;
      if (regen == true) {
        final r2 = isWeek
            ? await notifier.generateWeeklyReport(force: true)
            : await notifier.generateMonthlyReport(force: true);
        if (r2.path != null && context.mounted) onOpenReport(r2.path!);
      } else if (result.path != null) {
        onOpenReport(result.path!);
      }
    case ReportResultKind.failed:
      if (!context.mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.error ?? '生成失败')));
  }
}

/// 过去年的年度回顾占位（历史侧原本无年档，首版留空）。
class _YearReviewPlaceholder extends StatelessWidget {
  const _YearReviewPlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.event_note_outlined, size: 40, color: DesignTokens.textMuted),
          SizedBox(height: 10),
          Text(
            '年度回顾将在后续版本提供',
            style: TextStyle(color: DesignTokens.textMuted),
          ),
        ],
      ),
    );
  }
}
