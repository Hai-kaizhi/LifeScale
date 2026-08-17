import 'package:lifescale_mobile/core/contract/fingerprint.dart';
import 'package:lifescale_mobile/core/contract/markdown_codec.dart';
import 'package:lifescale_mobile/core/contract/paths.dart' as paths;
import 'package:lifescale_mobile/core/contract/plan.dart';
import 'package:lifescale_mobile/core/service/file_kernel_service.dart';

class PlanFile {
  const PlanFile({required this.document, required this.fingerprint});
  final PlanDocument document;
  final FileFingerprint fingerprint;
}

sealed class PlanSaveResult {
  const PlanSaveResult();
}

class PlanSaved extends PlanSaveResult {
  const PlanSaved(this.file);
  final PlanFile file;
}

class PlanConflict extends PlanSaveResult {
  const PlanConflict(this.disk, this.draft);
  final PlanFile? disk;
  final String draft;
}

class PlanSaveFailure extends PlanSaveResult {
  const PlanSaveFailure(this.message);
  final String message;
}

class WeekExecutionDay {
  const WeekExecutionDay({
    required this.date,
    required this.completed,
    required this.total,
    required this.skipped,
  });
  final String date;
  final int completed;
  final int total;

  /// true = 该日卡片存在但解析失败，已跳过。
  final bool skipped;
}

class WeekExecution {
  const WeekExecution({
    required this.completed,
    required this.total,
    required this.warningDates,
    this.days = const [],
  });
  final int completed;
  final int total;
  final List<String> warningDates;

  /// 逐日明细（R-161 点击查看复选框明细用）。
  final List<WeekExecutionDay> days;
  double? get ratio => total == 0 ? null : completed / total;
}

class YearMonthOverview {
  const YearMonthOverview({
    required this.month,
    required this.recordedDays,
    required this.completed,
    required this.total,
    required this.reportExists,
  });
  final int month;
  final int recordedDays;
  final int completed;
  final int total;
  final bool reportExists;
}

class PlanRolloverPreview {
  const PlanRolloverPreview({
    required this.targetPeriod,
    required this.additions,
    required this.duplicates,
  });
  final PlanPeriod targetPeriod;
  final List<String> additions;
  final List<String> duplicates;
}

/// 滚动结果：ok=true 表示目标周期已就位（含重复项已存在的情形），
/// 调用方可据此把所选行从本周移除（移动语义，CHG-021）。
class PlanRolloverResult {
  const PlanRolloverResult({required this.ok, required this.message});
  final bool ok;
  final String message;
}

class PlanPeriodSummary {
  const PlanPeriodSummary({
    required this.period,
    required this.path,
    required this.exists,
    required this.reviewed,
  });
  final PlanPeriod period;
  final String path;
  final bool exists;
  final bool reviewed;
}

class PlanRepository {
  PlanRepository(this._kernel);
  final FileKernelService _kernel;

  Future<PlanFile?> load(PlanPeriod period) async {
    final path = planPath(period);
    if (path == null) throw const FormatException('周期身份无效');
    final read = await _kernel.read(path);
    if (read == null) return null;
    final document = parsePlan(path, read.content);
    if (document == null) throw const FormatException('计划路径无效');
    return PlanFile(document: document, fingerprint: read.fingerprint);
  }

  Future<PlanSaveResult> save(
    PlanPeriod period,
    String source,
    FileFingerprint? expected,
  ) async {
    final path = planPath(period);
    if (path == null) return const PlanSaveFailure('周期身份无效');
    final result = await _kernel.write(
      relativePath: path,
      content: source,
      expectedFingerprint: expected,
    );
    if (result is WriteSuccess) {
      return PlanSaved(
        PlanFile(
          document: parsePlan(path, source)!,
          fingerprint: result.fingerprint,
        ),
      );
    }
    if (result is WriteConflict) {
      final disk = result.diskLatest == null
          ? null
          : PlanFile(
              document: parsePlan(path, result.diskLatest!.content)!,
              fingerprint: result.diskLatest!.fingerprint,
            );
      return PlanConflict(disk, result.localDraft);
    }
    return PlanSaveFailure((result as WriteError).message);
  }

  Future<WeekExecution> weekExecution(PlanPeriod period) async {
    final monday = _weekMonday(period.key);
    if (monday == null) throw const FormatException('ISO 周无效');
    var completed = 0, total = 0;
    final warnings = <String>[];
    final days = <WeekExecutionDay>[];
    for (var offset = 0; offset < 7; offset++) {
      final day = monday.add(Duration(days: offset));
      final date = _dateKey(day);
      final path = paths.dailyCardPath(date);
      final read = await _kernel.read(path);
      if (read == null) {
        days.add(WeekExecutionDay(
          date: date,
          completed: 0,
          total: 0,
          skipped: false,
        ));
        continue;
      }
      final parsed = parseDailyCard(
        vaultId: 'lifescale-vault',
        date: date,
        path: path,
        source: read.content,
      );
      if (parsed.isError) {
        warnings.add(date);
        days.add(WeekExecutionDay(
          date: date,
          completed: 0,
          total: 0,
          skipped: true,
        ));
        continue;
      }
      final counts = _checkboxCounts(read.content);
      completed += counts.completed;
      total += counts.total;
      days.add(WeekExecutionDay(
        date: date,
        completed: counts.completed,
        total: counts.total,
        skipped: false,
      ));
    }
    return WeekExecution(
      completed: completed,
      total: total,
      warningDates: warnings,
      days: days,
    );
  }

  Future<List<YearMonthOverview>> yearOverview(int year) async {
    final names = await _kernel.listDailyNames();
    final result = <YearMonthOverview>[];
    for (var month = 1; month <= 12; month++) {
      final prefix = '$year-${month.toString().padLeft(2, '0')}-';
      var recorded = 0, completed = 0, total = 0;
      for (final name in names.where((value) => value.startsWith(prefix))) {
        final date = name.substring(0, 10);
        final path = paths.dailyCardPath(date);
        final read = await _kernel.read(path);
        if (read == null ||
            parseDailyCard(
              vaultId: 'lifescale-vault',
              date: date,
              path: path,
              source: read.content,
            ).isError) {
          continue;
        }
        recorded++;
        final counts = _checkboxCounts(read.content);
        completed += counts.completed;
        total += counts.total;
      }
      final report = await _kernel.read(
        '${paths.kMonthlyReportDir}/月度回顾-$year-${month.toString().padLeft(2, '0')}.md',
      );
      result.add(
        YearMonthOverview(
          month: month,
          recordedDays: recorded,
          completed: completed,
          total: total,
          reportExists: report != null,
        ),
      );
    }
    return result;
  }

  Future<List<PlanPeriodSummary>> rangeSummary(Iterable<PlanPeriod> periods) =>
      Future.wait(
        periods.map((period) async {
          final path = planPath(period);
          if (path == null) throw const FormatException('计划身份无效');
          final read = await _kernel.read(path);
          if (read == null) {
            return PlanPeriodSummary(
              period: period,
              path: path,
              exists: false,
              reviewed: false,
            );
          }
          final document = parsePlan(path, read.content);
          if (document == null) throw const FormatException('计划路径无效');
          final title = switch (period.kind) {
            PlanKind.day => '日复盘',
            PlanKind.week => '周复盘',
            PlanKind.month => '月末复盘',
            PlanKind.year => '年度复盘',
          };
          return PlanPeriodSummary(
            period: period,
            path: path,
            exists: true,
            reviewed: document.headings.any(
              (heading) => heading.level == 2 && heading.text == title,
            ),
          );
        }),
      );

  /// 滚动到下一周期（目标写入：指纹校验 + 去重 + 原子写）。
  /// 返回 [PlanRolloverResult]：ok=true 表示目标周期已就位（含所选条目
  /// 均为重复项的情形），调用方可据此把所选行从本周移除（移动语义，CHG-021）。
  Future<PlanRolloverResult> rollover(
    PlanFile source,
    Iterable<int> lineNumbers,
  ) async {
    final latestSource = await load(source.document.period);
    if (latestSource == null ||
        latestSource.fingerprint != source.fingerprint) {
      return const PlanRolloverResult(
        ok: false,
        message: '源计划已变化，请重新载入后再滚动',
      );
    }
    final preview = await previewRollover(source, lineNumbers);
    final targetPeriod = preview.targetPeriod;
    final target = await load(targetPeriod);
    final additions = preview.additions.map((item) => '- [ ] $item').toList();
    if (additions.isEmpty) {
      return const PlanRolloverResult(
        ok: true,
        message: '所选条目已在下周，无需新增',
      );
    }
    final base = (target?.document.source ?? '').replaceFirst(
      RegExp(r'\s+$'),
      '',
    );
    final next = '$base${base.isEmpty ? '' : '\n\n'}${additions.join('\n')}\n';
    final saved = await save(targetPeriod, next, target?.fingerprint);
    if (saved is PlanSaved) {
      return PlanRolloverResult(
        ok: true,
        message: '已滚动 ${additions.length} 项到 ${targetPeriod.key}',
      );
    }
    if (saved is PlanConflict) {
      return const PlanRolloverResult(
        ok: false,
        message: '目标计划已变化，请重新预览',
      );
    }
    return PlanRolloverResult(
      ok: false,
      message: (saved as PlanSaveFailure).message,
    );
  }

  Future<PlanRolloverPreview> previewRollover(
    PlanFile source,
    Iterable<int> lineNumbers,
  ) async {
    final targetPeriod = shiftPlanPeriod(source.document.period, 1);
    if (targetPeriod == null) throw StateError('无法计算下一周期');
    final target = await load(targetPeriod);
    final selected = lineNumbers.toSet();
    final existing = (target?.document.checkboxes ?? const <PlanCheckbox>[])
        .map((item) => normalizePlanCheckboxText(item.text))
        .toSet();
    final additions = <String>[];
    final duplicates = <String>[];
    for (final item in source.document.checkboxes.where(
      (item) => !item.checked && selected.contains(item.lineNumber),
    )) {
      if (existing.contains(normalizePlanCheckboxText(item.text))) {
        duplicates.add(item.text);
      } else {
        additions.add(item.text);
        existing.add(normalizePlanCheckboxText(item.text));
      }
    }
    return PlanRolloverPreview(
      targetPeriod: targetPeriod,
      additions: additions,
      duplicates: duplicates,
    );
  }
}

({int completed, int total}) _checkboxCounts(String source) {
  var completed = 0, total = 0;
  String? fence;
  for (final line in source.split('\n')) {
    final value = line.trimLeft();
    if (fence != null) {
      if (value.startsWith(fence * 3)) fence = null;
      continue;
    }
    if (value.startsWith('```')) {
      fence = '`';
      continue;
    }
    if (value.startsWith('~~~')) {
      fence = '~';
      continue;
    }
    final match = RegExp(r'^- \[([ xX])\]').firstMatch(value);
    if (match != null) {
      total++;
      if (match.group(1)!.toLowerCase() == 'x') completed++;
    }
  }
  return (completed: completed, total: total);
}

DateTime? _weekMonday(String key) {
  final match = RegExp(r'^(\d{4})-W(\d{2})$').firstMatch(key);
  if (match == null) return null;
  final year = int.parse(match.group(1)!), week = int.parse(match.group(2)!);
  final jan4 = DateTime(year, 1, 4);
  final monday = jan4
      .subtract(Duration(days: jan4.weekday - 1))
      .add(Duration(days: (week - 1) * 7));
  final check = isoYearWeekForPlan(monday);
  return check.year == year && check.week == week ? monday : null;
}

String _dateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
