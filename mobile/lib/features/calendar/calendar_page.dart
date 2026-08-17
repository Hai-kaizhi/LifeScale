import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/theme_providers.dart';
import '../../core/util/date_util.dart';
import '../../shared/widgets/app_widgets.dart';
import '../calendar_review/data/review_service.dart';
import '../calendar_review/presentation/calendar_review_controller.dart';

/// 回看页（R-121 日/周/月视图，R-122 周月报入口）。
///
/// 月视图：纵向 PageView 连续滚动多月（向上过去、向下未来，问题1），
/// 标记点对齐桌面端（绿=已复盘/橙=有内容待处理/灰=无数据，问题2），下方图例。
/// 周视图：窄条周历 + 统计卡 + 周报入口。
class CalendarPage extends ConsumerStatefulWidget {
  const CalendarPage({
    this.initialDate,
    this.showWeek = false,
    this.embedded = false,
    super.key,
  });

  final DateTime? initialDate;
  final bool showWeek;
  final bool embedded;

  @override
  ConsumerState<CalendarPage> createState() => _CalendarPageState();
}

class _CalendarPageState extends ConsumerState<CalendarPage> {
  /// PageView 的页控制器。初始页设为一个较大的数（以当前月为基准），允许双向无限滚动。
  late final PageController _monthPageController;

  /// 周视图 PageView 控制器（左右滑动切换周，对齐月视图交互）。
  late final PageController _weekPageController;
  static const int _initialPageBase = 12000; // 足够大，向过去/未来都能滚很远

  /// PageView 当前页对应的 (year, month)，由 _pageIndexToMonth / _monthToPageIndex 换算。
  late int _pageYear;
  late int _pageMonth;

  /// 周视图当前页对应的 (year, week)，由 _pageIndexToWeek 换算。
  late int _pageWeekYear;
  late int _pageWeekNumber;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialDate ?? DateTime.now();
    _pageYear = initial.year;
    _pageMonth = initial.month;
    final yw = isoYearWeek(initial);
    _pageWeekYear = yw.year;
    _pageWeekNumber = yw.week;
    _monthPageController = PageController(initialPage: _initialPageBase);
    _weekPageController = PageController(initialPage: _initialPageBase);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadInitialPeriod();
    });
  }

  Future<void> _loadInitialPeriod() async {
    final controller = ref.read(calendarReviewControllerProvider.notifier);
    if (widget.showWeek) {
      await controller.loadWeek(_pageWeekYear, _pageWeekNumber);
    } else {
      await controller.loadMonth(_pageYear, _pageMonth);
    }
  }

  @override
  void didUpdateWidget(covariant CalendarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.initialDate;
    if (next == null ||
        (oldWidget.initialDate == next &&
            oldWidget.showWeek == widget.showWeek)) {
      return;
    }
    _pageYear = next.year;
    _pageMonth = next.month;
    final yw = isoYearWeek(next);
    _pageWeekYear = yw.year;
    _pageWeekNumber = yw.week;
    if (_monthPageController.hasClients) {
      _monthPageController.jumpToPage(_initialPageBase);
    }
    if (_weekPageController.hasClients) {
      _weekPageController.jumpToPage(_initialPageBase);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadInitialPeriod());
  }

  @override
  void dispose() {
    _monthPageController.dispose();
    _weekPageController.dispose();
    super.dispose();
  }

  /// PageView 索引 → (year, month)。
  ({int year, int month}) _pageIndexToMonth(int index) {
    final delta = index - _initialPageBase;
    final total = (_pageYear * 12 + _pageMonth - 1) + delta;
    return (year: total ~/ 12, month: (total % 12) + 1);
  }

  /// 周视图 PageView 索引 → (year, week)，跨年正确进位。
  ({int year, int week}) _pageIndexToWeek(int index) {
    final delta = index - _initialPageBase;
    var y = _pageWeekYear;
    var w = _pageWeekNumber + delta;
    // 向过去滚动跨年。
    while (w < 1) {
      y -= 1;
      w += _weeksInIsoYear(y);
    }
    // 向未来滚动跨年。
    while (w > _weeksInIsoYear(y)) {
      w -= _weeksInIsoYear(y);
      y += 1;
    }
    return (year: y, week: w);
  }

  /// 某 ISO 年的总周数（52 或 53）。
  static int _weeksInIsoYear(int year) {
    final jan1 = DateTime(year, 1, 1);
    final dec31 = DateTime(year, 12, 31);
    if (jan1.weekday == DateTime.thursday ||
        dec31.weekday == DateTime.thursday) {
      return 53;
    }
    return 52;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = ref.watch(currentTokensProvider);
    final state = ref.watch(calendarReviewControllerProvider);

    ref.listen(calendarReviewControllerProvider, (_, next) {
      if (next.message != null && next.message!.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..clearSnackBars()
          ..showSnackBar(SnackBar(content: Text(next.message!)));
        ref.read(calendarReviewControllerProvider.notifier).clearMessage();
      }
    });

    final content = Column(
      children: [
        if (!widget.embedded)
          _TopBar(
            tokens: tokens,
            view: state.view,
            onViewChanged: (v) => ref
                .read(calendarReviewControllerProvider.notifier)
                .switchView(v),
            onPrev: state.view == ReviewView.month
                ? () {
                    final i =
                        (_monthPageController.page?.round() ??
                            _initialPageBase) -
                        1;
                    _monthPageController.animateToPage(
                      i,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  }
                : () {
                    final i =
                        (_weekPageController.page?.round() ??
                            _initialPageBase) -
                        1;
                    _weekPageController.animateToPage(
                      i,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  },
            onNext: state.view == ReviewView.month
                ? () {
                    final i =
                        (_monthPageController.page?.round() ??
                            _initialPageBase) +
                        1;
                    _monthPageController.animateToPage(
                      i,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  }
                : () {
                    final i =
                        (_weekPageController.page?.round() ??
                            _initialPageBase) +
                        1;
                    _weekPageController.animateToPage(
                      i,
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeOut,
                    );
                  },
            title: state.view == ReviewView.month
                ? (state.monthReview?.title ?? '${state.year}年${state.month}月')
                : (state.weekReview?.title ??
                      '${state.year} 第 ${state.weekNumber} 周'),
          ),
        Expanded(child: _body(state, tokens)),
      ],
    );
    if (widget.embedded) {
      return ColoredBox(color: const Color(0xFFFAFAF7), child: content);
    }
    return Scaffold(
      backgroundColor: const Color(0xFFFAFAF7),
      body: SafeArea(child: content),
    );
  }

  Widget _body(CalendarReviewState state, ToneTokens tokens) {
    if (state.view == ReviewView.month) {
      return _monthView(state, tokens);
    }
    return _weekView(state, tokens);
  }

  // ── 月视图（PageView 连续滚动多月）──

  Widget _monthView(CalendarReviewState state, ToneTokens tokens) {
    return Column(
      children: [
        _LegendBar(tokens: tokens),
        Expanded(
          child: PageView.builder(
            controller: _monthPageController,
            onPageChanged: (index) {
              final ym = _pageIndexToMonth(index);
              ref
                  .read(calendarReviewControllerProvider.notifier)
                  .loadMonth(ym.year, ym.month);
            },
            itemBuilder: (context, index) {
              final ym = _pageIndexToMonth(index);
              return _MonthPage(
                tokens: tokens,
                year: ym.year,
                month: ym.month,
                selectedDate: state.selectedDate,
                onTapDay: (date) => ref
                    .read(calendarReviewControllerProvider.notifier)
                    .selectDay(date),
                onGenerateReport: () => _generateReport(tokens, isWeek: false),
                controller: ref.read(calendarReviewControllerProvider.notifier),
              );
            },
          ),
        ),
        // 选中日详情卡（固定在底部，不随 PageView 滚动）。
        if (state.selectedDate != null)
          _DayDetail(
            tokens: tokens,
            date: state.selectedDate!,
            status: state.monthReview?.days[state.selectedDate!],
            onEdit: state.selectedDate!.compareTo(DateUtil.todayIso()) > 0
                ? null
                : () =>
                    context.push('/today?tab=today&date=${state.selectedDate}'),
          ),
      ],
    );
  }

  // ── 周视图（PageView 左右滑动切换周，对齐月视图交互）──

  Widget _weekView(CalendarReviewState state, ToneTokens tokens) {
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            controller: _weekPageController,
            onPageChanged: (index) {
              final yw = _pageIndexToWeek(index);
              ref
                  .read(calendarReviewControllerProvider.notifier)
                  .loadWeek(yw.year, yw.week);
            },
            itemBuilder: (context, index) {
              final yw = _pageIndexToWeek(index);
              return _WeekPage(
                tokens: tokens,
                year: yw.year,
                week: yw.week,
                selectedDate: state.selectedDate,
                onTapDay: (date) => ref
                    .read(calendarReviewControllerProvider.notifier)
                    .selectDay(date),
                onGenerateReport: () => _generateReport(tokens, isWeek: true),
                controller: ref.read(calendarReviewControllerProvider.notifier),
              );
            },
          ),
        ),
        // 选中日详情卡（固定在底部，不随 PageView 滚动）。
        if (state.selectedDate != null && state.weekReview != null)
          _DayDetail(
            tokens: tokens,
            date: state.selectedDate!,
            status: state.weekReview!.days[state.selectedDate!],
            onEdit: state.selectedDate!.compareTo(DateUtil.todayIso()) > 0
                ? null
                : () =>
                    context.push('/today?tab=today&date=${state.selectedDate}'),
          ),
      ],
    );
  }

  Future<void> _generateReport(
    ToneTokens tokens, {
    required bool isWeek,
  }) async {
    final notifier = ref.read(calendarReviewControllerProvider.notifier);
    final result = isWeek
        ? await notifier.generateWeeklyReport()
        : await notifier.generateMonthlyReport();
    if (!mounted) return;
    switch (result.kind) {
      case ReportResultKind.generated:
        if (result.path != null) {
          context.push(
            '/notes/editor?path=${Uri.encodeComponent(result.path!)}',
          );
        }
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
                style: FilledButton.styleFrom(
                  backgroundColor: tokens.primary,
                  foregroundColor: Colors.white,
                ),
                child: const Text('重生成'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (regen == true) {
          final r2 = isWeek
              ? await notifier.generateWeeklyReport(force: true)
              : await notifier.generateMonthlyReport(force: true);
          if (r2.path != null) {
            if (!mounted) return;
            context.push('/notes/editor?path=${Uri.encodeComponent(r2.path!)}');
          }
        } else if (result.path != null) {
          context.push(
            '/notes/editor?path=${Uri.encodeComponent(result.path!)}',
          );
        }
      case ReportResultKind.failed:
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(result.error ?? '生成失败')));
    }
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.tokens,
    required this.view,
    required this.onViewChanged,
    required this.onPrev,
    required this.onNext,
    required this.title,
  });
  final ToneTokens tokens;
  final ReviewView view;
  final ValueChanged<ReviewView> onViewChanged;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      child: Column(
        children: [
          Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                color: tokens.text,
                onPressed: onPrev,
              ),
              Expanded(
                child: Center(
                  child: Text(
                    title,
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                color: tokens.text,
                onPressed: onNext,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: SegmentedButton<ReviewView>(
              style: const ButtonStyle(
                visualDensity: VisualDensity(horizontal: -2, vertical: -3),
              ),
              segments: const [
                ButtonSegment(
                  value: ReviewView.month,
                  label: Text('月', style: TextStyle(fontSize: 12)),
                ),
                ButtonSegment(
                  value: ReviewView.week,
                  label: Text('周', style: TextStyle(fontSize: 12)),
                ),
              ],
              selected: {view},
              onSelectionChanged: (s) => onViewChanged(s.first),
            ),
          ),
        ],
      ),
    );
  }
}

/// 图例条（问题2：标注标记点含义，对齐桌面端月视图）。
class _LegendBar extends StatelessWidget {
  const _LegendBar({required this.tokens});
  final ToneTokens tokens;

  @override
  Widget build(BuildContext context) {
    const green = Color(0xFF3F8F5C); // 已复盘
    const orange = Color(0xFFE89651); // 有内容/待处理
    const gray = Color(0xFFD9D2C7); // 无数据
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _legendDot(green, '已复盘'),
          const SizedBox(width: 16),
          _legendDot(orange, '有内容'),
          const SizedBox(width: 16),
          _legendDot(gray, '无数据'),
        ],
      ),
    );
  }

  Widget _legendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: TextStyle(color: tokens.muted, fontSize: 11)),
      ],
    );
  }
}

/// 周视图单页（一周周历条 + 每日摘要列表 + 统计 + 周报按钮）。
/// 左右滑动 PageView 切换周，对齐桌面端周视图（7 天全展示，无记录天灰点）。
class _WeekPage extends ConsumerStatefulWidget {
  const _WeekPage({
    required this.tokens,
    required this.year,
    required this.week,
    required this.selectedDate,
    required this.onTapDay,
    required this.onGenerateReport,
    required this.controller,
  });
  final ToneTokens tokens;
  final int year;
  final int week;
  final String? selectedDate;
  final ValueChanged<String> onTapDay;
  final VoidCallback onGenerateReport;
  final CalendarReviewController controller;

  @override
  ConsumerState<_WeekPage> createState() => _WeekPageState();
}

class _WeekPageState extends ConsumerState<_WeekPage> {
  WeekReview? _review;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = widget.controller.cachedWeek(widget.year, widget.week);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _review = cached;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      await widget.controller.ensureWeek(widget.year, widget.week);
      final r = widget.controller.cachedWeek(widget.year, widget.week);
      if (mounted) {
        setState(() {
          _review = r;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = widget.tokens;
    if (_loading) {
      return Center(child: CircularProgressIndicator(color: tokens.primary));
    }
    if (_review == null) {
      return _CenterHint(
        tokens: tokens,
        icon: Icons.error_outline,
        text: _error ?? '加载失败',
      );
    }
    final week = _review!;
    final totalTasks = week.days.values
        .where((d) => !d.isCorrupt)
        .fold(0, (s, d) => s + d.taskTotal);
    final completedTasks = week.days.values
        .where((d) => !d.isCorrupt)
        .fold(0, (s, d) => s + d.taskCompleted);
    return RefreshIndicator(
      color: tokens.primary,
      onRefresh: () async {
        // 清缓存重读磁盘，刷新本周数据（标记点等）。
        await widget.controller.reloadWeek(widget.year, widget.week);
        final r = widget.controller.cachedWeek(widget.year, widget.week);
        if (mounted) setState(() => _review = r);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (week.corruptCount > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: HintBanner(
                  tokens: tokens,
                  text: '本周有 ${week.corruptCount} 篇每日文件解析异常，已隔离，其余正常展示。',
                ),
              ),
            // 周历条：7 天横向排列，每格周几 + 日期 + 彩色标记点。
            GlassPanel(
              tokens: tokens,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    for (var i = 0; i < 7; i++)
                      Expanded(
                        child: _WeekDayCell(
                          tokens: tokens,
                          date: week.startDate.add(Duration(days: i)),
                          status:
                              week.days[DateUtil.iso(
                                week.startDate.add(Duration(days: i)),
                              )],
                          selectedDate: widget.selectedDate,
                          onTap: widget.onTapDay,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            // 本周统计卡（放在每日详情上方，先看整体再看明细）。
            GlassPanel(
              tokens: tokens,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本周统计',
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  statRow(tokens, '记录天数', '${week.recordedDayCount}/7'),
                  statRow(tokens, '任务完成', '$completedTasks/$totalTasks'),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: totalTasks == 0 ? 0 : completedTasks / totalTasks,
                      minHeight: 6,
                      backgroundColor: tokens.muted.withValues(alpha: 0.18),
                      color: tokens.primary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            // 每日详情列表（无总标题，直接列 7 天明细）。
            GlassPanel(
              tokens: tokens,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < 7; i++)
                    _WeekDaySummary(
                      tokens: tokens,
                      date: week.startDate.add(Duration(days: i)),
                      status:
                          week.days[DateUtil.iso(
                            week.startDate.add(Duration(days: i)),
                          )],
                      selectedDate: widget.selectedDate,
                      onTap: widget.onTapDay,
                    ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: widget.onGenerateReport,
                icon: const Icon(Icons.description_outlined, size: 18),
                label: const Text('生成周报'),
              ),
            ),
          ],
        ),
      ), // SingleChildScrollView
    ); // RefreshIndicator
  }
}

/// 周视图每日摘要行（日期 + 状态徽章 + 任务进度，点击跳转）。
class _WeekDaySummary extends StatelessWidget {
  const _WeekDaySummary({
    required this.tokens,
    required this.date,
    required this.status,
    required this.selectedDate,
    required this.onTap,
  });
  final ToneTokens tokens;
  final DateTime date;
  final DayStatus? status;
  final String? selectedDate;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final iso = DateUtil.iso(date);
    final selected = iso == selectedDate;
    final isToday = iso == DateUtil.todayIso();
    const w = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    final hasContent = status?.hasContent ?? false;
    final reviewDone = status?.reviewDone ?? false;
    final isCorrupt = status?.isCorrupt ?? false;
    // 摘要文案：有内容或复盘时列出明细，否则弱化提示。
    final summary = _summaryText(status);
    final isPlaceholder = summary == null;
    return InkWell(
      onTap: () => onTap(iso),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          color: selected
              ? tokens.primary.withValues(alpha: 0.08)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            // 左：周几 + 日期。
            SizedBox(
              width: 56,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    w[date.weekday - 1],
                    style: TextStyle(
                      color: isToday ? tokens.primary : tokens.muted,
                      fontSize: 11,
                      fontWeight: isToday ? FontWeight.w800 : FontWeight.w500,
                    ),
                  ),
                  Text(
                    '${date.month}/${date.day}',
                    style: TextStyle(
                      color: isToday ? tokens.primary : tokens.text,
                      fontSize: 14,
                      fontWeight: isToday ? FontWeight.w900 : FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            // 双标记点：橙(有内容) + 绿(已复盘)。
            _DayMarkers(
              hasContent: hasContent,
              reviewDone: reviewDone,
              isCorrupt: isCorrupt,
              size: 7,
            ),
            const SizedBox(width: 10),
            // 右：内容摘要或空状态提示。
            Expanded(
              child: Text(
                summary ?? '无日程 · 无快记 · 无复盘',
                style: TextStyle(
                  color: isPlaceholder
                      ? tokens.muted.withValues(alpha: 0.7)
                      : tokens.text,
                  fontSize: 12,
                  fontWeight: isPlaceholder ? FontWeight.w400 : FontWeight.w500,
                  height: 1.3,
                ),
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: tokens.muted),
          ],
        ),
      ),
    );
  }

  /// 摘要文案：有内容或复盘时返回明细，都无返回 null（UI 用占位文案）。
  String? _summaryText(DayStatus? s) {
    if (s == null) return null;
    if (s.isCorrupt) return '文件解析异常，已隔离';
    if (!s.hasMarker) return null;
    final parts = <String>[];
    if (s.taskTotal > 0) {
      parts.add('日程 ${s.taskCompleted}/${s.taskTotal}');
    }
    if (s.quickNoteCount > 0) {
      parts.add('快记 ${s.quickNoteCount}');
    }
    if (s.reviewDone) {
      parts.add('已复盘');
    }
    if (parts.isEmpty) return '文件为空';
    return parts.join(' · ');
  }
}

/// 月历单页（一个月网格 + 该月数据异步加载）。
class _MonthPage extends ConsumerStatefulWidget {
  const _MonthPage({
    required this.tokens,
    required this.year,
    required this.month,
    required this.selectedDate,
    required this.onTapDay,
    required this.onGenerateReport,
    required this.controller,
  });
  final ToneTokens tokens;
  final int year;
  final int month;
  final String? selectedDate;
  final ValueChanged<String> onTapDay;
  final VoidCallback onGenerateReport;
  final CalendarReviewController controller;

  @override
  ConsumerState<_MonthPage> createState() => _MonthPageState();
}

class _MonthPageState extends ConsumerState<_MonthPage> {
  MonthReview? _review;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = widget.controller.cachedMonth(widget.year, widget.month);
    if (cached != null) {
      if (mounted) {
        setState(() {
          _review = cached;
          _loading = false;
        });
      }
      return;
    }
    if (mounted) setState(() => _loading = true);
    try {
      await widget.controller.ensureMonth(widget.year, widget.month);
      final r = widget.controller.cachedMonth(widget.year, widget.month);
      if (mounted) {
        setState(() {
          _review = r;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = '$e';
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: widget.tokens.primary),
      );
    }
    if (_review == null) {
      return _CenterHint(
        tokens: widget.tokens,
        icon: Icons.error_outline,
        text: _error ?? '加载失败',
      );
    }
    final tokens = widget.tokens;
    // 月度统计：记录天数 + 任务完成度。
    final recordedDays = _review!.days.values
        .where((d) => d.hasMarker && !d.isCorrupt)
        .length;
    final totalTasks = _review!.days.values
        .where((d) => !d.isCorrupt)
        .fold(0, (s, d) => s + d.taskTotal);
    final completedTasks = _review!.days.values
        .where((d) => !d.isCorrupt)
        .fold(0, (s, d) => s + d.taskCompleted);
    return RefreshIndicator(
      color: tokens.primary,
      onRefresh: () async {
        // 清缓存重读磁盘，刷新本月数据（标记点等）。
        await widget.controller.reloadMonth(widget.year, widget.month);
        final r = widget.controller.cachedMonth(widget.year, widget.month);
        if (mounted) setState(() => _review = r);
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(18, 4, 18, 16),
        child: Column(
          children: [
            if (_review!.corruptCount > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: HintBanner(
                  tokens: tokens,
                  text: '本月有 ${_review!.corruptCount} 篇每日文件解析异常，已隔离，其余正常展示。',
                ),
              ),
            GlassPanel(
              tokens: tokens,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _MonthGrid(
                  tokens: tokens,
                  year: widget.year,
                  month: widget.month,
                  days: _review!.days,
                  selectedDate: widget.selectedDate,
                  onTap: widget.onTapDay,
                ),
              ),
            ),
            const SizedBox(height: 8),
            // 月度统计卡。
            GlassPanel(
              tokens: tokens,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '本月统计',
                    style: TextStyle(
                      color: tokens.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 10),
                  statRow(tokens, '记录天数', '$recordedDays 天'),
                  statRow(tokens, '任务完成', '$completedTasks/$totalTasks'),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: totalTasks == 0 ? 0 : completedTasks / totalTasks,
                      minHeight: 6,
                      backgroundColor: tokens.muted.withValues(alpha: 0.18),
                      color: tokens.primary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            // 生成月报按钮。
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: widget.onGenerateReport,
                icon: const Icon(Icons.description_outlined, size: 18),
                label: const Text('生成月度回顾'),
              ),
            ),
          ],
        ), // Column
      ), // SingleChildScrollView
    ); // RefreshIndicator
  }
}

/// 月历网格（7 列周一开头）。
class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.tokens,
    required this.year,
    required this.month,
    required this.days,
    required this.selectedDate,
    required this.onTap,
  });
  final ToneTokens tokens;
  final int year;
  final int month;
  final Map<String, DayStatus> days;
  final String? selectedDate;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final layout = MonthLayout(year, month);
    final today = DateUtil.todayIso();
    final cells = <Widget>[];

    for (final h in const ['一', '二', '三', '四', '五', '六', '日']) {
      cells.add(
        Center(
          child: Text(
            h,
            style: TextStyle(
              color: tokens.muted,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      );
    }

    for (var i = 0; i < layout.gridCells; i++) {
      final dayOffset = i - layout.firstWeekdayIndex;
      final inMonth = dayOffset >= 0 && dayOffset < layout.daysInMonth;
      if (!inMonth) {
        cells.add(const SizedBox.shrink());
        continue;
      }
      final date = DateUtil.iso(DateTime(year, month, dayOffset + 1));
      final status = days[date];
      final isToday = date == today;
      final isSelected = date == selectedDate;
      final isFuture = date.compareTo(today) > 0;
      cells.add(
        _DayCell(
          tokens: tokens,
          dayNumber: dayOffset + 1,
          status: status,
          isToday: isToday,
          isSelected: isSelected,
          isFuture: isFuture,
          // R-166 时间方向三分：历史页只回看过去，未来日期不可选
          //（未来规划归计划模块「日」粒度）。
          onTap: isFuture ? null : () => onTap(date),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: GridView.count(
        crossAxisCount: 7,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 4,
        crossAxisSpacing: 2,
        childAspectRatio: 0.92,
        children: cells,
      ),
    );
  }
}

/// 单格（双标记点：橙=有内容/绿=已复盘/灰=无数据）。
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.tokens,
    required this.dayNumber,
    required this.status,
    required this.isToday,
    required this.isSelected,
    required this.isFuture,
    required this.onTap,
  });
  final ToneTokens tokens;
  final int dayNumber;
  final DayStatus? status;
  final bool isToday;
  final bool isSelected;
  final bool isFuture;

  /// 未来日为 null（不可选，R-166）。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final hasContent = status?.hasContent ?? false;
    final reviewDone = status?.reviewDone ?? false;
    final isCorrupt = status?.isCorrupt ?? false;
    final hasAny = hasContent || reviewDone || isCorrupt;
    final bg = isSelected
        ? tokens.primary.withValues(alpha: 0.16)
        : (hasAny
              ? tokens.primary.withValues(alpha: 0.05)
              : Colors.transparent);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? tokens.primary
                : (isToday
                      ? tokens.primary.withValues(alpha: 0.5)
                      : Colors.transparent),
            width: isSelected ? 1.6 : 1,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '$dayNumber',
              style: TextStyle(
                color: isToday
                    ? tokens.primary
                    : (isFuture
                          ? tokens.muted.withValues(alpha: 0.6)
                          : tokens.text),
                fontSize: 14,
                fontWeight: isToday || isSelected
                    ? FontWeight.w900
                    : FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            // 双标记点：橙(有内容) + 绿(已复盘)；都无则灰点。
            _DayMarkers(
              hasContent: hasContent,
              reviewDone: reviewDone,
              isCorrupt: isCorrupt,
            ),
          ],
        ),
      ),
    );
  }
}

/// 日期标记点行（最多两个圆点并排：橙=有内容、绿=已复盘）。
class _DayMarkers extends StatelessWidget {
  const _DayMarkers({
    required this.hasContent,
    required this.reviewDone,
    this.isCorrupt = false,
    this.size = 5,
  });
  final bool hasContent;
  final bool reviewDone;
  final bool isCorrupt;
  final double size;

  static const Color _orange = Color(0xFFE89651); // 有内容
  static const Color _green = Color(0xFF3F8F5C); // 已复盘
  static const Color _gray = Color(0xFFD9D2C7); // 无数据
  static const Color _red = Color(0xFFC0504D); // 异常

  @override
  Widget build(BuildContext context) {
    if (isCorrupt) {
      return _dot(_red, size);
    }
    final dots = <Color>[];
    if (hasContent) dots.add(_orange);
    if (reviewDone) dots.add(_green);
    if (dots.isEmpty) dots.add(_gray);
    if (dots.length == 1) {
      return _dot(dots.first, size);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < dots.length; i++) ...[
          if (i > 0) const SizedBox(width: 2),
          _dot(dots[i], size),
        ],
      ],
    );
  }

  Widget _dot(Color color, double s) => Container(
    width: s,
    height: s,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// 选中日详情卡（问题3：优化视觉，精简信息层级）。
class _DayDetail extends StatelessWidget {
  const _DayDetail({
    required this.tokens,
    required this.date,
    required this.status,
    this.onEdit,
  });
  final ToneTokens tokens;
  final String date;
  final DayStatus? status;

  /// R-166 时间方向三分：未来日不提供编辑入口（未来规划归计划模块日粒度）。
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final isFuture = date.compareTo(DateUtil.todayIso()) > 0;
    final isCorrupt = status?.isCorrupt ?? false;
    final hasContent = status?.hasContent ?? false;
    final reviewDone = status?.reviewDone ?? false;
    final hasMarker = hasContent || reviewDone;
    final (badgeText, badgeColor) = _badge(
      isFuture,
      isCorrupt,
      hasContent,
      reviewDone,
      status,
    );

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: tokens.cardBorder, width: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _friendlyDate(date),
                  style: TextStyle(
                    color: tokens.text,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  badgeText,
                  style: TextStyle(
                    color: badgeColor,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (isFuture)
            Text('暂无计划', style: TextStyle(color: tokens.muted, fontSize: 13))
          else if (isCorrupt)
            Text(
              '该日文件解析异常，已隔离。',
              style: TextStyle(color: tokens.warning, fontSize: 13),
            )
          else if (!hasMarker)
            Text(
              '这一天还没有记录。',
              style: TextStyle(color: tokens.muted, fontSize: 13),
            )
          else ...[
            // 有内容（任务/快记）时显示完成度进度条。
            if (hasContent && status!.taskTotal > 0) ...[
              Row(
                children: [
                  Text(
                    '任务 ${status!.taskCompleted}/${status!.taskTotal}',
                    style: TextStyle(color: tokens.muted, fontSize: 12),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: status!.progress,
                        minHeight: 5,
                        backgroundColor: tokens.muted.withValues(alpha: 0.18),
                        color: tokens.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
            ],
            // 摘要 chip：快记条数 + 复盘状态。
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (status != null && status!.quickNoteCount > 0)
                  _chip(Icons.edit_outlined, '${status!.quickNoteCount} 条快记'),
                _chip(
                  reviewDone ? Icons.task_alt : Icons.radio_button_unchecked,
                  reviewDone ? '已复盘' : '未复盘',
                ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          if (onEdit != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('编辑这天'),
              ),
            ),
        ],
      ),
    );
  }

  /// 状态徽章：用 hasContent/reviewDone 双 bool 判定（不再依赖 statusKind）。
  (String, Color) _badge(
    bool isFuture,
    bool isCorrupt,
    bool hasContent,
    bool reviewDone,
    DayStatus? s,
  ) {
    if (isFuture) return ('计划', tokens.muted);
    if (isCorrupt) return ('异常', const Color(0xFFC0504D));
    if (s == null || (!hasContent && !reviewDone)) {
      return ('无数据', const Color(0xFF8A8A8A));
    }
    // 有内容且有复盘 → 优先标"已复盘"（绿），否则按维度。
    if (reviewDone && hasContent) return ('有内容·已复盘', const Color(0xFF3F8F5C));
    if (reviewDone) return ('已复盘', const Color(0xFF3F8F5C));
    return ('有内容', const Color(0xFFE89651));
  }

  Widget _chip(IconData icon, String text) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(icon, color: tokens.muted, size: 14),
      const SizedBox(width: 4),
      Text(text, style: TextStyle(color: tokens.text, fontSize: 12)),
    ],
  );

  String _friendlyDate(String iso) {
    final d = DateTime.tryParse(iso);
    if (d == null) return iso;
    const w = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return '${d.year}年${d.month}月${d.day}日 ${w[d.weekday - 1]}';
  }
}

/// 周历窄条单格。
class _WeekDayCell extends StatelessWidget {
  const _WeekDayCell({
    required this.tokens,
    required this.date,
    required this.status,
    required this.selectedDate,
    required this.onTap,
  });
  final ToneTokens tokens;
  final DateTime date;
  final DayStatus? status;
  final String? selectedDate;
  final ValueChanged<String> onTap;

  @override
  Widget build(BuildContext context) {
    final iso =
        '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final selected = iso == selectedDate;
    final isToday = iso == DateUtil.todayIso();
    final hasContent = status?.hasContent ?? false;
    final reviewDone = status?.reviewDone ?? false;
    final isCorrupt = status?.isCorrupt ?? false;
    final hasAny = hasContent || reviewDone;
    const w = ['一', '二', '三', '四', '五', '六', '日'];
    return GestureDetector(
      onTap: () => onTap(iso),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            w[date.weekday - 1],
            style: TextStyle(color: tokens.muted, fontSize: 11),
          ),
          const SizedBox(height: 4),
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: selected
                  ? tokens.primary
                  : (hasAny
                        ? tokens.primary.withValues(alpha: 0.12)
                        : Colors.transparent),
              border: Border.all(
                color: selected
                    ? tokens.primary
                    : (isToday
                          ? tokens.primary.withValues(alpha: 0.5)
                          : Colors.transparent),
                width: selected ? 1.6 : 1,
              ),
            ),
            child: Center(
              child: Text(
                '${date.day}',
                style: TextStyle(
                  color: selected
                      ? Colors.white
                      : (isToday ? tokens.primary : tokens.text),
                  fontSize: 13,
                  fontWeight: selected || isToday
                      ? FontWeight.w900
                      : FontWeight.w600,
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          // 双标记点：橙(有内容) + 绿(已复盘)；都无则灰点。
          _DayMarkers(
            hasContent: hasContent,
            reviewDone: reviewDone,
            isCorrupt: isCorrupt,
          ),
        ],
      ),
    );
  }
}

class _CenterHint extends StatelessWidget {
  const _CenterHint({
    required this.tokens,
    required this.icon,
    required this.text,
  });
  final ToneTokens tokens;
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: tokens.muted, size: 44),
          const SizedBox(height: 12),
          Text(text, style: TextStyle(color: tokens.muted, fontSize: 14)),
        ],
      ),
    );
  }
}

/// 统计行（label + value 左右排布）。
Widget statRow(ToneTokens tokens, String label, String value) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 6),
    child: Row(
      children: [
        Text(label, style: TextStyle(color: tokens.muted, fontSize: 13)),
        const Spacer(),
        Text(
          value,
          style: TextStyle(
            color: tokens.text,
            fontSize: 14,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}

/// 月历布局（周一起算）。
class MonthLayout {
  MonthLayout(int year, int month)
    : daysInMonth = DateTime(year, month + 1, 0).day,
      firstWeekdayIndex = DateTime(year, month).weekday - 1;

  final int daysInMonth;
  final int firstWeekdayIndex;

  int get gridCells {
    final raw = firstWeekdayIndex + daysInMonth;
    return ((raw + 6) ~/ 7) * 7;
  }
}
