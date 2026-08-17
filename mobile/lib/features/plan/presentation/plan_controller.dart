import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/core/providers.dart';
import 'package:lifescale_mobile/core/util/mutation_queue.dart';
import 'package:lifescale_mobile/features/plan/data/plan_repository.dart';
import 'package:lifescale_mobile/features/plan/plan_format.dart';

/// 计划页状态：周/月/年三层一致的「纯清单」模式（对齐桌面端 v0.5.0）。
///
/// 状态只保留视图必需字段；清单条目由 UI 从 `file.document` 派生
/// （planChecklistItems），保存中的最新草稿由 [_draft] 承载。
class PlanState {
  const PlanState({
    required this.kind,
    required this.anchor,
    required this.period,
    this.file,
    this.saving = false,
    this.conflict,
    this.message,
  });

  final PlanKind kind;

  /// 日历锚日：点选任意日期后按当前粒度派生周期。
  final DateTime anchor;
  final PlanPeriod period;

  /// 当前周期的计划文件；null = 还没有这份计划（空态）。
  final PlanFile? file;
  final bool saving;

  /// 外部修改冲突（磁盘版本 + 本地草稿），非空时弹裁决对话框并暂停自动保存。
  final PlanConflict? conflict;

  /// SnackBar 一次性提示，页面展示后调 [PlanController.clearTransient] 清除。
  final String? message;

  PlanState copyWith({
    PlanKind? kind,
    DateTime? anchor,
    PlanPeriod? period,
    PlanFile? file,
    bool clearFile = false,
    bool? saving,
    PlanConflict? conflict,
    String? message,
    bool clearConflict = false,
    bool clearMessage = false,
  }) =>
      PlanState(
        kind: kind ?? this.kind,
        anchor: anchor ?? this.anchor,
        period: period ?? this.period,
        file: clearFile ? null : file ?? this.file,
        saving: saving ?? this.saving,
        conflict: clearConflict ? null : conflict ?? this.conflict,
        message: clearMessage ? null : message ?? this.message,
      );
}

class _PendingAdd {
  const _PendingAdd(this.itemKind, this.text);
  final PlanItemKind itemKind;
  final String text;
}

class _PendingSave {
  const _PendingSave(this.period, this.source, this.fingerprint);
  final PlanPeriod period;
  final String source;
  final FileFingerprint? fingerprint;
}

/// 计划页控制器：串行保存队列（单飞 + 最新草稿合并，零防抖）。
///
/// 离散操作（勾选/添加/编辑/删除/排序）立即入队写盘，对齐桌面端
/// PlanView.runSaveQueue 与今日页 MutationQueue 的既有范式：
/// 保存期间的新草稿覆盖待写槽位，按周期 kind/key 快照决定是否回写 UI。
class PlanController extends StateNotifier<PlanState> {
  PlanController(
    this._repository, {
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        super(PlanState(
          kind: PlanKind.week,
          anchor: DateTime(1970),
          period: const PlanPeriod(kind: PlanKind.week, key: '1970-W01'),
        )) {
    final now = _now();
    state = state.copyWith(anchor: now, period: periodFor(PlanKind.week, now));
    _load();
  }

  final PlanRepository _repository;
  final DateTime Function() _clock;
  final MutationQueue _mutationQueue = MutationQueue();

  /// 当前草稿（含尚未落盘的行级编辑），是两次保存之间的编辑权威。
  String _draft = '';
  FileFingerprint? _draftFingerprint;
  _PendingSave? _pendingSave;
  bool _saveInFlight = false;
  int _loadVersion = 0;
  _PendingAdd? _pendingAdd;

  DateTime _now() =>
      DateTime(_clock().year, _clock().month, _clock().day);

  // ---- 周期导航 ----------------------------------------------------------

  /// 切换 周/月/年 粒度：锚日不变，周期重算。
  void selectKind(PlanKind kind) {
    if (kind == state.kind) return;
    state = state.copyWith(kind: kind, period: periodFor(kind, state.anchor));
    _load();
  }

  /// 日历点选日期（或日期选择 sheet 返回的锚日）。
  void selectCalendarDate(DateTime date) {
    state = state.copyWith(
      anchor: date,
      period: periodFor(state.kind, date),
    );
    _load();
  }

  /// 「今天」按钮：锚日跳回今天。
  void jumpToToday() => selectCalendarDate(_now());

  // ---- 清单操作（离散编辑，立即入队串行保存） ---------------------------

  void toggleCheckbox(int lineNumber) {
    final next = toggleCheckboxLine(_draft, lineNumber);
    if (next == null) {
      state = state.copyWith(message: '该条目已变化，无法切换。');
      return;
    }
    _applySource(next);
  }

  void deleteItem(int lineNumber) {
    final next = removeLine(_draft, lineNumber);
    if (next == null) {
      state = state.copyWith(message: '该条目已变化，无法删除。');
      return;
    }
    _applySource(next);
  }

  void reorderItems(List<int> orderedLineNumbers) {
    final next = reorderPlanItems(_draft, orderedLineNumbers);
    if (next == null) {
      state = state.copyWith(message: '条目已变化，无法排序。');
      return;
    }
    _applySource(next);
  }

  void editItem(int lineNumber, PlanItemKind kind, String text) {
    final next = replacePlanItem(_draft, lineNumber, kind, text);
    if (next == null) {
      state = state.copyWith(message: '该条目已变化，无法编辑。');
      return;
    }
    _applySource(next);
  }

  /// 新建条目：目标周期就是当前周期时直接追加；
  /// 否则记录待添加项并切换周期，加载完成后自动追加（无文件先建骨架）。
  void addPlan(
    PlanKind kind,
    PlanItemKind itemKind,
    String text,
    DateTime date,
  ) {
    final target = periodFor(kind, date);
    if (target.kind == state.kind && target.key == state.period.key) {
      _applySource(appendPlanItem(state.period, _draft, itemKind, text));
      return;
    }
    _pendingAdd = _PendingAdd(itemKind, text);
    state = state.copyWith(kind: kind, anchor: date, period: target);
    _load();
  }

  // ---- 冲突裁决 ----------------------------------------------------------

  /// 丢弃本地草稿，采纳磁盘版本（外部删除时回到空态）。
  void reloadConflict() {
    final conflict = state.conflict;
    if (conflict == null) return;
    final disk = conflict.disk;
    _draft = disk?.document.source ?? '';
    _draftFingerprint = disk?.fingerprint;
    _pendingSave = null;
    state = state.copyWith(
      file: disk,
      clearFile: disk == null,
      clearConflict: true,
    );
  }

  /// 用冲突时看到的磁盘指纹作为期望值重试写入（明确覆盖磁盘版本）。
  void overwriteDisk() {
    final conflict = state.conflict;
    if (conflict == null) return;
    final fingerprint = conflict.disk?.fingerprint;
    state = state.copyWith(clearConflict: true);
    _enqueueSave(_PendingSave(state.period, _draft, fingerprint));
  }

  // ---- 复盘与滚动（R-163） ------------------------------------------------

  /// 保存复盘：写入 `## 周复盘` 节（存在则替换、不存在则文末追加）后走既有保存队列。
  void saveReview(String body) {
    _applySource(upsertPlanReview(_draft, PlanKind.week, body));
  }

  /// 滚动预览（透传仓库纯计算；无计划文件时返回 null）。
  Future<PlanRolloverPreview?> previewRollover(List<int> lineNumbers) async {
    final file = state.file;
    if (file == null) return null;
    return _repository.previewRollover(file, lineNumbers);
  }

  /// 执行滚动（移动语义，CHG-021）：把选中的未完成项带到下一周期后，从本周清单移除。
  /// 目标周期写入由仓库完成（指纹校验与去重）；成功后从本周源文删除所选行
  /// （降序删除避免行号位移），走既有串行保存队列。
  Future<void> rollover(List<int> lineNumbers) async {
    final file = state.file;
    if (file == null) return;
    final result = await _repository.rollover(file, lineNumbers);
    if (!mounted) return;
    state = state.copyWith(message: result.message);
    if (!result.ok) return;
    var source = _draft;
    final sorted = [...lineNumbers]..sort((a, b) => b.compareTo(a));
    for (final lineNumber in sorted) {
      final next = removeLine(source, lineNumber);
      if (next == null) break;
      source = next;
    }
    if (source != _draft) _applySource(source);
  }

  // ---- 一次性提示 --------------------------------------------------------

  void clearTransient() {
    if (state.message != null) {
      state = state.copyWith(clearMessage: true);
    }
  }

  // ---- 内部：加载与保存队列 ---------------------------------------------

  Future<void> _load() async {
    // 「日」粒度不走计划文件（日级规划数据落每日卡片，由 DayPlanPanel 承载）。
    if (state.kind == PlanKind.day) {
      _draft = '';
      _draftFingerprint = null;
      _pendingSave = null;
      state = state.copyWith(clearFile: true, clearConflict: true);
      return;
    }
    final request = ++_loadVersion;
    try {
      final file = await _repository.load(state.period);
      if (!mounted || request != _loadVersion) return;
      _draft = file?.document.source ?? '';
      _draftFingerprint = file?.fingerprint;
      // 不清 _pendingSave：切换周期前已入队的旧周期草稿照常落盘。
      state = state.copyWith(
        file: file,
        clearFile: file == null,
        clearConflict: true,
      );
      final pending = _pendingAdd;
      if (pending != null) {
        _pendingAdd = null;
        _applySource(
          appendPlanItem(state.period, _draft, pending.itemKind, pending.text),
        );
      }
    } catch (error) {
      if (!mounted || request != _loadVersion) return;
      state = state.copyWith(message: '周期计划读取失败：$error');
    }
  }

  void _applySource(String source) {
    _draft = source;
    _enqueueSave(_PendingSave(state.period, source, _draftFingerprint));
  }

  void _enqueueSave(_PendingSave job) {
    _pendingSave = job;
    unawaited(_drainSaveQueue());
  }

  Future<void> _drainSaveQueue() async {
    if (_saveInFlight) return;
    _saveInFlight = true;
    // 同周期连续快速操作时，后续任务入队用的指纹可能早于在飞保存——
    // 用最近一次成功保存的指纹续写，避免把"自己的上一次保存"误判为外部冲突。
    PlanPeriod? lastSavedPeriod;
    FileFingerprint? lastSavedFingerprint;
    try {
      while (_pendingSave != null && state.conflict == null) {
        var job = _pendingSave!;
        _pendingSave = null;
        if (lastSavedPeriod != null &&
            lastSavedFingerprint != null &&
            job.period.kind == lastSavedPeriod.kind &&
            job.period.key == lastSavedPeriod.key) {
          job = _PendingSave(job.period, job.source, lastSavedFingerprint);
        }
        state = state.copyWith(saving: true);
        final result = await _mutationQueue.run(
          planPath(job.period) ?? job.period.key,
          () => _repository.save(job.period, job.source, job.fingerprint),
        );
        if (!mounted) return;
        if (result is PlanSaved) {
          lastSavedPeriod = job.period;
          lastSavedFingerprint = result.file.fingerprint;
          // 仅当视图仍停留在此周期时回写 UI；已切走的周期只落盘。
          final viewing = state.period.kind == job.period.kind &&
              state.period.key == job.period.key;
          if (viewing) {
            _draftFingerprint = result.file.fingerprint;
            if (_draft == job.source) {
              _draft = result.file.document.source;
            }
            state = state.copyWith(
              file: result.file,
              clearConflict: true,
              saving: false,
            );
          } else {
            state = state.copyWith(saving: false);
          }
        } else if (result is PlanConflict) {
          // 外部已修改：保留双方，弹裁决对话框，自动保存暂停。
          state = state.copyWith(conflict: result, saving: false);
        } else {
          state = state.copyWith(
            message: (result as PlanSaveFailure).message,
            saving: false,
          );
        }
      }
    } finally {
      _saveInFlight = false;
    }
  }
}

final planRepositoryProvider = Provider<PlanRepository>((ref) {
  return PlanRepository(ref.watch(fileKernelServiceProvider));
});

final planControllerProvider =
    StateNotifierProvider<PlanController, PlanState>((ref) {
  return PlanController(ref.watch(planRepositoryProvider));
});
