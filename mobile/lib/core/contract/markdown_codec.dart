import 'dart:convert';

import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/model.dart';

/// 每日卡片 Markdown 编解码（1:1 对齐桌面端 `lifescale-core/src/markdown.rs`）。
///
/// 干净格式（v0.1.4+）：无 frontmatter、无 `<!-- lifescale:... -->` 锚点注释、
/// 无快记时间戳后缀、无 unmanaged 标记。身份从路径/语义内容/重复序号确定性派生，
/// 删除缓存从 Markdown 重建身份不变。parse 仍兼容旧格式以迁移既有库。
///
/// 对应需求：R-108（跨端契约 Android 侧落地）。
///
/// ⚠️ 本文件必须与桌面端逐字节一致（AC-D6-1-1 跨端一致硬条件）。

const String _sectionPriorities = '## 今日重点';
const String _sectionSchedules = '## 今日日程';
const String _sectionNotes = '## 快速记录';
const String _sectionReview = '## 今日复盘';

/// 旧版自由区分隔（clean 格式用标准 `---`）。
const String _freeZoneDivider = '---';
const String _unmanagedStart = '<!-- lifescale:unmanaged:start -->';
const String _unmanagedEnd = '<!-- lifescale:unmanaged:end -->';

/// 日期正则（YYYY-MM-DD，与 Rust `%Y-%m-%d` 对应）。
final RegExp _dateRegExp = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// 渲染每日记录为干净 Markdown。
///
/// 无 frontmatter、无锚点注释、无时间戳后缀、无 unmanaged 标记。
String renderDailyCard(DailyRecord record) {
  final buf = StringBuffer('# ${record.date}\n\n');

  // 今日重点（focus 项渲染为复选框）
  buf.writeln(_sectionPriorities);
  for (final item in record.schedules.where((s) => s.isFocus)) {
    final check = item.completed ? 'x' : ' ';
    buf.writeln('- [$check] ${item.content}');
  }
  buf.writeln();

  // 今日日程
  buf.writeln(_sectionSchedules);
  for (final item in record.schedules) {
    buf.writeln(_renderSchedule(item));
  }
  buf.writeln();

  // 快速记录：内容 + 可选 `(HH:MM)` 时间戳后缀（会话内创建时间）。
  // 解析端兼容此格式（见 _parseNotes），重载后 createdAt 可恢复，便于展示。
  buf.writeln(_sectionNotes);
  for (final note in record.quickNotes) {
    final stamp = _quickNoteTimestampSuffix(note.createdAt);
    buf.writeln('- ${note.content}$stamp');
  }
  buf.writeln();

  // 今日复盘
  buf.writeln(_sectionReview);
  buf.writeln(record.review.content.trim());

  // 自由区：标准 `---` 分隔，仅当用户有尾部内容时
  final unmanaged = record.unmanagedMarkdown.trim();
  if (unmanaged.isNotEmpty) {
    buf.writeln();
    buf.writeln(_freeZoneDivider);
    buf.write(unmanaged);
    buf.writeln();
  }

  return buf.toString();
}

String _renderSchedule(ScheduleItem item) {
  final mode = item.time['mode'];
  String suffix;
  if (mode == 'range') {
    final start = (item.time['start'] as String?) ?? '';
    final end = (item.time['end'] as String?) ?? '';
    suffix = ' @ $start - $end';
  } else if (mode == 'point') {
    final at = (item.time['at'] as String?) ?? '';
    suffix = ' @ $at';
  } else {
    suffix = '';
  }
  final label = _categoryToLabel(item.category);
  // record：`- [生活] content`（无复选前缀）；task：`- [ ] [工作] content`
  if (item.kind == 'record') {
    return '- [$label] ${item.content}$suffix';
  }
  final check = item.completed ? 'x' : ' ';
  return '- [$check] [$label] ${item.content}$suffix';
}

/// 存储 category（work/study/life）→ 文件中文标签（R104-2）。已是中文或未知值直通。
String _categoryToLabel(String category) {
  switch (category) {
    case 'work':
      return '工作';
    case 'study':
      return '学习';
    case 'life':
      return '生活';
    default:
      return category;
  }
}

/// 文件中文标签 → 存储 category（兼容中文与旧英文，R104-8）。
String _labelToCategory(String label) {
  switch (label) {
    case '工作':
    case 'work':
      return 'work';
    case '学习':
    case 'study':
      return 'study';
    case '生活':
    case 'life':
      return 'life';
    default:
      return label;
  }
}

/// 解析每日卡片 Markdown。返回记录或错误字符串（含文件路径与具体问题）。
///
/// R-106：解析前校验模板结构；失败返回错误，单文件失败不影响其他文件。
/// 兼容干净格式（v0.1.4+）与旧格式（v0.1.0~v0.1.3 frontmatter+锚点+时间戳）。
DailyRecordParseResult parseDailyCard({
  required String vaultId,
  required String date,
  required String path,
  required String source,
  String? fallbackId,
}) {
  // R106-2 文件级：日期必须 YYYY-MM-DD。
  if (!_dateRegExp.hasMatch(date)) {
    return DailyRecordParseResult(
      error: '文件 $path 对应的日期「$date」格式无效，应为 YYYY-MM-DD',
    );
  }

  // 旧版编号标题归一化（## 1. 今日重点 → ## 今日重点）。
  final normalized = source
      .replaceAll('## 1. 今日重点', _sectionPriorities)
      .replaceAll('## 2. 今日日程', _sectionSchedules)
      .replaceAll('## 3. 快速记录', _sectionNotes)
      .replaceAll('## 4. 今日复盘', _sectionReview);

  // R106-2 标题级：四个必需标题必须存在。
  final headings = [
    _sectionPriorities,
    _sectionSchedules,
    _sectionNotes,
    _sectionReview,
  ];
  for (final heading in headings) {
    if (!normalized.contains(heading)) {
      return DailyRecordParseResult(error: '文件 $path 缺少必需标题「$heading」');
    }
  }

  // R106-2 顺序级：标题必须按固定顺序出现。
  final orderError = _validateHeadingOrder(normalized, path);
  if (orderError != null) {
    return DailyRecordParseResult(error: orderError);
  }

  // R106-2 一致性级：# 日期标题应与文件名日期一致。
  final headingDate = _extractDateHeading(normalized);
  if (headingDate != null && headingDate != date) {
    return DailyRecordParseResult(
      error: '文件 $path 标题日期「$headingDate」与文件名日期「$date」不一致',
    );
  }

  final schedulesBody =
      _section(normalized, _sectionSchedules, _sectionNotes) ?? '';
  final notesBody = _section(normalized, _sectionNotes, _sectionReview) ?? '';
  final reviewBody = _sectionToFreezoneOrEnd(normalized, _sectionReview);
  final unmanagedMarkdown = _unmanagedSection(normalized);
  final focusBody =
      _section(normalized, _sectionPriorities, _sectionSchedules) ?? '';

  final focusTexts = <String>[];
  for (final line in focusBody.split('\n')) {
    final t = _parseCheckboxText(line);
    if (t != null) focusTexts.add(t);
  }
  final focusIds = <String>[];
  for (final line in focusBody.split('\n')) {
    final id = _markerId(line, 'schedule');
    if (id != null) focusIds.add(id);
  }

  final schedules = _parseSchedules(path, schedulesBody, focusIds, focusTexts);
  final quickNotes = _parseNotes(path, notesBody);

  // 旧版文件在 frontmatter 携带 id/revision；干净文件由调用方提供 fallback。
  final frontId = _frontmatterValue(source, 'lifescale_record_id');
  final frontRevision = int.tryParse(
    _frontmatterValue(source, 'lifescale_revision') ?? '',
  );

  return DailyRecordParseResult(
    record: DailyRecord(
      id:
          frontId ??
          fallbackId ??
          derivedId(path: path, kind: 'record', content: date),
      vaultId: vaultId,
      date: date,
      schedules: schedules,
      quickNotes: quickNotes,
      review: ReviewProgress(content: reviewBody.trim(), completed: true),
      status: RecordStatus.formalized,
      revision: frontRevision ?? 0,
      artifactPath: path,
      projectionStatus: ProjectionStatus.clean,
      unmanagedMarkdown: unmanagedMarkdown,
    ),
  );
}

/// 解析结果：record 与 error 二选一。
class DailyRecordParseResult {
  DailyRecordParseResult({this.record, this.error});

  final DailyRecord? record;
  final String? error;

  bool get isError => error != null;
}

// ── 内部辅助 ──

String? _validateHeadingOrder(String source, String path) {
  final positions = [
    _indexOf(source, _sectionPriorities),
    _indexOf(source, _sectionSchedules),
    _indexOf(source, _sectionNotes),
    _indexOf(source, _sectionReview),
  ];
  final labels = ['今日重点', '今日日程', '快速记录', '今日复盘'];
  for (var i = 1; i < positions.length; i++) {
    final prev = positions[i - 1];
    final curr = positions[i];
    if (prev != null && curr != null && curr < prev) {
      return '文件 $path 标题顺序异常：「${labels[i]}」出现在「${labels[i - 1]}」之后';
    }
  }
  return null;
}

int? _indexOf(String source, String needle) {
  final idx = source.indexOf(needle);
  return idx < 0 ? null : idx;
}

String? _extractDateHeading(String source) {
  for (final line in source.split('\n')) {
    final trimmed = line.replaceFirst(RegExp(r'^#+\s*'), '').trim();
    if (_dateRegExp.hasMatch(trimmed)) return trimmed;
  }
  return null;
}

/// 取两个标题之间的内容（不含标题本身）。
String? _section(String source, String start, String end) {
  final startIdx = source.indexOf(start);
  if (startIdx < 0) return null;
  final contentStart = startIdx + start.length;
  final endIdx = source.indexOf(end, contentStart);
  if (endIdx < 0) return null;
  return source.substring(contentStart, endIdx);
}

/// 从标题到文件末尾（或自由区边界）。
String _sectionToFreezoneOrEnd(String source, String start) {
  final startIdx = source.indexOf(start);
  if (startIdx < 0) return '';
  final body = source.substring(startIdx + start.length);
  final markerIdx = body.indexOf(_unmanagedStart);
  final ruleIdx = _findHorizontalRule(body);
  int? boundary;
  if (markerIdx >= 0 && ruleIdx != null) {
    boundary = markerIdx < ruleIdx ? markerIdx : ruleIdx;
  } else if (markerIdx >= 0) {
    boundary = markerIdx;
  } else if (ruleIdx != null) {
    boundary = ruleIdx;
  }
  return boundary == null ? body : body.substring(0, boundary);
}

/// 提取用户自由区尾部。旧版用 HTML 注释包裹；干净格式在复盘后用 `---`。
String _unmanagedSection(String source) {
  // 旧版：HTML 注释包裹区域。
  final start = source.indexOf(_unmanagedStart);
  if (start >= 0) {
    final contentStart = start + _unmanagedStart.length;
    final end = source.indexOf(_unmanagedEnd, contentStart);
    if (end < 0) return '';
    return source.substring(contentStart, end).trim();
  }
  // 干净格式：复盘标题后第一个 `---` 之后的内容。
  final reviewIdx = source.indexOf(_sectionReview);
  if (reviewIdx < 0) return '';
  final afterReview = source.substring(reviewIdx);
  final ruleIdx = _findHorizontalRule(afterReview);
  if (ruleIdx == null) return '';
  return afterReview.substring(ruleIdx + _freeZoneDivider.length).trim();
}

/// 查找独立 `---` 水平线行的字节索引。None 若不存在。
int? _findHorizontalRule(String source) {
  // 优先匹配 \n---\n（或 \n---\r\n）。
  var idx = source.indexOf('\n---\n');
  if (idx >= 0) return idx + 1;
  idx = source.indexOf('\n---\r\n');
  if (idx >= 0) return idx + 1;
  // 文件末尾的 `---`（无后续换行）。
  idx = source.indexOf('\n---');
  if (idx >= 0) {
    final tail = source.substring(idx + 4);
    if (tail.isEmpty || tail.startsWith('\n')) return idx + 1;
  }
  return null;
}

String? _frontmatterValue(String source, String key) {
  if (!source.startsWith('---\n')) return null;
  final lines = source.substring(4).split('\n');
  for (final line in lines) {
    if (line == '---') break;
    final colonIdx = line.indexOf(':');
    if (colonIdx < 0) continue;
    final candidate = line.substring(0, colonIdx).trim();
    if (candidate == key) {
      return line.substring(colonIdx + 1).trim();
    }
  }
  return null;
}

String? _markerId(String line, String kind) {
  final prefix = '<!-- lifescale:$kind:';
  final trimmed = line.trim();
  if (!trimmed.startsWith(prefix) || !trimmed.endsWith(' -->')) return null;
  return trimmed.substring(prefix.length, trimmed.length - ' -->'.length);
}

String? _parseCheckboxText(String line) {
  final trimmed = line.trim();
  for (final prefix in const ['- [ ] ', '- [x] ', '- [X] ']) {
    if (trimmed.startsWith(prefix)) {
      return trimmed.substring(prefix.length).trim();
    }
  }
  return null;
}

List<ScheduleItem> _parseSchedules(
  String path,
  String body,
  List<String> focusIds,
  List<String> focusTexts,
) {
  final result = <ScheduleItem>[];
  String? pendingId;
  final occurrences = <String, int>{};

  for (final line in body.split('\n')) {
    // 旧版锚点注释携带稳定 id。
    final markerSched = _markerId(line, 'schedule');
    if (markerSched != null) {
      pendingId = markerSched;
      continue;
    }
    final trimmed = line.trim();

    // 先尝试 task 格式：`- [ ] [工作] content` 或 `- [x] [工作] content`。
    final checkline = _parseCheckline(trimmed);
    if (checkline != null) {
      final completed = checkline.completed;
      final rest = checkline.rest;
      if (!rest.startsWith('[')) continue;
      final categoryEnd = rest.indexOf(']');
      if (categoryEnd < 0) continue;
      final label = rest.substring(1, categoryEnd);
      final category = _labelToCategory(label);
      final contentAndTime = rest.substring(categoryEnd + 2).trim();
      final parsed = _parseContentTime(contentAndTime);
      final content = parsed.content;
      final time = parsed.time;
      final identity = '$category|$content|${_timeEncode(time)}|$completed';
      final occurrence = _nextOccurrence(occurrences, identity);
      final id =
          pendingId ??
          derivedId(
            path: path,
            kind: 'schedule:task',
            content: identity,
            occurrence: occurrence,
          );
      pendingId = null;
      result.add(
        ScheduleItem(
          id: id,
          content: content,
          time: time,
          category: category,
          kind: 'task',
          completed: completed,
          isFocus:
              focusIds.any((v) => v == id) ||
              (focusIds.isEmpty && focusTexts.any((v) => v == content)),
        ),
      );
      continue;
    }

    // 再尝试 record 格式：`- [生活] content @ time`（无复选前缀）。
    if (trimmed.startsWith('- [')) {
      final close = trimmed.indexOf(']', 3);
      if (close > 0) {
        final bracketContent = trimmed.substring(3, close);
        final trimmedBracket = bracketContent.trim();
        // task 复选是 " "/"x"/"X"；record 的括号是类别标签。仅当括号非复选时视为 record。
        if (trimmedBracket != 'x' &&
            trimmedBracket != 'X' &&
            trimmedBracket != ' ') {
          final category = _labelToCategory(trimmedBracket);
          final contentAndTime = trimmed.substring(close + 1).trim();
          final parsed = _parseContentTime(contentAndTime);
          final content = parsed.content;
          final time = parsed.time;
          final identity = '$category|$content|${_timeEncode(time)}';
          final occurrence = _nextOccurrence(occurrences, identity);
          final id =
              pendingId ??
              derivedId(
                path: path,
                kind: 'schedule:record',
                content: identity,
                occurrence: occurrence,
              );
          pendingId = null;
          result.add(
            ScheduleItem(
              id: id,
              content: content,
              time: time,
              category: category,
              kind: 'record',
              completed: false,
              isFocus: false,
            ),
          );
        }
      }
    }
  }
  return result;
}

class _Checkline {
  _Checkline(this.completed, this.rest);
  final bool completed;
  final String rest;
}

_Checkline? _parseCheckline(String line) {
  if (line.startsWith('- [ ] ')) {
    return _Checkline(false, line.substring('- [ ] '.length));
  }
  if (line.startsWith('- [x] ') || line.startsWith('- [X] ')) {
    return _Checkline(true, line.substring(6));
  }
  return null;
}

class _ContentTime {
  _ContentTime(this.content, this.time);
  final String content;
  final Map<String, dynamic> time;
}

_ContentTime _parseContentTime(String value) {
  final atIdx = value.lastIndexOf(' @ ');
  if (atIdx < 0) {
    return _ContentTime(value, {'mode': 'unscheduled'});
  }
  final content = value.substring(0, atIdx);
  final rawTime = value.substring(atIdx + 3);
  final dashIdx = rawTime.indexOf(' - ');
  if (dashIdx >= 0) {
    final start = rawTime.substring(0, dashIdx);
    final end = rawTime.substring(dashIdx + 3);
    return _ContentTime(content, {
      'mode': 'range',
      'start': start,
      'end': end,
      'endsAtDayBoundary': end == '00:00',
    });
  }
  return _ContentTime(content, {'mode': 'point', 'at': rawTime});
}

/// time 结构紧凑编码（用于派生 id 的 identity 串，与 Rust `format!("{}", time)` 近似）。
///
/// Rust 端用 `serde_json::Value` 的 Display（紧凑 JSON）。这里对齐为紧凑 JSON。
String _timeEncode(Map<String, dynamic> time) {
  return jsonEncode(time);
}

/// 从 ISO createdAt 取 ` (HH:MM)` 后缀；空或非法返回空串。
///
/// 写入文件以便重载后恢复展示时间（解析端 _parseNotes 兼容 `(timestamp)` 后缀）。
String _quickNoteTimestampSuffix(String? createdAtIso) {
  if (createdAtIso == null || createdAtIso.isEmpty) return '';
  final dt = DateTime.tryParse(createdAtIso);
  if (dt == null) return '';
  final local = dt.toLocal();
  final hh = local.hour.toString().padLeft(2, '0');
  final mm = local.minute.toString().padLeft(2, '0');
  return ' ($hh:$mm)';
}

List<QuickNote> _parseNotes(String path, String body) {
  final result = <QuickNote>[];
  String? pendingId;
  final occurrences = <String, int>{};

  for (final line in body.split('\n')) {
    final markerNote = _markerId(line, 'quick-note');
    if (markerNote != null) {
      pendingId = markerNote;
      continue;
    }
    final trimmed = line.trim();
    if (!trimmed.startsWith('- ')) continue;
    final raw = trimmed.substring(2);
    // 旧版追加 `(timestamp)` 后缀；干净格式无。两者兼容——缺后缀时 created_at 为空。
    final parenIdx = raw.lastIndexOf(' (');
    String content;
    String createdAt;
    if (parenIdx >= 0 && raw.endsWith(')')) {
      content = raw.substring(0, parenIdx);
      createdAt = raw.substring(parenIdx + 2, raw.length - 1);
    } else {
      content = raw;
      createdAt = '';
    }
    final normalized = content.split(WhitespacePattern.pattern).join(' ');
    final occurrence = _nextOccurrence(occurrences, normalized);
    final id =
        pendingId ??
        derivedId(
          path: path,
          kind: 'quick-note',
          content: normalized,
          occurrence: occurrence,
        );
    pendingId = null;
    result.add(QuickNote(id: id, content: content, createdAt: createdAt));
  }
  return result;
}

int _nextOccurrence(Map<String, int> occurrences, String value) {
  final current = occurrences[value] ?? 0;
  occurrences[value] = current + 1;
  return current;
}
