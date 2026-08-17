import 'package:flutter/material.dart';

import '../../../../core/theme/design_tokens.dart';
import '../../../../core/util/date_util.dart';

/// 月历选择抽屉（取消 / 今日 / 确认 三按钮；确认才跳转）。
///
/// 用法：[showCalendarPickSheet]。底部弹出，7 列网格，可翻月（禁止未来月）。
/// 点日期只选中高亮，点「确认」才回调 [onConfirm] 并关闭；「今日」选中今天；
/// 「取消」直接关闭不跳转。
Future<void> showCalendarPickSheet({
  required BuildContext context,
  required String initialDateIso,
  required ValueChanged<String> onConfirm,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: DesignTokens.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) => _CalendarPickSheet(
      initialDateIso: initialDateIso,
      onConfirm: onConfirm,
    ),
  );
}

class _CalendarPickSheet extends StatefulWidget {
  const _CalendarPickSheet({
    required this.initialDateIso,
    required this.onConfirm,
  });

  final String initialDateIso;
  final ValueChanged<String> onConfirm;

  @override
  State<_CalendarPickSheet> createState() => _CalendarPickSheetState();
}

class _CalendarPickSheetState extends State<_CalendarPickSheet> {
  late DateTime _visibleMonth;
  late String _selectedIso;

  @override
  void initState() {
    super.initState();
    final initial = DateUtil.parseIso(widget.initialDateIso) ?? DateTime.now();
    _visibleMonth = DateTime(initial.year, initial.month);
    _selectedIso = DateUtil.iso(initial);
  }

  void _prevMonth() {
    setState(() {
      _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month - 1);
    });
  }

  void _nextMonth() {
    // 禁止翻到未来月之后。
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    if (!_visibleMonth.isBefore(current)) return;
    setState(() {
      _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month + 1);
    });
  }

  /// 当月网格信息：首日周一起的偏移 + 当月天数。
  _MonthLayout _layoutFor(DateTime month) {
    final first = DateTime(month.year, month.month, 1);
    final days = DateUtil.parseIso(
      DateUtil.iso(DateTime(month.year, month.month + 1, 0)),
    )!.day;
    // DateTime.weekday：周一=1 ... 周日=7。转为周一起的 0 基偏移。
    final leading = first.weekday - 1;
    return _MonthLayout(leading, days);
  }

  @override
  Widget build(BuildContext context) {
    final layout = _layoutFor(_visibleMonth);
    final todayIso = DateUtil.todayIso();
    final initial = DateUtil.parseIso(widget.initialDateIso);
    final initialIso = initial != null ? DateUtil.iso(initial) : todayIso;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 标题 + 翻月。
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.chevron_left),
                  color: DesignTokens.text,
                  onPressed: _prevMonth,
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      '${_visibleMonth.year}年${_visibleMonth.month}月',
                      style: const TextStyle(
                        color: DesignTokens.text,
                        fontSize: DesignTokens.fsH3,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.chevron_right),
                  color: DesignTokens.textMuted,
                  onPressed: _canGoNext ? _nextMonth : null,
                ),
              ],
            ),
            const SizedBox(height: 8),
            // 周标题（周一起）。
            Row(
              children: ['一', '二', '三', '四', '五', '六', '日']
                  .map(
                    (h) => Expanded(
                      child: Center(
                        child: Text(
                          h,
                          style: const TextStyle(
                            color: DesignTokens.textMuted,
                            fontSize: DesignTokens.fsSm,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 6),
            // 日期网格。
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              mainAxisSpacing: 4,
              crossAxisSpacing: 2,
              childAspectRatio: 1.0,
              children: _buildCells(layout, todayIso, initialIso),
            ),
            const SizedBox(height: 12),
            // 底部三按钮：取消 / 今日 / 确认。
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text(
                    '取消',
                    style: TextStyle(color: DesignTokens.textMuted),
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => setState(() {
                    _selectedIso = todayIso;
                    _visibleMonth = DateTime.now();
                  }),
                  child: const Text(
                    '今日',
                    style: TextStyle(color: DesignTokens.primary),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () {
                    Navigator.of(context).pop();
                    widget.onConfirm(_selectedIso);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: DesignTokens.primary,
                    foregroundColor: Colors.white,
                  ),
                  child: const Text('确认'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 是否还能往后翻月（不能超过当前月）。
  bool get _canGoNext {
    final now = DateTime.now();
    final current = DateTime(now.year, now.month);
    return _visibleMonth.isBefore(current);
  }

  List<Widget> _buildCells(
    _MonthLayout layout,
    String todayIso,
    String initialIso,
  ) {
    final cells = <Widget>[];
    // 网格总格数：向上取整到 7 的倍数，至少 42（6 行，覆盖所有月份）。
    final totalLeadingAndDays = layout.leading + layout.daysInMonth;
    final rows = (totalLeadingAndDays / 7).ceil();
    final gridCells = rows * 7;
    for (var i = 0; i < gridCells; i++) {
      final dayOffset = i - layout.leading;
      if (dayOffset < 0 || dayOffset >= layout.daysInMonth) {
        cells.add(const SizedBox.shrink());
        continue;
      }
      final date = DateUtil.iso(
        DateTime(_visibleMonth.year, _visibleMonth.month, dayOffset + 1),
      );
      final isToday = date == todayIso;
      final isSelected = date == _selectedIso;
      final isInitial = date == initialIso;
      final isFuture = date.compareTo(todayIso) > 0;
      cells.add(
        GestureDetector(
          onTap: isFuture ? null : () => setState(() => _selectedIso = date),
          child: Container(
            decoration: BoxDecoration(
              color: isSelected
                  ? DesignTokens.primary.withValues(alpha: 0.18)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(DesignTokens.radiusControl),
              border: Border.all(
                color: isSelected
                    ? DesignTokens.primary
                    : (isToday
                          ? DesignTokens.primary.withValues(alpha: 0.5)
                          : Colors.transparent),
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '${dayOffset + 1}',
              style: TextStyle(
                color: isFuture
                    ? DesignTokens.textMuted.withValues(alpha: 0.35)
                    : (isSelected || isToday
                          ? DesignTokens.primary
                          : (isInitial
                                ? DesignTokens.text
                                : DesignTokens.text)),
                fontSize: DesignTokens.fsBody,
                fontWeight: isSelected || isToday
                    ? FontWeight.w900
                    : FontWeight.w600,
              ),
            ),
          ),
        ),
      );
    }
    return cells;
  }
}

/// 当月布局：首日偏移（周一起）+ 当月天数。
class _MonthLayout {
  const _MonthLayout(this.leading, this.daysInMonth);
  final int leading; // 首日前的空格数（周一起，0-6）
  final int daysInMonth;
}
