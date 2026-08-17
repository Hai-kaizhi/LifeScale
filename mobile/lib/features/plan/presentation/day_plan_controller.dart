import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/model.dart';
import 'package:lifescale_mobile/core/contract/paths.dart' as paths;
import 'package:lifescale_mobile/core/providers.dart';
import 'package:lifescale_mobile/core/storage/vault_storage.dart';
import 'package:lifescale_mobile/features/today/data/today_repository.dart';

/// 计划页「日」粒度控制器（R-167）：日程 = 日计划，数据落对应日期的
/// 每日卡片（仅日程段被编辑，快速记录/复盘不动）。按时间方向分流：
/// 未来日可编辑（不可标记完成），今天/过去只读（编辑入口在今日页/历史页）。
class DayPlanState {
  const DayPlanState({
    required this.date,
    this.record,
    this.fingerprint,
    this.corruptSource,
    this.loading = false,
    this.saving = false,
    this.conflict,
    this.message,
  });

  /// 目标日期（YYYY-MM-DD）。
  final String date;

  /// 该日期的每日卡片（结构化）；null = 文件不存在（用骨架创建）或损坏。
  final DailyRecord? record;

  /// 该日卡片的当前指纹（首次创建前为 null）。
  final FileFingerprint? fingerprint;

  /// 卡片损坏时的原文（只读展示）。
  final String? corruptSource;
  final bool loading;
  final bool saving;

  /// 保存冲突（磁盘最新版 + 本地草稿），非空时弹裁决对话框。
  final SaveConflict? conflict;

  /// SnackBar 一次性提示。
  final String? message;

  bool get corrupted => corruptSource != null;

  DayPlanState copyWith({
    String? date,
    DailyRecord? record,
    bool clearRecord = false,
    FileFingerprint? fingerprint,
    bool clearFingerprint = false,
    String? corruptSource,
    bool clearCorruptSource = false,
    bool? loading,
    bool? saving,
    SaveConflict? conflict,
    bool clearConflict = false,
    String? message,
    bool clearMessage = false,
    bool resetForDate = false,
  }) =>
      DayPlanState(
        date: date ?? this.date,
        record: resetForDate ? null : record ?? this.record,
        fingerprint:
            resetForDate || clearFingerprint ? null : fingerprint ?? this.fingerprint,
        corruptSource: resetForDate || clearCorruptSource
            ? null
            : corruptSource ?? this.corruptSource,
        loading: loading ?? this.loading,
        saving: saving ?? this.saving,
        conflict: clearConflict ? null : conflict ?? this.conflict,
        message: clearMessage ? null : message ?? this.message,
      );
}

class DayPlanController extends StateNotifier<DayPlanState> {
  DayPlanController(
    this._repository, {
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        super(DayPlanState(date: _dateKeyOf((clock ?? DateTime.now)()))) {
    _load();
  }

  static const String vaultId = 'lifescale-vault';

  final TodayRepository _repository;
  final DateTime Function() _clock;

  static String _dateKeyOf(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';

  String todayKey() => _dateKeyOf(_clock());

  /// true = 未来日（可编辑）；false = 今天或过去（只读 + 跳转）。
  bool get isFuture => state.date.compareTo(todayKey()) > 0;

  /// 切换目标日期（计划页日粒度选择日期时调用）。
  void selectDate(DateTime date) {
    final key = _dateKeyOf(date);
    if (key == state.date) return;
    state = state.copyWith(date: key, resetForDate: true);
    _load();
  }

  Future<void> _load() async {
    state = state.copyWith(loading: true);
    final result = await _repository.load(
      vaultId: vaultId,
      date: state.date,
    );
    if (!mounted) return;
    state = state.copyWith(loading: false);
    switch (result) {
      case TodayRecordAbsent():
        state = state.copyWith(
          record: DailyRecord.empty(
            vaultId: vaultId,
            date: state.date,
            artifactPath: paths.dailyCardPath(state.date),
          ),
          clearFingerprint: true,
        );
      case TodayRecordCorrupt():
        final raw = await _readRaw(state.date);
        state = state.copyWith(
          corruptSource: raw ?? '',
          fingerprint: result.fingerprint,
          message: '该日卡片数据异常，日程仅按原文只读展示',
        );
      case TodayRecordLoaded():
        state = state.copyWith(
          record: result.record,
          fingerprint: result.fingerprint,
        );
    }
  }

  Future<String?> _readRaw(String date) async {
    try {
      return await VaultStorage.readVaultFile(paths.dailyCardPath(date));
    } catch (_) {
      return null;
    }
  }

  /// DailyRecord 无 copyWith：日程是唯一被编辑的段，其余字段原样保留。
  DailyRecord _withSchedules(DailyRecord record, List<ScheduleItem> next) {
    return DailyRecord(
      id: record.id,
      vaultId: record.vaultId,
      date: record.date,
      schedules: next,
      quickNotes: record.quickNotes,
      review: record.review,
      status: record.status,
      revision: record.revision,
      artifactPath: record.artifactPath,
      projectionStatus: record.projectionStatus,
      projectedRevision: record.projectedRevision,
      projectionError: record.projectionError,
      unmanagedMarkdown: record.unmanagedMarkdown,
    );
  }

  /// 新增日程（未来日）：写入该日每日卡片的日程段。
  Future<void> addSchedule(ScheduleItem item) async {
    final record = state.record;
    if (record == null) return;
    await _save(_withSchedules(record, [...record.schedules, item]));
  }

  Future<void> updateSchedule(ScheduleItem updated) async {
    final record = state.record;
    if (record == null) return;
    await _save(
      _withSchedules(
        record,
        record.schedules
            .map((item) => item.id == updated.id ? updated : item)
            .toList(),
      ),
    );
  }

  Future<void> deleteSchedule(String scheduleId) async {
    final record = state.record;
    if (record == null) return;
    await _save(
      _withSchedules(
        record,
        record.schedules.where((item) => item.id != scheduleId).toList(),
      ),
    );
  }

  /// 一次性保存：整卡重渲染 + 指纹 CAS（等价于“仅日程段变化”）。
  Future<bool> _save(DailyRecord next) async {
    state = state.copyWith(record: next, saving: true);
    final result = await _repository.save(
      date: state.date,
      record: next,
      expectedFingerprint: state.fingerprint,
    );
    if (!mounted) return false;
    switch (result) {
      case SaveOk():
        state = state.copyWith(
          fingerprint: result.newFingerprint,
          saving: false,
          clearConflict: true,
        );
        return true;
      case SaveConflict():
        state = state.copyWith(conflict: result, saving: false);
        return false;
      case SaveError():
        state = state.copyWith(saving: false, message: result.message);
        return false;
    }
  }

  /// 冲突裁决：丢弃本地，重新载入磁盘版。
  Future<void> reloadConflict() async {
    state = state.copyWith(clearConflict: true);
    await _load();
  }

  /// 冲突裁决：以冲突时看到的磁盘指纹为期望值重试写入。
  Future<void> overwriteDisk() async {
    final conflict = state.conflict;
    final record = state.record;
    if (conflict == null || record == null) return;
    state = state.copyWith(clearConflict: true, saving: true);
    final result = await _repository.save(
      date: state.date,
      record: record,
      expectedFingerprint: conflict.diskFingerprint,
    );
    if (!mounted) return;
    switch (result) {
      case SaveOk():
        state = state.copyWith(
          fingerprint: result.newFingerprint,
          saving: false,
        );
      case SaveConflict():
        state = state.copyWith(conflict: result, saving: false);
      case SaveError():
        state = state.copyWith(saving: false, message: result.message);
    }
  }

  void clearTransient() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
  }
}

final dayPlanControllerProvider =
    StateNotifierProvider<DayPlanController, DayPlanState>((ref) {
  return DayPlanController(
    TodayRepository(ref.watch(fileKernelServiceProvider)),
  );
});
