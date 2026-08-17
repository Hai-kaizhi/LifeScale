import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/contract/fingerprint.dart';
import '../../../core/contract/model.dart';
import '../../../core/contract/paths.dart';
import '../../../core/providers.dart';
import '../../../core/util/date_util.dart';
import '../../../core/util/mutation_queue.dart';
import '../data/today_repository.dart';
import '../domain/today_state.dart';

/// 今日记录控制器（R-112~R-115 业务规则落地）。
///
/// 设计要点：
/// - **内存草稿是权威**：用户编辑只改 [TodayState.draft]，保存成功只更新 [lastSavedFingerprint]，
///   不替换正在编辑的草稿——避免保存回声重载编辑器、丢失焦点与光标（R113-5）。
/// - **串行 latest-wins**：保存通过 [MutationQueue] 按当日路径串行化；新请求覆盖旧结果，
///   旧响应不得覆盖新草稿（R113-3）。
/// - **冲突不打断输入**（R113-6）：冲突/失败仅置 [TodayState.conflict] 或 [TodayState.message]，
///   不抛异常、不抢焦点。
/// - **后台冲刷**（R115-1）：[flushOnBackground] 在存在 dirty 草稿时立即冲刷。
class TodayController extends StateNotifier<TodayState> {
  TodayController(this._repository, this._vaultId)
    : super(TodayState(date: DateUtil.todayIso()));

  final TodayRepository _repository;
  final String _vaultId;

  /// 按当日路径串行化保存（RINF202-5）。
  final MutationQueue _mutationQueue = MutationQueue();

  /// latest-wins：递增的保存序号，丢弃过期保存的结果（R113-3）。
  int _saveSeq = 0;
  bool get hasDirtyDraft => state.dirty;
  String get currentDate => state.date;

  /// 当日文件路径（缓存避免重复构造）。
  String get _dailyPath => dailyCardPath(state.date);

  /// 加载当日记录。
  Future<void> load([String? date]) async {
    final target = date ?? state.date;
    state = state.copyWith(
      status: TodayStatus.loading,
      date: target,
      draft: null,
      lastSavedFingerprint: null,
      dirty: false,
      conflict: const TodayConflict.none(),
      error: null,
    );
    try {
      final result = await _repository.load(vaultId: _vaultId, date: target);
      switch (result) {
        case TodayRecordAbsent():
          // 当日文件不存在：草稿置空，首次输入时按模板创建（R112-2）。
          state = state.copyWith(
            status: TodayStatus.ready,
            draft: DailyRecord.empty(
              vaultId: _vaultId,
              date: target,
              artifactPath: result.path,
            ),
            lastSavedFingerprint: null,
          );
        case TodayRecordCorrupt():
          // 结构破损：进入 error，UI 提示以源码打开修复（R106）。
          state = state.copyWith(
            status: TodayStatus.error,
            error: result.error,
            lastSavedFingerprint: result.fingerprint,
          );
        case TodayRecordLoaded():
          state = state.copyWith(
            status: TodayStatus.ready,
            draft: result.record,
            lastSavedFingerprint: result.fingerprint,
          );
      }
    } catch (e) {
      state = state.copyWith(status: TodayStatus.error, error: '加载今日记录失败：$e');
    }
  }

  // ── 日程操作（R-112 四类 CRUD + 勾选完成）──

  /// 新增日程（R112-1/3/4）。首次输入触发建文件（R112-2）。
  Future<void> addSchedule(ScheduleItem item) async {
    await _mutate(
      opType: TodayOpType.taskCreate,
      activeId: item.id,
      apply: (record) => _clone(record, schedules: [...record.schedules, item]),
      successMessage: '已保存',
    );
  }

  /// 更新日程。
  Future<void> updateSchedule(ScheduleItem updated) async {
    await _mutate(
      opType: TodayOpType.taskUpdate,
      activeId: updated.id,
      apply: (record) => _clone(
        record,
        schedules: [
          for (final s in record.schedules)
            if (s.id == updated.id) updated else s,
        ],
      ),
      successMessage: '已保存',
    );
  }

  /// 删除日程。
  Future<void> deleteSchedule(String scheduleId) async {
    await _mutate(
      opType: TodayOpType.taskDelete,
      activeId: scheduleId,
      apply: (record) => _clone(
        record,
        schedules: [
          for (final s in record.schedules)
            if (s.id != scheduleId) s,
        ],
      ),
      successMessage: '已删除',
    );
  }

  /// 勾选/取消完成（仅 task 有意义，R112-4/5）。
  Future<void> toggleTask(String scheduleId) async {
    await _mutate(
      opType: TodayOpType.taskToggle,
      activeId: scheduleId,
      apply: (record) => _clone(
        record,
        schedules: [
          for (final s in record.schedules)
            if (s.id == scheduleId && s.kind == 'task')
              s.copyWith(completed: !s.completed)
            else
              s,
        ],
      ),
      successMessage: null,
    );
  }

  /// 标记/取消今日重点（R112-4 isFocus）。
  Future<void> toggleFocus(String scheduleId) async {
    await _mutate(
      opType: TodayOpType.taskUpdate,
      activeId: scheduleId,
      apply: (record) => _clone(
        record,
        schedules: [
          for (final s in record.schedules)
            if (s.id == scheduleId) s.copyWith(isFocus: !s.isFocus) else s,
        ],
      ),
      successMessage: null,
    );
  }

  // ── 快速记录（R112-7 倒序、非空）──

  /// 新增快速记录。空内容拒绝（R112-7）。
  Future<void> addQuickNote(String content, {String? createdAt}) async {
    final trimmed = content.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(message: '记录内容不能为空');
      return;
    }
    // 契约无时间戳后缀；createdAt 仅作内存态，文件落地后由解析重建身份。
    final note = QuickNote(
      id: _localNoteId(),
      content: trimmed,
      createdAt: createdAt ?? _nowIso(),
    );
    await _mutate(
      opType: TodayOpType.quickNote,
      activeId: note.id,
      apply: (record) =>
          _clone(record, quickNotes: [...record.quickNotes, note]),
      successMessage: '已保存',
    );
  }

  /// 删除快速记录。
  Future<void> deleteQuickNote(String noteId) async {
    await _mutate(
      opType: TodayOpType.quickNote,
      activeId: noteId,
      apply: (record) => _clone(
        record,
        quickNotes: [
          for (final n in record.quickNotes)
            if (n.id != noteId) n,
        ],
      ),
      successMessage: '已删除',
    );
  }

  /// 更新快速记录（编辑内容，保留原 id 与 createdAt）。
  Future<void> updateQuickNote(QuickNote updated) async {
    final trimmed = updated.content.trim();
    if (trimmed.isEmpty) {
      state = state.copyWith(message: '记录内容不能为空');
      return;
    }
    await _mutate(
      opType: TodayOpType.quickNote,
      activeId: updated.id,
      apply: (record) => _clone(
        record,
        quickNotes: [
          for (final n in record.quickNotes)
            if (n.id == updated.id)
              QuickNote(id: n.id, content: trimmed, createdAt: n.createdAt)
            else
              n,
        ],
      ),
      successMessage: '已保存',
    );
  }

  // ── 复盘（R112-8 单段长文本，空内容允许）──

  /// 设置今日复盘正文。
  Future<void> setReview(String content) async {
    await _mutate(
      opType: TodayOpType.review,
      apply: (record) => _clone(
        record,
        review: ReviewProgress(content: content, completed: content.isNotEmpty),
      ),
      successMessage: '已保存',
    );
  }

  // ── 日期切换（R112-12 跨日不混淆）──

  Future<void> changeDate(String date) async {
    if (date == state.date) return;
    // 切日期前冲刷当前 dirty 草稿（R115-1）。
    if (state.dirty) {
      await _flush();
    }
    await load(date);
  }

  // ── 冲突决断（R114-2/3 不自动覆盖）──

  /// 用户选择保留本地草稿：以草稿为基线重新尝试写入。
  Future<void> resolveConflictKeepDraft() async {
    if (!state.conflict.isPending) return;
    final draft = state.draft;
    if (draft == null) return;
    state = state.copyWith(conflict: const TodayConflict.none());
    // 重新读磁盘取得当前指纹为预期，再写入草稿。
    await _save(draft, forceReloadBaseline: true);
  }

  /// 用户选择载入磁盘最新版：丢弃草稿差异。
  Future<void> resolveConflictLoadDisk() async {
    if (!state.conflict.isPending) return;
    await load(state.date);
  }

  /// 手动重试（R114-1/6）。
  Future<void> retry() async {
    final draft = state.draft;
    if (state.dirty && draft != null) {
      await _save(draft, forceReloadBaseline: true);
    }
  }

  // ── 后台冲刷（R-115）──

  /// 进入后台/被回收/退出前调用。存在 dirty 草稿时立即冲刷（R115-1/2）。
  /// 冲刷失败保留草稿，下次激活时由 UI 提示重试（R115-2）。
  Future<void> flushOnBackground() async {
    if (!state.dirty) return;
    await _flush();
  }

  /// 一次性消息消费（SnackBar 已展示后调用）。
  void clearTransient() {
    if (state.message != null) {
      state = state.copyWith(message: null);
    }
  }

  // ── 内部：统一的读改写回（latest-wins + 冲突/失败处理）──

  Future<void> _mutate({
    required TodayOpType opType,
    required DailyRecord Function(DailyRecord current) apply,
    String? activeId,
    String? successMessage,
  }) async {
    final current = state.draft;
    if (current == null) return;
    final next = apply(current);
    if (_recordsEqual(current, next)) return;

    // 先更新内存草稿（权威展示来源），标记 dirty 与操作态。
    state = state.copyWith(
      draft: next,
      dirty: true,
      opType: opType,
      activeOperationId: activeId,
      message: null,
    );

    await _save(next);
    // 操作完成清除行级 spinner。
    // 仅在保存成功（无 conflict、无 error 提示）时覆盖为 successMessage；
    // 冲突/失败时保留 _save 已写入的提示，避免打断输入（R113-6）。
    if (state.activeOperationId == activeId) {
      final isErrorOrConflict =
          state.conflict.isPending ||
          (state.message != null && state.message!.isNotEmpty);
      state = state.copyWith(
        activeOperationId: null,
        opType: TodayOpType.none,
        message: isErrorOrConflict ? state.message : successMessage,
      );
    }
  }

  /// 保存草稿到磁盘。串行 latest-wins（R113-3）。
  ///
  /// [forceReloadBaseline]：true 时先重新读磁盘取当前指纹为预期（冲突重试场景）。
  Future<void> _save(
    DailyRecord record, {
    bool forceReloadBaseline = false,
  }) async {
    final mySeq = ++_saveSeq;
    state = state.copyWith(
      saving: true,
      savingStartedAt: DateTime.now(),
      conflict: const TodayConflict.none(),
    );

    await _mutationQueue.run(_dailyPath, () async {
      // 过期请求直接丢弃（latest-wins，R113-3）。
      if (mySeq != _saveSeq) return;

      FileFingerprint? expected = state.lastSavedFingerprint;
      if (forceReloadBaseline) {
        final fresh = await _repository.load(
          vaultId: _vaultId,
          date: state.date,
        );
        expected = switch (fresh) {
          TodayRecordLoaded(:final fingerprint) => fingerprint,
          TodayRecordCorrupt(:final fingerprint) => fingerprint,
          TodayRecordAbsent() => null,
        };
      }

      final result = await _repository.save(
        date: state.date,
        record: record,
        expectedFingerprint: expected,
      );

      // 过期请求丢弃（保存期间又有新编辑发起）。
      if (mySeq != _saveSeq) return;

      switch (result) {
        case SaveOk(:final newFingerprint):
          state = state.copyWith(
            lastSavedFingerprint: newFingerprint,
            dirty: false,
            saving: false,
            savingStartedAt: null,
          );
        case SaveConflict(:final diskContent, :final localDraftContent):
          // 冲突不打断输入（R113-6），仅置 conflict 待用户决断（R114-2）。
          state = state.copyWith(
            saving: false,
            savingStartedAt: null,
            conflict: TodayConflict(
              phase: ConflictPhase.pending,
              diskContent: diskContent,
              localDraftContent: localDraftContent,
            ),
            message: '文件已被外部修改，请选择保留你的修改或载入最新版本',
          );
        case SaveError(:final message):
          // 失败保留草稿（R114-1/4），不报告成功。
          state = state.copyWith(
            saving: false,
            savingStartedAt: null,
            message: message.isEmpty ? '保存失败，已保留内容，请重试' : '保存失败：$message',
          );
      }
    });
  }

  /// 后台冲刷用的内部保存（不设行级 spinner，失败静默保留草稿）。
  Future<void> _flush() async {
    final draft = state.draft;
    if (draft == null) return;
    try {
      await _save(draft, forceReloadBaseline: true);
    } catch (_) {
      // 冲刷失败保留可恢复草稿（R115-2），不抛出。
    }
  }

  /// 克隆当日记录（仅替换指定字段）。DailyRecord 无 copyWith，这里集中构造。
  DailyRecord _clone(
    DailyRecord r, {
    List<ScheduleItem>? schedules,
    List<QuickNote>? quickNotes,
    ReviewProgress? review,
  }) {
    return DailyRecord(
      id: r.id,
      vaultId: r.vaultId,
      date: r.date,
      schedules: schedules ?? r.schedules,
      quickNotes: quickNotes ?? r.quickNotes,
      review: review ?? r.review,
      status: r.status,
      formalizedAt: r.formalizedAt,
      lastSavedAt: r.lastSavedAt,
      revision: r.revision,
      artifactPath: r.artifactPath,
      projectionStatus: r.projectionStatus,
      projectedRevision: r.projectedRevision,
      projectionError: r.projectionError,
      unmanagedMarkdown: r.unmanagedMarkdown,
    );
  }

  bool _recordsEqual(DailyRecord a, DailyRecord b) {
    if (a.schedules.length != b.schedules.length) return false;
    if (a.quickNotes.length != b.quickNotes.length) return false;
    for (var i = 0; i < a.schedules.length; i++) {
      final x = a.schedules[i], y = b.schedules[i];
      if (x.id != y.id ||
          x.content != y.content ||
          x.completed != y.completed ||
          x.isFocus != y.isFocus ||
          x.kind != y.kind ||
          x.category != y.category) {
        return false;
      }
    }
    return a.review.content == b.review.content;
  }

  String _localNoteId() =>
      'local-note-${DateTime.now().microsecondsSinceEpoch}';
  String _nowIso() => DateTime.now().toUtc().toIso8601String();
}

/// 今日控制器 provider。
final todayControllerProvider =
    StateNotifierProvider<TodayController, TodayState>((ref) {
      final kernel = ref.watch(fileKernelServiceProvider);
      final repository = TodayRepository(kernel);
      // vaultId 由私有仓库标识提供；v0.2 用固定占位（无多仓库）。
      final controller = TodayController(repository, 'lifescale-vault');
      final registry = ref.watch(draftFlushRegistryProvider);
      registry.register(controller, () async {
        await controller.flushOnBackground();
        if (controller.hasDirtyDraft) throw StateError('今日记录草稿保存失败');
      });
      ref.onDispose(() => registry.unregister(controller));
      return controller;
    });
