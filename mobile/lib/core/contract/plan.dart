/// v0.5 周期计划跨端契约。
///
/// 与 Rust `lifescale-core::plan` 1:1 对齐。文件路径是唯一强契约，正文始终
/// 原样保存；标题、复选框和链接只是在加载时重建的派生数据。
/// v0.5.1 起 [PlanKind.day] 仅用于计划页「日」粒度的 UI 状态（日级规划数据
/// 落每日卡片，不产生计划文件），因此 [planPath]/[shiftPlanPeriod] 对 day
/// 一律返回 null。
enum PlanKind { day, week, month, year }

class PlanPeriod {
  const PlanPeriod({required this.kind, required this.key});

  final PlanKind kind;
  final String key;

  Map<String, Object> toJson() => {'kind': kind.name, 'key': key};
}

class PlanHeading {
  const PlanHeading({
    required this.level,
    required this.text,
    required this.lineNumber,
    required this.anchor,
  });

  final int level;
  final String text;
  final int lineNumber;
  final String anchor;

  Map<String, Object> toJson() => {
    'level': level,
    'text': text,
    'lineNumber': lineNumber,
    'anchor': anchor,
  };
}

class PlanCheckbox {
  const PlanCheckbox({
    required this.checked,
    required this.text,
    required this.lineNumber,
    required this.heading,
  });

  final bool checked;
  final String text;
  final int lineNumber;
  final String? heading;

  Map<String, Object?> toJson() => {
    'checked': checked,
    'text': text,
    'lineNumber': lineNumber,
    'heading': heading,
  };
}

class PlanLink {
  const PlanLink({
    required this.text,
    required this.target,
    required this.lineNumber,
  });

  final String text;
  final String target;
  final int lineNumber;

  Map<String, Object> toJson() => {
    'text': text,
    'target': target,
    'lineNumber': lineNumber,
  };
}

class PlanDocument {
  const PlanDocument({
    required this.period,
    required this.path,
    required this.source,
    required this.headings,
    required this.checkboxes,
    required this.links,
  });

  final PlanPeriod period;
  final String path;
  final String source;
  final List<PlanHeading> headings;
  final List<PlanCheckbox> checkboxes;
  final List<PlanLink> links;

  Map<String, Object> toJson() => {
    'period': period.toJson(),
    'path': path,
    'source': source,
    'headings': headings.map((value) => value.toJson()).toList(),
    'checkboxes': checkboxes.map((value) => value.toJson()).toList(),
    'links': links.map((value) => value.toJson()).toList(),
  };
}

const planRoot = '计划';
const weekPlanDir = '计划/周';
const monthPlanDir = '计划/月';
const yearPlanDir = '计划/年';

String? planPath(PlanPeriod period) {
  if (!_validPeriod(period)) return null;
  final dir = switch (period.kind) {
    PlanKind.day => null,
    PlanKind.week => weekPlanDir,
    PlanKind.month => monthPlanDir,
    PlanKind.year => yearPlanDir,
  };
  if (dir == null) return null;
  return '$dir/${period.key}.md';
}

PlanPeriod? periodFromPlanPath(String path) {
  final normalized = path.replaceAll('\\', '/');
  late final PlanKind kind;
  late final String prefix;
  if (normalized.startsWith('$weekPlanDir/')) {
    kind = PlanKind.week;
    prefix = weekPlanDir;
  } else if (normalized.startsWith('$monthPlanDir/')) {
    kind = PlanKind.month;
    prefix = monthPlanDir;
  } else if (normalized.startsWith('$yearPlanDir/')) {
    kind = PlanKind.year;
    prefix = yearPlanDir;
  } else {
    return null;
  }
  final file = normalized.substring(prefix.length + 1);
  if (file.contains('/') || !file.endsWith('.md')) return null;
  final period = PlanPeriod(
    kind: kind,
    key: file.substring(0, file.length - 3),
  );
  return _validPeriod(period) ? period : null;
}

PlanPeriod? shiftPlanPeriod(PlanPeriod period, int amount) {
  switch (period.kind) {
    case PlanKind.day:
      return null;
    case PlanKind.week:
      final monday = weekMondayForPlan(period.key);
      if (monday == null) return null;
      final shifted = monday.add(Duration(days: amount * 7));
      final iso = isoYearWeekForPlan(shifted);
      return PlanPeriod(
        kind: PlanKind.week,
        key: '${iso.year}-W${iso.week.toString().padLeft(2, '0')}',
      );
    case PlanKind.month:
      final parsed = _month(period.key);
      if (parsed == null) return null;
      final shifted = DateTime(parsed.year, parsed.month + amount, 1);
      return PlanPeriod(
        kind: PlanKind.month,
        key:
            '${shifted.year.toString().padLeft(4, '0')}-${shifted.month.toString().padLeft(2, '0')}',
      );
    case PlanKind.year:
      final year = int.tryParse(period.key);
      if (year == null || year + amount < 1 || year + amount > 9999) {
        return null;
      }
      return PlanPeriod(
        kind: PlanKind.year,
        key: (year + amount).toString().padLeft(4, '0'),
      );
  }
}

PlanDocument? parsePlan(String path, String source) {
  final period = periodFromPlanPath(path);
  if (period == null) return null;
  final headings = <PlanHeading>[];
  final checkboxes = <PlanCheckbox>[];
  final links = <PlanLink>[];
  String? currentHeading;
  String? fence;
  final lines = source.split('\n');
  for (var index = 0; index < lines.length; index++) {
    final line = lines[index].endsWith('\r')
        ? lines[index].substring(0, lines[index].length - 1)
        : lines[index];
    final trimmed = line.trimLeft();
    if (fence != null) {
      if (_isFence(trimmed, fence)) fence = null;
      continue;
    }
    if (trimmed.startsWith('```')) {
      fence = '`';
      continue;
    }
    if (trimmed.startsWith('~~~')) {
      fence = '~';
      continue;
    }
    final heading = _heading(trimmed);
    if (heading != null) {
      currentHeading = heading.text;
      headings.add(
        PlanHeading(
          level: heading.level,
          text: heading.text,
          lineNumber: index + 1,
          anchor: planHeadingAnchor(heading.text),
        ),
      );
    }
    final checkbox = _checkbox(trimmed);
    if (checkbox != null) {
      checkboxes.add(
        PlanCheckbox(
          checked: checkbox.checked,
          text: checkbox.text,
          lineNumber: index + 1,
          heading: currentHeading,
        ),
      );
    }
    _extractLinks(trimmed, index + 1, links);
  }
  return PlanDocument(
    period: period,
    path: path.replaceAll('\\', '/'),
    source: source,
    headings: headings,
    checkboxes: checkboxes,
    links: links,
  );
}

String planReviewBody(String source, PlanKind kind) {
  final heading = _reviewHeading(kind);
  final lines = source.split('\n');
  var start = -1;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trim() == heading) start = i;
  }
  if (start < 0) return '';
  var end = lines.length;
  for (var i = start + 1; i < lines.length; i++) {
    final trimmed = lines[i].trimLeft();
    if (trimmed.startsWith('# ') || trimmed.startsWith('## ')) {
      end = i;
      break;
    }
  }
  return lines.sublist(start + 1, end).join('\n').trim();
}

String upsertPlanReview(String source, PlanKind kind, String body) {
  final heading = _reviewHeading(kind);
  final lines = source.split('\n');
  while (lines.isNotEmpty && lines.last.isEmpty) {
    lines.removeLast();
  }
  var start = -1;
  for (var i = 0; i < lines.length; i++) {
    if (lines[i].trim() == heading) start = i;
  }
  final replacement = <String>['', ...body.trim().split('\n'), ''];
  if (start >= 0) {
    var end = lines.length;
    for (var i = start + 1; i < lines.length; i++) {
      final trimmed = lines[i].trimLeft();
      if (trimmed.startsWith('# ') || trimmed.startsWith('## ')) {
        end = i;
        break;
      }
    }
    lines.replaceRange(start + 1, end, replacement);
  } else {
    if (lines.isNotEmpty) lines.add('');
    lines.add(heading);
    lines.addAll(replacement);
  }
  return '${lines.join('\n')}\n';
}

String normalizePlanCheckboxText(String value) =>
    value.trim().split(RegExp(r'\s+')).join(' ');

String planHeadingAnchor(String text) {
  final buffer = StringBuffer();
  var dash = false;
  for (final rune in text.trim().toLowerCase().runes) {
    final character = String.fromCharCode(rune);
    final keep = RegExp(r'^[\p{L}\p{N}]$', unicode: true).hasMatch(character);
    if (keep) {
      buffer.write(character);
      dash = false;
    } else if (RegExp(r'\s|-').hasMatch(character) &&
        buffer.isNotEmpty &&
        !dash) {
      buffer.write('-');
      dash = true;
    }
  }
  return buffer.toString().replaceFirst(RegExp(r'-$'), '');
}

({int year, int week}) isoYearWeekForPlan(DateTime date) {
  final day = DateTime(date.year, date.month, date.day);
  final thursday = day.add(Duration(days: DateTime.thursday - day.weekday));
  final year = thursday.year;
  final jan4 = DateTime(year, 1, 4);
  final firstMonday = jan4.subtract(Duration(days: jan4.weekday - 1));
  return (year: year, week: thursday.difference(firstMonday).inDays ~/ 7 + 1);
}

bool _validPeriod(PlanPeriod period) => switch (period.kind) {
      PlanKind.day => false,
      PlanKind.week => weekMondayForPlan(period.key) != null,
      PlanKind.month => _month(period.key) != null,
      PlanKind.year =>
        RegExp(r'^[0-9]{4}$').hasMatch(period.key) && int.parse(period.key) > 0,
    };

/// 由 ISO 周 key（`YYYY-Www`）换算该周的周一；key 不是真实存在的
/// ISO 周时返回 null。计划模块内所有周→日期换算统一走这里。
DateTime? weekMondayForPlan(String key) {
  final match = RegExp(r'^(\d{4})-W(\d{2})$').firstMatch(key);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final week = int.parse(match.group(2)!);
  final jan4 = DateTime(year, 1, 4);
  final monday = jan4.subtract(Duration(days: jan4.weekday - 1));
  final result = monday.add(Duration(days: (week - 1) * 7));
  final iso = isoYearWeekForPlan(result);
  return iso.year == year && iso.week == week ? result : null;
}

({int year, int month})? _month(String key) {
  final match = RegExp(r'^(\d{4})-(\d{2})$').firstMatch(key);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  if (year < 1 || month < 1 || month > 12) return null;
  return (year: year, month: month);
}

({int level, String text})? _heading(String line) {
  if (line.startsWith('### ')) {
    return (level: 3, text: line.substring(4).trim());
  }
  if (line.startsWith('## ')) return (level: 2, text: line.substring(3).trim());
  return null;
}

({bool checked, String text})? _checkbox(String line) {
  final match = RegExp(r'^- \[([ xX])\] (.*)$').firstMatch(line);
  if (match == null) return null;
  return (
    checked: match.group(1)!.toLowerCase() == 'x',
    text: match.group(2)!.trim(),
  );
}

bool _isFence(String line, String marker) => line.startsWith(marker * 3);

void _extractLinks(String line, int lineNumber, List<PlanLink> output) {
  final matches = RegExp(r'(?<!!)\[([^\]]+)\]\(([^)]+)\)').allMatches(line);
  for (final match in matches) {
    final text = match.group(1)!.trim();
    final target = match.group(2)!.trim();
    if (text.isNotEmpty && target.isNotEmpty) {
      output.add(PlanLink(text: text, target: target, lineNumber: lineNumber));
    }
  }
}

String _reviewHeading(PlanKind kind) => switch (kind) {
      PlanKind.day => '## 日复盘',
      PlanKind.week => '## 周复盘',
      PlanKind.month => '## 月末复盘',
      PlanKind.year => '## 年度复盘',
    };
