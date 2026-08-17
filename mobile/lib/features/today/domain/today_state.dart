import '../../../core/contract/fingerprint.dart';
import '../../../core/contract/model.dart';

/// 今日页加载状态。
enum TodayStatus { loading, ready, error }

/// 当前操作类型（驱动行级 spinner 与文案）。
enum TodayOpType {
  none,
  taskToggle,
  taskCreate,
  taskUpdate,
  taskDelete,
  quickNote,
  review,
}

/// 冲突状态：无冲突 / 待用户决断。
enum ConflictPhase { none, pending }

/// 今日页 UI 状态（R-112~R-115）。
///
/// 内存草稿（[draft]）是用户编辑的权威展示来源；保存成功只更新 [lastSavedFingerprint]，
/// 不替换正在编辑的草稿，避免保存回声重载编辑器、丢失焦点与光标（R113-5）。
class TodayState {
  const TodayState({
    this.status = TodayStatus.loading,
    required this.date,
    this.draft,
    this.lastSavedFingerprint,
    this.dirty = false,
    this.saving = false,
    this.savingStartedAt,
    this.conflict = const TodayConflict.none(),
    this.activeOperationId,
    this.opType = TodayOpType.none,
    this.message,
    this.error,
  });

  /// 当前查看的日期（YYYY-MM-DD）。
  final String date;

  /// 页面加载状态。
  final TodayStatus status;

  /// 内存中的当日记录草稿（用户编辑的权威来源）。
  /// null 表示当日尚未加载或文件不存在（首次输入时按模板创建）。
  final DailyRecord? draft;

  /// 上一次成功保存到磁盘后取得的指纹。
  /// 保存时作为预期指纹校验；null 表示当日文件尚未存在（首次创建用 null）。
  final FileFingerprint? lastSavedFingerprint;

  /// 是否存在未落盘的草稿改动（用于后台冲刷判断 R115-1）。
  final bool dirty;

  /// 是否正在保存中（仅当持续 >50ms 才在 UI 显示 loading，R113-4）。
  final bool saving;

  /// 本次保存开始的时间戳（用于 50ms 阈值判断）。
  final DateTime? savingStartedAt;

  /// 写冲突（文件被外部修改）状态。pending 时 UI 弹出冲突确认。
  final TodayConflict conflict;

  /// 当前进行中的操作目标条目 id（行级 spinner）。
  final String? activeOperationId;

  /// 当前操作类型。
  final TodayOpType opType;

  /// 一次性用户提示（SnackBar），消费后置 null。
  final String? message;

  /// 加载错误信息（status=error 时）。
  final String? error;

  /// 派生：完成度统计只计 task（R112-5）。
  int get taskCount =>
      draft?.schedules.where((s) => s.kind == 'task').length ?? 0;

  int get completedTaskCount =>
      draft?.schedules.where((s) => s.kind == 'task' && s.completed).length ??
      0;

  double get progress => taskCount == 0 ? 0 : completedTaskCount / taskCount;

  /// 派生：今日重点（isFocus=true 的日程，对应四段固定顺序的「今日重点」段）。
  List<ScheduleItem> get focusItems =>
      draft?.schedules.where((s) => s.isFocus).toList() ?? const [];

  /// 派生：今日日程（全部日程，按时间排序展示）。
  ///
  /// 排序规则：先按开始时间升序（无时间排末尾）；**时间相同则按文件出现顺序
  /// （即原始 list 索引，近似创建顺序）**保持稳定。
  List<ScheduleItem> get sortedSchedules {
    final original = [...?draft?.schedules];
    // 用索引做次级键，保证同时间稳定排序（创建顺序）。
    final indexed = <MapEntry<int, ScheduleItem>>[
      for (var i = 0; i < original.length; i++) MapEntry(i, original[i]),
    ];
    indexed.sort((a, b) {
      final byTime = _startTimeMinutes(
        a.value,
      ).compareTo(_startTimeMinutes(b.value));
      if (byTime != 0) return byTime;
      return a.key.compareTo(b.key); // 同时间按原索引（创建顺序）
    });
    return indexed.map((e) => e.value).toList();
  }

  TodayState copyWith({
    TodayStatus? status,
    String? date,
    DailyRecord? draft,
    Object? lastSavedFingerprint = _sentinel,
    bool? dirty,
    bool? saving,
    DateTime? savingStartedAt,
    TodayConflict? conflict,
    Object? activeOperationId = _sentinel,
    TodayOpType? opType,
    Object? message = _sentinel,
    String? error,
  }) {
    return TodayState(
      status: status ?? this.status,
      date: date ?? this.date,
      draft: draft ?? this.draft,
      lastSavedFingerprint: identical(lastSavedFingerprint, _sentinel)
          ? this.lastSavedFingerprint
          : lastSavedFingerprint as FileFingerprint?,
      dirty: dirty ?? this.dirty,
      saving: saving ?? this.saving,
      savingStartedAt: savingStartedAt ?? this.savingStartedAt,
      conflict: conflict ?? this.conflict,
      activeOperationId: identical(activeOperationId, _sentinel)
          ? this.activeOperationId
          : activeOperationId as String?,
      opType: opType ?? this.opType,
      message: identical(message, _sentinel)
          ? this.message
          : message as String?,
      error: error ?? this.error,
    );
  }

  /// 取日程开始时间的分钟数；无时间返回一个大数排末尾。
  static int _startTimeMinutes(ScheduleItem s) {
    final mode = s.time['mode'];
    if (mode == 'range') {
      return _parseHHMM(s.time['start'] as String?) ?? 99999;
    }
    if (mode == 'point') {
      return _parseHHMM(s.time['at'] as String?) ?? 99999;
    }
    return 99999;
  }

  static int? _parseHHMM(String? v) {
    if (v == null || v.length != 5 || v[2] != ':') return null;
    final h = int.tryParse(v.substring(0, 2));
    final m = int.tryParse(v.substring(3));
    if (h == null || m == null) return null;
    return h * 60 + m;
  }
}

const Object _sentinel = Object();

/// 写冲突描述（R-114）：磁盘最新版与本地草稿同时返回，由用户决断。
class TodayConflict {
  const TodayConflict({
    this.phase = ConflictPhase.none,
    this.diskContent,
    this.localDraftContent,
  });

  const TodayConflict.none()
    : phase = ConflictPhase.none,
      diskContent = null,
      localDraftContent = null;

  final ConflictPhase phase;

  /// 冲突时磁盘上的最新内容（供 UI 展示比对）。
  final String? diskContent;

  /// 冲突时本地草稿渲染后的内容。
  final String? localDraftContent;

  bool get isPending => phase == ConflictPhase.pending;

  TodayConflict copyWith({
    ConflictPhase? phase,
    String? diskContent,
    String? localDraftContent,
  }) {
    return TodayConflict(
      phase: phase ?? this.phase,
      diskContent: diskContent ?? this.diskContent,
      localDraftContent: localDraftContent ?? this.localDraftContent,
    );
  }
}
