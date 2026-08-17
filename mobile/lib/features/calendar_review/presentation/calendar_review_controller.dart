import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/vault_storage.dart';
import '../data/review_service.dart';

/// 回看视图类型（R-121 日/周/月）。
enum ReviewView { month, week }

enum ReviewStatus { loading, ready, error }

class CalendarReviewState {
  const CalendarReviewState({
    this.status = ReviewStatus.loading,
    this.view = ReviewView.month,
    this.year = 0,
    this.month = 0,
    this.weekNumber = 0,
    this.monthReview,
    this.weekReview,
    this.selectedDate,
    this.message,
    this.error,
  });

  final ReviewStatus status;
  final ReviewView view;
  final int year;
  final int month;
  final int weekNumber;
  final MonthReview? monthReview;
  final WeekReview? weekReview;
  final String? selectedDate; // YYYY-MM-DD
  final String? message;
  final String? error;

  CalendarReviewState copyWith({
    ReviewStatus? status,
    ReviewView? view,
    int? year,
    int? month,
    int? weekNumber,
    MonthReview? monthReview,
    WeekReview? weekReview,
    String? selectedDate,
    bool clearSelectedDate = false,
    String? message,
    bool clearMessage = false,
    String? error,
    bool clearError = false,
  }) {
    return CalendarReviewState(
      status: status ?? this.status,
      view: view ?? this.view,
      year: year ?? this.year,
      month: month ?? this.month,
      weekNumber: weekNumber ?? this.weekNumber,
      monthReview: monthReview ?? this.monthReview,
      weekReview: weekReview ?? this.weekReview,
      selectedDate: clearSelectedDate
          ? null
          : (selectedDate ?? this.selectedDate),
      message: clearMessage ? null : (message ?? this.message),
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// 日历回看控制器（R-121 月/周视图、R-122 周月报）。
class CalendarReviewController extends StateNotifier<CalendarReviewState> {
  CalendarReviewController(this._service)
    : super(
        CalendarReviewState(
          year: DateTime.now().year,
          month: DateTime.now().month,
        ),
      );

  final ReviewService _service;

  /// 月数据缓存：key = "YYYY-MM"，供 PageView 连续滚动多月复用。
  /// 限制最多保留 24 个月，超出时清理最早的（避免无限增长）。
  final Map<String, MonthReview> _monthsCache = {};
  static const int _maxCachedMonths = 24;

  /// 周数据缓存：key = "YYYY-Www"，供 PageView 连续滚动多周复用。
  /// 限制最多保留 24 周，超出时清理最早的。
  final Map<String, WeekReview> _weeksCache = {};
  static const int _maxCachedWeeks = 24;

  /// 初始化加载当前月（默认月视图）。
  Future<void> init() async {
    final now = DateTime.now();
    await loadMonth(now.year, now.month);
  }

  /// 周缓存 key。
  String _weekKey(int year, int week) =>
      '$year-W${week.toString().padLeft(2, '0')}';

  /// 取某周的缓存（无则 null）。
  WeekReview? cachedWeek(int year, int week) =>
      _weeksCache[_weekKey(year, week)];

  /// 异步确保某周已加载（PageView 滚动预触发，不切 state 的 loading）。
  Future<void> ensureWeek(int year, int week) async {
    final key = _weekKey(year, week);
    if (_weeksCache.containsKey(key)) return;
    try {
      final review = await _service.loadWeek(year, week);
      _putWeekCache(key, review);
    } catch (_) {
      // 静默失败，滚动到该周时再显示错误。
    }
  }

  void _putWeekCache(String key, WeekReview review) {
    _weeksCache[key] = review;
    if (_weeksCache.length > _maxCachedWeeks) {
      final sortedKeys = _weeksCache.keys.toList()..sort();
      while (_weeksCache.length > _maxCachedWeeks) {
        _weeksCache.remove(sortedKeys.removeAt(0));
      }
    }
  }

  // ── 缓存失效（跨功能页数据变更后，让回看页重读磁盘）──

  /// 失效某天的月缓存和周缓存（今日页保存日程后调用）。
  /// 解析 date 的 (year, month) 与 ISO (year, week)，删除对应缓存 key。
  void invalidateDay(String date) {
    final d = DateTime.tryParse('${date}T00:00:00');
    if (d == null) return;
    final monthKey = '${d.year}-${d.month.toString().padLeft(2, '0')}';
    _monthsCache.remove(monthKey);
    final yw = isoYearWeek(d);
    _weeksCache.remove(_weekKey(yw.year, yw.week));
  }

  /// 强制重载当前月（清缓存再 load），供下拉刷新用。
  Future<void> reloadCurrentMonth() async {
    final key = '${state.year}-${state.month.toString().padLeft(2, '0')}';
    _monthsCache.remove(key);
    await loadMonth(state.year, state.month);
  }

  /// 强制重载指定月（清缓存后重读），供月视图 PageView 某页下拉刷新用。
  Future<void> reloadMonth(int year, int month) async {
    final key = '$year-${month.toString().padLeft(2, '0')}';
    _monthsCache.remove(key);
    await ensureMonth(year, month);
  }

  /// 强制重载当前周（清缓存再 load），供下拉刷新用。
  Future<void> reloadCurrentWeek() async {
    _weeksCache.remove(_weekKey(state.year, state.weekNumber));
    await loadWeek(state.year, state.weekNumber);
  }

  /// 强制重载指定周（清缓存后重读），供周视图 PageView 某页下拉刷新用。
  Future<void> reloadWeek(int year, int week) async {
    _weeksCache.remove(_weekKey(year, week));
    await ensureWeek(year, week);
  }

  /// 计算某 ISO 年的第 N 周偏移 [delta] 周后的 (year, week)（跨年正确进位）。
  ({int year, int week}) _adjacentWeek(int year, int week, int delta) {
    var y = year;
    var w = week + delta;
    // 向过去滚动跨年。
    while (w < 1) {
      y -= 1;
      w += _weeksInYear(y);
    }
    // 向未来滚动跨年。
    while (w > _weeksInYear(y)) {
      w -= _weeksInYear(y);
      y += 1;
    }
    return (year: y, week: w);
  }

  /// 某 ISO 年的总周数（52 或 53）。
  int _weeksInYear(int year) {
    // ISO 年有 53 周当且仅当年首是周四，或闰年且年首是周三。
    final jan1 = DateTime(year, 1, 1);
    final dec31 = DateTime(year, 12, 31);
    if (jan1.weekday == DateTime.thursday ||
        (dec31.weekday == DateTime.thursday)) {
      return 53;
    }
    return 52;
  }

  /// 切换视图（日/周/月分段控件）。
  Future<void> switchView(ReviewView view) async {
    state = state.copyWith(view: view, clearSelectedDate: true);
    if (view == ReviewView.month) {
      await loadMonth(state.year, state.month);
    } else {
      // 周视图：用「今天」算当前 ISO 周，而非月1号（避免显示错误的周）。
      final now = DateTime.now();
      final yw = isoYearWeek(now);
      await loadWeek(yw.year, yw.week);
    }
  }

  /// 加载某月（R-121 月视图）。结果缓存到 [_monthsCache]，重复月份不重复请求。
  Future<void> loadMonth(int year, int month) async {
    final key = '$year-${month.toString().padLeft(2, '0')}';
    final cached = _monthsCache[key];
    if (cached != null) {
      state = state.copyWith(
        status: ReviewStatus.ready,
        view: ReviewView.month,
        year: year,
        month: month,
        monthReview: cached,
        clearError: true,
      );
      return;
    }
    state = state.copyWith(
      status: ReviewStatus.loading,
      view: ReviewView.month,
      year: year,
      month: month,
      monthReview: null,
      clearSelectedDate: true,
      clearError: true,
    );
    try {
      final review = await _service.loadMonth(year, month);
      _putMonthCache(key, review);
      state = state.copyWith(status: ReviewStatus.ready, monthReview: review);
    } catch (e) {
      state = state.copyWith(status: ReviewStatus.error, error: '加载失败：$e');
    }
  }

  void _putMonthCache(String key, MonthReview review) {
    _monthsCache[key] = review;
    if (_monthsCache.length > _maxCachedMonths) {
      // 清理最早的 key（按字典序即时间序）。
      final sortedKeys = _monthsCache.keys.toList()..sort();
      while (_monthsCache.length > _maxCachedMonths) {
        _monthsCache.remove(sortedKeys.removeAt(0));
      }
    }
  }

  /// 取某月的缓存（PageView 滚动到该月时用，无缓存返回 null）。
  MonthReview? cachedMonth(int year, int month) {
    final key = '$year-${month.toString().padLeft(2, '0')}';
    return _monthsCache[key];
  }

  /// 异步确保某月已加载（PageView 滚动预触发，不切 state 的 loading）。
  Future<void> ensureMonth(int year, int month) async {
    final key = '$year-${month.toString().padLeft(2, '0')}';
    if (_monthsCache.containsKey(key)) return;
    try {
      final review = await _service.loadMonth(year, month);
      _putMonthCache(key, review);
    } catch (_) {
      // 静默失败，滚动到该月时再显示错误。
    }
  }

  /// 加载某 ISO 周（R-121 周视图）。结果缓存到 [_weeksCache]，重复周不重复请求。
  Future<void> loadWeek(int year, int weekNumber) async {
    final key = _weekKey(year, weekNumber);
    final cached = _weeksCache[key];
    if (cached != null) {
      state = state.copyWith(
        status: ReviewStatus.ready,
        view: ReviewView.week,
        year: year,
        weekNumber: weekNumber,
        weekReview: cached,
        clearSelectedDate: true,
        clearError: true,
      );
      return;
    }
    state = state.copyWith(
      status: ReviewStatus.loading,
      view: ReviewView.week,
      year: year,
      weekNumber: weekNumber,
      weekReview: null,
      clearSelectedDate: true,
      clearError: true,
    );
    try {
      final review = await _service.loadWeek(year, weekNumber);
      _putWeekCache(key, review);
      state = state.copyWith(status: ReviewStatus.ready, weekReview: review);
    } catch (e) {
      state = state.copyWith(status: ReviewStatus.error, error: '加载失败：$e');
    }
  }

  /// 上一月 / 下一月（月视图 PageView 内部滚动驱动）。
  Future<void> prevMonth() async {
    var y = state.year;
    var m = state.month - 1;
    if (m < 1) {
      m = 12;
      y--;
    }
    await loadMonth(y, m);
  }

  Future<void> nextMonth() async {
    var y = state.year;
    var m = state.month + 1;
    if (m > 12) {
      m = 1;
      y++;
    }
    // R-166 时间方向三分：历史页只回看过去，翻月不越过当前月
    //（未来规划归计划模块「日」粒度）。
    final now = DateTime.now();
    if (y > now.year || (y == now.year && m > now.month)) return;
    await loadMonth(y, m);
  }

  /// 上一周 / 下一周（跨年正确进位）。
  Future<void> prevWeek() async {
    final yw = _adjacentWeek(state.year, state.weekNumber, -1);
    await loadWeek(yw.year, yw.week);
  }

  Future<void> nextWeek() async {
    // R-166：周视图向前不越过今天所在周（历史页只回看过去）。
    final yw = _adjacentWeek(state.year, state.weekNumber, 1);
    final nowWeek = isoYearWeek(DateTime.now());
    if (yw.year > nowWeek.year ||
        (yw.year == nowWeek.year && yw.week > nowWeek.week)) {
      return;
    }
    await loadWeek(yw.year, yw.week);
  }

  /// 选中某天（详情卡展示，R-121 月历选中日）。
  void selectDay(String date) {
    state = state.copyWith(selectedDate: date);
  }

  // ── 周月报（R-122）──

  /// 生成周报：已存在则返回路径供"默认打开"，由 UI 决定是否重生成（R122-2）。
  /// [force] 为 true 时跳过存在检查直接重生成（用户已二次确认）。
  Future<ReportGenerateResult> generateWeeklyReport({
    bool force = false,
  }) async {
    final path = _service.weeklyReportPath(state.year, state.weekNumber);
    if (!force && await _service.reportExists(path)) {
      return ReportGenerateResult.alreadyExists(path);
    }
    try {
      final content = await _service.generateWeeklyReport(
        state.year,
        state.weekNumber,
      );
      await VaultStorage.writeVaultFile(path, content);
      state = state.copyWith(message: '周报已生成');
      return ReportGenerateResult.generated(path);
    } catch (e) {
      state = state.copyWith(error: '生成失败：$e');
      return ReportGenerateResult.failed('生成失败：$e');
    }
  }

  /// 生成月报（同上）。
  Future<ReportGenerateResult> generateMonthlyReport({
    bool force = false,
  }) async {
    final path = _service.monthlyReportPath(state.year, state.month);
    if (!force && await _service.reportExists(path)) {
      return ReportGenerateResult.alreadyExists(path);
    }
    try {
      final content = await _service.generateMonthlyReport(
        state.year,
        state.month,
      );
      await VaultStorage.writeVaultFile(path, content);
      state = state.copyWith(message: '月报已生成');
      return ReportGenerateResult.generated(path);
    } catch (e) {
      state = state.copyWith(error: '生成失败：$e');
      return ReportGenerateResult.failed('生成失败：$e');
    }
  }

  void clearMessage() {
    state = state.copyWith(clearMessage: true);
  }
}

/// 报告生成结果（R122-2 默认打开 + 确认重生成）。
class ReportGenerateResult {
  const ReportGenerateResult.alreadyExists(this.path)
    : kind = ReportResultKind.alreadyExists,
      error = null;
  const ReportGenerateResult.generated(this.path)
    : kind = ReportResultKind.generated,
      error = null;
  const ReportGenerateResult.failed(this.error)
    : kind = ReportResultKind.failed,
      path = null;

  final ReportResultKind kind;
  final String? path;
  final String? error;
}

enum ReportResultKind { alreadyExists, generated, failed }

final reviewServiceProvider = Provider<ReviewService>((ref) => ReviewService());

final calendarReviewControllerProvider =
    StateNotifierProvider<CalendarReviewController, CalendarReviewState>((ref) {
      return CalendarReviewController(ref.watch(reviewServiceProvider));
    });
