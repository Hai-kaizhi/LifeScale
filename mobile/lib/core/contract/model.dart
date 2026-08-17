import 'dart:convert';

/// 跨端契约领域模型。
///
/// 本文件 1:1 对齐桌面端 `lifescale-core/src/model.rs` 的类型与 serde camelCase 序列化。
/// 使用普通 Dart 类（非 freezed）——契约层避免代码生成依赖，保持与 Rust 端字段的直接对应。
///
/// 对应需求：R-108（跨端契约）。

// ── 枚举 ──

/// 每日记录状态（对应 Rust `RecordStatus`，snake_case 序列化）。
enum RecordStatus { draft, formalized }

/// 投影状态（对应 Rust `ProjectionStatus`）。
enum ProjectionStatus { clean, pending, failed }

// ── 子项 ──

/// 日程项（对应 Rust `ScheduleItem`）。
class ScheduleItem {
  ScheduleItem({
    required this.id,
    required this.content,
    required this.time,
    required this.category,
    required this.kind,
    required this.completed,
    required this.isFocus,
  });

  final String id;
  final String content;

  /// 时间结构（mode: unscheduled/point/range）。JSON 值，与 Rust `serde_json::Value` 一致。
  final Map<String, dynamic> time;
  final String category;

  /// 任务/记录类型（task 或 record）。
  final String kind;
  final bool completed;
  final bool isFocus;

  ScheduleItem copyWith({
    String? id,
    String? content,
    Map<String, dynamic>? time,
    String? category,
    String? kind,
    bool? completed,
    bool? isFocus,
  }) {
    return ScheduleItem(
      id: id ?? this.id,
      content: content ?? this.content,
      time: time ?? this.time,
      category: category ?? this.category,
      kind: kind ?? this.kind,
      completed: completed ?? this.completed,
      isFocus: isFocus ?? this.isFocus,
    );
  }
}

/// 快速记录（对应 Rust `QuickNote`）。
class QuickNote {
  QuickNote({required this.id, required this.content, required this.createdAt});

  final String id;
  final String content;
  final String createdAt;
}

/// 复盘进度（对应 Rust `ReviewProgress`）。
class ReviewProgress {
  ReviewProgress({required this.content, required this.completed});

  final String content;
  final bool completed;

  static ReviewProgress get empty =>
      ReviewProgress(content: '', completed: false);
}

// ── 聚合根 ──

/// 每日记录（对应 Rust `DailyRecord`）。
class DailyRecord {
  DailyRecord({
    required this.id,
    required this.vaultId,
    required this.date,
    required this.schedules,
    required this.quickNotes,
    required this.review,
    required this.status,
    this.formalizedAt,
    this.lastSavedAt,
    required this.revision,
    required this.artifactPath,
    required this.projectionStatus,
    this.projectedRevision,
    this.projectionError,
    this.unmanagedMarkdown = '',
  });

  final String id;
  final String vaultId;
  final String date;
  final List<ScheduleItem> schedules;
  final List<QuickNote> quickNotes;
  final ReviewProgress review;
  final RecordStatus status;
  final String? formalizedAt;
  final String? lastSavedAt;

  /// 乐观并发版本号。
  final int revision;
  final String artifactPath;
  final ProjectionStatus projectionStatus;
  final int? projectedRevision;
  final String? projectionError;
  final String unmanagedMarkdown;

  /// 生成空记录（首次进入当天）。
  factory DailyRecord.empty({
    required String vaultId,
    required String date,
    required String artifactPath,
  }) {
    return DailyRecord(
      id: '',
      vaultId: vaultId,
      date: date,
      schedules: [],
      quickNotes: [],
      review: ReviewProgress.empty,
      status: RecordStatus.draft,
      revision: 0,
      artifactPath: artifactPath,
      projectionStatus: ProjectionStatus.clean,
    );
  }
}

// ── 操作与错误 ──

/// 每日记录操作（对应 Rust `DailyRecordOperation`，tag = "kind" snake_case）。
sealed class DailyRecordOperation {
  const DailyRecordOperation();
  Map<String, dynamic> toJson();
}

class UpsertSchedule extends DailyRecordOperation {
  const UpsertSchedule(this.schedule);
  final ScheduleItem schedule;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'upsert_schedule',
    'schedule': _scheduleToJson(schedule),
  };
}

class DeleteSchedule extends DailyRecordOperation {
  const DeleteSchedule(this.scheduleId);
  final String scheduleId;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'delete_schedule',
    'scheduleId': scheduleId,
  };
}

class UpsertQuickNote extends DailyRecordOperation {
  const UpsertQuickNote(this.note);
  final QuickNote note;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'upsert_quick_note',
    'note': _quickNoteToJson(note),
  };
}

class DeleteQuickNote extends DailyRecordOperation {
  const DeleteQuickNote(this.noteId);
  final String noteId;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'delete_quick_note',
    'noteId': noteId,
  };
}

class SetReview extends DailyRecordOperation {
  const SetReview(this.review);
  final ReviewProgress review;

  @override
  Map<String, dynamic> toJson() => {
    'kind': 'set_review',
    'review': _reviewToJson(review),
  };
}

/// 应用记录输入（对应 Rust `ApplyRecordInput`，乐观并发）。
class ApplyRecordInput {
  const ApplyRecordInput({
    required this.vaultId,
    required this.date,
    required this.expectedRevision,
    required this.operations,
  });

  final String vaultId;
  final String date;
  final int expectedRevision;
  final List<DailyRecordOperation> operations;
}

/// 契约错误（对应 Rust `CoreError`）。
class CoreError implements Exception {
  CoreError(this.code, this.message);

  /// 错误码：stale_entity / record_invalid / record_write_failed。
  final String code;
  final String message;

  @override
  String toString() => 'CoreError($code): $message';
}

// ── JSON 辅助（与 Rust serde camelCase 一致）──

Map<String, dynamic> _scheduleToJson(ScheduleItem s) => {
  'id': s.id,
  'content': s.content,
  'time': s.time,
  'category': s.category,
  'kind': s.kind,
  'completed': s.completed,
  'isFocus': s.isFocus,
};

Map<String, dynamic> _quickNoteToJson(QuickNote n) => {
  'id': n.id,
  'content': n.content,
  'createdAt': n.createdAt,
};

Map<String, dynamic> _reviewToJson(ReviewProgress r) => {
  'content': r.content,
  'completed': r.completed,
};

/// 序列化日程项为 JSON 字符串（用于调试/日志，不进文件指纹）。
String scheduleToJsonString(ScheduleItem s) => jsonEncode(_scheduleToJson(s));
