import 'package:lifescale_mobile/core/contract/markdown_codec.dart';
import 'package:lifescale_mobile/core/contract/model.dart';
import 'package:lifescale_mobile/core/contract/paths.dart' as vault_paths;
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:lifescale_mobile/core/util/date_util.dart';

/// 日历回看服务（R-121 日/周/月回看、R-122 周月报）。
///
/// 数据源为 v0.2.1 今日闭环产出的全部每日 Markdown（`我的记录/每日卡片/YYYY/MM/YYYY-MM-DD.md`），
/// **不依赖"沉淀"动作**——只要某日存在每日卡片文件即纳入回看（与旧项目差异点）。
///
/// 统计口径与桌面端同一规则（R121-1/2）：ISO 周、自然月、日程性质×任务类型、
/// 完成度分子分母只计任务、记录不计入。异常来源文件隔离并显示数量（R121-4）。
class ReviewService {
  ReviewService();

  /// 列出某月所有已存在的每日卡片日期（YYYY-MM-DD）。
  /// 仅返回文件存在的日期，不强制可解析（解析异常在 dayStatus 中隔离）。
  Future<Set<String>> listDailyDatesInMonth(int year, int month) async {
    final names = await VaultStorage.listDailyNames();
    final prefix = _monthPrefix(year, month);
    return names
        .where((n) => n.startsWith(prefix) && n.endsWith('.md'))
        .map((n) => n.replaceAll('.md', ''))
        .toSet();
  }

  /// 取某月每日状态（含异常隔离，R121-4）。
  /// 返回该月每天的状态映射 + 异常文件数量。
  Future<MonthReview> loadMonth(int year, int month) async {
    final dates = await listDailyDatesInMonth(year, month);
    final days = <String, DayStatus>{};
    var corruptCount = 0;
    for (final date in dates) {
      final status = await _deriveDayStatus(date);
      if (status.isCorrupt) {
        corruptCount++;
      }
      days[date] = status;
    }
    return MonthReview(
      year: year,
      month: month,
      days: days,
      corruptCount: corruptCount,
    );
  }

  /// 取某 ISO 周内每日状态（R121-1 ISO 周）。
  Future<WeekReview> loadWeek(int year, int weekNumber) async {
    final range = isoWeekRange(year, weekNumber);
    final days = <String, DayStatus>{};
    var corruptCount = 0;
    for (final d in range) {
      final date = DateUtil.iso(d);
      final exists = await VaultStorage.exists(vault_paths.dailyCardPath(date));
      // 周视图始终展示 7 天：无文件的天用 absent（灰点）填充，不跳过。
      // 这样周历恒为 7 格，避免"本周暂无记录"大空态（对齐桌面端周视图）。
      if (!exists) {
        days[date] = DayStatus.absent(date);
        continue;
      }
      final status = await _deriveDayStatus(date);
      if (status.isCorrupt) {
        corruptCount++;
      }
      days[date] = status;
    }
    return WeekReview(
      year: year,
      weekNumber: weekNumber,
      startDate: range.first,
      endDate: range.last,
      days: days,
      corruptCount: corruptCount,
    );
  }

  /// 由日期读取并解析每日卡片，返回完整记录（R-121 选中日详情 / 点日期进编辑用）。
  /// 文件不存在返回 null；解析异常返回 corrupt 标记。
  Future<DailyLoadResult> loadDaily(String date) async {
    final md = await VaultStorage.readDaily(date);
    if (md == null) return const DailyLoadResult.absent();
    final path = vault_paths.dailyCardPath(date);
    final parsed = parseDailyCard(
      vaultId: 'lifescale-vault',
      date: date,
      path: path,
      source: md,
    );
    if (parsed.isError) {
      return DailyLoadResult.corrupt(parsed.error ?? '解析失败');
    }
    return DailyLoadResult.loaded(parsed.record!);
  }

  // ── 周月报（R-122）──

  /// 周报相对路径（R122-1 报告以仓库文件为真相）。
  String weeklyReportPath(int year, int weekNumber) {
    final label = 'W${weekNumber.toString().padLeft(2, '0')}-$year';
    return '${vault_paths.kWeeklyReportDir}/周报-$label.md';
  }

  /// 月报相对路径。
  String monthlyReportPath(int year, int month) {
    final label = '$year-${month.toString().padLeft(2, '0')}';
    return '${vault_paths.kMonthlyReportDir}/月度回顾-$label.md';
  }

  /// 判断报告是否已存在（R122-2 重复生成默认打开）。
  Future<bool> reportExists(String relativePath) async {
    return VaultStorage.exists(relativePath);
  }

  /// 读取报告正文（已存在时默认打开）。
  Future<String?> readReport(String relativePath) async {
    return VaultStorage.readVaultFile(relativePath);
  }

  /// 生成周报 Markdown 内容（R-122 纯模板聚合，不用 AI）。
  /// 汇总该周每日卡片的日程完成度与性质分布。
  Future<String> generateWeeklyReport(int year, int weekNumber) async {
    final week = await loadWeek(year, weekNumber);
    final buf = StringBuffer();
    buf.writeln('# 周报 $year 第 $weekNumber 周');
    buf.writeln();
    buf.writeln('> 生成时间：${DateTime.now().toString().substring(0, 19)}');
    buf.writeln();
    buf.writeln('## 本周概览');
    buf.writeln();
    final stats = _aggregateStats(week.days.values);
    buf.writeln('- 记录天数：${week.recordedDayCount}');
    buf.writeln('- 任务完成：${stats.completedTasks}/${stats.totalTasks}');
    buf.writeln(
      '- 性质分布：工作 ${stats.byCategory['work'] ?? 0} / '
      '学习 ${stats.byCategory['study'] ?? 0} / '
      '生活 ${stats.byCategory['life'] ?? 0}',
    );
    if (week.corruptCount > 0) {
      buf.writeln('- 解析异常文件：${week.corruptCount} 篇已隔离');
    }
    buf.writeln();
    buf.writeln('## 每日要点');
    buf.writeln();
    for (final d in week.days.entries) {
      buf.writeln('### ${d.key}');
      final status = d.value;
      if (status.isCorrupt) {
        buf.writeln('（该日文件解析异常，已隔离）');
        buf.writeln();
        continue;
      }
      final record = await _loadRecordOrNull(d.key);
      if (record == null) continue;
      for (final s in record.schedules.where((e) => e.isFocus).take(3)) {
        final mark = s.completed ? 'x' : ' ';
        buf.writeln('- [$mark] ${s.content}');
      }
      buf.writeln();
    }
    return buf.toString();
  }

  /// 生成月报 Markdown 内容（R-122 纯模板聚合）。
  Future<String> generateMonthlyReport(int year, int month) async {
    final m = await loadMonth(year, month);
    final buf = StringBuffer();
    buf.writeln('# 月度回顾 $year-$month');
    buf.writeln();
    buf.writeln('> 生成时间：${DateTime.now().toString().substring(0, 19)}');
    buf.writeln();
    buf.writeln('## 本月概览');
    buf.writeln();
    final stats = _aggregateStats(m.days.values);
    buf.writeln('- 记录天数：${m.days.length}');
    buf.writeln('- 任务完成：${stats.completedTasks}/${stats.totalTasks}');
    buf.writeln(
      '- 性质分布：工作 ${stats.byCategory['work'] ?? 0} / '
      '学习 ${stats.byCategory['study'] ?? 0} / '
      '生活 ${stats.byCategory['life'] ?? 0}',
    );
    if (m.corruptCount > 0) {
      buf.writeln('- 解析异常文件：${m.corruptCount} 篇已隔离');
    }
    buf.writeln();
    buf.writeln('## 每周回顾');
    buf.writeln();
    for (var w = 1; w <= 6; w++) {
      final range = isoWeekRange(year, w);
      if (range.first.month != month && range.last.month != month) continue;
      buf.writeln(
        '### 第 $w 周（${DateUtil.iso(range.first)} ~ ${DateUtil.iso(range.last)}）',
      );
      buf.writeln();
    }
    return buf.toString();
  }

  // ── 内部 ──

  /// 由每日 Markdown 派生单日状态。
  ///
  /// 标记点语义（双标记简化版，对齐用户要求"两点：有内容 + 已复盘"）：
  /// - 橙点（hasContent）：有日程任务 或 有快速记录（不含复盘）。
  /// - 绿点（reviewDone）：有复盘内容（与橙点独立，可同时出现）。
  /// - 灰点：既无内容也无复盘。
  /// - corrupt：文件存在但解析失败。
  /// 注：statusKind 现仅用于颜色兜底；UI 以 hasContent/reviewDone 双 bool 画点。
  Future<DayStatus> _deriveDayStatus(String date) async {
    final md = await VaultStorage.readDaily(date);
    if (md == null) {
      return DayStatus.absent(date);
    }
    final path = vault_paths.dailyCardPath(date);
    final parsed = parseDailyCard(
      vaultId: 'lifescale-vault',
      date: date,
      path: path,
      source: md,
    );
    if (parsed.isError) {
      return DayStatus.corrupt(date, parsed.error ?? '解析失败');
    }
    final record = parsed.record!;
    final tasks = record.schedules.where((s) => s.kind == 'task').toList();
    final completed = tasks.where((s) => s.completed).length;
    final hasReview = record.review.content.trim().isNotEmpty;
    final hasQuickNotes = record.quickNotes.isNotEmpty;
    final hasTasks = tasks.isNotEmpty;
    // hasContent = 有日程或快记（不含复盘）；reviewDone 独立判定。
    final content = hasTasks || hasQuickNotes;
    return DayStatus(
      date: date,
      hasContent: content,
      isCorrupt: false,
      statusKind: content ? DayStatusKind.pending : DayStatusKind.empty,
      taskTotal: tasks.length,
      taskCompleted: completed,
      quickNoteCount: record.quickNotes.length,
      reviewDone: hasReview,
    );
  }

  Future<DailyRecord?> _loadRecordOrNull(String date) async {
    final result = await loadDaily(date);
    return result.record;
  }

  _Stats _aggregateStats(Iterable<DayStatus> days) {
    var totalTasks = 0;
    var completedTasks = 0;
    final byCategory = <String, int>{};
    for (final d in days) {
      if (d.isCorrupt || !d.hasContent) continue;
      totalTasks += d.taskTotal;
      completedTasks += d.taskCompleted;
    }
    return _Stats(totalTasks, completedTasks, byCategory);
  }

  String _monthPrefix(int year, int month) =>
      '$year-${month.toString().padLeft(2, '0')}';
}

class _Stats {
  _Stats(this.totalTasks, this.completedTasks, this.byCategory);
  final int totalTasks;
  final int completedTasks;
  final Map<String, int> byCategory;
}

/// 单日状态种类（对齐桌面端 calendarView.tsx statusDotClass，G14 跨端对齐）。
enum DayStatusKind {
  /// 已复盘（绿点）：有正式卡片且有实质内容。
  reviewed,

  /// 待处理/有内容未完成（橙点）：文件存在但内容近空。
  pending,

  /// 无数据（灰点）：无文件。
  empty,

  /// 异常（灰点）：文件存在但解析失败。
  corrupt,
}

/// 单日状态（对齐桌面端 CalendarDayStatus，数据源为全部每日 MD）。
class DayStatus {
  const DayStatus({
    required this.date,
    required this.hasContent,
    required this.isCorrupt,
    required this.statusKind,
    required this.taskTotal,
    required this.taskCompleted,
    required this.quickNoteCount,
    required this.reviewDone,
  });

  factory DayStatus.absent(String date) => DayStatus(
    date: date,
    hasContent: false,
    isCorrupt: false,
    statusKind: DayStatusKind.empty,
    taskTotal: 0,
    taskCompleted: 0,
    quickNoteCount: 0,
    reviewDone: false,
  );

  factory DayStatus.corrupt(String date, String error) => DayStatus(
    date: date,
    hasContent: true,
    isCorrupt: true,
    statusKind: DayStatusKind.corrupt,
    taskTotal: 0,
    taskCompleted: 0,
    quickNoteCount: 0,
    reviewDone: false,
  );

  final String date; // YYYY-MM-DD
  final bool hasContent;
  final bool isCorrupt;
  final DayStatusKind statusKind;
  final int taskTotal;
  final int taskCompleted;
  final int quickNoteCount;
  final bool reviewDone;

  /// 完成进度 0~1（完成度只计任务，R121-2）。
  double get progress => taskTotal == 0 ? 0 : taskCompleted / taskTotal;

  /// 是否值得在日历上显示标记（有内容或有复盘即显示）。
  bool get hasMarker => hasContent || reviewDone;
}

/// 月回看数据。
class MonthReview {
  const MonthReview({
    required this.year,
    required this.month,
    required this.days,
    required this.corruptCount,
  });
  final int year;
  final int month;
  final Map<String, DayStatus> days;
  final int corruptCount;

  String get title => '$year年$month月';
}

/// 周回看数据。
class WeekReview {
  const WeekReview({
    required this.year,
    required this.weekNumber,
    required this.startDate,
    required this.endDate,
    required this.days,
    required this.corruptCount,
  });
  final int year;
  final int weekNumber;
  final DateTime startDate;
  final DateTime endDate;
  final Map<String, DayStatus> days;
  final int corruptCount;

  String get title => '$year 第 $weekNumber 周';

  /// 实际有记录的天数（有内容或有复盘，排除异常）。loadWeek 恒返回 7 天，用此区分"有记录"的天。
  int get recordedDayCount =>
      days.values.where((d) => d.hasMarker && !d.isCorrupt).length;
}

/// 每日卡片读取结果。
class DailyLoadResult {
  const DailyLoadResult.absent() : record = null, error = null, absent = true;
  const DailyLoadResult.loaded(this.record) : error = null, absent = false;
  const DailyLoadResult.corrupt(this.error) : record = null, absent = false;

  final DailyRecord? record;
  final String? error;
  final bool absent;
}

/// 计算 ISO 周的起止日期（周一为一周开始，R121-1）。
/// 返回该周周一到周日共 7 个 DateTime（升序）。
List<DateTime> isoWeekRange(int isoYear, int weekNumber) {
  // ISO 周：该年第一个周四所在周为第 1 周。
  final jan4 = DateTime(isoYear, 1, 4);
  final firstThursdayWeekday = jan4.weekday; // 1=Mon..7=Sun
  final firstMonday = jan4.subtract(Duration(days: firstThursdayWeekday - 1));
  final weekMonday = firstMonday.add(Duration(days: (weekNumber - 1) * 7));
  return [for (var i = 0; i < 7; i++) weekMonday.add(Duration(days: i))];
}

/// 由日期取 ISO 年周（用于回看周视图归类，R121-1）。
({int year, int week}) isoYearWeek(DateTime date) {
  final thursday = date.add(Duration(days: DateTime.thursday - date.weekday));
  final year = thursday.year;
  final jan4 = DateTime(year, 1, 4);
  final firstThursdayWeekday = jan4.weekday;
  final firstMonday = jan4.subtract(Duration(days: firstThursdayWeekday - 1));
  final week = ((thursday.difference(firstMonday).inDays) ~/ 7) + 1;
  return (year: year, week: week);
}
