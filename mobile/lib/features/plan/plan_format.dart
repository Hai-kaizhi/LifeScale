// 计划页纯函数：周期计算、md 行级编辑、清单条目解析。
// 与桌面端 src/features/plan/planFormat.ts 1:1 对齐；lineNumber 为 1 基
// （parsePlan 中 index + 1），复选框语法 `- [ ]`/`- [x]`。
// 清单条目 = md 复选框行；类型标签以 `[任务] `/`[记录] ` 前缀写在条目文本里，
// 沿用每日卡片 `- [x] [工作] 内容` 的既有惯例，不算新的私有语法。
import 'package:lifescale_mobile/core/contract/plan.dart';

String dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

const List<String> weekdayLabels = [
  '周一',
  '周二',
  '周三',
  '周四',
  '周五',
  '周六',
  '周日',
];

PlanPeriod periodFor(PlanKind kind, DateTime anchor) {
  if (kind == PlanKind.day) {
    return PlanPeriod(kind: kind, key: dateKey(anchor));
  }
  if (kind == PlanKind.week) {
    final value = isoYearWeekForPlan(anchor);
    return PlanPeriod(
      kind: kind,
      key: '${value.year}-W${value.week.toString().padLeft(2, '0')}',
    );
  }
  final key = dateKey(anchor);
  if (kind == PlanKind.month) {
    return PlanPeriod(kind: kind, key: key.substring(0, 7));
  }
  return PlanPeriod(kind: kind, key: key.substring(0, 4));
}

String addMonths(String month, int amount) {
  final parts = month.split('-');
  final shifted = DateTime(
    int.parse(parts.first),
    int.parse(parts.last) + amount,
    1,
  );
  return '${shifted.year.toString().padLeft(4, '0')}-'
      '${shifted.month.toString().padLeft(2, '0')}';
}

/// 13 个月连续滚动窗口：锚月 ±6，升序。
List<String> calendarMonthWindow(String center) =>
    List.generate(13, (index) => addMonths(center, index - 6));

String monthLabel(String month) {
  final parts = month.split('-');
  return '${parts.first}年${int.parse(parts.last)}月';
}

/// 某月的 42 格（6 行 × 7 列）日期 key：周一起始，含上月/下月溢出日。
List<String> monthCells(String month) {
  final parts = month.split('-');
  final first = DateTime(int.parse(parts.first), int.parse(parts.last), 1);
  final start = first.subtract(Duration(days: first.weekday - 1));
  return List.generate(
    42,
    (index) => dateKey(start.add(Duration(days: index))),
  );
}

/// 新建计划文件的骨架：一级标题 + `## 计划` 清单区块。
String planDocumentTemplate(PlanPeriod period) {
  final label = switch (period.kind) {
    PlanKind.day => '本日',
    PlanKind.week => '本周',
    PlanKind.month => '本月',
    PlanKind.year => '本年',
  };
  return '# ${period.key} $label计划\n\n## 计划\n';
}

/// 清单条目的类型标签：任务（可勾选）/记录（圆点）。
enum PlanItemKind { task, record }

String planItemKindLabel(PlanItemKind kind) =>
    kind == PlanItemKind.task ? '任务' : '记录';

final RegExp _kindPrefix = RegExp(r'^\[(任务|记录)\]\s+');

/// 带类型标签的条目文本，如 `[任务] 完成需求分析`。
String formatPlanItem(PlanItemKind kind, String text) =>
    '[${planItemKindLabel(kind)}] $text';

class PlanChecklistItem {
  const PlanChecklistItem({
    required this.lineNumber,
    required this.checked,
    required this.text,
    required this.kind,
  });

  final int lineNumber;
  final bool checked;

  /// 去除 `[任务] `/`[记录] ` 前缀后的内容
  final String text;
  final PlanItemKind? kind;
}

/// 把文档的复选框派生数据解析为清单条目（含类型标签提取）。
/// 空文本条目是旧模板残留，不展示（仍占行号）。
List<PlanChecklistItem> planChecklistItems(PlanDocument document) {
  return document.checkboxes.map((item) {
    final match = _kindPrefix.firstMatch(item.text);
    if (match == null) {
      return PlanChecklistItem(
        lineNumber: item.lineNumber,
        checked: item.checked,
        text: item.text,
        kind: null,
      );
    }
    return PlanChecklistItem(
      lineNumber: item.lineNumber,
      checked: item.checked,
      text: item.text.substring(match.end),
      kind: match.group(1) == '任务' ? PlanItemKind.task : PlanItemKind.record,
    );
  }).where((item) => item.text.trim().isNotEmpty).toList();
}

/// 翻转指定行（1 基 lineNumber，与 parsePlan 对齐）的复选框标记：
/// `- [ ]` ↔ `- [x]`，仅替换标记字符，保留缩进、文本与行尾（含 CRLF）。
/// 行不存在或不再是合法复选框行时返回 null。
String? toggleCheckboxLine(String source, int lineNumber) {
  final lines = source.split('\n');
  final index = lineNumber - 1;
  if (index < 0 || index >= lines.length) return null;
  final line = lines[index];
  final match = RegExp(r'^(\s*-\s*\[)([ xX])(\])').firstMatch(line);
  if (match == null) return null;
  final marker = match.group(2) == ' ' ? 'x' : ' ';
  final markerIndex = match.group(1)!.length;
  lines[index] = line.substring(0, markerIndex) +
      marker +
      line.substring(markerIndex + 1);
  return lines.join('\n');
}

/// 删除指定行（1 基）；行不存在时返回 null。
String? removeLine(String source, int lineNumber) {
  final lines = source.split('\n');
  final index = lineNumber - 1;
  if (index < 0 || index >= lines.length) return null;
  lines.removeAt(index);
  return lines.join('\n');
}

/// 替换指定行（1 基）的条目内容与类型标签，保留勾选状态与行尾（含 CRLF）。
/// 行不存在或不再是合法复选框行时返回 null。
String? replacePlanItem(
  String source,
  int lineNumber,
  PlanItemKind kind,
  String text,
) {
  final lines = source.split('\n');
  final index = lineNumber - 1;
  if (index < 0 || index >= lines.length) return null;
  final line = lines[index];
  final match = RegExp(r'^(\s*-\s*\[)([ xX])(\]\s*)').firstMatch(line);
  if (match == null) return null;
  final trailing = line.substring(match.end).endsWith('\r') ? '\r' : '';
  lines[index] =
      '${match.group(1)}${match.group(2)}] ${formatPlanItem(kind, text.trim())}$trailing';
  return lines.join('\n');
}

/// 按新顺序重排文档中的复选框行（拖动排序）：非复选框行原位不动，
/// 复选框行按 orderedLineNumbers 依次填入原复选框位置。
/// 传入的不是「全部且仅全部」复选框行时返回 null。
String? reorderPlanItems(String source, List<int> orderedLineNumbers) {
  final lines = source.split('\n');
  final byNumber = <int, String>{};
  final checkboxLines = <int>{};
  final looseCheckbox = RegExp(r'^\s*-\s*\[');
  for (var index = 0; index < lines.length; index += 1) {
    if (looseCheckbox.hasMatch(lines[index])) {
      final lineNumber = index + 1;
      checkboxLines.add(lineNumber);
      byNumber[lineNumber] = lines[index];
    }
  }
  if (orderedLineNumbers.length != checkboxLines.length ||
      orderedLineNumbers.any((value) => !byNumber.containsKey(value)) ||
      orderedLineNumbers.toSet().length != orderedLineNumbers.length) {
    return null;
  }
  final queue = orderedLineNumbers.map((value) => byNumber[value]!).toList();
  var cursor = 0;
  return lines.asMap().entries.map((entry) {
    if (checkboxLines.contains(entry.key + 1)) {
      final next = queue[cursor];
      cursor += 1;
      return next;
    }
    return entry.value;
  }).join('\n');
}

/// 追加一条清单条目：目标文件不存在时返回完整骨架 + 条目，否则在末尾
/// 追加复选框行（单换行分隔，不插空行）。
String appendPlanItem(
  PlanPeriod period,
  String source,
  PlanItemKind kind,
  String text,
) {
  final line = '- [ ] ${formatPlanItem(kind, text.trim())}';
  if (source.trim().isEmpty) {
    return '${planDocumentTemplate(period)}$line\n';
  }
  final normalized = source.replaceFirst(RegExp(r'\s+$'), '');
  return '$normalized\n$line\n';
}

/// ISO 周 key 的人类可读区间，如 "8月10日–16日"（跨月则为 "8月31日–9月6日"）。
String weekRangeLabel(String key) {
  final monday = weekMondayForPlan(key);
  if (monday == null) return key;
  final sunday = monday.add(const Duration(days: 6));
  final start = '${monday.month}月${monday.day}日';
  final end = monday.month == sunday.month
      ? '${sunday.day}日'
      : '${sunday.month}月${sunday.day}日';
  return '$start–$end';
}

/// 顶部周期按钮显示的周期标签：日=「2026年8月15日 · 周六」，
/// 周=「2026年第33周 · 8月10日–16日」，月=「2026年8月」，年=「2026年」。
String periodLabel(PlanPeriod period) {
  switch (period.kind) {
    case PlanKind.day:
      final date = DateTime.parse(period.key);
      return '${date.year}年${date.month}月${date.day}日 · '
          '${weekdayLabels[date.weekday - 1]}';
    case PlanKind.week:
      final parts = period.key.split('-W');
      return '${parts.first}年第${int.parse(parts.last)}周 · '
          '${weekRangeLabel(period.key)}';
    case PlanKind.month:
      final parts = period.key.split('-');
      return '${parts.first}年${int.parse(parts.last)}月';
    case PlanKind.year:
      return '${period.key}年';
  }
}
