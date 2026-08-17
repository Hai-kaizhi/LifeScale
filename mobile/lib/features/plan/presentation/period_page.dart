import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/core/theme/design_tokens.dart';
import 'package:lifescale_mobile/core/theme/theme_providers.dart';
import 'package:lifescale_mobile/features/plan/plan_format.dart';
import 'day_plan_panel.dart';
import 'plan_controller.dart';
import 'week_extras.dart';
/// 计划页：13 个月连续滚动日历 + 周/月/年三层一致的纯清单
/// （对齐桌面端 v0.5.0 CHG-014 口径）。
class PeriodPage extends ConsumerStatefulWidget {
  const PeriodPage({super.key});

  @override
  ConsumerState<PeriodPage> createState() => _PeriodPageState();
}

/// 月卡固定尺寸：日历窗口按「锚月卡偏移 = 索引 × 卡高」瞬时定位。
const double kPlanDayCellHeight = 36;
const double kPlanMonthCardHeight =
    24 + 20 + 6 * kPlanDayCellHeight + 16;
const double kPlanCalendarPaneHeight = kPlanMonthCardHeight + 44;

class _PeriodPageState extends ConsumerState<PeriodPage> {
  final ScrollController _calendarController = ScrollController();
  String? _lastAnchorMonth;

  @override
  void dispose() {
    _calendarController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(planControllerProvider);
    final controller = ref.read(planControllerProvider.notifier);
    final tokens = ref.watch(currentTokensProvider);
    final anchorMonth = dateKey(state.anchor).substring(0, 7);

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
    });

    // 锚月变化（点日期/切粒度/回今天）→ 日历瞬时定位到锚月卡（无动画，
    // 对齐桌面 behavior:auto）。
    if (_lastAnchorMonth != anchorMonth) {
      _lastAnchorMonth = anchorMonth;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_calendarController.hasClients) {
          _calendarController.jumpTo(6 * kPlanMonthCardHeight);
        }
      });
    }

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
                    '计划',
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
                  if (state.kind != PlanKind.day)
                    FilledButton.icon(
                      onPressed: () => _openCreateSheet(state, controller),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('新建计划'),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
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
              child: state.kind == PlanKind.day
                  ? DayPlanPanel(date: state.anchor)
                  : PlanListBody(
                      state: state,
                      controller: controller,
                      tokens: tokens,
                      onAdd: () => _openCreateSheet(state, controller),
                      onEditItem: (item) => _openEditSheet(state, controller, item),
                    ),
            ),
          ],
        ),
      ),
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
    if (date != null && mounted) controller.selectCalendarDate(date);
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

/// 13 个月连续滚动日历：月卡纵向叠放，锚月卡高亮，日期格点选。
/// 计划页与统一日历共用（v0.6 R-168）。
class PlanCalendarPane extends StatelessWidget {
  const PlanCalendarPane({
    super.key,
    required this.anchor,
    required this.anchorMonth,
    required this.kind,
    required this.period,
    required this.controller,
    required this.onSelectDate,
  });

  final String anchor;
  final String anchorMonth;
  final PlanKind kind;
  final PlanPeriod period;
  final ScrollController controller;
  final ValueChanged<DateTime> onSelectDate;

  @override
  Widget build(BuildContext context) {
    final months = calendarMonthWindow(anchorMonth);
    final today = dateKey(DateTime.now());
    return Container(
      decoration: BoxDecoration(
        color: DesignTokens.surface,
        borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
        border: Border.all(color: DesignTokens.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListView.builder(
        controller: controller,
        padding: EdgeInsets.zero,
        itemExtent: kPlanMonthCardHeight,
        itemCount: months.length,
        itemBuilder: (context, index) => _MonthCard(
          month: months[index],
          active: months[index] == anchorMonth,
          anchor: anchor,
          kind: kind,
          period: period,
          today: today,
          onSelectDate: onSelectDate,
        ),
      ),
    );
  }
}

class _MonthCard extends StatelessWidget {
  const _MonthCard({
    required this.month,
    required this.active,
    required this.anchor,
    required this.kind,
    required this.period,
    required this.today,
    required this.onSelectDate,
  });

  final String month;
  final bool active;
  final String anchor;
  final PlanKind kind;
  final PlanPeriod period;
  final String today;
  final ValueChanged<DateTime> onSelectDate;

  static const _weekdays = ['一', '二', '三', '四', '五', '六', '日'];

  @override
  Widget build(BuildContext context) {
    final cells = monthCells(month);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: active ? DesignTokens.primarySoft : DesignTokens.surface,
        border: Border(
          bottom: BorderSide(color: DesignTokens.border.withValues(alpha: .6)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            monthLabel(month),
            style: const TextStyle(
              fontSize: DesignTokens.fsBody,
              fontWeight: FontWeight.w700,
              color: DesignTokens.text,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              for (final (index, day) in _weekdays.indexed)
                Expanded(
                  child: Center(
                    child: Text(
                      day,
                      style: TextStyle(
                        fontSize: DesignTokens.fsXs,
                        color: index == 6
                            ? DesignTokens.error
                            : DesignTokens.textMuted,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          Expanded(
            child: Column(
              children: [
                for (var row = 0; row < 6; row += 1)
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var column = 0; column < 7; column += 1)
                          Expanded(
                            child: _DayCell(
                              date: cells[row * 7 + column],
                              isSunday: column == 6,
                              isToday: cells[row * 7 + column] == today,
                              isAnchor: cells[row * 7 + column] == anchor,
                              isOutside:
                                  cells[row * 7 + column].substring(0, 7) !=
                                      month,
                              isSelectedWeek: kind == PlanKind.week &&
                                  periodFor(
                                    PlanKind.week,
                                    DateTime.parse(cells[row * 7 + column]),
                                  ).key ==
                                      period.key,
                              isSelectedMonth: kind == PlanKind.month &&
                                  cells[row * 7 + column]
                                          .substring(0, 7) ==
                                      period.key,
                              isSelectedYear: kind == PlanKind.year &&
                                  cells[row * 7 + column].substring(0, 4) ==
                                      period.key,
                              onTap: () => onSelectDate(
                                DateTime.parse(cells[row * 7 + column]),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 日期格：今日=主色实心圆白字；周日红；周/月/年选中=主色染底；
/// 锚日=主色描边；非本月=置灰但可点。
class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.date,
    required this.isSunday,
    required this.isToday,
    required this.isAnchor,
    required this.isOutside,
    required this.isSelectedWeek,
    required this.isSelectedMonth,
    required this.isSelectedYear,
    required this.onTap,
  });

  final String date;
  final bool isSunday;
  final bool isToday;
  final bool isAnchor;
  final bool isOutside;
  final bool isSelectedWeek;
  final bool isSelectedMonth;
  final bool isSelectedYear;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const primary = DesignTokens.primary;
    var background = Colors.transparent;
    if (isSelectedWeek) {
      background = primary.withValues(alpha: .07);
    } else if (isSelectedMonth) {
      background = primary.withValues(alpha: .04);
    } else if (isSelectedYear) {
      background = primary.withValues(alpha: .02);
    }
    var numberColor = DesignTokens.text;
    if (isSunday && !isToday) numberColor = DesignTokens.error;
    if (isOutside && !isToday) numberColor = DesignTokens.textMuted;
    final opacity = isOutside ? .62 : 1.0;
    return InkWell(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(6),
          border: isAnchor
              ? Border.all(color: primary.withValues(alpha: .64), width: 2)
              : null,
        ),
        child: Center(
          child: Opacity(
            opacity: opacity,
            child: Container(
              width: 26,
              height: 26,
              decoration: isToday
                  ? const BoxDecoration(
                      color: primary,
                      shape: BoxShape.circle,
                    )
                  : null,
              alignment: Alignment.center,
              child: Text(
                '${int.parse(date.substring(8))}',
                style: TextStyle(
                  fontSize: DesignTokens.fsSm,
                  fontWeight: FontWeight.w600,
                  color: isToday ? Colors.white : numberColor,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 清单面板：Segmented 之下的计划清单 / 空态。计划页与统一日历共用。
class PlanListBody extends StatelessWidget {
  const PlanListBody({
    super.key,
    required this.state,
    required this.controller,
    required this.tokens,
    required this.onAdd,
    required this.onEditItem,
  });

  final PlanState state;
  final PlanController controller;
  final ToneTokens tokens;
  final VoidCallback onAdd;
  final ValueChanged<PlanChecklistItem> onEditItem;

  @override
  Widget build(BuildContext context) {
    if (state.file == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '还没有这份计划',
              style: TextStyle(
                fontSize: DesignTokens.fsH3,
                fontWeight: FontWeight.w800,
                color: DesignTokens.text,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '添加第一条计划开始安排。',
              style: TextStyle(color: DesignTokens.textMuted),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('添加计划'),
            ),
          ],
        ),
      );
    }
    final items = planChecklistItems(state.file!.document);
    final taskItems = items.where((item) => item.kind != PlanItemKind.record);
    final done = taskItems.where((item) => item.checked).length;
    final total = taskItems.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (state.kind == PlanKind.week) const WeekToolsBar(),
          Row(
            children: [
              Icon(Icons.checklist, size: 18, color: tokens.primary),
              const SizedBox(width: 6),
              const Text(
                '计划清单',
                style: TextStyle(
                  fontSize: DesignTokens.fsH4,
                  fontWeight: FontWeight.w700,
                  color: DesignTokens.text,
                ),
              ),
              const Spacer(),
              Text(
                '已完成 $done / $total',
                style: const TextStyle(
                  fontSize: DesignTokens.fsSm,
                  color: DesignTokens.textMuted,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: DesignTokens.elevated,
                  borderRadius:
                      BorderRadius.circular(DesignTokens.radiusPill),
                ),
                child: Text(
                  '$total',
                  style: const TextStyle(
                    fontSize: DesignTokens.fsXxs,
                    color: DesignTokens.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text(
                  '还没有计划条目，点击右上角「新建计划」添加。',
                  style: TextStyle(color: DesignTokens.textMuted),
                ),
              ),
            )
          else
            Expanded(
              child: ReorderableListView.builder(
                buildDefaultDragHandles: false,
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 16),
                onReorder: (oldIndex, newIndex) {
                  if (newIndex > oldIndex) newIndex -= 1;
                  final order = [...items];
                  final moved = order.removeAt(oldIndex);
                  order.insert(newIndex, moved);
                  controller.reorderItems(
                    order.map((item) => item.lineNumber).toList(),
                  );
                },
                proxyDecorator: (child, index, animation) => AnimatedBuilder(
                  animation: animation,
                  builder: (context, _) => Material(
                    color: Colors.transparent,
                    elevation: 6 * animation.value,
                    borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
                    child: child,
                  ),
                ),
                itemCount: items.length,
                itemBuilder: (context, index) => _PlanRow(
                  key: ValueKey(items[index].lineNumber),
                  index: index,
                  item: items[index],
                  tokens: tokens,
                  onToggle: () =>
                      controller.toggleCheckbox(items[index].lineNumber),
                  onEdit: () => onEditItem(items[index]),
                  onDelete: () =>
                      _confirmDelete(context, controller, items[index]),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    PlanController controller,
    PlanChecklistItem item,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除这条计划？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed == true) controller.deleteItem(item.lineNumber);
  }
}

/// 清单行：拖拽手柄 + 状态指示器（任务勾选钮/记录圆点）+ 文本 + 编辑/删除。
class _PlanRow extends StatelessWidget {
  const _PlanRow({
    super.key,
    required this.index,
    required this.item,
    required this.tokens,
    required this.onToggle,
    required this.onEdit,
    required this.onDelete,
  });

  final int index;
  final PlanChecklistItem item;
  final ToneTokens tokens;
  final VoidCallback onToggle;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final isRecord = item.kind == PlanItemKind.record;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 4),
      decoration: BoxDecoration(
        color: DesignTokens.surfaceWarm,
        borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
        border: Border.all(color: DesignTokens.border),
      ),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: const SizedBox(
              width: 30,
              height: 40,
              child: Icon(
                Icons.drag_indicator,
                size: 18,
                color: DesignTokens.textMuted,
              ),
            ),
          ),
          _StatusIndicator(
            isRecord: isRecord,
            checked: item.checked,
            doneColor: tokens.taskDone,
            onToggle: isRecord ? null : onToggle,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              item.text,
              style: TextStyle(
                fontSize: DesignTokens.fsBody,
                height: 1.45,
                color: item.checked
                    ? DesignTokens.textMuted
                    : DesignTokens.text,
                decoration: item.checked ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 16,
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined,
                  color: DesignTokens.textMuted),
            ),
          ),
          SizedBox(
            width: 32,
            height: 32,
            child: IconButton(
              padding: EdgeInsets.zero,
              iconSize: 16,
              onPressed: onDelete,
              icon: const Icon(
                Icons.delete_outline,
                color: DesignTokens.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 状态指示器：任务 = 方形勾选钮（勾后绿底白勾）；记录 = 圆点，不可勾选。
class _StatusIndicator extends StatelessWidget {
  const _StatusIndicator({
    required this.isRecord,
    required this.checked,
    required this.doneColor,
    required this.onToggle,
  });

  final bool isRecord;
  final bool checked;
  final Color doneColor;
  final VoidCallback? onToggle;

  @override
  Widget build(BuildContext context) {
    if (isRecord) {
      return const SizedBox(
        width: 22,
        height: 22,
        child: Center(
          child: Opacity(
            opacity: 0.4,
            child: SizedBox(
              width: 8,
              height: 8,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: DesignTokens.textMuted,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: 22,
      height: 22,
      child: Semantics(
        label: checked ? '标记为未完成' : '标记为完成',
        button: true,
        container: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onToggle,
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: checked ? doneColor : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: checked
                  ? null
                  : Border.all(color: DesignTokens.borderStrong),
            ),
            child: checked
                ? const Icon(Icons.check, size: 15, color: Colors.white)
                : null,
          ),
        ),
      ),
    );
  }
}

/// 新建/编辑 sheet 的返回值。
class PlanItemInput {
  const PlanItemInput({
    required this.kind,
    required this.itemKind,
    required this.text,
    required this.date,
  });

  final PlanKind kind;
  final PlanItemKind itemKind;
  final String text;
  final DateTime date;
}

/// 新建/编辑计划的底部弹层（对齐桌面 AddPlanModal）：
/// 新建 = 周/月/年三卡 + 时间选择 + 实时周期预览；公共 = 类型二选一 +
/// 计划内容（必填 + 字数）；编辑模式预填并隐藏周期区。
Future<PlanItemInput?> showPlanItemSheet({
  required BuildContext context,
  required DateTime anchorDate,
  required PlanKind defaultKind,
  PlanChecklistItem? item,
}) {
  return showModalBottomSheet<PlanItemInput>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: DesignTokens.surface,
    builder: (sheetContext) => _PlanItemSheet(
      anchorDate: anchorDate,
      defaultKind: defaultKind,
      item: item,
    ),
  );
}

class _PlanItemSheet extends StatefulWidget {
  const _PlanItemSheet({
    required this.anchorDate,
    required this.defaultKind,
    required this.item,
  });

  final DateTime anchorDate;
  final PlanKind defaultKind;
  final PlanChecklistItem? item;

  @override
  State<_PlanItemSheet> createState() => _PlanItemSheetState();
}

class _PlanItemSheetState extends State<_PlanItemSheet> {
  late PlanKind _kind = widget.defaultKind;
  late DateTime _date = widget.anchorDate;
  late PlanItemKind _itemKind = widget.item?.kind ?? PlanItemKind.task;
  late final TextEditingController _textController =
      TextEditingController(text: widget.item?.text ?? '');
  String? _error;

  bool get _editing => widget.item != null;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final date = await showPlanDatePickerSheet(
      context: context,
      initial: _date,
      kind: _kind,
    );
    if (date != null && mounted) setState(() => _date = date);
  }

  /// 时间按钮文案随粒度变化（对齐桌面 DatePicker format 随 kind 切换）。
  String get _dateButtonLabel => switch (_kind) {
        PlanKind.day => '${_date.year}年${_date.month}月${_date.day}日',
        PlanKind.week => '${_date.year}年${_date.month}月${_date.day}日',
        PlanKind.month => '${_date.year}年${_date.month}月',
        PlanKind.year => '${_date.year}年',
      };

  void _submit() {
    final text = _textController.text;
    if (text.trim().isEmpty) {
      setState(() => _error = '计划内容不能为空');
      return;
    }
    Navigator.of(context).pop(
      PlanItemInput(
        kind: _kind,
        itemKind: _itemKind,
        text: text.trim(),
        date: DateTime(_date.year, _date.month, _date.day),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _editing ? '编辑计划' : '新建计划',
            style: const TextStyle(
              fontSize: DesignTokens.fsH3,
              fontWeight: FontWeight.w800,
              color: DesignTokens.text,
            ),
          ),
          const SizedBox(height: 14),
          if (!_editing) ...[
            Row(
              children: [
                for (final (index, entry) in _kindCards.entries.indexed)
                  Expanded(
                    child: _KindCard(
                      icon: entry.value.icon,
                      title: entry.value.title,
                      description: entry.value.description,
                      selected: _kind == entry.key,
                      trailingGap: index < _kindCards.length - 1,
                      onTap: () => setState(() => _kind = entry.key),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.edit_calendar_outlined, size: 18),
              label: Text(_dateButtonLabel),
              style: OutlinedButton.styleFrom(
                alignment: Alignment.centerLeft,
                visualDensity: VisualDensity.compact,
              ),
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                periodLabel(periodFor(_kind, _date)),
                style: const TextStyle(
                  fontSize: DesignTokens.fsXs,
                  color: DesignTokens.textMuted,
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          const Text(
            '类型',
            style: TextStyle(
              fontSize: DesignTokens.fsSm,
              fontWeight: FontWeight.w700,
              color: DesignTokens.textSecondary,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: _TypeChoice(
                  label: '任务',
                  icon: Icons.check_box_outlined,
                  selected: _itemKind == PlanItemKind.task,
                  onTap: () => setState(() => _itemKind = PlanItemKind.task),
                ),
              ),
              Expanded(
                child: _TypeChoice(
                  label: '记录',
                  icon: Icons.circle_outlined,
                  selected: _itemKind == PlanItemKind.record,
                  onTap: () => setState(() => _itemKind = PlanItemKind.record),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _textController,
            autofocus: !_editing,
            maxLines: 3,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText: '要计划什么？',
              labelText: '计划内容 *',
              alignLabelWithHint: true,
              filled: true,
              fillColor: DesignTokens.bg,
              border: const OutlineInputBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(DesignTokens.radiusControl),
                ),
                borderSide: BorderSide(color: DesignTokens.border),
              ),
              enabledBorder: const OutlineInputBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(DesignTokens.radiusControl),
                ),
                borderSide: BorderSide(color: DesignTokens.border),
              ),
              focusedBorder: const OutlineInputBorder(
                borderRadius: BorderRadius.all(
                  Radius.circular(DesignTokens.radiusControl),
                ),
                borderSide: BorderSide(color: DesignTokens.primary, width: 1.4),
              ),
              errorText: _error,
            ),
          ),
          const SizedBox(height: 4),
          Align(
            alignment: Alignment.centerRight,
            child: ValueListenableBuilder<TextEditingValue>(
              valueListenable: _textController,
              builder: (context, value, _) => Text(
                '${value.text.length} 字',
                style: const TextStyle(
                  fontSize: DesignTokens.fsXs,
                  color: DesignTokens.textMuted,
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _submit,
                child: Text(_editing ? '保存' : '添加计划'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

const _kindCards = <PlanKind, ({IconData icon, String title, String description})>{
  PlanKind.week: (
    icon: Icons.calendar_view_week,
    title: '周规划',
    description: '本周目标与执行清单',
  ),
  PlanKind.month: (
    icon: Icons.calendar_view_month,
    title: '月规划',
    description: '本月方向与目标',
  ),
  PlanKind.year: (
    icon: Icons.calendar_today,
    title: '年规划',
    description: '年度主题与方向',
  ),
};

class _KindCard extends StatelessWidget {
  const _KindCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.selected,
    required this.trailingGap,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String description;
  final bool selected;
  final bool trailingGap;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const primary = DesignTokens.primary;
    return Padding(
      padding: EdgeInsets.only(right: trailingGap ? 8 : 0),
      child: InkWell(
        borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          decoration: BoxDecoration(
            color: selected ? primary.withValues(alpha: .06) : DesignTokens.bg,
            borderRadius: BorderRadius.circular(DesignTokens.radiusCard),
            border: Border.all(
              color: selected ? primary : DesignTokens.border,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Column(
            children: [
              Icon(icon, size: 20, color: primary),
              const SizedBox(height: 6),
              Text(
                title,
                style: const TextStyle(
                  fontSize: DesignTokens.fsSm,
                  fontWeight: FontWeight.w700,
                  color: DesignTokens.text,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: DesignTokens.fsXxs,
                  color: DesignTokens.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypeChoice extends StatelessWidget {
  const _TypeChoice({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const primary = DesignTokens.primary;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
        onTap: onTap,
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            color: selected ? primary.withValues(alpha: .06) : DesignTokens.bg,
            borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
            border: Border.all(
              color: selected ? primary : DesignTokens.border,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected ? primary : DesignTokens.textMuted,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: DesignTokens.fsBody,
                  color: selected ? primary : DesignTokens.textSecondary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 多列联动日期选择 sheet（uView datetimePicker 风格）：
/// 列数随粒度自适应——周 = 年/月/日三列、月 = 年/月两列、年 = 年单列；
/// 顶部实时预览周期标签，年/月联动钳制日列天数（含 2 月与闰年）。
/// 头部周期按钮与新建 sheet 的时间选择共用。
Future<DateTime?> showPlanDatePickerSheet({
  required BuildContext context,
  required DateTime initial,
  required PlanKind kind,
}) {
  return showModalBottomSheet<DateTime>(
    context: context,
    showDragHandle: true,
    backgroundColor: DesignTokens.surface,
    builder: (sheetContext) => _LinkedDatePickerSheet(
      initial: initial,
      kind: kind,
    ),
  );
}

class _LinkedDatePickerSheet extends StatefulWidget {
  const _LinkedDatePickerSheet({required this.initial, required this.kind});

  final DateTime initial;
  final PlanKind kind;

  @override
  State<_LinkedDatePickerSheet> createState() => _LinkedDatePickerSheetState();
}

class _LinkedDatePickerSheetState extends State<_LinkedDatePickerSheet> {
  static const int _yearStart = 1900;
  static const int _yearEnd = 2100;
  static const double _itemExtent = 44;

  late int _year = widget.initial.year.clamp(_yearStart, _yearEnd);
  late int _month = widget.initial.month;
  late int _day = widget.initial.day;
  late final FixedExtentScrollController _yearController;
  late final FixedExtentScrollController _monthController;
  late final FixedExtentScrollController _dayController;

  bool get _hasMonth => widget.kind != PlanKind.year;
  bool get _hasDay =>
      widget.kind == PlanKind.week || widget.kind == PlanKind.day;

  int get _daysInMonth => DateTime(_year, _month + 1, 0).day;

  /// 周模式携带所选日；月/年模式锚日归一化到该期首日。
  DateTime get _selected => DateTime(
        _year,
        _hasMonth ? _month : 1,
        _hasDay ? _day : 1,
      );

  @override
  void initState() {
    super.initState();
    _day = _day.clamp(1, DateTime(_year, _month + 1, 0).day);
    _yearController =
        FixedExtentScrollController(initialItem: _year - _yearStart);
    _monthController = FixedExtentScrollController(initialItem: _month - 1);
    _dayController = FixedExtentScrollController(initialItem: _day - 1);
  }

  @override
  void dispose() {
    _yearController.dispose();
    _monthController.dispose();
    _dayController.dispose();
    super.dispose();
  }

  void _clampDay() {
    final count = _daysInMonth;
    if (_day <= count) return;
    setState(() => _day = count);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _dayController.jumpToItem(count - 1);
    });
  }

  void _syncTo(DateTime date) {
    final year = date.year.clamp(_yearStart, _yearEnd);
    final month = date.month;
    final day = date.day.clamp(1, DateTime(year, month + 1, 0).day);
    setState(() {
      _year = year;
      _month = month;
      _day = day;
    });
    _yearController.jumpToItem(_year - _yearStart);
    _monthController.jumpToItem(_month - 1);
    _dayController.jumpToItem(_day - 1);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Text(
              periodLabel(periodFor(widget.kind, _selected)),
              style: const TextStyle(
                fontSize: DesignTokens.fsH4,
                fontWeight: FontWeight.w800,
                color: DesignTokens.text,
              ),
            ),
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: _itemExtent * 5,
            child: Row(
              children: [
                Expanded(
                  child: _wheel(
                    controller: _yearController,
                    itemCount: _yearEnd - _yearStart + 1,
                    label: (index) => '${_yearStart + index}年',
                    onPick: (index) {
                      setState(() => _year = _yearStart + index);
                      if (_hasDay) _clampDay();
                    },
                  ),
                ),
                if (_hasMonth)
                  Expanded(
                    child: _wheel(
                      controller: _monthController,
                      itemCount: 12,
                      label: (index) => '${index + 1}月',
                      onPick: (index) {
                        setState(() => _month = index + 1);
                        if (_hasDay) _clampDay();
                      },
                    ),
                  ),
                if (_hasDay)
                  Expanded(
                    child: _wheel(
                      controller: _dayController,
                      itemCount: _daysInMonth,
                      label: (index) => '${index + 1}日',
                      onPick: (index) => setState(() => _day = index + 1),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => _syncTo(DateTime.now()),
                child: const Text('今天'),
              ),
              const Spacer(),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(_selected),
                child: const Text('确定'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _wheel({
    required FixedExtentScrollController controller,
    required int itemCount,
    required String Function(int index) label,
    required ValueChanged<int> onPick,
  }) {
    return CupertinoPicker(
      scrollController: controller,
      itemExtent: _itemExtent,
      magnification: 1.0,
      squeeze: 1.2,
      useMagnifier: false,
      selectionOverlay: const _WheelBand(),
      onSelectedItemChanged: onPick,
      children: [
        for (var index = 0; index < itemCount; index += 1)
          Center(
            child: Text(
              label(index),
              style: const TextStyle(
                fontSize: DesignTokens.fsH4,
                color: DesignTokens.text,
              ),
            ),
          ),
      ],
    );
  }
}

/// 滚轮选择带：上下细边框 + 极淡主色染底（uView 式高亮带）。
class _WheelBand extends StatelessWidget {
  const _WheelBand();

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: DesignTokens.primary.withValues(alpha: .04),
        border: const Border(
          top: BorderSide(color: DesignTokens.border),
          bottom: BorderSide(color: DesignTokens.border),
        ),
      ),
    );
  }
}
